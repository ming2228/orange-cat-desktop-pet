import { writeFile } from 'node:fs/promises';
import * as THREE from 'three';
import { GLTFExporter } from 'three/addons/exporters/GLTFExporter.js';
import { RoundedBoxGeometry } from 'three/addons/geometries/RoundedBoxGeometry.js';
import { pawGeometry } from '../src/cat-arms.mjs';

// GLTFExporter reads its output Blob via FileReader.
globalThis.FileReader ??= class {
  readAsArrayBuffer(blob) {
    blob.arrayBuffer().then(result => {
      this.result = result;
      this.onloadend();
    });
  }
};

const root = new THREE.Group();
root.name = 'YellowDog';
const sphere = new THREE.SphereGeometry(1, 32, 24);
const material = (color, roughness = 0.86) => new THREE.MeshStandardMaterial({ color, roughness });
// Calibrated against the reference swatches in the native render.
const honey = material(0xfbb600);
const bellyColor = new THREE.Color(0xfff18f);
const chestnut = material(0xaf3902, 0.47);
const mouth = material(0xa65918);
const innerEarColor = new THREE.Color(0xe59a2d);
const ivory = material(0xfff1ce);
const eye = material(0x44271b, 0.29);
const shine = material(0xfff9e9, 0.27);
const maskCloth = material(0x201e20, 0.94);
const gradedCoat = new THREE.MeshStandardMaterial({ vertexColors: true, roughness: 0.88 });
for (const finish of [honey, gradedCoat, maskCloth]) finish.userData.catKeyboardPreserveColor = true;
const { smoothstep, lerp } = THREE.MathUtils;

function attach(parent, object, name, position = [0, 0, 0]) {
  object.name = name;
  object.position.set(...position);
  parent.add(object);
  return object;
}

function group(parent, name, position) {
  return attach(parent, new THREE.Group(), name, position);
}

function oval(parent, name, finish, position, size, angles = [0, 0, 0]) {
  const mesh = attach(parent, new THREE.Mesh(sphere, finish), name, position);
  mesh.scale.set(...size);
  mesh.rotation.set(...angles);
  return mesh;
}

function curve(points) {
  return new THREE.CatmullRomCurve3(points.map(point => new THREE.Vector3(...point)));
}

function stroke(parent, name, finish, points, radius) {
  attach(parent, new THREE.Mesh(new THREE.TubeGeometry(curve(points), 16, radius, 8, false), finish), name);
}

function roundedTip(t, start) {
  const progress = Math.max(0, (t - start) / (1 - start));
  return Math.max(0.001, Math.sqrt(1 - progress * progress));
}

function fillUnusedPoleNormals(geometry) {
  const { normal, position } = geometry.attributes;
  for (let index = 0; index < normal.count; index += 1) {
    if (normal.getX(index) === 0 && normal.getY(index) === 0 && normal.getZ(index) === 0) {
      normal.setXYZ(index, 0, position.getY(index) <= 0 ? -1 : 1, 0);
    }
  }
}

// Sweep an oval cross-section, with optional rotation and an inset on its front face.
function sweep(path, sizeAt, colorAt, { rings = 36, sides = 24, widthGuide, roll = 0, insetAt } = {}) {
  const positions = [], colors = [], indices = [];
  const center = new THREE.Vector3(), tangent = new THREE.Vector3();
  const widthAxis = new THREE.Vector3(), depthAxis = new THREE.Vector3();
  const color = new THREE.Color();
  for (let ring = 0; ring <= rings; ring += 1) {
    const t = ring / rings;
    path.getPointAt(t, center);
    path.getTangentAt(t, tangent);
    if (widthGuide) {
      widthAxis.copy(widthGuide).addScaledVector(tangent, -widthGuide.dot(tangent));
    } else {
      widthAxis.set(tangent.y, -tangent.x, 0);
      if (widthAxis.lengthSq() < 0.01) widthAxis.set(1, 0, 0).addScaledVector(tangent, -tangent.x);
    }
    widthAxis.normalize();
    if (roll) widthAxis.applyAxisAngle(tangent, roll);
    depthAxis.crossVectors(widthAxis, tangent).normalize();
    const [width, depth] = sizeAt(t);
    for (let side = 0; side < sides; side += 1) {
      const angle = 2 * Math.PI * side / sides;
      const x = Math.cos(angle), z = Math.sin(angle);
      const inset = insetAt?.(t, x, z) ?? 0;
      for (const axis of ['x', 'y', 'z']) {
        positions.push(center[axis] + widthAxis[axis] * width * x + depthAxis[axis] * depth * (z - 0.74 * inset));
      }
      colorAt(color, inset);
      colors.push(color.r, color.g, color.b);
      if (ring < rings) {
        const here = ring * sides + side;
        const next = ring * sides + (side + 1) % sides;
        indices.push(here, here + sides, next, next, here + sides, next + sides);
      }
    }
  }
  const geometry = new THREE.BufferGeometry();
  geometry.setAttribute('position', new THREE.Float32BufferAttribute(positions, 3));
  geometry.setAttribute('color', new THREE.Float32BufferAttribute(colors, 3));
  geometry.setIndex(indices);
  geometry.computeVertexNormals();
  return geometry;
}

