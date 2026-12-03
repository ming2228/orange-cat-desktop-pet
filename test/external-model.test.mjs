import assert from 'node:assert/strict';
import { readFile } from 'node:fs/promises';
import test from 'node:test';
import { AnimationClip, Bone, BoxGeometry, Float32BufferAttribute, Group, MeshBasicMaterial, Object3D, Quaternion, Skeleton, SkinnedMesh, Uint16BufferAttribute, Vector3, VectorKeyframeTrack } from 'three';
import { createExternalRig, inspectModelGlb, parseModelManifest } from '../src/external-model.mjs';
import { loadNativeModel } from '../scripts/native-model-rig.mjs';

const manifest = {
  schemaVersion: 1, name: '示例', forward: '+Z', scale: 1, seat: 'Seat',
  arms: {
    left: { shoulder: 'L_Shoulder', elbow: 'L_Elbow', wrist: 'L_Wrist', contact: 'L_Contact' },
    right: { shoulder: 'R_Shoulder', elbow: 'R_Elbow', wrist: 'R_Wrist', contact: 'R_Contact' },
  },
};

function glb(doc, binary = Buffer.alloc(0)) {
  const data = Buffer.from(JSON.stringify(doc));
  const padded = Math.ceil(data.length / 4) * 4;
  const file = Buffer.alloc(20 + padded + (binary.length ? 8 + binary.length : 0), 0x20);
  file.writeUInt32LE(0x46546c67, 0);
  file.writeUInt32LE(2, 4);
  file.writeUInt32LE(file.length, 8);
  file.writeUInt32LE(padded, 12);
  file.writeUInt32LE(0x4e4f534a, 16);
  data.copy(file, 20);
  if (binary.length) {
    file.writeUInt32LE(binary.length, 20 + padded);
    file.writeUInt32LE(0x004e4942, 24 + padded);
    binary.copy(file, 28 + padded);
  }
  return file;
}

export async function appearanceFixture(defaultScene, unnamedHead = false) {
  const directory = new URL('../examples/cream-bunny-model/', import.meta.url);
  const manifest = JSON.parse(await readFile(new URL('model.json', directory), 'utf8'));
  const sample = await readFile(new URL('pet.glb', directory));
  const jsonEnd = 20 + sample.readUInt32LE(12);
  const document = JSON.parse(sample.subarray(20, jsonEnd));
  const contents = sample.subarray(jsonEnd + 8);
  const image = await readFile(new URL('../assets/orange-cat/appearance/black.png', import.meta.url));
  const binary = Buffer.concat([contents, image, Buffer.alloc((4 - image.length % 4) % 4)]);
  document.materials[0].name = 'BunnyCoat';
  document.images = [{ bufferView: document.bufferViews.length, mimeType: 'image/png' }];
  document.textures = [{ source: 0 }];
  document.bufferViews.push({ buffer: 0, byteOffset: contents.length, byteLength: image.length });
  document.buffers[0].byteLength = binary.length;
  if (unnamedHead) delete document.nodes.find(node => node.name === 'Head').name;
  if (defaultScene !== undefined) {
    const primary = document.scenes[document.scene ?? 0];
    document.scenes.push({ name: 'Alternate View', nodes: [...primary.nodes] });
    document.scene = defaultScene;
  }
  manifest.appearance = {
    skins: [{ id: 'black', name: '深色', textures: [{ material: 'BunnyCoat', texture: 0 }] }],
    components: [{ id: 'ear', name: '左耳', nodes: ['EarL'], defaultVisible: true }],
  };
  return { manifest, binary: glb(document, binary) };
}

test('external appearance binds embedded skin textures and component node descendants', async () => {
  const { manifest, binary } = await appearanceFixture();
  const model = await loadNativeModel(JSON.stringify(manifest), binary);
  assert.equal(model.appearance.defaultSkin, 'original');
  assert.deepEqual(model.appearance.skins, [{ id: 'black', name: '深色' }]);
  assert.deepEqual(model.appearance.components, [{ id: 'ear', name: '左耳', defaultVisible: true }]);
  assert.ok(model.primitives.some(primitive => primitive.alternateMaps.some(map => map.id === 'black' && map.image.data.length > 0)));
  assert.ok(model.primitives.some(primitive => primitive.componentIDs.includes('ear')));
  assert.ok(model.primitives.some(primitive => primitive.componentIDs.length === 0));
  manifest.appearance.components[0].nodes = ['MissingNode'];
  await assert.rejects(loadNativeModel(JSON.stringify(manifest), binary), /模型外观配置无效/);
});

