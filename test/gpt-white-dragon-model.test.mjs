import assert from 'node:assert/strict';
import { readFile } from 'node:fs/promises';
import test from 'node:test';
import { Box3, Group, MathUtils, Quaternion, Raycaster, Vector3 } from 'three';
import { loadExternalModel } from '../src/external-model.mjs';
import { deskSurfaceY, makeDesk, makeMouse, positionDesk } from '../src/model.mjs';

async function loadWhiteDragon() {
  const folder = new URL('../examples/gpt-white-dragon-model/', import.meta.url);
  const [manifest, glb] = await Promise.all([
    readFile(new URL('model.json', folder), 'utf8'),
    readFile(new URL('pet.glb', folder)),
  ]);
  const rig = await loadExternalModel(manifest, glb);
  return { rig, manifest: JSON.parse(manifest) };
}

test('the white dragon package loads, animates and places either hand on the keyboard and mouse', async (t) => {
  const { rig, manifest: { arms, seat } } = await loadWhiteDragon();
  t.after(() => rig.dispose());
  assert.ok(rig.workstationScale < 1, 'the tabletop is fitted to the seated model');
  const leftContact = rig.root.getObjectByName(arms.left.contact);
  const rightContact = rig.root.getObjectByName(arms.right.contact);
  const head = rig.root.getObjectByName('Head');
  const seatPosition = rig.root.getObjectByName(seat).getWorldPosition(new Vector3());
  const restHead = head.getWorldQuaternion(new Quaternion());
  assert.ok(seatPosition.distanceTo(new Vector3(0.045, 0, -0.13)) < 0.001);

  const leftShoulder = rig.root.getObjectByName(arms.left.shoulder).getWorldPosition(new Vector3());
  const rightShoulder = rig.root.getObjectByName(arms.right.shoulder).getWorldPosition(new Vector3());
  const shoulderWidth = leftShoulder.distanceTo(rightShoulder);
  assert.ok(shoulderWidth > 0.88, 'the head and arms sit on a wider shoulder line');
  for (const arm of Object.values(arms)) {
    const shoulder = rig.root.getObjectByName(arm.shoulder).getWorldPosition(new Vector3());
    const elbow = rig.root.getObjectByName(arm.elbow).getWorldPosition(new Vector3());
    const wrist = rig.root.getObjectByName(arm.wrist).getWorldPosition(new Vector3());
    assert.ok(Math.abs(elbow.x - shoulder.x) < 0.30, 'resting elbow sits close to the torso');
    assert.ok(Math.abs(elbow.y - wrist.y) < 0.12, 'resting forearm lies nearly level');
    assert.ok(wrist.y > deskSurfaceY, 'the resting wrist clears the tabletop');
    assert.ok(shoulder.distanceTo(elbow) + elbow.distanceTo(wrist) < shoulderWidth * 1.7,
      'arm length is in proportion to the shoulder span');
  }

  for (const [left, right] of [
    [new Vector3(0.65, 0.76, 1.20), new Vector3(-1.40, 0.80, 0.90)],
    [new Vector3(1.40, 0.80, 0.90), new Vector3(-0.65, 0.76, 1.20)],
  ]) {
    for (let tick = 0; tick < 60; tick += 1) rig.update({ left, right, dt: 1 / 60 });
    assert.ok(leftContact.getWorldPosition(new Vector3()).distanceTo(left) < 0.002);
    assert.ok(rightContact.getWorldPosition(new Vector3()).distanceTo(right) < 0.002);
    const mouseArm = left.x > 1 ? arms.left : arms.right;
    const wrist = rig.root.getObjectByName(mouseArm.wrist);
    const elbowPosition = rig.root.getObjectByName(mouseArm.elbow).getWorldPosition(new Vector3());
    const forearm = wrist.getWorldPosition(new Vector3()).sub(elbowPosition).setY(0);
    const palm = new Vector3(0, 0, 1).applyQuaternion(wrist.getWorldQuaternion(new Quaternion())).setY(0);
    assert.ok(forearm.angleTo(palm) < MathUtils.degToRad(35), 'the mouse hand follows the forearm direction');
  }
  assert.ok(head.getWorldQuaternion(new Quaternion()).angleTo(restHead) > 0.01, 'idle visibly moves the head');
});