const body = group(root, 'Body');
group(root, 'Seat');
for (const side of [-1, 1]) {
  const leg = group(body, side < 0 ? 'HindLegR' : 'HindLegL', [side * 0.51, 0.26, -0.02]);
  oval(leg, leg.name + 'Haunch', honey, [0, 0.13, -0.23], [0.36, 0.40, 0.39]);
  oval(leg, leg.name + 'Paw', honey, [side * 0.03, -0.07, 0.26], [0.27, 0.19, 0.37], [0, side * 0.18, 0]);
}

const tail = group(body, 'Tail', [0.51, 0.46, -0.55]);
const tailPoints = [[0, 0, 0], [0.23, 0.05, -0.09], [0.48, 0.19, -0.10],
  [0.66, 0.44, -0.07], [0.72, 0.67, -0.01]];
attach(tail, new THREE.Mesh(sweep(curve(tailPoints), t => {
  const width = lerp(0.18, 0.078, t) * roundedTip(t, 0.86);
  return [width, width * 0.92];
}, color => color.copy(honey.color)),
gradedCoat), 'TailCoat');

const muzzleAngle = 0.37;
const muzzleSin = Math.sin(muzzleAngle);
const muzzleCos = Math.cos(muzzleAngle);

function smoothUnion(first, second, width) {
  const overlap = Math.max(0, width - Math.abs(first - second));
  return Math.min(first, second) - overlap * overlap / (4 * width);
}

function headField(x, y, z) {
  const crownY = y - 0.10;
  const crownZ = z + 0.10 + 0.14 * crownY;
  const crown = (Math.hypot(x / 0.58, crownY / 0.52, crownZ / 0.47) - 1) * 0.47;
  const rightEarRoot = (Math.hypot((x + 0.216) / 0.123, (y - 0.515) / 0.145, (z + 0.15) / 0.105) - 1) * 0.105;
  const leftEarRoot = (Math.hypot((x - 0.244) / 0.135, (y - 0.509) / 0.145, (z + 0.15) / 0.11) - 1) * 0.11;
  const crownWithEars = smoothUnion(smoothUnion(crown, rightEarRoot, 0.13), leftEarRoot, 0.13);

  const muzzleY = y + 0.205;
  const muzzleZ = z - 0.32;
  const muzzleHeight = muzzleCos * muzzleY + muzzleSin * muzzleZ;
  const muzzleLength = -muzzleSin * muzzleY + muzzleCos * muzzleZ;
  const muzzle = (Math.hypot(x / 0.429, muzzleHeight / 0.328, muzzleLength / 0.475) - 1) * 0.328;

  const neckY = y + 0.45;
  const neckZ = z + 0.17 + 0.19 * neckY;
  const neck = (Math.hypot(x / 0.40, neckY / 0.48, neckZ / 0.38) - 1) * 0.38;
  return smoothUnion(smoothUnion(crownWithEars, muzzle, 0.27), neck, 0.15);
}

function findSurface(field, inside, outside = 1.25) {
  if (field(inside) >= 0 || field(outside) <= 0) throw new Error('Invalid surface bracket');
  for (let step = 0; step < 18; step += 1) {
    const middle = (inside + outside) / 2;
    if (field(middle) < 0) inside = middle;
    else outside = middle;
  }
  return (inside + outside) / 2;
}

function headFront(x, y, insideZ, lift = 0) {
  return [x, y, findSurface(z => headField(x, y, z), insideZ) + lift];
}