test('base and alternate GLB textures retain independent sampler filters', async () => {
  const { manifest, binary } = await appearanceFixture();
  const end = 20 + binary.readUInt32LE(12);
  const document = JSON.parse(binary.subarray(20, end));
  document.samplers = [{ magFilter: 9728, minFilter: 9986, wrapS: 33071 }, { magFilter: 9729, minFilter: 9728 }];
  document.textures[0].sampler = 0;
  document.textures.push({ source: 0, sampler: 1 });
  document.materials[0].pbrMetallicRoughness.baseColorTexture = { index: 1 };
  const model = await loadNativeModel(JSON.stringify(manifest), glb(document, binary.subarray(end + 8)));
  const primitive = model.primitives.find(primitive => primitive.alternateMaps.length);
  const { image: baseImage, minFilter: baseMin, magFilter: baseMag } = primitive.maps[0];
  const { image: skinImage, minFilter: skinMin, magFilter: skinMag, wrapS } = primitive.alternateMaps[0];
  assert.equal(baseImage.index, skinImage.index);
  assert.deepEqual([baseMin, baseMag], [1003, 1006]);
  assert.deepEqual([skinMin, skinMag, wrapS], [1005, 1003, 1001]);
});

test('preserving authored color is opt-in for individual materials', async () => {
  const { manifest, binary } = await appearanceFixture();
  const end = 20 + binary.readUInt32LE(12);
  const document = JSON.parse(binary.subarray(20, end));
  document.materials[0].extras = { catKeyboardPreserveColor: true };
  const model = await loadNativeModel(JSON.stringify(manifest), glb(document, binary.subarray(end + 8)));
  const marked = model.primitives.filter(primitive => primitive.alternateMaps.some(map => map.id === 'black'));
  assert.ok(marked.length > 0 && marked.every(primitive => primitive.preserveColor));
  assert.ok(model.primitives.some(primitive => !primitive.preserveColor));
});

test('the built-in yellow dog exports a curve mesh for each foreleg', async () => {
  const directory = new URL('../assets/yellow-dog/', import.meta.url);
  const manifest = await readFile(new URL('model.json', directory), 'utf8');
  const binary = await readFile(new URL('pet.glb', directory));
  const model = await loadNativeModel(manifest, binary);
  const arms = model.primitives.filter(primitive => primitive.curveArm !== null);
  assert.deepEqual(arms.map(primitive => primitive.curveArm).sort(), [1, 2]);
  assert.ok(arms.every(arm => arm.jointCount === 3 && !arm.transparent));

  const end = 20 + binary.readUInt32LE(12);
  const document = JSON.parse(binary.subarray(20, end));
  delete document.nodes.find(node => node.extras?.catKeyboardCurveArm === 'left').extras.catKeyboardCurveArm;
  await assert.rejects(loadNativeModel(manifest, glb(document, binary.subarray(end + 8))), /曲线前肢/);
});

test('the built-in yellow dog has independent optional accessories and two headphone note anchors', async () => {
  const directory = new URL('../assets/yellow-dog/', import.meta.url);
  const manifest = await readFile(new URL('model.json', directory), 'utf8');
  const binary = await readFile(new URL('pet.glb', directory));
  const model = await loadNativeModel(manifest, binary);
  assert.equal(JSON.parse(manifest).name, '小黄狗');
  assert.deepEqual(model.appearance.components.map(({ id, defaultVisible }) => [id, defaultVisible]), [
    ['face-mask', false], ['delivery-box', false], ['helmet', false], ['headphones', false],
  ]);

  const maskParts = model.primitives.filter(primitive => primitive.componentIDs.includes('face-mask'));
  assert.equal(maskParts.length, 1);
  assert.equal(maskParts[0].jointCount, 2);
  for (const id of ['delivery-box', 'helmet', 'headphones']) {
    const parts = model.primitives.filter(primitive => primitive.componentIDs.includes(id));
    assert.ok(parts.length > 1);
    assert.ok(parts.every(primitive => primitive.componentIDs.length === 1));
  }
  const [anchors] = model.rigData.musicNoteAnchors;
  assert.equal(anchors.component, 'headphones');
  assert.equal(new Set(anchors.nodes).size, 2);
  assert.ok(anchors.nodes.every(node => model.rigData.nodes[node].parent >= 0));

  const invalid = JSON.parse(manifest);
  invalid.appearance.components.find(component => component.id === 'headphones')
    .musicNoteAnchors = ['MusicNoteRight', 'FaceMask'];
  await assert.rejects(loadNativeModel(JSON.stringify(invalid), binary), /模型外观配置无效/);
});

