import { writeFile } from 'node:fs/promises';
import * as THREE from 'three';
import { GLTFExporter } from 'three/addons/exporters/GLTFExporter.js';
import { mergeGeometries } from 'three/addons/utils/BufferGeometryUtils.js';

// GLTFExporter uses FileReader to collect the self-contained binary.
globalThis.FileReader ??= class {
  readAsArrayBuffer(blob) {
    blob.arrayBuffer().then((result) => {
      this.result = result;
      this.onloadend();
    });
  }
};

const paint = (color, options = {}) => new THREE.MeshStandardMaterial({ color, roughness: 0.76, ...options });
const gradient = paint(0xffffff, { vertexColors: true, side: THREE.DoubleSide });
const skin = paint(0xf4d4ce);
const blush = paint(0xcb8399);
const pearl = paint(0xeaedf9);
const silver = paint(0xb6aff0, { roughness: 0.43, metalness: 0.2 });
const chrome = paint(0xb8bccf, { roughness: 0.42, metalness: 0.43 });
const mist = paint(0xd2c9e4);
const lilac = paint(0x9c8bbf);
const lashes = paint(0x51435d);
const sparkle = new THREE.MeshBasicMaterial({ color: 0xfff8ff });
const sphere = new THREE.SphereGeometry(1, 20, 14);
const tau = Math.PI * 2;
const { clamp, lerp, smoothstep } = THREE.MathUtils;
const vec = (point) => new THREE.Vector3(...point);
const color = (value) => new THREE.Color(value);

function attach(parent, item, name, position = [0, 0, 0]) {
  item.name = name;
  item.position.set(...position);
  parent.add(item);
  return item;
}

function group(parent, name, position) {
  return attach(parent, new THREE.Group(), name, position);
}

function mesh(parent, geometry, finish = gradient) {
  const item = new THREE.Mesh(geometry, finish);
  parent.add(item);
  return item;
}

function oval(parent, position, radii, finish, rotation) {
  const item = mesh(parent, sphere, finish);
  item.position.set(...position);
  item.scale.set(...radii);
  if (rotation) item.rotation.set(...rotation);
  return item;
}

function surface(rows, columns, sample, colored = false, wrap = false) {
  const position = [];
  const colors = [];
  const indices = [];
  for (let row = 0; row <= rows; row += 1) {
    for (let column = 0; column <= columns; column += 1) {
      const [point, shade] = sample(row / rows, column / columns);
      position.push(...point);
      if (colored) colors.push(...shade.toArray());
      if (row < rows && column < columns) {
        const index = row * (columns + 1) + column;
        const diagonal = index + columns + 2;
        indices.push(index, index + columns + 1, index + 1, index + 1, index + columns + 1, diagonal);
      }
    }
  }
  const geometry = new THREE.BufferGeometry();
  geometry.setIndex(indices);
  geometry.setAttribute('position', new THREE.Float32BufferAttribute(position, 3));
  if (colored) geometry.setAttribute('color', new THREE.Float32BufferAttribute(colors, 3));
  geometry.computeVertexNormals();
  // A triangular tip is sampled as a collapsed ring. Its duplicate vertices
  // inherit a normal from the next row where a triangle has nonzero area.
  const normal = geometry.getAttribute('normal');
  const stride = columns + 1;
  const direction = new THREE.Vector3();
  for (let i = 0; i < normal.count; i += 1) {
    if (direction.fromBufferAttribute(normal, i).lengthSq() > 1e-6) continue;
    for (const neighbor of [i + stride, i - stride, i + 1, i - 1]) {
      if (neighbor >= 0 && neighbor < normal.count && direction.fromBufferAttribute(normal, neighbor).lengthSq() > 1e-6) break;
    }
    if (direction.lengthSq() <= 1e-6) direction.set(0, 0, 1);
    normal.setXYZ(i, direction.x, direction.y, direction.z);
  }
  if (wrap) {
    const edge = new THREE.Vector3();
    for (let first = 0; first < normal.count; first += stride) {
      const last = first + columns;
      direction.fromBufferAttribute(normal, first).add(edge.fromBufferAttribute(normal, last)).normalize();
      normal.setXYZ(first, direction.x, direction.y, direction.z);
      normal.setXYZ(last, direction.x, direction.y, direction.z);
    }
  }
  return geometry;
}

function curve(points) {
  return new THREE.CatmullRomCurve3(points.map(vec));
}

function stroke(parent, points, radius, finish, segments = 18) {
  return mesh(parent, new THREE.TubeGeometry(curve(points), segments, radius, 7, false), finish);
}

function across(profile, t) {
  const index = Math.min(Math.floor(t * (profile.length - 1)), profile.length - 2);
  return lerp(profile[index], profile[index + 1], t * (profile.length - 1) - index);
}

// A variable-width sweep with independent front-to-back thickness. The stable
// reference axis lets the wide face of each hair lock keep facing outward.
function swept(parent, points, widths, depths, shading, options = {}) {
  const path = curve(points);
  const rows = options.rows ?? 28;
  const columns = options.columns ?? 16;
  const reference = vec(options.reference ?? [0, 0, 1]);
  const frame = Array.from({ length: rows + 1 }, (_, row) => {
    const t = row / rows;
    const tangent = path.getTangent(t).normalize();
    const wide = new THREE.Vector3().crossVectors(tangent, reference).normalize();
    const thick = new THREE.Vector3().crossVectors(wide, tangent).normalize();
    return { center: path.getPoint(t), wide, thick };
  });
  const geometry = surface(rows, columns, (t, turn) => {
    const { center, wide, thick } = frame[Math.round(t * rows)];
    const angle = turn * tau;
    const point = center.clone()
      .addScaledVector(wide, Math.cos(angle) * across(widths, t))
      .addScaledVector(thick, Math.sin(angle) * across(depths, t));
    return [point.toArray(), shading?.(t, Math.sin(angle), Math.cos(angle))];
  }, Boolean(shading), true);
  return mesh(parent, geometry, options.finish ?? gradient);
}

const root = new THREE.Group();
root.name = 'GptWhiteDragon';
group(root, 'Seat', [0.045, 0, 0]);
const spine = group(root, 'Spine', [0, 0.91, -0.12]);
spine.rotation.x = 0.11;
spine.scale.y = 0.81;
const torso = group(spine, 'Bodice', [0, -0.91, 0.12]);
const chestPoint = (point) => torso.localToWorld(vec(point));
const head = group(root, 'Head', chestPoint([0, 2.402, -0.105]).toArray());

// Each section supplies the width, front depth, rear depth, and sagittal
// offset. The jaw and nose share the face surface to keep the profile smooth.
const faceProfile = [
  [0.447, 0.002, 0.002, 0.002, -0.060],
  [0.413, 0.165, 0.143, 0.157, -0.046],
  [0.330, 0.270, 0.218, 0.225, -0.028],
  [0.207, 0.319, 0.248, 0.265, -0.007],
  [0.078, 0.335, 0.266, 0.277, 0.003],
  [-0.027, 0.329, 0.280, 0.260, 0.013],
  [-0.104, 0.304, 0.294, 0.219, 0.029],
  [-0.177, 0.257, 0.279, 0.175, 0.047],
  [-0.244, 0.180, 0.235, 0.110, 0.080],
  [-0.299, 0.094, 0.170, 0.066, 0.113],
  [-0.327, 0.002, 0.002, 0.002, 0.153],
];
const facePath = curve(faceProfile.map(([y, width, front]) => [y, width, front]));
const backPath = curve(faceProfile.map(([y, , , back, center]) => [y, back, center]));
const faceSlices = Array.from({ length: 101 }, (_, row) => {
  const front = facePath.getPoint(row / 100);
  const back = backPath.getPoint(row / 100);
  return { y: front.x, width: front.y, front: front.z, back: back.y, center: back.z };
});
const facialRoundness = 0.57;
const gaussian = (value, center, spread) => Math.exp(-((value - center) ** 2) / (spread * spread));

