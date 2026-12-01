import assert from 'node:assert/strict';
import { readFile } from 'node:fs/promises';
import test from 'node:test';
import { Bone, BoxGeometry, Float32BufferAttribute, Group, MeshBasicMaterial, Object3D, Quaternion, Skeleton, SkinnedMesh, Uint16BufferAttribute, Vector3 } from 'three';
import { createExternalRig, inspectModelGlb, loadExternalModel, parseModelManifest } from '../src/external-model.mjs';

const manifest = {
  schemaVersion: 1, name: '示例', forward: '+Z', scale: 1, seat: 'Seat',
  arms: {
    left: { shoulder: 'L_Shoulder', elbow: 'L_Elbow', wrist: 'L_Wrist', contact: 'L_Contact' },
    right: { shoulder: 'R_Shoulder', elbow: 'R_Elbow', wrist: 'R_Wrist', contact: 'R_Contact' },
  },
};

function glb(doc) {
  const data = Buffer.from(JSON.stringify(doc));
  const padded = Math.ceil(data.length / 4) * 4;
  const file = Buffer.alloc(20 + padded, 0x20);
  file.writeUInt32LE(0x46546c67, 0);
  file.writeUInt32LE(2, 4);
  file.writeUInt32LE(file.length, 8);
  file.writeUInt32LE(padded, 12);
  file.writeUInt32LE(0x4e4f534a, 16);
  data.copy(file, 20);
  return file;
}

test('the model package validates its version, orientation, scale and distinct control nodes', () => {
  assert.equal(parseModelManifest(JSON.stringify(manifest)).name, '示例');
  assert.throws(() => parseModelManifest(JSON.stringify({ ...manifest, schemaVersion: 2 })), /版本/);
  assert.throws(() => parseModelManifest(JSON.stringify({ ...manifest, scale: 0 })), /scale/);
  assert.throws(() => parseModelManifest(JSON.stringify({ ...manifest, workstationScale: 0.7 })), /workstationScale/);
  const left = { ...manifest.arms.left, followForearm: 'yes' };
  assert.throws(() => parseModelManifest(JSON.stringify({ ...manifest, arms: { ...manifest.arms, left } })), /followForearm/);
  assert.throws(() => parseModelManifest(JSON.stringify({ ...manifest, forward: '+Y' })), /forward/);
  assert.throws(() => parseModelManifest(JSON.stringify({ ...manifest, seat: manifest.arms.left.contact })), /唯一/);
});

test('the GLB is bounded and cannot resolve resources outside the selected model file', () => {
  assert.throws(() => inspectModelGlb(new Uint8Array(20)), /GLB/);
  const base = { asset: { version: '2.0' } };
  assert.throws(() => inspectModelGlb(glb({ ...base, buffers: [{ uri: 'file:///etc/hosts' }] })), /内嵌/);
  assert.throws(() => inspectModelGlb(glb({ ...base, images: [{ uri: 'https://example.org/a.png' }] })), /内嵌/);
  assert.throws(() => inspectModelGlb(glb({ ...base, accessors: [{ count: 20_000_000 }] })), /网格/);
});

function makeRig() {
  const scene = new Group();
  const seat = new Object3D();
  seat.name = manifest.seat;
  scene.add(seat);
  for (const [side, orientation] of [['left', 1], ['right', -1]]) {
    const names = manifest.arms[side];
    const shoulder = new Bone();
    const elbow = new Bone();
    const wrist = new Bone();
    const contact = new Object3D();
    for (const [role, node] of Object.entries({ shoulder, elbow, wrist, contact })) node.name = names[role];
    shoulder.position.set(orientation * 0.34, 1.45, -0.20);
    elbow.position.set(orientation * 0.3, -0.36, 0.50);
    wrist.position.set(orientation * 0.08, -0.32, 0.52);
    contact.position.set(0, -0.055, 0.08);
    shoulder.add(elbow);
    elbow.add(wrist);
    wrist.add(contact);
    const geometry = new BoxGeometry();
    const weights = [];
    const joints = [];
    for (let i = 0; i < geometry.attributes.position.count; i++) {
      weights.push(1, 0, 0, 0);
      joints.push(i % 3, 0, 0, 0);
    }
    geometry.setAttribute('skinIndex', new Uint16BufferAttribute(joints, 4));
    geometry.setAttribute('skinWeight', new Float32BufferAttribute(weights, 4));
    const mesh = new SkinnedMesh(geometry, new MeshBasicMaterial());
    mesh.add(shoulder);
    scene.add(mesh);
    scene.updateMatrixWorld(true);
    mesh.bind(new Skeleton([shoulder, elbow, wrist]));
  }
  return scene;
}

