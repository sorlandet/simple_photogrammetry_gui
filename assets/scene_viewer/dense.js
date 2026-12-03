import * as THREE from './three.module.js';
import { OrbitControls } from './OrbitControls.js';
import { PLYLoader } from './PLYLoader.js';
import { cameraView, depthCoverage, loadDepthMap, stepFrame, validDepth } from './dense_data.js';

const byId = id => document.getElementById(id);
const colors = [[68, 1, 84], [49, 104, 142], [53, 183, 121], [253, 231, 37]];
const coverageFormat = new Intl.NumberFormat('en', { style: 'percent', maximumFractionDigits: 1 });
let catalog;
let selected = 0;
let current;
let pending;
let cloud;
let cloudCount;
let range;
let scanned = 0;
let measurements = [];

function updateSummary() {
  const available = measurements.filter(Boolean);
  const dimensions = new Set(available.map(frame => frame.resolution));
  const maps = !catalog.maps.length
    ? 'No depth maps saved'
    : scanned === catalog.maps.length && available.length < scanned
      ? `${available.length} of ${scanned} depth maps readable`
      : `${catalog.maps.length} depth ${catalog.maps.length === 1 ? 'map' : 'maps'}`;
  const resolution = dimensions.size === 1 ? [...dimensions][0]
    : dimensions.size > 1 ? 'Mixed map resolutions' : '';
  const points = cloudCount === undefined ? (catalog.cloud ? '' : 'No fused cloud saved')
    : `${cloudCount.toLocaleString('en-US')} fused points`;
  byId('summary').textContent = [maps, resolution, points].filter(Boolean).join(' · ');
}

function setRatio(map) {
  document.body.style.setProperty('--ratio', `${map.imageWidth} / ${map.imageHeight}`);
}

async function readMask(map) {
  const name = map.name.replace(/\.[^.]+$/, '') + '.mask.png';
  const url = Object.hasOwn(catalog.masks, name) ? catalog.masks[name] : undefined;
  if (!url) return null;
  const image = new Image();
  image.src = url;
  await image.decode();
  const canvas = document.createElement('canvas');
  canvas.width = map.width;
  canvas.height = map.height;
  const ctx = canvas.getContext('2d', { willReadFrequently: true });
  ctx.imageSmoothingEnabled = false;
  ctx.drawImage(image, 0, 0, map.width, map.height);
  const pixels = ctx.getImageData(0, 0, map.width, map.height).data;
  return Uint8Array.from({ length: map.depth.length }, (_, index) => pixels[4 * index]);
}

async function readFrame(index, signal) {
  const map = await loadDepthMap(catalog.maps[index], signal);
  const mask = await readMask(map).catch(() => null);
  return { map, mask, coverage: depthCoverage(map.depth, mask) };
}

function samples({ map, mask }) {
  const values = [];
  // Stratified samples for a common color scale without sorting full maps.
  const stride = Math.max(1, Math.floor(map.depth.length / 3000));
  for (let index = 0; index < map.depth.length; index += stride) {
    if ((!mask || mask[index]) && validDepth(map.depth[index])) values.push(map.depth[index]);
  }
  return values;
}

function depthRange(values) {
  if (!values.length) return [0, 1];
  values.sort((a, b) => a - b);
  const near = values[Math.floor((values.length - 1) * 0.02)];
  const far = values[Math.floor((values.length - 1) * 0.98)];
  return [near, Math.max(far, near + near * 0.0001)];
}

function palette(t) {
  const position = Math.max(0, Math.min(1, t)) * (colors.length - 1);
  const base = Math.min(colors.length - 2, Math.floor(position));
  const weight = position - base;
  return colors[base].map((a, channel) => a + weight * (colors[base + 1][channel] - a));
}