test('both white dragon arms can reach the mouse pad corners without locking the elbow', async (t) => {
  const { rig, manifest: { arms } } = await loadWhiteDragon();
  t.after(() => rig.dispose());
  const workstation = new Group();
  workstation.scale.setScalar(rig.workstationScale);
  workstation.position.y = deskSurfaceY * (1 - rig.workstationScale);
  const { mouse, mousePad, pawContact } = makeMouse(workstation);
  const keyboard = new Group();
  workstation.add(keyboard);
  for (const hand of ['left', 'right']) {
    positionDesk(keyboard, mousePad, hand, '64');
    const arm = arms[hand];
    const [shoulder, elbow, wrist, palm] = [arm.shoulder, arm.elbow, arm.wrist, arm.contact]
      .map((name) => rig.root.getObjectByName(name));
    for (const x of [-0.37, 0.37]) {
      for (const z of [-0.30, 0.30]) {
        mouse.position.set(x, 0, z);
        const target = mouse.localToWorld(pawContact.clone());
        target.y -= 0.122 * rig.workstationScale;
        for (let frame = 0; frame < 60; frame += 1) rig.update({ [hand]: target, dt: 1 / 60 });
        const joint = elbow.getWorldPosition(new Vector3());
        const upper = shoulder.getWorldPosition(new Vector3()).sub(joint);
        const lower = wrist.getWorldPosition(new Vector3()).sub(joint);
        assert.ok(palm.getWorldPosition(new Vector3()).distanceTo(target) < 0.002, hand);
        assert.ok(upper.angleTo(lower) < MathUtils.degToRad(162), hand);
      }
    }
  }
});

test('the white dragon tail tapers to a closed tip beyond the skirt', async (t) => {
  const { rig } = await loadWhiteDragon();
  t.after(() => rig.dispose());
  const tail = rig.root.getObjectByName('TailBody');
  assert.ok(tail?.isMesh);
  const positions = tail.geometry.attributes.position;
  const tip = new Vector3().fromBufferAttribute(positions, positions.count - 1);
  const edge = new Vector3();
  for (let index = positions.count - 73; index < positions.count; index += 1) {
    assert.ok(edge.fromBufferAttribute(positions, index).distanceTo(tip) < 1e-6);
  }
  tail.localToWorld(tip);
  const dress = new Box3().setFromObject(rig.root.getObjectByName('Dress'));
  const spines = new Box3().setFromObject(rig.root.getObjectByName('TailSpines'));
  assert.ok(tip.x > dress.max.x && tip.x > spines.max.x);
  assert.ok(tip.y > 0 && tip.y < deskSurfaceY / 2);
});

test('both white dragon shoes are visible below the desk from a low front angle', async (t) => {
  const { rig } = await loadWhiteDragon();
  t.after(() => rig.dispose());
  const stage = new Group();
  stage.add(rig.root);
  const desk = makeDesk(stage);
  t.after(() => {
    desk.geometry.dispose();
    desk.material[0].map.dispose();
    for (const material of desk.material) material.dispose();
  });
  stage.updateMatrixWorld(true);
  const towardModel = new Vector3(-1.56, -0.45, -9.06).normalize();
  const raycaster = new Raycaster();
  for (const name of ['L_Foot', 'R_Foot']) {
    const foot = rig.root.getObjectByName(name);
    assert.ok(foot, name);
    const bounds = new Box3().setFromObject(foot);
    const point = bounds.getCenter(new Vector3());
    point.y = bounds.min.y + 0.060;
    point.z = bounds.max.z - 0.070;
    raycaster.set(point.addScaledVector(towardModel, -5), towardModel);
    const [first] = raycaster.intersectObject(stage, true);
    assert.equal(first?.object.parent, foot, `${name} should be visible in front of the hem`);
  }
});