test('components bind to the default scene even when another scene shares its nodes', async () => {
  const single = await appearanceFixture();
  const baseline = await loadNativeModel(JSON.stringify(single.manifest), single.binary);
  const expected = baseline.primitives.map(primitive => primitive.componentIDs);
  assert.ok(expected.some(ids => ids.includes('ear')));
  for (const defaultScene of [0, 1]) {
    const { manifest, binary } = await appearanceFixture(defaultScene);
    const model = await loadNativeModel(JSON.stringify(manifest), binary);
    assert.deepEqual(model.primitives.map(primitive => primitive.componentIDs), expected);
  }
});

test('animation tracks for unnamed nodes survive cloning the default scene', async () => {
  const single = await appearanceFixture(undefined, true);
  const baseline = await loadNativeModel(JSON.stringify(single.manifest), single.binary);
  assert.ok(baseline.rigData.sleep.tracks.some(track => track.property === 'position'));
  for (const defaultScene of [0, 1]) {
    const { manifest, binary } = await appearanceFixture(defaultScene, true);
    const model = await loadNativeModel(JSON.stringify(manifest), binary);
    assert.deepEqual(model.rigData.idle.tracks, baseline.rigData.idle.tracks);
    assert.deepEqual(model.rigData.sleep.tracks, baseline.rigData.sleep.tracks);
  }
});

export async function triggerFixture(defaultScene, protectedTarget = false) {
  const { manifest, binary } = await appearanceFixture(defaultScene);
  manifest.appearance.components[0].defaultVisible = false;
  const end = 20 + binary.readUInt32LE(12);
  const document = JSON.parse(binary.subarray(20, end));
  const ear = document.nodes.findIndex(node => node.name === 'EarL');
  for (const [index, name] of ['HeadsetPutOn', 'HeadsetMusic'].entries()) {
    const source = document.animations[index];
    const channel = source.channels.find(channel => channel.target.node === ear);
    const node = protectedTarget && index === 0 ? document.nodes.findIndex(node => node.name === 'Seat') : ear;
    document.animations.push({
      name, samplers: [source.samplers[channel.sampler]],
      channels: [{ sampler: 0, target: { ...channel.target, node } }],
    });
  }
  manifest.animations.triggers = [
    { trigger: 'componentShown', component: 'ear', clip: 'HeadsetPutOn', playback: 'once' },
    { trigger: 'musicPlaying', component: 'ear', clip: 'HeadsetMusic', playback: 'loop' },
  ];
  return { manifest, binary: glb(document, binary.subarray(end + 8)) };
}

test('animation triggers export both clips and resolve tracks on the default scene', async () => {
  const baseline = await triggerFixture();
  const { rigData } = await loadNativeModel(JSON.stringify(baseline.manifest), baseline.binary);
  const animations = rigData.triggerAnimations;
  assert.deepEqual(animations.bindings, [
    { trigger: 'componentShown', component: 'ear', clip: 0 },
    { trigger: 'musicPlaying', component: 'ear', clip: 1 },
  ]);
  assert.equal(animations.clips.length, 2);
  assert.ok(animations.clips.every(clip => clip.duration > 0 && clip.tracks[0].property === 'rotation'));
  const alternate = await triggerFixture(1);
  const alternateRig = (await loadNativeModel(JSON.stringify(alternate.manifest), alternate.binary)).rigData;
  assert.deepEqual(alternateRig.triggerAnimations, animations);
  baseline.manifest.animations.triggers[1].clip = 'HeadsetPutOn';
  const sharedRig = (await loadNativeModel(JSON.stringify(baseline.manifest), baseline.binary)).rigData;
  assert.equal(sharedRig.triggerAnimations.clips.length, 1);
  assert.equal(sharedRig.triggerAnimations.bindings[1].clip, 0);
});