function noseDepth(x, y) {
  const tip = gaussian(x, 0, 0.036) * gaussian(y, -0.132, 0.026);
  const bridge = gaussian(x, 0, 0.049) * gaussian(y, -0.080, 0.078);
  return tip * 0.045 + bridge * 0.012;
}

function faceDepth(x, y) {
  const end = faceSlices.findIndex((slice) => slice.y < y);
  const high = faceSlices[Math.max(0, end - 1)];
  const low = faceSlices[end] ?? faceSlices.at(-1);
  const blend = clamp((high.y - y) / (high.y - low.y), 0, 1) || 0;
  const width = lerp(high.width, low.width, blend);
  const cosine = Math.sqrt(Math.max(0.001, 1 - (x / width) ** 2));
  return lerp(high.center, low.center, blend) + lerp(high.front, low.front, blend) * cosine ** facialRoundness + noseDepth(x, y);
}

const faceIvory = color(0xf9e4dd);
const faceWarm = color(0xe9b8bd);
const faceShadow = color(0xcaa7ba);
mesh(head, surface(100, 112, (t, turn) => {
  const { y, width, front, back, center } = faceSlices[Math.round(t * 100)];
  const angle = tau * turn;
  const cosine = Math.cos(angle);
  const x = Math.sin(angle) * width;
  const z = cosine > 0 ? center + noseDepth(x, y) + front * cosine ** facialRoundness : center + back * cosine;
  const cheek = gaussian(Math.abs(x), 0.232, 0.067) * gaussian(y, -0.137, 0.051) * Math.max(0, cosine);
  const jaw = smoothstep(-y, 0.22, 0.33) * (1 - Math.max(0, cosine) * 0.42);
  const finish = faceIvory.clone().lerp(faceWarm, 0.32 * cheek + 0.13 * smoothstep(-y, -0.24, 0.12));
  return [[x, y, z], finish.lerp(faceShadow, jaw * 0.21 + 0.31 * (1 - Math.max(0, cosine)) ** 2)];
}, true, true));

const irisDark = color(0x42354f);
const irisMiddle = color(0x9485ad);
const irisLight = color(0xd1bfed);
const linerInk = paint(0x3d304b, { side: THREE.DoubleSide });
const waterline = paint(0xb37691, { side: THREE.DoubleSide });
const irisEdge = paint(0x655478, { side: THREE.DoubleSide });
const irisPupil = paint(0x483954, { side: THREE.DoubleSide });
const eyeWhiteLight = color(0xfaf4f6);
const eyeWhiteShadow = color(0xc0aec4);

function eyeCurve(u, upper) {
  const arch = Math.max(0, 1 - u * u);
  const tilt = 0.009 * u;
  return tilt + (upper ? 0.039 * arch ** 0.62 * (0.96 + u * 0.36) : -0.034 * arch ** 0.78);
}

function makeEye(side) {
  const centerX = side * 0.147;
  const centerY = -0.042;
  const centerZ = faceDepth(centerX, centerY);
  const eye = group(head, side > 0 ? 'LeftEyeBlink' : 'RightEyeBlink', [centerX, centerY, centerZ]);
  const halfWidth = 0.099;
  const at = (u, y, offset) => {
    const x = side * u * halfWidth;
    return [x, y, faceDepth(centerX + x, centerY + y) - centerZ + offset];
  };
  mesh(eye, surface(12, 40, (t, turn) => {
    const u = turn * 2 - 1;
    const y = lerp(eyeCurve(u, false), eyeCurve(u, true), t);
    return [at(u, y, 0.005), eyeWhiteLight.clone().lerp(eyeWhiteShadow, 0.72 * t ** 4)];
  }, true));

  const irisSurface = (radiusX, radiusY, depth, sample) => surface(18, 48, (radial, turn) => {
    const angle = turn * tau;
    const u = (Math.cos(angle) * radiusX * radial - 0.004) / halfWidth;
    const y = clamp(Math.sin(angle) * radiusY * radial + 0.001, eyeCurve(u, false) + 0.002, eyeCurve(u, true) - 0.001);
    return [at(u, y, depth), sample?.(radial, angle, y)];
  }, Boolean(sample));
  mesh(eye, irisSurface(0.060, 0.063, 0.007), irisEdge);
  mesh(eye, irisSurface(0.055, 0.060, 0.009, (radius, angle, y) => {
    const threads = (0.5 + 0.5 * Math.cos(angle * 23 + radius * 4)) * smoothstep(radius, 0.36, 0.93);
    const finish = irisDark.clone().lerp(irisMiddle, smoothstep(0.030 - y, 0.0, 0.052));
    return finish.lerp(irisLight, smoothstep(-y, -0.018, 0.034) * 0.49 + threads * 0.23);
  }));
  mesh(eye, irisSurface(0.020, 0.033, 0.011), irisPupil);

  oval(eye, at(-0.24, 0.017, 0.014), [0.0125, 0.008, 0.0028], sparkle, [0, 0, side * -0.27]);
  oval(eye, at(0.28, -0.014, 0.013), [0.0040, 0.006, 0.0021], sparkle);
  const upperLid = (u, t) => eyeCurve(u, true) + (t - 0.25) *
    ((Math.max(0, 1 - u * u)) ** 0.47 * (0.009 + 0.011 * smoothstep(u, -0.20, 0.69)));
  mesh(eye, surface(7, 44, (t, turn) => {
    const u = turn * 2 - 1;
    return [at(u, upperLid(u, t), 0.016)];
  }), linerInk);
  for (const [u, length, raise] of [[0.66, 0.18, 0.025], [0.79, 0.20, 0.019], [0.91, 0.21, 0.010]]) {
    mesh(eye, surface(6, 7, (t, w) => {
      const x = u + length * t;
      const y = eyeCurve(u, true) + raise * t + (w - 0.48) * 0.014 * (1 - t) ** 1.3;
      return [at(x, y, 0.016 - t * 0.002)];
    }), linerInk);
  }
  stroke(eye, [0.12, 0.46, 0.71, 0.92].map((u) => at(u, eyeCurve(u, false), 0.009)), 0.0028, waterline, 17);
  stroke(eye, [-0.68, -0.26, 0.22, 0.64].map((u) => at(u, eyeCurve(u, true) + 0.018, 0.004)), 0.0020, waterline, 18);
  stroke(head, [0.070, 0.119, 0.181, 0.238].map((x, i) => {
    const y = [0.068, 0.086, 0.099, 0.093][i];
    return [side * x, y, faceDepth(side * x, y) + 0.0045];
  }), 0.0036, lashes, 18);
  return eye;
}

const eyes = [-1, 1].map(makeEye);
const featureLine = (points, radius, finish) =>
  stroke(head, points.map(([x, y]) => [x, y, faceDepth(x, y) + 0.0045]), radius, finish, 16);
featureLine([[-0.014, -0.146], [-0.008, -0.151], [0.008, -0.153]], 0.0022, blush);
mesh(head, surface(5, 26, (t, u) => {
  const x = (u - 0.5) * 0.075;
  const line = -0.219 + 0.004 * gaussian(x, 0, 0.016) + 0.0018 * Math.abs(x / 0.0375);
  const y = line + (t - 0.45) * 0.006 * Math.sin(Math.PI * u) ** 0.68;
  return [[x, y, faceDepth(x, y) + 0.0072], color(0xd996a1).lerp(color(0xac6f82), Math.sin(Math.PI * u) * 0.71)];
}, true));
featureLine([[-0.014, -0.234], [0.000, -0.238], [0.015, -0.233]], 0.0015, blush);