function drawDepth({ map, mask }) {
  const [near, far] = range ?? depthRange(samples({ map, mask }));
  const canvas = byId('depth');
  canvas.width = map.width;
  canvas.height = map.height;
  const ctx = canvas.getContext('2d');
  const image = ctx.createImageData(map.width, map.height);
  const ramp = Array.from({ length: 256 }, (_, index) => palette(index / 255));
  for (let index = 0; index < map.depth.length; index++) {
    const value = map.depth[index];
    let rgb = [23, 25, 24];
    if (!mask || mask[index]) {
      if (validDepth(value)) {
        const shade = Math.max(0, Math.min(255, Math.round(255 * (value - near) / (far - near))));
        rgb = ramp[shade];
      } else if (mask) {
        rgb = [220, 133, 66];
      }
    }
    const dest = index * 4;
    image.data[dest] = rgb[0];
    image.data[dest + 1] = rgb[1];
    image.data[dest + 2] = rgb[2];
    image.data[dest + 3] = 255;
  }
  ctx.putImageData(image, 0, 0);
  canvas.hidden = false;
  byId('depth-status').hidden = true;
  byId('depth-legend').hidden = false;
  byId('missing-legend').hidden = !mask;
}

function alignCloud() {
  const view = current && cameraView(current.map);
  byId('reset-view').disabled = !cloud || !view;
  if (cloud && view) cloud.align(view);
}

function showPhoto(map) {
  const image = byId('photo');
  const status = byId('photo-status');
  const url = Object.hasOwn(catalog.images, map.name) ? catalog.images[map.name] : undefined;
  byId('photo-name').textContent = map.name;
  image.hidden = true;
  status.hidden = false;
  status.textContent = url ? 'Loading photo…' : 'Reference photo unavailable.';
  if (!url) {
    image.removeAttribute('src');
    return;
  }
  image.onload = () => {
    if (current?.map !== map) return;
    image.hidden = false;
    status.hidden = true;
  };
  image.onerror = () => { status.textContent = 'Reference photo could not be read.'; };
  image.src = url;
  if (image.complete && image.naturalWidth) image.onload();
}

async function selectFrame(index) {
  selected = index;
  pending?.abort();
  const request = new AbortController();
  pending = request;
  current = null;
  byId('selection').textContent = `${index + 1} / ${catalog.maps.length}`;
  byId('photo-name').textContent = '';
  byId('reset-view').disabled = true;
  byId('depth-legend').hidden = true;
  for (const [id, text] of [['photo', 'Loading photo…'], ['depth', 'Reading depth…']]) {
    byId(id).hidden = true;
    byId(id + '-status').hidden = false;
    byId(id + '-status').textContent = text;
  }
  drawChart();
  try {
    const frame = await readFrame(index, request.signal);
    if (request.signal.aborted) return;
    current = frame;
    setRatio(frame.map);
    showPhoto(frame.map);
    drawDepth(frame);
    alignCloud();
    drawChart();
  } catch {
    if (request.signal.aborted) return;
    byId('photo-status').textContent = 'Reference photo unavailable.';
    byId('depth-status').textContent = 'Depth map could not be read.';
  }
}

window.denseStep = key => {
  const next = stepFrame(selected, key, catalog?.maps.length ?? 0);
  if (next !== selected) selectFrame(next);
};
document.addEventListener('keydown', event => {
  if (event.key !== 'ArrowLeft' && event.key !== 'ArrowRight') return;
  if (event.altKey || event.metaKey || event.ctrlKey || event.target.tagName === 'SELECT') return;
  if (!catalog?.maps.length) return;
  event.preventDefault();
  window.denseStep(event.key);
});
byId('previous').onclick = () => window.denseStep('ArrowLeft');
byId('next').onclick = () => window.denseStep('ArrowRight');
byId('reset-view').onclick = alignCloud;