test('both rigged paws independently reach world targets and return to the authored pose', () => {
  const scene = makeRig();
  const rig = createExternalRig(scene, [], manifest);
  assert.equal(rig.workstationScale, 1);
  const leftContact = scene.getObjectByName(manifest.arms.left.contact);
  const rightContact = scene.getObjectByName(manifest.arms.right.contact);
  const leftHome = leftContact.getWorldPosition(new Vector3());
  const rightHome = rightContact.getWorldPosition(new Vector3());
  const left = new Vector3(0.68, 0.78, 0.62);
  const right = new Vector3(-0.76, 0.81, 0.61);
  const delta = new Vector3();
  for (let i = 0; i < 60; i++) rig.update({ left, right, dt: 1 / 60 });
  assert.ok(leftContact.getWorldPosition(delta).distanceTo(left) < 0.002);
  assert.ok(rightContact.getWorldPosition(delta).distanceTo(right) < 0.002);
  for (let i = 0; i < 60; i++) rig.update({ left: new Vector3(40, 0, 0), right: null, dt: 1 / 60 });
  assert.ok(Math.hypot(...leftContact.getWorldPosition(delta).toArray()) < 4);
  assert.ok(rightContact.getWorldPosition(delta).distanceTo(rightHome) < 0.002);
  for (let i = 0; i < 60; i++) rig.update({ left: null, right: null, dt: 1 / 60 });
  assert.ok(leftContact.getWorldPosition(delta).distanceTo(leftHome) < 0.002);
  rig.dispose();
});

test('forearm following keeps the authored palm direction close to a lateral resting contact', (t) => {
  const scene = makeRig();
  const names = { ...manifest.arms.left, followForearm: true };
  const contact = scene.getObjectByName(names.contact);
  contact.position.x = 0.20;
  const rig = createExternalRig(scene, [], { ...manifest, arms: { ...manifest.arms, left: names } });
  t.after(() => rig.dispose());
  const wrist = scene.getObjectByName(names.wrist);
  const rest = wrist.getWorldQuaternion(new Quaternion());
  const target = contact.getWorldPosition(new Vector3()).add(new Vector3(0, 0, 0.005));
  rig.update({ left: target, dt: 1 });
  assert.ok(wrist.getWorldQuaternion(new Quaternion()).angleTo(rest) < 0.02);
  assert.ok(contact.getWorldPosition(new Vector3()).distanceTo(target) < 0.002);
});

test('a model rejects an arm whose configured contact is not under its wrist', () => {
  const scene = makeRig();
  const contact = scene.getObjectByName(manifest.arms.left.contact);
  scene.add(contact);
  assert.throws(() => createExternalRig(scene, [], manifest), /contact/);
});

test('the published sample loads through the importer and reaches keyboard and mouse targets with either paw', async () => {
  const example = new URL('../examples/cream-bunny-model/', import.meta.url);
  const [json, glb] = await Promise.all([
    readFile(new URL('model.json', example), 'utf8'),
    readFile(new URL('pet.glb', example)),
  ]);
  const rig = await loadExternalModel(json, glb);
  const palm = new Vector3();
  for (const side of ['L', 'R']) {
    const [shoulder, elbow, wrist] = ['Shoulder', 'Elbow', 'Wrist'].map((joint) =>
      rig.root.getObjectByName(`${side}_${joint}`).getWorldPosition(new Vector3()));
    const upper = elbow.clone().sub(shoulder);
    const lower = wrist.clone().sub(elbow);
    assert.ok(upper.dot(lower) > 0, 'the sample forelegs do not fold back on themselves at rest');
  }
  for (const [left, right] of [
    [new Vector3(0.65, 0.76, 1.20), new Vector3(-1.40, 0.80, 0.90)],
    [new Vector3(1.40, 0.80, 0.90), new Vector3(-0.65, 0.76, 1.20)],
  ]) {
    for (let i = 0; i < 60; i += 1) rig.update({ left, right, dt: 1 / 60 });
    assert.ok(rig.root.getObjectByName('L_Contact').getWorldPosition(palm).distanceTo(left) < 0.002);
    assert.ok(rig.root.getObjectByName('R_Contact').getWorldPosition(palm).distanceTo(right) < 0.002);
  }
  rig.dispose();
});