function makeEar(side) {
  const p = ([x, y, z]) => [side * x, y, z];
  const earTip = p([0.556, 0.028, -0.080]);
  const earTop = p([0.293, 0.012, 0.091]);
  const earLobe = p([0.300, -0.136, 0.131]);
  const earContour = curve([earTop, p([0.414, 0.037, 0.036]), earTip, p([0.419, -0.078, 0.027]), earLobe, earTop]);
  const hub = vec(p([0.359, -0.035, 0.079]));
  const earPale = color(0xf5d4d0);
  const earPink = color(0xca8fa5);
  mesh(head, surface(18, 45, (t, u) => {
    const pt = hub.clone().lerp(earContour.getPoint(u), t);
    pt.z += Math.sin(t * Math.PI) * 0.021;
    return [pt.toArray(), earPink.clone().lerp(earPale, 0.33 + 0.64 * t ** 1.8)];
  }, true));
  stroke(head, [earTop, p([0.408, 0.033, 0.041]), earTip], 0.0065, skin, 18);
}

for (const side of [-1, 1]) makeEar(side);

const hairShadow = color(0x847897);
const hairMid = color(0xc0b4d0);
const hairLight = color(0xfdfaff);

function hairColor(t, front, edge) {
  const highlight = Math.abs(front);
  const strands = 0.5 + 0.5 * Math.sin(edge * 23 + t * 2.1);
  const shine = 0.32 + 0.44 * highlight + 0.10 * strands ** 3;
  const shade = hairShadow.clone().lerp(hairMid, 0.47 + 0.39 * highlight).lerp(hairLight, shine);
  return shade.lerp(hairShadow, smoothstep(t, 0.63, 1) * (0.16 + 0.14 * strands));
}

function hairLock(parent, points, widths, thickness, rows = 42) {
  const depths = widths.map((width) => width * thickness);
  swept(parent, points, widths, depths, hairColor, { rows, columns: 34 });
}

mesh(head, surface(42, 110, (t, turn) => {
  const angle = (turn - 0.5) * tau;
  const trim = lerp(1.02, 2.40, smoothstep(Math.abs(angle), 0.20, 2.05))
    + 0.095 * Math.sin(angle * 5.0) * smoothstep(Math.abs(angle), 1.18, 2.1);
  const latitude = t * trim;
  const sine = Math.sin(latitude);
  const x = Math.sin(angle) * sine * 0.380;
  const y = Math.cos(latitude) * 0.493;
  const z = -0.031 + Math.cos(angle) * sine * (Math.cos(angle) > 0 ? 0.337 : 0.382);
  const lines = Math.cos(angle * 28 + t * 2.8);
  const shade = hairMid.clone().lerp(hairLight, 0.55 + 0.27 * (1 - t) + 0.10 * lines ** 3);
  return [[x, y, z], shade];
}, true, true));

const bangs = [
  { points: [[-0.052, 0.466, 0.051],[-0.153, 0.384, 0.209],[-0.241, 0.249, 0.300],[-0.258, 0.098, 0.321],[-0.237, -0.087, 0.284]], widths: [0.008,0.055,0.062,0.038,0.001] },
  { points: [[-0.034, 0.474, 0.057],[-0.100, 0.384, 0.238],[-0.148, 0.252, 0.322],[-0.143, 0.108, 0.345],[-0.183, 0.006, 0.309]], widths: [0.005,0.049,0.051,0.039,0.001] },
  { points: [[-0.010, 0.472, 0.100],[-0.062, 0.356, 0.276],[-0.058, 0.222, 0.348],[-0.024, 0.087, 0.359],[0.036, 0.011, 0.316]], widths: [0.007,0.057,0.062,0.047,0.001] },
  { points: [[0.018, 0.477, 0.076],[0.060, 0.375, 0.235],[0.073, 0.237, 0.333],[0.092, 0.110, 0.356],[0.151, 0.021, 0.315]], widths: [0.010,0.051,0.057,0.035,0.001] },
  { points: [[0.039, 0.461, 0.068],[0.152, 0.386, 0.210],[0.212, 0.233, 0.293],[0.245, 0.110, 0.317],[0.293, -0.060, 0.237]], widths: [0.012,0.054,0.063,0.047,0.001] },
];
for (const { points, widths } of bangs) hairLock(head, points, widths, 0.33);

const nape = group(head, 'LongHair', [0, 0.18, -0.24]);
const backLocks = [
  [[0.015, 0.272, -0.040],[0.059, 0.046, -0.152],[0.014, -0.354, -0.187],[-0.135, -0.779, -0.245],[0.052,-1.216,-0.328],[0.205,-1.579,-0.305],[0.096,-1.820,-0.316]],
  [[0.069, 0.248, -0.025],[0.139, 0.060, -0.125],[0.188, -0.420, -0.165],[0.052, -0.785, -0.270],[0.125,-1.190,-0.394],[0.376,-1.457,-0.394],[0.335,-1.642,-0.409],[0.177,-1.620,-0.379]],
  [[0.136, 0.221, 0.019],[0.259, 0.031, -0.071],[0.271, -0.427, -0.138],[0.163, -0.717, -0.205],[0.454,-1.100,-0.281],[0.538,-1.399,-0.295],[0.430,-1.544,-0.300]],
  [[0.193, 0.181, 0.045],[0.309, -0.035, -0.031],[0.327, -0.360, -0.062],[0.451, -0.660, -0.111],[0.719, -0.886, -0.139],[0.531,-1.212,-0.242],[0.640,-1.370,-0.274],[0.778,-1.279,-0.247]],
  [[0.220, 0.124, 0.079],[0.339, -0.082, 0.041],[0.395, -0.313, 0.028],[0.514, -0.546, 0.010],[0.625, -0.684, -0.025],[0.758, -0.664, -0.082]],
  [[0.247, 0.090, 0.089],[0.345, -0.079, 0.090],[0.403, -0.295, 0.056],[0.508, -0.382, 0.040],[0.631, -0.340, -0.008]],
];
for (const side of [-1, 1]) {
  for (const [index, points] of backLocks.entries()) {
    const strand = points.map(([x, y, z], i) =>
      [side * (x + (side > 0 ? 0.039 * i * Math.sin(index + 0.9) : 0)), y + (side > 0 ? 0.020 * i : 0), z]);
    const taper = 1 - index * 0.105;
    hairLock(nape, strand, [0.011,0.077,0.120,0.128,0.101,0.061,0.001].map((n) => n * taper), 0.40, 66);
  }
  hairLock(nape, [[0.223, 0.180, 0.040],[0.317, 0.006, -0.005],[0.392, -0.257, -0.011],
    [0.397, -0.492, 0.034],[0.490, -0.694, 0.002],[0.598, -0.725, -0.071]].map(([x, y, z]) => [x * side, y, z]),
  [0.008,0.051,0.076,0.066,0.035,0.001], 0.45);

  const tendril = group(head, side > 0 ? 'SideHairL' : 'SideHairR');
  const sidePoint = ([x,y,z], i) => [x * side, y + (side === 1 ? 0.013 * i : -0.011 * i), z];
  const sideLocks = [
    [[0.135, 0.416, 0.196],[0.236, 0.271, 0.288],[0.279, 0.073, 0.319],[0.251, -0.130, 0.316],[0.240, -0.333, 0.298],[0.308, -0.521, 0.279],[0.271, -0.699, 0.313]],
    [[0.210, 0.357, 0.126],[0.303, 0.209, 0.221],[0.334, -0.023, 0.233],[0.324, -0.268, 0.208],[0.429, -0.484, 0.151],[0.551, -0.693, 0.135],[0.462, -0.872, 0.181],[0.405, -0.818, 0.167]],
    [[0.257, 0.265, 0.104],[0.348, 0.117, 0.141],[0.401, -0.111, 0.132],[0.441, -0.253, 0.092],[0.588, -0.443, 0.017],[0.788, -0.488, -0.025],[0.859, -0.414, -0.028]],
    [[0.274, 0.198, 0.076],[0.345, 0.013, 0.099],[0.369, -0.184, 0.077],[0.503, -0.405, 0.037],[0.657, -0.568, -0.008],[0.704, -0.772, -0.116],[0.623, -0.924, -0.126]],
  ];
  for (const [index, points] of sideLocks.entries()) {
    const width = 1 - index * 0.12;
    hairLock(tendril, points.map(sidePoint), [0.005,0.052,0.067,0.059,0.032,0.001].map((w) => w * width), 0.40);
  }
}