const headRest = [0.045, 2.04, -0.05];
const head = attach(body, new THREE.Bone(), 'Head', headRest);
const torsoBone = attach(body, new THREE.Bone(), 'TorsoBone');

function torsoProfile(y) {
  const height = (y - 0.98) / 0.98;
  const upperBody = smoothstep(height, -0.56, 0.89);
  return {
    height, width: lerp(0.76, 0.53, upperBody), depth: lerp(0.65, 0.46, upperBody), centerZ: -0.25 + height * 0.11,
  };
}

function coatField(x, y, z) {
  const { height, width, depth, centerZ } = torsoProfile(y);
  const torso = (Math.hypot(x / width, height, (z - centerZ) / depth) - 1) * depth;
  return smoothUnion(torso, headField(x - headRest[0], y - headRest[1], z - headRest[2]), 0.20);
}

// A shared coat surface lets the neck bend with the head without leaving a seam.
const coatGeometry = new THREE.SphereGeometry(1, 88, 64);
const coatPositions = coatGeometry.attributes.position;
const coatColors = [], coatJoints = [], coatWeights = [];
const furColor = new THREE.Color();
const coatCenter = new THREE.Vector3(0, 1.32, -0.16);
for (let index = 0; index < coatPositions.count; index += 1) {
  const dx = coatPositions.getX(index), dy = coatPositions.getY(index), dz = coatPositions.getZ(index);
  const radius = findSurface(distance => coatField(
    coatCenter.x + dx * distance, coatCenter.y + dy * distance, coatCenter.z + dz * distance,
  ), 0, 2.2);
  const x = coatCenter.x + dx * radius, y = coatCenter.y + dy * radius, z = coatCenter.z + dz * radius;
  coatPositions.setXYZ(index, x, y, z);

  const { depth, centerZ } = torsoProfile(y);
  const bellyDistance = Math.hypot(x / 0.53, (y - 0.87) / 0.69);
  const bellyMask = (1 - smoothstep(bellyDistance, 0.95, 1.025)) *
    smoothstep((z - centerZ) / depth, 0.13, 0.38);
  furColor.copy(honey.color).lerp(bellyColor, bellyMask);
  coatColors.push(furColor.r, furColor.g, furColor.b);

  const headY = y - headRest[1], headZ = z - headRest[2];
  const headWeight = Math.max(smoothstep(headY, -0.78, -0.31),
    smoothstep(headZ, 0.20, 0.59) * smoothstep(headY, -0.82, -0.48));
  coatJoints.push(0, 1, 0, 0);
  coatWeights.push(1 - headWeight, headWeight, 0, 0);
}
coatGeometry.setAttribute('color', new THREE.Float32BufferAttribute(coatColors, 3));
coatGeometry.setAttribute('skinIndex', new THREE.Uint16BufferAttribute(coatJoints, 4));
coatGeometry.setAttribute('skinWeight', new THREE.Float32BufferAttribute(coatWeights, 4));
coatGeometry.computeVertexNormals();
fillUnusedPoleNormals(coatGeometry);
const coat = attach(body, new THREE.SkinnedMesh(coatGeometry, gradedCoat), 'HeadAndBodyCoat');
root.updateMatrixWorld(true);
coat.bind(new THREE.Skeleton([torsoBone, head]));

function clipTriangle(polygon, signedDistance) {
  const clipped = [];
  for (let i = 0; i < polygon.length; i += 1) {
    const from = polygon[i], to = polygon[(i + 1) % polygon.length];
    const start = signedDistance(from.position), end = signedDistance(to.position);
    if (start >= 0) clipped.push(from);
    if ((start >= 0) !== (end >= 0)) {
      const t = start / (start - end);
      clipped.push({
        position: from.position.clone().lerp(to.position, t),
        normal: from.normal.clone().lerp(to.normal, t),
        headWeight: lerp(from.headWeight, to.headWeight, t),
      });
    }
  }
  return clipped;
}