test('animation triggers reject unknown components, invalid modes, duplicates and unsafe clips', async () => {
  const { manifest, binary } = await triggerFixture();
  const [shown] = manifest.animations.triggers;
  for (const triggers of [[{ ...shown, component: 'unknown' }], [{ ...shown, playback: 'loop' }], [shown, shown]]) {
    const invalid = { ...manifest, animations: { triggers } };
    assert.throws(() => parseModelManifest(JSON.stringify(invalid)), /动画触发器配置无效/);
  }
  const missingClip = { ...manifest, animations: { triggers: [{ ...shown, clip: 'Missing' }] } };
  await assert.rejects(loadNativeModel(JSON.stringify(missingClip), binary), /触发动画片段无效/);
  const protectedFixture = await triggerFixture(undefined, true);
  await assert.rejects(loadNativeModel(JSON.stringify(protectedFixture.manifest), protectedFixture.binary), /避开座位标记/);
});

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

test('the sleep clip plays forward, holds its last pose and reverses on waking', () => {
  const scene = makeRig();
  const head = new Object3D();
  head.name = 'TestHead';
  head.position.set(0, 2, 0);
  scene.add(head);
  const clip = new AnimationClip('Sleep', 1, [
    new VectorKeyframeTrack('TestHead.position', [0, 1], [0, 2, 0, 0.12, 1.4, 0.3]),
  ]);
  const withSleep = { ...manifest, animations: { sleep: 'Sleep' } };
  const rig = createExternalRig(scene, [clip], withSleep);
  rig.update({ dt: 0.01, sleepProgress: 0.5 });
  const middle = head.position.clone();
  assert.ok(middle.distanceTo(new Vector3(0.06, 1.7, 0.15)) < 1e-6);
  rig.update({ dt: 0.01, sleepProgress: 1 });
  const pose = head.position.clone();
  assert.ok(pose.distanceTo(new Vector3(0.12, 1.4, 0.3)) < 1e-6);
  rig.update({ dt: 3, sleepProgress: 1 });
  assert.ok(head.position.equals(pose));
  rig.update({ dt: 0.01, sleepProgress: 0.5 });
  assert.ok(head.position.equals(middle));
  rig.update({ dt: 0.01 });
  assert.deepEqual(head.position.toArray(), [0, 2, 0]);
  rig.dispose();
  assert.throws(() => createExternalRig(scene, [], withSleep), /Sleep/);
  const invalid = new AnimationClip('Sleep', 1, [
    new VectorKeyframeTrack('Seat.position', [0, 1], [0, 0, 0, 0, 0.5, 0]),
  ]);
  assert.throws(() => createExternalRig(scene, [invalid], withSleep), /座位标记/);
  assert.throws(() => parseModelManifest(JSON.stringify({ ...manifest, animations: { sleep: ' ' } })), /animations.sleep/);
});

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

test('the native importer loads the published model and produces distinct poses for each mouse hand', async () => {
  const example = new URL('../examples/cream-bunny-model/', import.meta.url);
  const [json, glb] = await Promise.all([
    readFile(new URL('model.json', example), 'utf8'),
    readFile(new URL('pet.glb', example)),
  ]);
  async function pose(right, left) {
    const model = await loadNativeModel(json, glb);
    assert.ok(model.primitives.some(({ jointCount }) => jointCount > 1));
    const pose = model.update(right, left, 1 / 60);
    assert.equal(pose.length, model.poseLength);
    assert.ok(pose.every(Number.isFinite));
    return pose;
  }
  const rest = await pose(null, null);
  const mouseOnRight = await pose([-1.40, 0.80, 0.90], [0.65, 0.76, 1.20]);
  const mouseOnLeft = await pose([-0.65, 0.76, 1.20], [1.40, 0.80, 0.90]);
  assert.notDeepEqual(mouseOnRight, rest);
  assert.notDeepEqual(mouseOnLeft, rest);
  assert.notDeepEqual(mouseOnLeft, mouseOnRight);
});