const hairCurl = group(head, 'CrownCurl');
hairLock(hairCurl, [[-0.022, 0.447, 0.015],[-0.050, 0.542, 0.028],[-0.035, 0.619, 0.024],[0.018, 0.661, 0.018],
  [0.072, 0.651, 0.009],[0.071, 0.608, 0.015]], [0.018,0.016,0.013,0.008,0.001], 0.57);

const hornBase = color(0xece8f2);
const hornPoint = color(0xd8cde2);
const hornGroove = color(0xa193b0);
for (const side of [-1, 1]) {
  const p = ([x, y, z], index) => [x * side, y + (side > 0 ? index * 0.002 : 0), z - (side > 0 ? 0.018 : 0)];
  const points = [[0.268, 0.318, 0.008],[0.353, 0.387, -0.009],[0.395, 0.478, -0.022],
    [0.363, 0.564, -0.035],[0.327, 0.643, -0.048],[0.339, 0.716, -0.052],[0.379, 0.761, -0.059]].map(p);
  const mainWidths = [0.077,0.098,0.086,0.071,0.051,0.031,0.001];
  const widths = Array.from({ length: 131 }, (_, i) => {
    const t = i / 130;
    const rib = 0.94 + 0.072 * Math.sin(t * tau * 10.3 + 0.8);
    return across(mainWidths, t) * rib;
  });
  swept(head, points, widths, widths.map((w) => w * 0.87), (t, front, turn) => {
    const stripes = (0.5 + 0.5 * Math.sin(t * tau * 10.3 + 0.81 + 0.68 * turn)) ** 16;
    const shade = hornBase.clone().lerp(hornPoint, smoothstep(t, 0.23, 1) * 0.65);
    return shade.lerp(hornGroove, stripes * 0.37 + (1 - Math.abs(front)) * 0.10);
  }, { rows: 126, columns: 44 });
}

const hairOrnament = group(head, 'HairOrnament', [0.358, 0.150, 0.267]);
hairOrnament.rotation.y = 0.33;
rosette(hairOrnament, [0, 0, 0], 0.079);
for (const [x, length] of [[-0.007,0.162],[0.028,0.099]]) {
  stroke(hairOrnament, [[x,-0.058,0.007],[x+0.005,-0.100,0.012],[x+0.010,-length,0.010]], 0.0045, chrome, 15);
  oval(hairOrnament, [x+0.010,-length,0.010], [0.009, 0.012, 0.005], silver);
  diamond(hairOrnament, [x+0.010,-length-0.020,0.012], 0.017, chrome);
}

function rosette(parent, center, size, finish = chrome) {
  const [cx, cy, cz] = center;
  for (let petal = 0; petal < 6; petal += 1) {
    const spin = tau * petal / 6;
    const points = [[0.20, -0.07], [0.52, -0.20], [0.85, 0.04], [0.84, 0.37], [0.63, 0.49], [0.31, 0.24]];
    stroke(parent, points.map(([u, v], i) => [cx + size * (Math.cos(spin) * u - Math.sin(spin) * v),
      cy + size * (Math.sin(spin) * u + Math.cos(spin) * v), cz + size * (0.13 + Math.sin(Math.PI * i / 5) * 0.14)]),
    size * 0.081, finish, 14);
  }
  oval(parent, [cx, cy, cz + size * 0.19], [size * 0.19, size * 0.19, size * 0.11], silver);
}

function diamond(parent, center, size, finish = chrome) {
  const [x, y, z] = center;
  stroke(parent, [[x, y + size, z], [x + size * 0.63, y, z], [x, y - size, z + 0.005],
    [x - size * 0.63, y, z], [x, y + size, z]], size * 0.13, finish, 12);
}

const dressWhite = color(0xf7f5fc);
const dressFold = color(0xc7bde1);
const dressShadow = color(0x9b8ebd);
const dressLace = paint(0xd9d2e8);
const dressPiping = paint(0xaba1c2);
const body = group(root, 'Dress');

const torsoStations = [
  [2.163, 0.090, 0.088, -0.041],
  [2.101, 0.110, 0.106, -0.063],
  [1.979, 0.125, 0.117, -0.054],
  [1.854, 0.174, 0.137, -0.065],
  [1.724, 0.330, 0.164, -0.071],
  [1.608, 0.424, 0.201, -0.076],
  [1.482, 0.355, 0.209, -0.089],
  [1.347, 0.297, 0.179, -0.112],
  [1.174, 0.248, 0.156, -0.149],
  [0.986, 0.284, 0.195, -0.159],
  [0.855, 0.367, 0.229, -0.167],
  [0.760, 0.370, 0.221, -0.169],
];
const torsoShape = curve(torsoStations.map(([y, x, z]) => [x, y, z]));
const torsoCenter = torsoStations.map((station) => station[3]);
const torsoSamples = Array.from({ length: 241 }, (_, i) => {
  const t = i / 240;
  const { x, y, z } = torsoShape.getPoint(t);
  return [x, y, z, across(torsoCenter, t)];
});
function torsoPoint(y, angle, inset = 0) {
  let index = 1;
  while (index < torsoSamples.length - 1 && torsoSamples[index][1] > y) index += 1;
  const [rx0, y0, rz0, cz0] = torsoSamples[index - 1];
  const [rx1, y1, rz1, cz1] = torsoSamples[index];
  const t = clamp((y - y0) / (y1 - y0), 0, 1);
  const front = Math.max(0, Math.cos(angle));
  const volume = 0.048 * Math.exp(-(((y - 1.515) / 0.140) ** 2))
    * (Math.exp(-(((angle - 0.51) / 0.49) ** 2)) + Math.exp(-(((angle + 0.51) / 0.49) ** 2)));
  return [
    Math.sin(angle) * (lerp(rx0, rx1, t) + inset),
    y,
    lerp(cz0, cz1, t) + Math.cos(angle) * (lerp(rz0, rz1, t) + inset) + front * volume,
  ];
}

const shoulderLight = color(0xf5d4cd);
const shoulderShade = color(0xd99fab);
mesh(torso, surface(46, 72, (t, u) => {
  const angle = (u - 0.5) * tau;
  const shade = shoulderLight.clone().lerp(shoulderShade, 0.31 - Math.cos(angle) * 0.20);
  return [torsoPoint(lerp(torsoStations[0][0], 0.775, t), angle, -0.011), shade];
}, true, true));