function clippedSurfaceGeometry(surface, edges, origin = new THREE.Vector3(), clearance = 0) {
  const { position, normal, skinWeight } = surface.attributes;
  const vertices = Array.from({ length: position.count }, (_, i) => ({
    position: new THREE.Vector3().fromBufferAttribute(position, i).sub(origin),
    normal: new THREE.Vector3().fromBufferAttribute(normal, i),
    headWeight: skinWeight?.getY(i) ?? 0,
  }));
  const positions = [], normals = [], joints = [], weights = [], indices = [];
  const vertexIndices = new Map();
  function indexVertex(vertex) {
    if (vertexIndices.has(vertex)) return vertexIndices.get(vertex);
    const index = positions.length / 3;
    const direction = vertex.normal.clone().normalize();
    positions.push(...vertex.position.clone().addScaledVector(direction, clearance).toArray());
    normals.push(...direction.toArray());
    if (skinWeight) {
      joints.push(0, 1, 0, 0);
      weights.push(1 - vertex.headWeight, vertex.headWeight, 0, 0);
    }
    vertexIndices.set(vertex, index);
    return index;
  }

  const index = surface.index;
  for (let i = 0; i < index.count; i += 3) {
    const triangle = [vertices[index.getX(i)], vertices[index.getX(i + 1)], vertices[index.getX(i + 2)]];
    const polygon = edges.reduce(clipTriangle, triangle);
    if (polygon.length < 3) continue;
    const corners = polygon.map(indexVertex);
    for (let j = 1; j + 1 < corners.length; j += 1) indices.push(corners[0], corners[j], corners[j + 1]);
  }
  const geometry = new THREE.BufferGeometry();
  geometry.setAttribute('position', new THREE.Float32BufferAttribute(positions, 3));
  geometry.setAttribute('normal', new THREE.Float32BufferAttribute(normals, 3));
  if (skinWeight) {
    geometry.setAttribute('skinIndex', new THREE.Uint16BufferAttribute(joints, 4));
    geometry.setAttribute('skinWeight', new THREE.Float32BufferAttribute(weights, 4));
  }
  geometry.setIndex(indices);
  return geometry;
}

function earOpening(x, width, depth, bottom) {
  return point => Math.max(
    Math.hypot((point.x - x) / width, (point.z + 0.15) / depth) - 1,
    (bottom - point.y) * 5,
  );
}

// Cut the eye and muzzle openings into the existing curved coat surface.
const frontOpening = (x, y, width, height, frontZ) => point => Math.max(
  Math.hypot((point.x - x) / width, (point.y - y) / height) - 1,
  (frontZ - point.z) * 5,
);
const maskGeometry = clippedSurfaceGeometry(coatGeometry, [
  point => point.y + lerp(0.36, 0.55, smoothstep(point.z, -0.22, 0.34)),
  earOpening(-0.231, 0.166, 0.137, 0.47),
  earOpening(0.207, 0.166, 0.137, 0.47),
  frontOpening(-0.214, 0.225, 0.145, 0.155, 0.125),
  frontOpening(0.214, 0.225, 0.145, 0.155, 0.125),
  frontOpening(0, -0.26, 0.354, 0.222, 0.30),
], new THREE.Vector3(...headRest), 0.014);
maskGeometry.translate(...headRest);
const faceMask = attach(body, new THREE.SkinnedMesh(maskGeometry, maskCloth), 'FaceMask');
faceMask.bind(coat.skeleton);

