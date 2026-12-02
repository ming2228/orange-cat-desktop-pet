import { writeFile } from 'node:fs/promises';
import * as THREE from 'three';
import { GLTFExporter } from 'three/addons/exporters/GLTFExporter.js';

// The exporter reads the generated binary Blob using the browser FileReader API.
globalThis.FileReader ??= class {
  readAsArrayBuffer(blob) {
    blob.arrayBuffer().then((result) => {
      this.result = result;
      this.onloadend();
    });
  }
};

const material = (color, roughness = 0.88) => new THREE.MeshStandardMaterial({ color, roughness });
const coat = material(0xe2bc91);
const belly = material(0xffe5bf);
const paws = material(0xf0cb9e);
const earLining = material(0xcf8a80);
const earCenter = material(0xe8a698);
const blush = material(0xdd9284);
const dark = material(0x392723, 0.32);
const brow = material(0x9a654d);
const nose = material(0xa66059, 0.58);
const glint = material(0xfff4e4, 0.22);
const limbCoat = new THREE.MeshStandardMaterial({ vertexColors: true, roughness: 0.88 });
const sphere = new THREE.SphereGeometry(1, 24, 16);
const root = new THREE.Group();
root.name = 'CreamBunny';
let nextPart = 1;

function node(type, parent, name, position) {
  const child = new type();
  child.name = name;
  child.position.set(...position);
  parent.add(child);
  return child;
}

function ellipsoid(parent, finish, position, size, angles) {
  const mesh = new THREE.Mesh(sphere, finish);
  mesh.name = `Part${nextPart++}`;
  mesh.position.set(...position);
  mesh.scale.set(...size);
  if (angles) mesh.rotation.set(...angles);
  parent.add(mesh);
  return mesh;
}

function line(parent, finish, coordinates, radius) {
  const curve = new THREE.CatmullRomCurve3(coordinates.map((point) => new THREE.Vector3(...point)));
  const line = new THREE.Mesh(new THREE.TubeGeometry(curve, 12, radius, 8, false), finish);
  line.name = `Part${nextPart++}`;
  parent.add(line);
}

function makeBody(parent) {
  ellipsoid(parent, coat, [0, 0.87, -0.24], [0.69, 0.87, 0.55]);
  ellipsoid(parent, belly, [0, 0.82, 0.19], [0.48, 0.59, 0.20]);

  for (const side of [-1, 1]) {
    ellipsoid(parent, coat, [side * 0.46, 0.45, -0.28], [0.42, 0.45, 0.47], [0, side * 0.13, 0]);
    const foot = ellipsoid(parent, paws, [side * 0.56, 0.19, 0.03], [0.33, 0.19, 0.41], [0, side * 0.17, 0]);
    for (const spread of [-1, 1]) {
      const crease = ellipsoid(parent, brow, [side * 0.56 + spread * 0.073, 0.278, 0.373], [0.008, 0.009, 0.036]);
      crease.rotation.copy(foot.rotation);
      crease.rotation.x = 0.42;
    }
  }

  const tail = node(THREE.Group, parent, 'CottonTail', [0.65, 0.52, -0.62]);
  ellipsoid(tail, belly, [0, 0.05, -0.11], [0.30, 0.28, 0.31]);
  ellipsoid(tail, belly, [0.06, 0.18, -0.20], [0.19, 0.18, 0.19]);
  ellipsoid(tail, belly, [0.17, 0.04, -0.18], [0.16, 0.17, 0.16]);
  return tail;
}