const collarPoint = (t, angle) => {
  const front = Math.cos(angle);
  const y = lerp(2.012 + 0.014 * front, 1.843 + 0.027 * front, t);
  return torsoPoint(y, angle, 0.005);
};
mesh(torso, surface(17, 64, (t, u) => {
  const angle = (u - 0.5) * tau;
  return [collarPoint(t, angle), dressFold.clone().lerp(dressWhite, 0.65 + 0.25 * Math.cos(angle))];
}, true));
for (const t of [0.04, 0.91]) {
  stroke(torso, Array.from({ length: 49 }, (_, i) => collarPoint(t, (i / 48 - 0.5) * tau)), 0.006, dressPiping, 64);
}
diamond(torso, [0, 1.933, 0.074], 0.031, chrome);
oval(torso, [0, 1.933, 0.079], [0.009, 0.016, 0.005], silver);

function bodicePoint(t, angle, offset = 0.005) {
  const front = 0.5 + Math.cos(angle) * 0.5;
  const diagonal = 1.468 + 0.427 * front ** 3.7;
  const sideCutout = Math.sin(angle) ** 8;
  const waist = 0.835 + 0.30 * sideCutout + 0.090 * (1 - front);
  return torsoPoint(lerp(diagonal, waist, t), angle, offset);
}
mesh(torso, surface(54, 80, (t, u) => {
  const angle = (u - 0.5) * tau;
  const fold = Math.cos(angle * 11 + t * 0.45);
  const underbust = Math.exp(-(((t - 0.55) / 0.067) ** 2)) * Math.max(0, Math.cos(angle));
  const shade = dressFold.clone().lerp(dressWhite, 0.74 + Math.cos(angle) * 0.15 + fold * 0.07);
  return [bodicePoint(t, angle), shade.lerp(dressShadow, underbust * 0.13)];
}, true));
for (const t of [0.015, 0.985]) {
  stroke(torso, Array.from({ length: 73 }, (_, i) => bodicePoint(t, (i / 72 - 0.5) * tau, 0.009)),
    0.0055, dressPiping, 82);
}
for (const side of [-1, 1]) {
  for (const line of [0.65, 0.85]) {
    const seam = Array.from({ length: 21 }, (_, i) => {
      const t = i / 20;
      return bodicePoint(t, side * (line + 0.13 * Math.sin(t * Math.PI)), 0.01);
    });
    stroke(torso, seam, line === 0.65 ? 0.0045 : 0.003, dressLace, 26);
  }
}
for (const [t, size] of [[0.11, 0.017], [0.18, 0.021], [0.26, 0.022], [0.35, 0.025],
  [0.44, 0.021], [0.53, 0.023], [0.62, 0.019], [0.70, 0.020]]) {
  diamond(torso, bodicePoint(t, 0, 0.012), size, dressPiping);
}

for (const side of [-1, 1]) {
  const x = side * (side > 0 ? 0.282 : 0.306);
  const kneeZ = side > 0 ? 0.458 : 0.574;
  const ankleZ = side > 0 ? 0.696 : 0.738;
  swept(body, [
    [side * 0.221, 0.831, -0.083], [side * 0.248, 0.755, 0.222],
    [x, 0.607, kneeZ - 0.027], [x, 0.505, kneeZ], [x + side * 0.028, 0.157, ankleZ],
  ], [0.139, 0.131, 0.108, 0.094, 0.050], [0.128, 0.125, 0.108, 0.084, 0.055],
  (t, front) => shoulderLight.clone().lerp(shoulderShade, 0.14 - front * 0.10 + 0.04 * t),
  { rows: 45, columns: 20 });

  const footX = x + side * 0.032;
  const foot = group(body, side > 0 ? 'L_Foot' : 'R_Foot');
  oval(foot, [footX, 0.058, ankleZ + 0.006], [0.032, 0.053, 0.035], dressPiping);
  swept(foot, [[footX, 0.102, ankleZ - 0.025], [footX, 0.100, ankleZ + 0.073],
    [footX + side * 0.021, 0.061, ankleZ + 0.167], [footX + side * 0.025, 0.050, ankleZ + 0.234]],
  [0.054, 0.072, 0.060, 0.001], [0.049, 0.045, 0.026, 0.001], undefined, { reference: [0, 1, 0], finish: pearl });
  oval(foot, [footX, 0.128, ankleZ + 0.055], [0.058, 0.039, 0.086], skin, [-0.20, side * 0.14, 0]);
  stroke(foot, [[footX - 0.059, 0.120, ankleZ + 0.079], [footX, 0.153, ankleZ + 0.098],
    [footX + 0.059, 0.120, ankleZ + 0.079]], 0.007, chrome);
  stroke(foot, [[footX - 0.045, 0.171, ankleZ + 0.028], [footX, 0.188, ankleZ + 0.051],
    [footX + 0.049, 0.172, ankleZ + 0.028]], 0.007, dressPiping);
  diamond(foot, [footX, 0.175, ankleZ + 0.056], 0.019, chrome);
  rosette(foot, [footX + side * 0.010, 0.078, ankleZ + 0.197], 0.025);
}

function trainPoint(t, u) {
  const angle = lerp(0.98, tau - 0.82, u);
  const front = Math.max(0, Math.cos(angle));
  const drape = smoothstep(t, 0.12, 0.74);
  const pleats = Math.cos(angle * 13 - 0.65 * t) * (0.010 + 0.076 * drape);
  const end = smoothstep(t, 0.82, 1);
  const fan = 0.337 + 0.62 * t ** 1.54 + pleats;
  const depth = 0.221 + 0.476 * t ** 1.47 + pleats;
  return [
    Math.sin(angle) * fan,
    Math.max(0.016, lerp(0.967 - 0.033 * Math.cos(angle), 0.042 + 0.023 * Math.cos(angle * 14), t ** 1.15)
      + 0.025 * Math.cos(angle * 13 - 0.8) * end),
    -0.174 + Math.cos(angle) * depth + front * drape * 0.24,
  ];
}
mesh(body, surface(42, 100, (t, u) => {
  const angle = lerp(0.98, tau - 0.82, u);
  const pleats = Math.cos(angle * 13 - 0.65 * t);
  const shade = dressFold.clone().lerp(dressWhite, 0.77 + pleats * 0.20);
  return [trainPoint(t, u), shade.lerp(dressShadow, 0.24 * (1 - smoothstep(t, 0.17, 0.63)))];
}, true));
mesh(body, surface(25, 84, (t, u) => {
  const point = trainPoint(t, u);
  point[0] *= 0.954;
  point[1] -= 0.011;
  point[2] = (point[2] + 0.174) * 0.94 - 0.174;
  return [point, dressFold.clone().lerp(dressShadow, 0.40 + 0.23 * Math.cos(u * tau * 10))];
}, true));

function addDrape(rims, waves, shadeBias, raisedThigh = 0) {
  const [inner, outer] = rims.map(curve);
  function point(t, u) {
    const fold = Math.cos(u * Math.PI * waves + t * 1.2);
    const at = inner.getPoint(t).lerp(outer.getPoint(t), u);
    const spread = Math.sin(Math.PI * u);
    const lap = raisedThigh * Math.exp(-(((t - 0.24) / 0.16) ** 2));
    at.z += spread * (0.028 + 0.044 * fold * smoothstep(t, 0.11, 0.75) + lap);
    at.y += fold * smoothstep(t, 0.72, 1) * 0.022;
    return at.toArray();
  }
  mesh(body, surface(40, 35, (t, u) => {
    const fold = Math.cos(u * Math.PI * waves + t * 1.2);
    const shade = dressFold.clone().lerp(dressWhite, 0.79 + fold * 0.18 + shadeBias);
    const border = smoothstep(t, 0.84, 0.88) * (1 - smoothstep(t, 0.90, 0.933));
    const brocade = Math.max(0, Math.cos(u * tau * 10) * Math.cos((t - 0.90) * tau * 25)) ** 3;
    return [point(t, u), shade.lerp(dressShadow, border * (0.15 + brocade * 0.22))];
  }, true));
  stroke(body, Array.from({ length: 34 }, (_, i) => point(0.986, i / 33)), 0.0045, dressLace, 40);

  return point;
}