function makeHelmet() {
  const helmet = group(head, 'Helmet');
  const finish = material(0xe49b20, 0.32);
  finish.metalness = 0.22;
  const edging = material(0x27252b, 0.77);
  const peakColor = material(0x222936, 0.36);
  peakColor.metalness = 0.18;
  const stripe = material(0x292c34, 0.42);
  const pinstripe = material(0xffdda0, 0.39);
  const rivet = material(0xc3cbd3, 0.36);
  rivet.metalness = 0.53;
  const shell = new THREE.SphereGeometry(1, 112, 72).scale(0.63, 0.59, 0.51).translate(0, 0.11, -0.10);
  const lowerEdge = point => point.y - lerp(0.20, 0.39, smoothstep(point.z, -0.08, 0.30));
  const earClearance = (x, z, width, depth) => point => Math.hypot((point.x - x) / width, (point.z - z) / depth) - 1;
  // Size each hole for the ear's sweep through the shell during idle and sleep.
  const openings = [
    earClearance(-0.235, -0.148, 0.186, 0.145),
    earClearance(0.307, -0.155, 0.178, 0.138),
  ];
  // Cut the paint and trim from the same shell to keep the ear openings clear.
  const trimWidth = 0.15;
  const aboveEdging = point => lowerEdge(point) - 0.047;
  const outsideTrim = openings.map(opening => point => opening(point) - trimWidth);
  function shellPart(name, surface, edges) {
    attach(helmet, new THREE.Mesh(clippedSurfaceGeometry(shell, edges), surface), name);
  }
  const crown = [lowerEdge, ...openings, aboveEdging, ...outsideTrim];
  const panels = [
    ['HelmetShellRight', finish, -Infinity, -0.125],
    ['HelmetRacingStripe', stripe, -0.125, 0.018],
    ['HelmetStripeGap', finish, 0.018, 0.046],
    ['HelmetPinstripe', pinstripe, 0.046, 0.083],
    ['HelmetShellLeft', finish, 0.083, Infinity],
  ];
  for (const [name, surface, start, end] of panels) {
    const edges = [...crown];
    if (Number.isFinite(start)) edges.push(point => point.x - start);
    if (Number.isFinite(end)) edges.push(point => end - point.x);
    shellPart(name, surface, edges);
  }
  shellPart('HelmetEdging', edging, [lowerEdge, ...openings, point => -aboveEdging(point)]);
  for (const [index, opening] of openings.entries()) {
    shellPart('HelmetEarEdging' + (index === 0 ? 'R' : 'L'), edging, [
      lowerEdge, ...openings, aboveEdging, point => trimWidth - opening(point),
    ]);
  }

  const brim = curve([[-0.43, 0.337, 0.19], [-0.32, 0.376, 0.327], [0, 0.379, 0.375],
    [0.32, 0.376, 0.327], [0.43, 0.337, 0.19]]);
  const geometry = sweep(brim, t => {
    const taper = 0.18 + 0.82 * Math.sin(Math.PI * t);
    return [taper * 0.133, taper * 0.029];
  }, color => color.copy(peakColor.color), { rings: 24, sides: 12, widthGuide: new THREE.Vector3(0, 0, 1) });
  geometry.deleteAttribute('color');
  attach(helmet, new THREE.Mesh(geometry, peakColor), 'HelmetBrim');

  for (const side of [-1, 1]) {
    const label = side > 0 ? 'L' : 'R';
    const y = 0.392, z = 0.19;
    const vertical = (y - 0.11) / 0.59, forward = (z + 0.10) / 0.51;
    const horizontal = side * Math.sqrt(1 - vertical * vertical - forward * forward);
    const mount = group(helmet, 'HelmetVisorMount' + label, [horizontal * 0.63, y, z]);
    const normal = new THREE.Vector3(horizontal / 0.63, vertical / 0.59, forward / 0.51).normalize();
    mount.quaternion.setFromUnitVectors(new THREE.Vector3(1, 0, 0), normal);
    oval(mount, 'HelmetVisorWasher' + label, edging, [0, 0, 0], [0.022, 0.045, 0.045]);
    oval(mount, 'HelmetVisorRivet' + label, rivet, [0.018, 0, 0], [0.015, 0.026, 0.026]);
  }
}

function makeHeadphones() {
  const headphones = group(head, 'Headphones');
  const housing = material(0x342f3d, 0.77);
  const padding = material(0x51465c, 0.94);
  const accent = material(0xb794cb, 0.73);
  for (const finish of [housing, padding, accent]) finish.userData.catKeyboardPreserveColor = true;
  stroke(headphones, 'HeadphoneBand', housing, [
    [-0.617, 0.27, -0.08], [-0.525, 0.19, -0.33], [-0.32, 0.154, -0.53],
    [0, 0.145, -0.615], [0.32, 0.154, -0.53], [0.525, 0.19, -0.33], [0.617, 0.27, -0.08],
  ], 0.036);
  for (const side of [-1, 1]) {
    const label = side > 0 ? 'Left' : 'Right';
    const cup = group(headphones, 'Headphone' + label, [side * 0.573, 0.222, -0.068]);
    cup.rotation.y = -side * 0.17;
    oval(cup, label + 'HeadphoneCushion', padding, [0, 0, 0], [0.083, 0.155, 0.143]);
    oval(cup, label + 'HeadphoneHousing', housing, [side * 0.055, 0, 0], [0.068, 0.148, 0.132]);
    oval(cup, label + 'HeadphoneCap', accent, [side * 0.108, 0, 0], [0.025, 0.100, 0.089]);
    group(cup, 'MusicNote' + label, [side * 0.143, 0.072, 0.009]);
  }
}

makeHelmet();
makeHeadphones();