function makeHead(parent) {
  const head = node(THREE.Group, parent, 'Head', [0, 1.94, -0.06]);
  ellipsoid(head, coat, [0, 0, 0], [0.67, 0.60, 0.53]);
  ellipsoid(head, belly, [0, -0.236, 0.285], [0.50, 0.315, 0.235]);

  for (const side of [-1, 1]) {
    ellipsoid(head, blush, [side * 0.408, -0.111, 0.414], [0.104, 0.044, 0.019], [0, side * 0.52, side * 0.1]);
    const eye = node(THREE.Group, head, side > 0 ? 'EyeL' : 'EyeR', [side * 0.254, 0.057, 0.465]);
    eye.rotation.y = side * 0.27;
    eye.rotation.z = side * -0.09;
    ellipsoid(eye, dark, [0, 0, 0], [0.093, 0.112, 0.061]);
    ellipsoid(eye, glint, [-0.025, 0.037, 0.053], [0.022, 0.026, 0.009]);
    ellipsoid(eye, glint, [0.026, -0.026, 0.053], [0.008, 0.009, 0.006]);

    line(head, brow, [
      [side * 0.176, 0.211, 0.481],
      [side * 0.229, 0.229, 0.462],
      [side * 0.279, 0.220, 0.450],
    ], 0.011);
    ellipsoid(head, belly, [side * 0.112, -0.161, 0.457], [0.168, 0.112, 0.116]);

    line(head, nose, [
      [0, -0.165, 0.554],
      [side * 0.039, -0.204, 0.564],
      [side * 0.075, -0.207, 0.566],
      [side * 0.107, -0.188, 0.568],
    ], 0.009);
  }
  ellipsoid(head, nose, [0, -0.132, 0.570], [0.046, 0.030, 0.025]);

  const leftEar = node(THREE.Group, head, 'EarL', [0.258, 0.388, -0.065]);
  ellipsoid(leftEar, coat, [0, 0.34, 0], [0.207, 0.445, 0.139], [0.05, 0, -0.04]);
  ellipsoid(leftEar, earLining, [0.012, 0.35, 0.104], [0.133, 0.328, 0.048], [0.05, 0, -0.04]);
  ellipsoid(leftEar, earCenter, [0.013, 0.357, 0.134], [0.090, 0.262, 0.022], [0.05, 0, -0.04]);

  const rightEar = node(THREE.Group, head, 'EarR', [-0.272, 0.372, -0.05]);
  ellipsoid(rightEar, coat, [0, 0.331, 0], [0.206, 0.420, 0.144], [0.08, 0, 0.09]);
  ellipsoid(rightEar, earLining, [-0.015, 0.33, 0.112], [0.137, 0.295, 0.048], [0.08, 0, 0.09]);
  ellipsoid(rightEar, earCenter, [-0.016, 0.332, 0.139], [0.092, 0.225, 0.029], [0.08, 0, 0.09]);
  return { head, leftEar, rightEar };
}

function makeArm(parent, prefix, side) {
  const start = new THREE.Vector3(side * 0.39, 1.34, -0.015);
  const bend = new THREE.Vector3(side * 0.60, 0.70, 0.23);
  const end = new THREE.Vector3(side * 0.53, 0.86, 1.085);
  const rings = 40;
  const segments = 20;
  const curve = new THREE.CatmullRomCurve3([start.clone(), bend.clone(), end.clone()]);
  const geometry = new THREE.TubeGeometry(curve, rings, 1, segments, false);
  const { position, normal } = geometry.attributes;
  const joints = [];
  const weights = [];
  const colors = [];
  const color = new THREE.Color();
  const center = new THREE.Vector3();
  const { smoothstep } = THREE.MathUtils;

  for (let ring = 0; ring <= rings; ring += 1) {
    const progress = ring / rings;
    const lowerArm = smoothstep(progress, 0.24, 0.66);
    const paw = smoothstep(progress, 0.72, 1);
    const radius = 0.165 - 0.067 * smoothstep(progress, 0.30, 1);
    color.copy(coat.color).lerp(paws.color, smoothstep(progress, 0.65, 1));
    curve.getPointAt(progress, center);

    for (let segment = 0; segment <= segments; segment += 1) {
      const index = ring * (segments + 1) + segment;
      position.setXYZ(index,
        center.x + normal.getX(index) * radius,
        center.y + normal.getY(index) * radius,
        center.z + normal.getZ(index) * radius);
      joints.push(0, 1, 2, 0);
      weights.push(1 - lowerArm, lowerArm * (1 - paw), paw, 0);
      colors.push(color.r, color.g, color.b);
    }
  }
  geometry.setAttribute('skinIndex', new THREE.Uint16BufferAttribute(joints, 4));
  geometry.setAttribute('skinWeight', new THREE.Float32BufferAttribute(weights, 4));
  geometry.setAttribute('color', new THREE.Float32BufferAttribute(colors, 3));

  const arm = new THREE.SkinnedMesh(geometry, limbCoat);
  arm.name = `${prefix}_Forelimb`;
  parent.add(arm);
  const shoulder = node(THREE.Bone, arm, `${prefix}_Shoulder`, start.toArray());
  const elbow = node(THREE.Bone, shoulder, `${prefix}_Elbow`, bend.clone().sub(start).toArray());
  const wrist = node(THREE.Bone, elbow, `${prefix}_Wrist`, end.clone().sub(bend).toArray());
  node(THREE.Group, wrist, `${prefix}_Contact`, [0, -0.098, 0.047]);
  ellipsoid(wrist, paws, [0, 0, 0.047], [0.143, 0.098, 0.181]);
  for (const spread of [-1, 1]) {
    line(wrist, brow, [
      [spread * 0.040, 0.069, 0.167],
      [spread * 0.042, 0.050, 0.195],
      [spread * 0.041, 0.028, 0.214],
    ], 0.005);
  }

  root.updateMatrixWorld(true);
  arm.bind(new THREE.Skeleton([shoulder, elbow, wrist]));
}