// The cross-body panel drapes over the far knee and lifts above its shoe.
const rightDrape = addDrape([
  [[-0.269, 0.992, 0.138], [-0.214, 0.809, 0.383], [-0.158, 0.593, 0.689],
    [-0.150, 0.368, 0.769], [-0.080, 0.256, 0.804], [0.100, 0.184, 0.750]],
  [[0.368, 0.895, 0.025], [0.437, 0.768, 0.320], [0.547, 0.526, 0.629],
    [0.678, 0.314, 0.718], [0.784, 0.141, 0.713], [0.901, 0.045, 0.667]],
], 5, 0.030, 0.205);
const leftDrape = addDrape([
  [[-0.320, 0.984, 0.116], [-0.366, 0.791, 0.369], [-0.404, 0.565, 0.654],
    [-0.441, 0.294, 0.650], [-0.473, 0.119, 0.714], [-0.547, 0.047, 0.731]],
  [[-0.367, 0.929, -0.100], [-0.477, 0.753, 0.100], [-0.619, 0.529, 0.201],
    [-0.763, 0.278, 0.295], [-0.853, 0.126, 0.448], [-0.944, 0.040, 0.568]],
], 4, -0.012);

function flounce(parent, edge, outward, cycles, width, depth) {
  function point(t, u) {
    const p = edge(t);
    const fullness = (0.25 + 0.75 * smoothstep(t, 0, 0.36)) * (1 - 0.76 * smoothstep(t, 0.83, 1));
    const wave = t * tau * cycles - u * 1.32;
    const roll = width * u * fullness;
    p[0] += outward * roll * (0.42 + Math.cos(wave) * 0.72);
    p[1] += roll * Math.sin(wave + 0.25) * 0.51;
    p[2] += depth * u * fullness * (0.61 + Math.sin(wave) * 0.75);
    return p;
  }
  mesh(parent, surface(60, 13, (t, u) => {
    const wave = Math.sin(t * tau * cycles - u * 1.35);
    const shade = dressFold.clone().lerp(dressWhite, 0.63 + 0.34 * wave + 0.045 * u);
    return [point(t, u), shade];
  }, true));
  mesh(parent, surface(53, 10, (t, u) => {
    const p = point(t, u);
    p[2] -= 0.004;
    return [p, dressFold.clone().lerp(dressShadow, 0.36 + 0.21 * Math.sin(t * tau * cycles))];
  }, true));
  stroke(parent, Array.from({ length: 55 }, (_, i) => point(i / 54, 1)), 0.0035, dressPiping, 65);
}

flounce(body, (t) => leftDrape(t, 0.05), -1, 3.3, 0.195, 0.112);
flounce(body, (t) => rightDrape(t, 0.035), 1, 2.45, 0.109, 0.094);
flounce(body, (t) => rightDrape(t, 0.95), 1, 3.25, 0.166, 0.111);

for (const [drape, t, u, size] of [
  [leftDrape, 0.80, 0.45, 0.046], [rightDrape, 0.81, 0.22, 0.045], [rightDrape, 0.89, 0.66, 0.052],
]) {
  const [x, y, z] = drape(t, u);
  rosette(body, [x, y, z + 0.007], size, dressPiping);
}
for (const u of [0.38, 0.49, 0.65, 0.71]) {
  const [x, y, z] = trainPoint(0.87, u);
  rosette(body, [x, y, z - 0.009], 0.047, dressPiping);
}

const brooches = [[-0.290, 0.994, 0.200], [0.334, 0.926, 0.222]];
for (const [x, y, z] of brooches) rosette(body, [x, y, z], 0.106);
const waistChain = curve([brooches[0], [-0.208, 0.903, 0.327], [-0.035, 0.811, 0.453],
  [0.140, 0.787, 0.508], [0.265, 0.818, 0.424], brooches[1]]);
const chainPoints = Array.from({ length: 29 }, (_, i) => waistChain.getPoint(i / 28).toArray());
stroke(body, chainPoints, 0.006, chrome, 40);

function tassel(parent, [x, y, z], length) {
  diamond(parent, [x, y - 0.014, z], 0.019);
  const base = [x + 0.008, y - length, z + 0.085];
  stroke(parent, [[x, y - 0.026, z], [x + 0.003, y - length * 0.56, z + 0.026], base], 0.005, chrome);
  swept(parent, [[x + 0.008, y - length + 0.024, z + 0.076], base,
    [x + 0.011, y - length - 0.047, z + 0.100]], [0.006, 0.011, 0.016],
  [0.004, 0.006, 0.007], undefined, { finish: dressLace, rows: 12, columns: 10 });
}
for (const [position, length] of [[0.08, 0.083], [0.46, 0.092], [0.71, 0.12], [0.89, 0.187]]) {
  tassel(body, waistChain.getPoint(position).toArray(), length);
}

const tail = group(root, 'Tail', [0.025, 0.772, -0.354]);
const tailPoints = [[0, 0.016, 0.020], [0.240, -0.036, -0.191], [0.589, -0.135, -0.270],
  [0.974, -0.294, -0.232], [1.215, -0.460, -0.084], [1.303, -0.565, 0.137],
  [1.290, -0.627, 0.368], [1.298, -0.671, 0.569], [1.392, -0.676, 0.725], [1.565, -0.653, 0.812]];
const tailWidth = [0.176, 0.228, 0.230, 0.198, 0.155, 0.112, 0.080, 0.053, 0.024, 0];
const tailPath = curve(tailPoints);
const tailWhite = color(0xeeedf9);
const tailLavender = color(0xb3a5d0);
const tailSeam = color(0xa394c1);
function tailFrame(t) {
  const tangent = tailPath.getTangent(t).normalize();
  const side = new THREE.Vector3().crossVectors(tangent, vec([0, 1, 0])).normalize();
  const top = new THREE.Vector3().crossVectors(side, tangent).normalize();
  return { center: tailPath.getPoint(t), tangent, side, top, radius: across(tailWidth, t) };
}

const tailSections = Array.from({ length: 181 }, (_, row) => tailFrame(row / 180));
const tailBody = mesh(tail, surface(180, 72, (t, turn) => {
  const { center, side, top, radius } = tailSections[Math.round(t * 180)];
  const spin = turn * tau;
  const scaleAlong = Math.PI * 19 * t;
  const scaleAround = Math.PI * 9 * turn;
  const a = Math.abs(Math.sin(scaleAlong + scaleAround));
  const b = Math.abs(Math.sin(scaleAlong - scaleAround));
  const groove = Math.max(a, b) ** 20;
  const plate = (1 - a ** 4) * (1 - b ** 4);
  const height = Math.sin(spin);
  const point = center.clone().addScaledVector(side, Math.cos(spin) * radius * (1 + plate * 0.034))
    .addScaledVector(top, height * radius * (0.83 + plate * 0.037));
  const shade = tailLavender.clone().lerp(tailWhite, 0.68 + height * 0.27 + plate * 0.055);
  return [point.toArray(), shade.lerp(tailSeam, groove * 0.31 * (1 - smoothstep(t, 0.81, 1)))];
}, true, true));
tailBody.name = 'TailBody';