function makeDeliveryBox() {
  const accessory = group(body, 'DeliveryBox');
  const shell = group(accessory, 'DeliveryBoxShell', [0, 1.50, -0.87]);
  shell.rotation.y = -0.14;
  const width = 1.25, depth = 0.88;
  const yellow = material(0xffca21, 0.91);
  const lid = material(0xffdc48, 0.88);
  const binding = material(0x302723, 0.95);
  const panel = material(0xe8a81a, 0.93);
  for (const finish of [yellow, lid, binding, panel]) finish.userData.catKeyboardPreserveColor = true;

  function part(name, finish, position, dimensions, radius) {
    const geometry = new RoundedBoxGeometry(...dimensions, 1, radius);
    attach(shell, new THREE.Mesh(geometry, finish), name, position);
  }
  part('DeliveryBoxCase', yellow, [0, 0, 0], [width, 0.87, depth], 0.065);
  part('DeliveryBoxBase', binding, [0, -0.41, 0], [width + 0.01, 0.085, depth + 0.01], 0.036);
  part('DeliveryBoxLidBinding', binding, [0, 0.36, 0], [width + 0.035, 0.09, depth + 0.035], 0.035);
  part('DeliveryBoxLid', lid, [0, 0.422, 0], [width + 0.05, 0.105, depth + 0.05], 0.042);
  stroke(shell, 'DeliveryBoxHandle', binding, [
    [-0.17, 0.465, -0.05], [-0.14, 0.535, -0.05], [0.14, 0.535, -0.05], [0.17, 0.465, -0.05],
  ], 0.025);

  const strapRoute = [[1.62, 0.50], [1.53, 0.95], [1.39, 1.56], [1.26, 1.88],
    [1.10, 1.62], [1.09, 1.07], [1.14, 0.53]];
  for (const side of [-1, 1]) {
    const suffix = side > 0 ? 'L' : 'R';
    part('DeliveryBoxSidePanel' + suffix, panel, [side * (width / 2), -0.035, -0.035], [0.025, 0.43, 0.56], 0.012);
    part('DeliveryBoxBuckle' + suffix, binding, [side * (width / 2 + 0.008), 0.25, -0.22], [0.044, 0.18, 0.085], 0.019);

    const points = strapRoute.map(([y, angle]) => {
      const x = side * Math.sin(angle), z = -Math.cos(angle);
      const { centerZ } = torsoProfile(y);
      const radius = findSurface(distance => coatField(x * distance, y, centerZ + z * distance), 0) + 0.028;
      return [x * radius, y, centerZ + z * radius];
    });
    const geometry = sweep(curve(points), () => [0.043, 0.018], color => color.copy(binding.color), {
      rings: 30, sides: 12, widthGuide: new THREE.Vector3(0, 1, 0),
    });
    geometry.deleteAttribute('color');
    attach(accessory, new THREE.Mesh(geometry, binding), 'DeliveryBoxStrap' + suffix);
  }
}

makeDeliveryBox();

oval(head, 'BrownNose', chestnut, headFront(0, -0.223, 0.40, 0.004), [0.202, 0.145, 0.093], [-0.29, 0, 0]);

const eyes = [];
for (const side of [-1, 1]) {
  const suffix = side < 0 ? 'R' : 'L';
  const eyeGroup = group(head, 'Eye' + suffix, headFront(side * 0.214, 0.225, 0.01, 0.002));
  eyeGroup.rotation.y = side * 0.32;
  eyeGroup.rotation.z = -side * 0.07;
  const lid = group(head, 'ClosedEye' + suffix, eyeGroup.position.toArray());
  lid.rotation.copy(eyeGroup.rotation);
  lid.scale.setScalar(0.001);
  stroke(lid, 'Eyelid' + suffix, chestnut, [
    [-0.083, 0.002, 0.058], [-0.045, -0.018, 0.079], [0, -0.027, 0.086],
    [0.045, -0.018, 0.079], [0.083, 0.002, 0.058],
  ], 0.012);
  eyes.push({ eyeGroup, lid });
  oval(eyeGroup, 'EyeRim' + suffix, ivory, [0, 0, 0], [0.123, 0.145, 0.070]);
  oval(eyeGroup, 'Pupil' + suffix, eye, [-side * 0.006, -0.001, 0.051], [0.089, 0.108, 0.050]);
  oval(eyeGroup, 'EyeGlint' + suffix, shine, [-0.027, 0.036, 0.092], [0.026, 0.027, 0.009]);
  oval(eyeGroup, 'SmallEyeGlint' + suffix, shine, [0.030, -0.030, 0.092], [0.010, 0.010, 0.005]);
  const smile = [[0, -0.391], [0.072, -0.419], [0.15, -0.412], [0.217, -0.378]];
  stroke(head, 'Smile' + suffix, mouth, smile.map(([x, y]) => headFront(side * x, y, 0.45, 0.006)), 0.007);
}

