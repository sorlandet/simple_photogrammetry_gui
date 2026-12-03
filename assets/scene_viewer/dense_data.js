// OpenMVS legacy DR maps store float32 depth. D2 stores scaled float16.
function depthLayout(bytes) {
  if (bytes.length < 34) return null;
  const view = new DataView(bytes.buffer, bytes.byteOffset, bytes.length);
  const magic = String.fromCharCode(bytes[0], bytes[1]);
  const packed = magic === 'D2';
  const flags = bytes[2];
  if ((!packed && magic !== 'DR') || !(flags & 1)) {
    throw new Error('Unsupported OpenMVS depth map.');
  }
  const nameAt = packed ? 32 : 28;
  const imageWidth = view.getUint32(4, true);
  const imageHeight = view.getUint32(8, true);
  const width = view.getUint32(12, true);
  const height = view.getUint32(16, true);
  if (!width || !height || width > imageWidth || height > imageHeight
      || width * height > 100_000_000) {
    throw new Error('Invalid depth map dimensions.');
  }
  const nameStart = nameAt + 2;
  const idsAt = nameStart + view.getUint16(nameAt, true);
  if (bytes.length < idsAt + 4) return null;
  const numIds = view.getUint32(idsAt, true);
  if (!numIds || numIds > 255) throw new Error('Invalid depth map view list.');
  const poseAt = idsAt + 4 + numIds * 4;
  const depthAt = poseAt + 21 * 8;
  const depthEnd = depthAt + width * height * (packed ? 2 : 4);
  return { nameStart, idsAt, poseAt, depthAt, depthEnd, packed, flags,
    imageWidth, imageHeight, width, height, view };
}

function halfFloat(value) {
  const exponent = (value >> 10) & 31;
  const mantissa = value & 1023;
  if (exponent === 31) return mantissa ? NaN : (value & 0x8000 ? -Infinity : Infinity);
  const absolute = exponent === 0
    ? mantissa * 2 ** -24
    : (1 + mantissa / 1024) * 2 ** (exponent - 15);
  return value & 0x8000 ? -absolute : absolute;
}

export function decodeDepthMap(bytes) {
  const layout = depthLayout(bytes);
  if (!layout || bytes.length < layout.depthEnd) throw new Error('Incomplete depth map.');
  const { view, packed, width, height, depthAt, poseAt, imageWidth, imageHeight } = layout;
  const filename = new TextDecoder().decode(bytes.subarray(layout.nameStart, layout.idsAt));
  const name = filename.split(/[\\/]/).pop();
  const pose = Array.from({ length: 21 }, (_, index) => view.getFloat64(poseAt + index * 8, true));
  const depth = new Float32Array(width * height);
  const scale = packed ? 2 ** view.getInt8(3) : 1;
  for (let i = 0; i < depth.length; i++) {
    depth[i] = packed
      ? halfFloat(view.getUint16(depthAt + i * 2, true)) * scale
      : view.getFloat32(depthAt + i * 4, true);
  }
  return { name, imageWidth, imageHeight, width, height, pose, depth, spherical: packed && !!(layout.flags & 32) };
}

export async function loadDepthMap(url, signal) {
  const response = await fetch(url, { signal });
  if (!response.ok || !response.body) throw new Error('Depth map could not be read.');
  const reader = response.body.getReader();
  // Normals, confidence and view lists follow depth. Stop reading at depth.
  let bytes = new Uint8Array(1024);
  let length = 0;
  let required;
  try {
    while (!required || length < required) {
      const { value, done } = await reader.read();
      if (done) throw new Error('Incomplete depth map.');
      if (length + value.length > bytes.length) {
        const expanded = new Uint8Array(Math.max(length + value.length, required || 0));
        expanded.set(bytes.subarray(0, length));
        bytes = expanded;
      }
      bytes.set(value, length);
      length += value.length;
      if (!required) {
        required = depthLayout(bytes.subarray(0, length))?.depthEnd;
        const announced = response.headers.get('Content-Length');
        if (required && announced && Number(announced) < required) {
          throw new Error('Incomplete depth map.');
        }
      }
    }
    return decodeDepthMap(bytes.subarray(0, length));
  } finally {
    reader.cancel().catch(() => {});
  }
}

export function validDepth(value) {
  return Number.isFinite(value) && value > 0;
}

export function depthCoverage(depth, mask) {
  let pixels = 0;
  let measured = 0;
  for (let index = 0; index < depth.length; index++) {
    if (mask && !mask[index]) continue;
    pixels++;
    if (validDepth(depth[index])) measured++;
  }
  return pixels ? measured / pixels : null;
}

export function cameraView(map) {
  const [fx, , cx, , fy, cy] = map.pose;
  if (map.spherical || !(fx > 0 && fy > 0) || !map.pose.every(Number.isFinite)) return null;
  const up = map.pose.slice(12, 15).map(value => -value || 0);
  const forward = map.pose.slice(15, 18);
  if (Math.hypot(...forward) < 0.5 || Math.hypot(...up) < 0.5) return null;
  return {
    center: map.pose.slice(18),
    forward,
    up,
    left: -cx / fx,
    right: (map.imageWidth - cx) / fx,
    top: cy / fy,
    bottom: (cy - map.imageHeight) / fy,
  };
}

export function stepFrame(index, key, count) {
  if (!count) return index;
  if (key === 'ArrowLeft') return (index + count - 1) % count;
  if (key === 'ArrowRight') return (index + 1) % count;
  return index;
}