const tailSpines = group(tail, 'TailSpines');
for (let i = 0; i < 8; i += 1) {
  const t = 0.114 + i * 0.065;
  const { center, tangent, side, top, radius } = tailFrame(t);
  const point = (along, up, away) => center.clone().addScaledVector(tangent, radius * along)
    .addScaledVector(top, radius * up).addScaledVector(side, radius * away).toArray();
  const fin = [
    point(-0.52, 0.77, -0.07),
    point(-0.11, 1.07, -0.06),
    point(0.53, 1.26, -0.07),
    point(0.90, 1.23, -0.07),
    point(0.55, 0.80, -0.03),
  ];
  const ridge = curve(fin.slice(0, 4));
  const base = curve([fin[0], point(0.06, 0.82, -0.04), fin[4], fin[3]]);
  mesh(tailSpines, surface(13, 8, (u, v) => {
    const p = base.getPoint(u).lerp(ridge.getPoint(u), v).addScaledVector(side, Math.sin(v * tau) * 0.009);
    return [p.toArray(), tailWhite.clone().lerp(tailLavender, 0.28 + 0.39 * v)];
  }, true));
}

const membraneEdge = color(0x8e79a7);
const membraneCenter = color(0xb8a3d1);
const membraneHighlight = color(0xe3d9ef);
const wingOutline = paint(0xa193b6);

function makeWing(side) {
  const wing = group(root, side > 0 ? 'WingL' : 'WingR', chestPoint([side * 0.235, 1.562, -0.344]).toArray());
  const p = ([x, y, z]) => [side * x, y, z];
  const spans = [
    [[0.000, 0.011, -0.004], [0.343, 0.218, -0.085], [0.687, 0.081, -0.130],
      [1.012, -0.277, -0.111], [1.203, -0.751, -0.048]],
    [[0.030, -0.015, 0.018], [0.330, 0.180, -0.066], [0.541, 0.019, -0.074],
      [0.679, -0.201, -0.056], [0.744, -0.452, -0.017]],
    [[0.010, -0.049, 0.031], [0.265, 0.064, -0.035], [0.382, -0.048, -0.047],
      [0.462, -0.156, -0.034], [0.469, -0.324, 0.047]],
    [[0.000, -0.088, 0.051], [0.177, -0.044, -0.002], [0.248, -0.087, -0.008],
      [0.277, -0.137, 0.010], [0.263, -0.253, 0.077]],
    [[0.000, -0.162, 0.072], [0.067, -0.148, 0.036], [0.114, -0.156, 0.024],
      [0.138, -0.187, 0.050], [0.101, -0.228, 0.092]],
  ].map((rib) => rib.map(p));
  const ribs = spans.map(curve);
  const scallops = [
    [[1.189, -0.548, -0.036], [0.846, -0.198, -0.061]],
    [[0.730, -0.307, -0.027], [0.520, -0.149, 0.002]],
    [[0.461, -0.243, 0.030], [0.262, -0.110, 0.030]],
    [[0.265, -0.175, 0.043], [0.187, -0.157, 0.052]],
  ];
  for (const [index, handles] of scallops.entries()) {
    const a = ribs[index];
    const b = ribs[index + 1];
    const start = a.getPoint(1);
    const end = b.getPoint(1);
    const scallop = new THREE.CubicBezierCurve3(start, vec(p(handles[0])), vec(p(handles[1])), end);
    mesh(wing, surface(31, 24, (t, u) => {
      const point = a.getPoint(t).lerp(b.getPoint(t), u);
      const curveOffset = scallop.getPoint(u).sub(start.clone().lerp(end, u));
      const fold = Math.sin(Math.PI * u);
      point.addScaledVector(curveOffset, t ** 3.1);
      point.z -= fold * Math.sin(t * Math.PI * 0.90) * 0.043;
      const shade = membraneCenter.clone().lerp(membraneHighlight, 0.58 * fold + 0.22 * t);
      shade.lerp(membraneEdge, 0.36 * (1 - t) + 0.16 * smoothstep(t, 0.91, 1));
      return [point.toArray(), shade];
    }, true));
    stroke(wing, Array.from({ length: 21 }, (_, i) => scallop.getPoint(i / 20).toArray()), 0.0045, wingOutline, 28);
  }
  for (const [index, points] of spans.entries()) {
    const width = index === 0 ? 0.032 : 0.019 - index * 0.002;
    swept(wing, points, [width, width * 0.81, width * 0.62, width * 0.37, 0.001],
      [width * 0.82, width * 0.67, width * 0.47, width * 0.27, 0.001],
      (t, front) => membraneEdge.clone().lerp(membraneHighlight, 0.69 + front * 0.19 + t * 0.06));
  }
  stroke(wing, Array.from({ length: 41 }, (_, i) => {
    const point = ribs[0].getPoint(i / 40);
    point.y += 0.010 * (1 - i / 40);
    point.z -= 0.013 * (1 - i / 40);
    return point.toArray();
  }), 0.0042, wingOutline, 46);
  return wing;
}
const wings = [-1, 1].map(makeWing);

function makeHand(wrist, side) {
  oval(wrist, [0, -0.003, 0.072], [0.081, 0.043, 0.098], skin, [0.11, side * 0.025, 0]);
  const fingers = [
    [-0.054, 0.245, 0.025], [-0.009, 0.265, 0.025], [0.035, 0.238, 0.023], [0.074, 0.198, 0.019],
  ];
  for (const [offset, extent, width] of fingers) {
    const x = offset * side;
    const spread = x + x * 0.15;
    swept(wrist, [[x, 0.005, 0.124], [x, 0.008, extent - 0.058], [spread, -0.019, extent], [spread, -0.048, extent + 0.015]],
      [width, width * 0.88, width * 0.66, 0], [width * 0.81, width * 0.72, width * 0.60, 0],
      undefined, { reference: [0, 1, 0], rows: 13, columns: 12, finish: skin });
    oval(wrist, [spread, -0.013, extent + 0.004], [width * 0.48, 0.004, 0.012], pearl, [0.48, 0, 0]);
  }
  swept(wrist, [[-side * 0.056, -0.017, 0.043], [-side * 0.103, -0.016, 0.062], [-side * 0.126, -0.038, 0.094], [-side * 0.125, -0.059, 0.124]],
    [0.042, 0.033, 0.024, 0.001], [0.034, 0.029, 0.023, 0.001],
    undefined, { reference: [0, 1, 0], rows: 14, finish: skin });
  const cuff = mesh(wrist, new THREE.TorusGeometry(0.069, 0.016, 8, 32), chrome);
  cuff.position.z = -0.012;
  diamond(wrist, [0, 0.073, 0.021], 0.031, dressLace);
}