function makeEar(name, origin, points, width, depth) {
  const pivot = group(head, name, origin);
  const geometry = sweep(curve(points), t => {
    const silhouette = Math.max(0.001, Math.sqrt(Math.sin(Math.PI * lerp(0.22, 1, t))));
    return [width * silhouette, depth * silhouette];
  }, (color, inset) => color.copy(honey.color).lerp(innerEarColor, smoothstep(inset, 0.03, 0.88)), {
    rings: 48, sides: 40, roll: 0.18,
    insetAt(t, across, front) {
      const outline = Math.hypot(across / 0.77, (t - 0.55) / 0.37);
      return front > 0 ? 1 - smoothstep(outline, 0.28, 1) : 0;
    },
  });
  attach(pivot, new THREE.Mesh(geometry, gradedCoat), name + 'Coat');
  return pivot;
}

const earR = makeEar('EarR', [-0.231, 0.447, -0.15],
  [[0, 0, 0], [0.018, 0.27, -0.013], [0.064, 0.58, 0.007], [0.123, 0.90, 0.060]], 0.128, 0.096);
const earL = makeEar('EarL', [0.207, 0.448, -0.15],
  [[0, 0, 0], [0.151, 0.29, -0.022], [0.360, 0.64, -0.018], [0.600, 1.0, 0.029]], 0.145, 0.101);

const frontPaw = pawGeometry.clone();
fillUnusedPoleNormals(frontPaw);

function makeForeleg(side, prefix) {
  const start = new THREE.Vector3(side * 0.31, 1.44, -0.23);
  const bend = new THREE.Vector3(side * 0.49, 1.22, 0.91);
  const end = new THREE.Vector3(side * 0.54, 0.715, 0.49);
  const exit = start.clone().add(new THREE.Vector3(side * 0.105, -0.18, 0.21));
  const forearm = start.clone().lerp(end, 0.73).add(new THREE.Vector3(side * 0.055, 0.105, 0.076));
  const path = new THREE.CubicBezierCurve3(start, exit, forearm, end);
  const rings = 40, sides = 24;
  const geometry = sweep(path,
    t => {
      const width = lerp(0.178, 0.124, smoothstep(t, 0.07, 1));
      return [width, width * (1 - 0.14 * smoothstep(t, 0.68, 1))];
    }, color => color.copy(honey.color), { rings, sides, widthGuide: new THREE.Vector3(1, 0, 0) });
  const joints = [], weights = [], curveUVs = [];
  for (let ring = 0; ring <= rings; ring += 1) {
    const t = ring / rings;
    // Spread the bend between the shoulder and paw instead of forming a pointed elbow.
    const wrist = smoothstep(t, 0.27, 1);
    const elbow = 0.34 * smoothstep(t, 0.19, 0.48) * (1 - smoothstep(t, 0.57, 0.90));
    for (let index = 0; index < sides; index += 1) {
      joints.push(0, 1, 2, 0);
      weights.push((1 - wrist) * (1 - elbow), (1 - wrist) * elbow, wrist, 0);
      curveUVs.push(t, 1 - index / sides);
    }
  }
  geometry.setAttribute('skinIndex', new THREE.Uint16BufferAttribute(joints, 4));
  geometry.setAttribute('skinWeight', new THREE.Float32BufferAttribute(weights, 4));
  geometry.setAttribute('uv', new THREE.Float32BufferAttribute(curveUVs, 2));
  const mesh = attach(root, new THREE.SkinnedMesh(geometry, gradedCoat), prefix + '_Foreleg');
  mesh.userData.catKeyboardCurveArm = side > 0 ? 'left' : 'right';
  const shoulder = attach(mesh, new THREE.Bone(), prefix + '_Shoulder', start.toArray());
  const elbow = attach(shoulder, new THREE.Bone(), prefix + '_Elbow', bend.clone().sub(start).toArray());
  const wrist = attach(elbow, new THREE.Bone(), prefix + '_Wrist', end.clone().sub(bend).toArray());
  group(wrist, prefix + '_Contact', [0, -0.126, 0.049]);
  attach(wrist, new THREE.Mesh(frontPaw, honey), prefix + '_Paw');
  root.updateMatrixWorld(true);
  mesh.bind(new THREE.Skeleton([shoulder, elbow, wrist]));
  return shoulder;
}