function rotationTrack(target, times, eulers) {
  const quaternion = new THREE.Quaternion();
  const euler = new THREE.Euler();
  const values = eulers.flatMap((angles) => quaternion.setFromEuler(euler.set(...angles)).toArray());
  target.rotation.set(...eulers[0]);
  return new THREE.QuaternionKeyframeTrack(`${target.name}.quaternion`, times, values);
}

const body = node(THREE.Group, root, 'Body', [0, 0, 0]);
node(THREE.Group, root, 'Seat', [0, 0, 0]);
const tail = makeBody(body);
const { head, leftEar, rightEar } = makeHead(body);
makeArm(root, 'L', 1);
makeArm(root, 'R', -1);

const times = [0, 0.8, 1.6, 2.4, 3.2];
const idle = new THREE.AnimationClip('Idle', 3.2, [
  new THREE.VectorKeyframeTrack('Head.position', times, [
    0, 1.94, -0.06, 0, 1.961, -0.06, 0, 1.94, -0.06, 0, 1.925, -0.06, 0, 1.94, -0.06,
  ]),
  rotationTrack(leftEar, times, [[0.03, 0, -0.18], [0.08, 0, -0.22], [0.03, 0, -0.18], [-0.025, 0, -0.15], [0.03, 0, -0.18]]),
  rotationTrack(rightEar, times, [[0.10, 0.06, 0.47], [0.01, 0.09, 0.56], [0.12, 0.06, 0.47], [0.14, 0.04, 0.43], [0.10, 0.06, 0.47]]),
  rotationTrack(tail, times, [[0, 0, 0], [0, -0.08, 0.13], [0, 0, 0], [0, 0.08, -0.08], [0, 0, 0]]),
]);
const sleepTimes = [0, 1];
const sleep = new THREE.AnimationClip('Sleep', 1, [
  new THREE.VectorKeyframeTrack('Head.position', sleepTimes, [0, 1.94, -0.06, 0.05, 1.71, 0.04]),
  rotationTrack(head, sleepTimes, [[0, 0, 0], [0.17, 0.06, -0.19]]),
  rotationTrack(leftEar, sleepTimes, [[0.03, 0, -0.18], [0.13, 0, -0.38]]),
  rotationTrack(rightEar, sleepTimes, [[0.10, 0.06, 0.47], [0.22, 0.06, 0.74]]),
  ...['EyeL', 'EyeR'].map(name =>
    new THREE.VectorKeyframeTrack(name + '.scale', sleepTimes, [1, 1, 1, 1, 0.10, 0.79])),
]);
root.updateMatrixWorld(true);

const binary = await new GLTFExporter().parseAsync(root, { binary: true, animations: [idle, sleep] });
await writeFile(new URL('../examples/cream-bunny-model/pet.glb', import.meta.url), Buffer.from(binary));