function makeArm(side) {
  const prefix = side > 0 ? 'L' : 'R';
  const start = chestPoint([side * 0.468, 1.610, 0.112]);
  const elbowPoint = vec([side * (side > 0 ? 0.611 : 0.588), side > 0 ? 0.852 : 0.831, 0.352]);
  const end = vec([side * (side > 0 ? 0.515 : 0.642), side > 0 ? 0.786 : 0.802, 1.141]);
  const approach = elbowPoint.clone().lerp(start, 0.43);
  const departure = elbowPoint.clone().lerp(end, 0.41);
  const path = new THREE.CurvePath();
  path.add(new THREE.LineCurve3(start.clone().add(vec([-0.065 * side, 0.045, -0.056])), approach));
  path.add(new THREE.QuadraticBezierCurve3(approach, elbowPoint, departure));
  path.add(new THREE.LineCurve3(departure, end.clone().add(vec([0, 0, 0.033]))));

  function armPoint(t, angle, width, thickness) {
    const tangent = path.getTangent(t);
    const vertical = new THREE.Vector3().crossVectors(tangent, vec([side, 0, 0])).normalize();
    const lateral = new THREE.Vector3().crossVectors(vertical, tangent).normalize();
    return path.getPoint(t).addScaledVector(vertical, Math.cos(angle) * thickness)
      .addScaledVector(lateral, Math.sin(angle) * width);
  }

  function makeSkinnedSurface(rows, columns, from, to, sample) {
    const geometry = surface(rows, columns, (t, u) => sample(t, lerp(from, to, t), tau * u), true, true);
    const joints = [];
    const weights = [];
    for (let row = 0; row <= rows; row += 1) {
      const at = lerp(from, to, row / rows);
      const lower = smoothstep(at, 0.32, 0.66);
      const palm = smoothstep(at, 0.80, 1);
      for (let column = 0; column <= columns; column += 1) {
        joints.push(0, 1, 2, 0);
        weights.push(1 - lower, lower - palm, palm, 0);
      }
    }
    geometry.setAttribute('skinIndex', new THREE.Uint16BufferAttribute(joints, 4));
    geometry.setAttribute('skinWeight', new THREE.Float32BufferAttribute(weights, 4));
    return geometry;
  }

  const armLight = color(0xf4d4ce);
  const armShadow = color(0xcc9baa);
  const armRadius = (t) => across([0.088, 0.116, 0.095, 0.088, 0.053], t);
  const flesh = [[0, 0.26], [0.90, 1]].map(([from, to]) =>
    makeSkinnedSurface(20, 24, from, to, (_, t, angle) => {
      const radius = armRadius(t);
      const sideLight = Math.cos(angle) * side;
      const point = armPoint(t, angle, radius, radius * lerp(1, 0.72, smoothstep(t, 0.58, 1)));
      return [point.toArray(), armLight.clone().lerp(armShadow, 0.25 - sideLight * 0.14)];
    }));

  function sleevePoint(t, at, angle, trim = 0) {
    const drape = Math.sin(Math.PI * t) ** 1.22;
    const underside = (1 - side * Math.cos(angle)) / 2;
    const pleat = Math.cos(angle * 7 + t * 3.0) + 0.45 * Math.cos(angle * 11 - t * 2.0);
    const radius = armRadius(at) + 0.016 + drape * (0.035 + 0.012 * pleat) + trim;
    const insideBend = gaussian(at, 0.46, 0.12) * Math.max(0, side * Math.cos(angle)) ** 2;
    const point = armPoint(at, angle, radius, radius * (0.87 - 0.26 * insideBend));
    point.y -= drape * underside ** 3 * 0.091;
    return { point, underside, pleat };
  }

  const sleeveStart = 0.22;
  const sleeveEnd = 0.94;
  const sleeve = makeSkinnedSurface(46, 48, sleeveStart, sleeveEnd, (t, at, angle) => {
    const { point, underside, pleat } = sleevePoint(t, at, angle);
    const shade = dressFold.clone().lerp(dressWhite, 0.64 - underside * 0.22 + pleat * 0.16);
    shade.lerp(dressShadow, 0.10 * (1 - smoothstep(t, 0, 0.16)));
    return [point.toArray(), shade];
  });
  const bands = [[0, 0.022], [0.046, 0.065], [0.965, 1]].map(([from, to]) =>
    makeSkinnedSurface(4, 48, lerp(sleeveStart, sleeveEnd, from), lerp(sleeveStart, sleeveEnd, to), (t, at, angle) => {
      const { point, underside } = sleevePoint(lerp(from, to, t), at, angle, 0.006);
      const shade = color(0xb5a9c9).lerp(dressWhite, 0.43 - underside * 0.19);
      return [point.toArray(), shade];
    }));
  const sections = [...flesh, sleeve, ...bands];
  const armGeometry = mergeGeometries(sections);
  for (const geometry of sections) geometry.dispose();
  const arm = attach(root, new THREE.SkinnedMesh(armGeometry, gradient), prefix + '_Arm');
  const shoulder = attach(arm, new THREE.Bone(), prefix + '_Shoulder', start.toArray());
  const elbow = attach(shoulder, new THREE.Bone(), prefix + '_Elbow', elbowPoint.clone().sub(start).toArray());
  const wrist = attach(elbow, new THREE.Bone(), prefix + '_Wrist', end.clone().sub(elbowPoint).toArray());
  group(wrist, prefix + '_Contact', [0, -0.052, 0.108]);
  makeHand(wrist, side);

  root.updateMatrixWorld(true);
  arm.bind(new THREE.Skeleton([shoulder, elbow, wrist]));
}
makeArm(-1);
makeArm(1);

const motionTimes = [0, 0.75, 1.50, 2.40, 3.25, 4.10, 4.85];
function rotations(target, keyframes) {
  const orientation = new THREE.Quaternion();
  const euler = new THREE.Euler();
  const values = keyframes.flatMap((angles) => orientation.setFromEuler(euler.set(...angles)).toArray());
  target.rotation.set(...keyframes[0]);
  return new THREE.QuaternionKeyframeTrack(target.name + '.quaternion', motionTimes, values);
}
const sway = (target, pitch, yaw, tilt, restPitch = 0) => rotations(target, [
  [0, 0, 0], [pitch * 0.65, -yaw * 0.62, tilt * 0.64], [pitch, -yaw, tilt],
  [-pitch * 0.4, -yaw * 0.49, tilt * 0.68], [-pitch * 0.6, yaw * 0.74, -tilt],
  [pitch * 0.13, yaw * 0.50, -tilt * 0.46], [0, 0, 0],
].map(([x, y, z]) => [x + restPitch, y, z]));
const blinkTimes = [0, 2.67, 2.75, 2.81, 2.93, 4.85];
const blinkHeights = [1, 1, 0.11, 0.15, 1, 1];
const idle = new THREE.AnimationClip('Idle', 4.85, [
  sway(head, 0.034, 0.092, 0.030, 0.061),
  sway(nape, 0.029, 0.070, -0.023),
  sway(head.getObjectByName('SideHairL'), 0.024, 0.017, -0.030),
  sway(head.getObjectByName('SideHairR'), 0.019, -0.018, 0.030),
  sway(hairCurl, 0.024, 0.025, 0.029),
  sway(tail, 0.016, 0.055, 0.031),
  sway(wings[0], -0.017, -0.056, 0.028),
  sway(wings[1], -0.017, 0.056, -0.028),
  ...eyes.map((eye) => new THREE.VectorKeyframeTrack(eye.name + '.scale', blinkTimes, blinkHeights.flatMap((y) => [1, y, 1]))),
]);

// Combine details that share a parent and finish after baking their local
// transforms. Animated groups and each arm's skin keep their own geometry.
const modelNodes = [];
root.traverse((item) => modelNodes.push(item));
for (const parent of modelNodes) {
  const batches = new Map();
  for (const item of parent.children) {
    if (!item.isMesh || item.isSkinnedMesh) continue;
    if (!batches.has(item.material)) batches.set(item.material, []);
    batches.get(item.material).push(item);
  }
  for (const [finish, items] of batches) {
    if (items.length < 2) continue;
    const sources = items.map((item) => {
      item.updateMatrix();
      const geometry = item.geometry.clone();
      geometry.deleteAttribute('uv');
      return geometry.applyMatrix4(item.matrix);
    });
    const merged = mergeGeometries(sources);
    for (const source of sources) source.dispose();
    if (!merged) throw new Error('Could not batch ' + parent.name + ' geometry.');
    parent.remove(...items);
    mesh(parent, merged, finish);
  }
}
root.updateMatrixWorld(true);
const binary = await new GLTFExporter().parseAsync(root, { binary: true, animations: [idle] });
await writeFile(new URL('../examples/gpt-white-dragon-model/pet.glb', import.meta.url), Buffer.from(binary));