const chart = byId('chart');
function drawChart() {
  if (byId('coverage').hidden) return;
  const width = chart.clientWidth;
  const height = chart.clientHeight;
  if (!width || !height) return;
  const pixelRatio = window.devicePixelRatio || 1;
  chart.width = Math.round(width * pixelRatio);
  chart.height = Math.round(height * pixelRatio);
  const ctx = chart.getContext('2d');
  ctx.scale(pixelRatio, pixelRatio);
  const left = 43, right = width - 12, top = 10, bottom = height - 20;
  const masked = measurements.some(frame => frame?.masked) || !!current?.mask;
  const forGraph = measurements.map(frame => frame && frame.masked === masked ? frame.coverage : null);
  const values = forGraph.filter(value => value != null);
  const minimum = values.length ? Math.min(...values) : 0;
  const floor = Math.max(0, Math.min(0.99, Math.floor(minimum * 10) / 10));
  const x = index => left + (right - left) * index / Math.max(1, catalog.maps.length - 1);
  const y = value => bottom - (bottom - top) * (value - floor) / (1 - floor);
  ctx.font = '11px system-ui';
  ctx.fillStyle = '#bdae93';
  ctx.strokeStyle = '#49443e';
  for (const value of [1, floor]) {
    const line = y(value);
    ctx.fillText(coverageFormat.format(value), 0, line + 4);
    ctx.beginPath();
    ctx.moveTo(left, line);
    ctx.lineTo(right, line);
    ctx.stroke();
  }
  ctx.fillText('1', left, height - 3);
  ctx.textAlign = 'right';
  ctx.fillText(String(catalog.maps.length), right, height - 3);
  ctx.strokeStyle = '#83a598';
  ctx.fillStyle = '#83a598';
  ctx.lineWidth = 1.5;
  forGraph.forEach((value, index) => {
    if (value == null) return;
    if (index > 0 && forGraph[index - 1] != null) {
      ctx.beginPath();
      ctx.moveTo(x(index - 1), y(forGraph[index - 1]));
      ctx.lineTo(x(index), y(value));
      ctx.stroke();
    }
    ctx.fillRect(x(index) - 1, y(value) - 1, 2, 2);
  });
  ctx.strokeStyle = '#fabd2f';
  ctx.beginPath();
  ctx.moveTo(x(selected), top);
  ctx.lineTo(x(selected), bottom);
  ctx.stroke();
  byId('coverage-title').textContent = masked ? 'Depth coverage inside mask' : 'Depth coverage of image';
  const value = current?.coverage ?? forGraph[selected];
  const scope = current?.mask ? ' of mask' : masked ? ' of image' : '';
  byId('coverage-readout').textContent = value == null ? ''
    : `View ${selected + 1} · ${coverageFormat.format(value)}${scope}`;
}

chart.addEventListener('click', event => {
  const x = (event.offsetX - 43) / Math.max(1, chart.clientWidth - 55);
  selectFrame(Math.round(Math.max(0, Math.min(1, x)) * (catalog.maps.length - 1)));
});
new ResizeObserver(drawChart).observe(chart);

async function measureAll() {
  const colorSamples = [];
  // Bound memory and yield between maps for responsive camera navigation.
  for (let index = 0; index < catalog.maps.length; index++) {
    try {
      const frame = await readFrame(index);
      measurements[index] = {
        name: frame.map.name,
        coverage: frame.coverage,
        masked: !!frame.mask,
        resolution: `${frame.map.width} × ${frame.map.height} px`,
      };
      colorSamples.push(...samples(frame));
    } catch {
      // Leave a gap in the chart for maps which are missing or unreadable.
    }
    scanned++;
    updateSummary();
    drawChart();
  }
  range = depthRange(colorSamples);
  if (current) drawDepth(current);
}

class PointObservations {
  constructor() {
    this.views = new Uint32Array(8192);
    this.ends = new Uint32Array(4096);
    this.used = 0;
    this.count = 0;
  }

  add(indices) {
    if (this.used + indices.length > this.views.length) {
      const larger = new Uint32Array(Math.max(this.views.length * 2, this.used + indices.length));
      larger.set(this.views);
      this.views = larger;
    }
    if (this.count === this.ends.length) {
      const larger = new Uint32Array(this.ends.length * 2);
      larger.set(this.ends);
      this.ends = larger;
    }
    this.views.set(indices, this.used);
    this.used += indices.length;
    this.ends[this.count++] = this.used;
  }

  at(index) {
    return this.views.subarray(index > 0 ? this.ends[index - 1] : 0, this.ends[index]);
  }
}

