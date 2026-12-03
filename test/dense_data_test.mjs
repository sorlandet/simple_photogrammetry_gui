import { strict as assert } from 'node:assert';
import { test } from 'node:test';
import { cameraView, decodeDepthMap, depthCoverage, stepFrame } from '../assets/scene_viewer/dense_data.js';

function depthFixture(magic) {
  const packed = magic === 'D2';
  const headerSize = packed ? 32 : 28;
  const image = new TextEncoder().encode('dense/images/frame #2.png');
  const ids = [2, 8, 12];
  const poseAt = headerSize + 2 + image.length + 4 + ids.length * 4;
  const dataAt = poseAt + 21 * 8;
  const bytes = new Uint8Array(dataAt + (packed ? 6 : 12));
  const view = new DataView(bytes.buffer);
  bytes.set(new TextEncoder().encode(magic));
  bytes[2] = packed ? 0x1f : 1;
  view.setInt8(3, -1);
  [6, 2, 3, 1].forEach((size, i) => view.setUint32(4 + i * 4, size, true));
  view.setUint16(headerSize, image.length, true);
  bytes.set(image, headerSize + 2);
  view.setUint32(headerSize + 2 + image.length, ids.length, true);
  ids.forEach((id, i) => view.setUint32(poseAt - 12 + i * 4, id, true));
  const pose = [6, 0, 2, 0, 8, 1.5, 0, 0, 1, 0, 0, -1, 0, 1, 0, 1, 0, 0, 10, 20, 30];
  pose.forEach((value, i) => view.setFloat64(poseAt + i * 8, value, true));
  if (packed) {
    [0x4400, 0, 0x4000].forEach((value, i) => view.setUint16(dataAt + i * 2, value, true));
  } else {
    [2, 0, 1].forEach((value, i) => view.setFloat32(dataAt + i * 4, value, true));
  }
  return bytes;
}

test('current and legacy OpenMVS maps keep the reference filename, pose and depth', () => {
  for (const magic of ['D2', 'DR']) {
    const bytes = depthFixture(magic);
    const map = decodeDepthMap(bytes);
    assert.equal(map.name, 'frame #2.png');
    assert.deepEqual([map.width, map.height], [3, 1]);
    assert.deepEqual([...map.depth], [2, 0, 1]);
    assert.deepEqual(cameraView(map), {
      center: [10, 20, 30],
      forward: [1, 0, 0],
      up: [0, -1, 0],
      left: -1/3,
      right: 2/3,
      top: 0.1875,
      bottom: -0.0625,
    });
    assert.throws(() => decodeDepthMap(bytes.subarray(0, -1)), /depth map/i);
  }
});

test('coverage uses only the pixels inside the OpenMVS mask', () => {
  const map = decodeDepthMap(depthFixture('D2'));
  assert.equal(depthCoverage(map.depth, new Uint8Array([1, 1, 0])), 0.5);
  assert.equal(depthCoverage(map.depth, null), 2/3);
  assert.equal(depthCoverage(map.depth, new Uint8Array(3)), null);
});

test('left and right cycle through capture views', () => {
  assert.equal(stepFrame(0, 'ArrowRight', 72), 1);
  assert.equal(stepFrame(1, 'ArrowLeft', 72), 0);
  assert.equal(stepFrame(0, 'ArrowLeft', 72), 71);
  assert.equal(stepFrame(71, 'ArrowRight', 72), 0);
  assert.equal(stepFrame(4, 'ArrowUp', 72), 4);
  assert.equal(stepFrame(0, 'ArrowRight', 0), 0);
});

test('point rendering can color a PLY by the size of its observation lists', async () => {
  const { PLYLoader } = await import('../assets/scene_viewer/PLYLoader.js');
  const loader = new PLYLoader();
  loader.setCustomPropertyNameMapping({ support: [vertex => vertex.view_indices.length] });
  const points = loader.parse([
    'ply', 'format ascii 1.0', 'element vertex 2', 'property float x',
    'property float y', 'property float z', 'property list uchar uint view_indices',
    'end_header', '1 2 3 2 3 5', '4 5 6 3 2 4 6', '',
  ].join('\n'));
  assert.deepEqual([...points.getAttribute('support').array], [2, 3]);
  assert.equal(points.getAttribute('position').count, 2);
  assert.equal(points.index, null);
});