const shoulderL = makeForeleg(1, 'L');
const shoulderR = makeForeleg(-1, 'R');
function rotations(node, times, angles) {
  const quaternion = new THREE.Quaternion();
  const euler = new THREE.Euler();
  return new THREE.QuaternionKeyframeTrack(node.name + '.quaternion', times,
    angles.flatMap(rotation => quaternion.setFromEuler(euler.set(...rotation)).toArray()));
}

function vectors(node, property, times, values) {
  return new THREE.VectorKeyframeTrack(node.name + '.' + property, times, values.flat());
}

const idleTimes = [0, 0.85, 1.7, 2.55, 3.4];
const blinkTimes = [0, 2.54, 2.63, 2.73, 3.4];
const openEye = [1, 1, 1];
const hiddenEye = [0.001, 0.001, 0.001];
const headTilt = [0.025, -0.25, -0.27];
const idle = new THREE.AnimationClip('Idle', 3.4, [
  rotations(head, idleTimes, [headTilt, [-0.013, -0.28, -0.30], headTilt,
    [0.045, -0.21, -0.24], headTilt]),
  rotations(earL, idleTimes, [[0, 0, 0], [0.04, 0, 0.044], [0, 0, 0], [-0.025, 0, -0.039], [0, 0, 0]]),
  rotations(earR, idleTimes, [[0, 0, 0], [-0.04, 0, 0.015], [0, 0, 0], [0.025, 0, -0.04], [0, 0, 0]]),
  rotations(tail, idleTimes, [[0, 0, 0], [0, -0.15, 0.11], [0, 0, 0], [0, 0.14, -0.09], [0, 0, 0]]),
  ...eyes.flatMap(({ eyeGroup, lid }) => [
    vectors(eyeGroup, 'scale', blinkTimes, [openEye, openEye, hiddenEye, openEye, openEye]),
    vectors(lid, 'scale', blinkTimes, [hiddenEye, hiddenEye, openEye, hiddenEye, hiddenEye]),
  ]),
]);
const sleepTimes = [0, 0.46, 1];
const sleep = new THREE.AnimationClip('Sleep', 1, [
  vectors(body, 'scale', sleepTimes, [[1, 1, 1], [1.023, 0.94, 1.02], [1.064, 0.84, 1.07]]),
  vectors(head, 'position', sleepTimes, [headRest, [0.031, 1.98, 0.04], [0.13, 1.57, 0.14]]),
  rotations(head, sleepTimes, [headTilt, [0.12, -0.12, -0.16], [0.29, 0.10, -0.16]]),
  rotations(earR, sleepTimes, [[0, 0, 0], [0.04, 0, 0.075], [0.20, 0, 0.29]]),
  rotations(earL, sleepTimes, [[0, 0, 0], [0.03, 0, -0.065], [0.13, 0, -0.27]]),
  rotations(tail, sleepTimes, [[0, 0, 0], [0, 0.02, -0.07], [0, 0.13, -0.32]]),
  rotations(shoulderL, sleepTimes, [[0, 0, 0], [-0.038, -0.05, -0.032], [-0.064, -0.21, -0.10]]),
  rotations(shoulderR, sleepTimes, [[0, 0, 0], [-0.038, 0.05, 0.032], [-0.064, 0.21, 0.10]]),
  ...eyes.flatMap(({ eyeGroup, lid }) => [
    vectors(eyeGroup, 'scale', sleepTimes, [openEye, [0.83, 0.57, 0.85], hiddenEye]),
    vectors(lid, 'scale', sleepTimes, [hiddenEye, [0.3, 0.3, 0.3], openEye]),
  ]),
]);

const binary = await new GLTFExporter().parseAsync(root, { binary: true, animations: [idle, sleep] });
await writeFile(new URL('../assets/yellow-dog/pet.glb', import.meta.url), Buffer.from(binary));