async function showCloud(url) {
  const status = byId('cloud-status');
  if (!url) {
    status.textContent = 'No fused cloud was saved.';
    return;
  }
  let geometry;
  const observations = catalog.views.length ? new PointObservations() : null;
  try {
    const loader = new PLYLoader();
    loader.setCustomPropertyNameMapping({
      support: [vertex => {
        const views = vertex.view_indices ?? [];
        observations?.add(views);
        return views.length;
      }],
    });
    geometry = await loader.loadAsync(url);
  } catch {
    status.textContent = 'The point cloud could not be read.';
    return;
  }
  cloudCount = geometry.getAttribute('position')?.count ?? 0;
  updateSummary();
  if (!cloudCount) {
    status.textContent = 'The saved point cloud is empty.';
    return;
  }

  let renderer;
  try {
    renderer = new THREE.WebGLRenderer({ antialias: true });
  } catch {
    status.textContent = '3D rendering is unavailable.';
    return;
  }
  renderer.setPixelRatio(Math.min(window.devicePixelRatio || 1, 2));
  renderer.setClearColor(0x171918);
  renderer.outputEncoding = THREE.sRGBEncoding;
  const viewport = byId('cloud');
  viewport.prepend(renderer.domElement);
  status.hidden = true;

  const scene = new THREE.Scene();
  const camera = new THREE.PerspectiveCamera(45, 1, 0.001, 1000);
  const photoColors = geometry.getAttribute('color');
  const support = geometry.getAttribute('support').array;
  let minViews = Infinity;
  let maxViews = 0;
  for (const value of support) {
    if (!value) continue;
    minViews = Math.min(minViews, value);
    maxViews = Math.max(maxViews, value);
  }
  const supportColors = maxViews ? new Float32Array(cloudCount * 3) : null;
  if (supportColors) {
    const shades = Array.from({ length: 256 }, (_, index) => {
      const [r, g, b] = palette(index / 255);
      return new THREE.Color(r / 255, g / 255, b / 255).convertSRGBToLinear();
    });
    for (let index = 0; index < support.length; index++) {
      const step = Math.round(255 * (support[index] - minViews) / Math.max(1, maxViews - minViews));
      const color = shades[Math.max(0, step)];
      color.toArray(supportColors, index * 3);
    }
  }
  const supportAttribute = supportColors && new THREE.BufferAttribute(supportColors, 3);
  const material = new THREE.PointsMaterial({ size: 1.55, sizeAttenuation: false });
  material.vertexColors = !!photoColors;
  const points = new THREE.Points(geometry, material);
  scene.add(points);

  geometry.computeBoundingSphere();
  const sphere = geometry.boundingSphere;
  const radius = Math.max(sphere.radius, 1e-4);
  const freeDistance = radius / Math.sin(Math.PI / 8) * 1.12;
  let controls;
  let pose = null;
  const draw = () => renderer.render(scene, camera);
  function projection() {
    if (pose) {
      const { left, right, top, bottom } = pose;
      const near = camera.near;
      // OpenCV image coordinates and Three.js camera coordinates differ in y and z.
      camera.projectionMatrix.makePerspective(left * near, right * near, top * near,
        bottom * near, near, camera.far);
      camera.projectionMatrixInverse.copy(camera.projectionMatrix).invert();
    } else {
      camera.aspect = viewport.clientWidth / Math.max(1, viewport.clientHeight);
      camera.updateProjectionMatrix();
    }
  }

  function place(view) {
    // OrbitControls captures camera.up in its constructor. Rebind it after
    // setting the selected camera's orientation, including camera roll.
    controls?.dispose();
    pose = view;
    const target = sphere.center.clone();
    if (view) {
      camera.position.fromArray(view.center);
      camera.up.fromArray(view.up).normalize();
      const forward = new THREE.Vector3().fromArray(view.forward).normalize();
      const distance = Math.max(radius, target.sub(camera.position).dot(forward));
      target.copy(camera.position).addScaledVector(forward, distance);
    } else {
      camera.up.set(0, 1, 0);
      camera.position.copy(target).add(new THREE.Vector3(0, 0, freeDistance));
    }
    camera.near = radius / 1000;
    camera.far = (camera.position.distanceTo(sphere.center) + radius) * 10;
    projection();
    camera.lookAt(target);
    controls = new OrbitControls(camera, renderer.domElement);
    controls.target.copy(target);
    controls.update();
    controls.addEventListener('change', draw);
    draw();
  }

  new ResizeObserver(() => {
    renderer.setSize(viewport.clientWidth, viewport.clientHeight, false);
    projection();
    draw();
  }).observe(viewport);
  cloud = { align: view => place(view) };
  place(current ? cameraView(current.map) : null);
  byId('reset-view').disabled = !current || !cameraView(current.map);

  const colorMode = byId('color-mode');
  const legend = byId('cloud-legend');
  colorMode.options[0].text = photoColors ? 'Photo colors' : 'Solid color';
  colorMode.disabled = !supportAttribute;
  colorMode.onchange = () => {
    const attribute = colorMode.value === 'views' ? supportAttribute : photoColors;
    if (attribute) geometry.setAttribute('color', attribute);
    else geometry.deleteAttribute('color');
    material.vertexColors = !!attribute;
    material.needsUpdate = true;
    legend.textContent = colorMode.value === 'views'
      ? minViews === maxViews ? `${maxViews} contributing views` : `${minViews} views (purple) · ${maxViews} views (yellow)`
      : 'Drag to orbit · Scroll to zoom';
    draw();
  };

  if (maxViews) {
    const markerGeometry = new THREE.BufferGeometry();
    markerGeometry.setAttribute('position', new THREE.Float32BufferAttribute([0, 0, 0], 3));
    const marker = new THREE.Points(markerGeometry,
      new THREE.PointsMaterial({ color: 0xfabd2f, size: 6, sizeAttenuation: false }));
    marker.visible = false;
    marker.frustumCulled = false;
    scene.add(marker);
    const raycaster = new THREE.Raycaster();
    const position = geometry.getAttribute('position');
    const canvas = renderer.domElement;
    const details = byId('observations');
    let start;
    canvas.addEventListener('pointerdown', event => {
      start = event.button === 0 ? [event.clientX, event.clientY] : null;
    });
    canvas.addEventListener('pointerup', event => {
      if (!start || Math.hypot(event.clientX - start[0], event.clientY - start[1]) > 4) return;
      start = null;
      const bounds = canvas.getBoundingClientRect();
      const screen = new THREE.Vector2(
        2 * (event.clientX - bounds.left) / bounds.width - 1,
        1 - 2 * (event.clientY - bounds.top) / bounds.height,
      );
      raycaster.setFromCamera(screen, camera);
      raycaster.params.Points.threshold = 6 * camera.position.distanceTo(controls.target)
        / (camera.projectionMatrix.elements[5] * bounds.height);
      const hit = raycaster.intersectObject(points)[0];
      marker.visible = !!hit;
      details.hidden = !hit;
      if (hit) {
        const index = hit.index;
        marker.position.fromBufferAttribute(position, index);
        const count = support[index];
        const heading = document.createElement('small');
        heading.textContent = `${count} contributing ${count === 1 ? 'view' : 'views'}`;
        details.replaceChildren(heading);
        for (const id of observations?.at(index) ?? []) {
          const view = catalog.views[id];
          if (!view?.name) continue;
          const frame = view.map ?? measurements.findIndex(item => item?.name === view.name);
          const viewButton = document.createElement('button');
          viewButton.textContent = view.name;
          viewButton.onclick = () => selectFrame(frame);
          viewButton.disabled = frame < 0;
          details.append(viewButton);
        }
      }
      draw();
    });
  }
}

async function start() {
  const response = await fetch('/dense/catalog.json');
  if (!response.ok) throw new Error('Dense outputs could not be listed.');
  catalog = await response.json();
  measurements = new Array(catalog.maps.length).fill(null);
  updateSummary();
  showCloud(catalog.cloud);
  if (!catalog.maps.length) {
    byId('photo-status').textContent = 'No reference view available.';
    byId('depth-status').textContent = 'No depth maps were saved.';
    return;
  }
  byId('previous').disabled = catalog.maps.length < 2;
  byId('next').disabled = catalog.maps.length < 2;
  byId('coverage').hidden = false;
  await selectFrame(0);
  await measureAll();
}

start().catch(() => {
  byId('summary').textContent = 'Dense outputs could not be read.';
});
