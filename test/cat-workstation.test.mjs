import assert from 'node:assert/strict';
import test from 'node:test';
import { Box3, Group, Vector3 } from 'three';
import * as model from '../src/model.mjs';
import { keyboardLayout } from '../src/keyboard-layouts.mjs';

test('the tabletop supports every keyboard layout and mouse orientation', () => {
  const stage = new Group();
  const table = model.makeDesk(stage);
  const bounds = new Box3().setFromObject(table);
  const keyboard = new Group();
  const mousePad = model.makeMouse(stage).mousePad;
  const corner = new Vector3();
  for (const type of ['64', '104', '108']) {
    const { width, depth } = keyboardLayout(type);
    for (const hand of ['left', 'right']) {
      for (const orientation of ['normal', 'screen']) {
        model.orientKeyboard(keyboard, orientation);
        model.positionDesk(keyboard, mousePad, hand, type);
        for (const side of [-1, 1]) {
          for (const edge of [-1, 1]) {
            keyboard.localToWorld(corner.set(side * width / 2, 0, edge * depth / 2));
            assert.ok(corner.x > bounds.min.x && corner.x < bounds.max.x);
            assert.ok(corner.z > bounds.min.z && corner.z < bounds.max.z);
          }
        }
        assert.ok(Math.abs(keyboard.position.y - bounds.max.y) < 1e-6);
        assert.ok(Math.abs(mousePad.position.y - bounds.max.y) < 1e-6);
        const padBounds = new Box3().setFromObject(mousePad);
        assert.ok(padBounds.min.x > bounds.min.x && padBounds.max.x < bounds.max.x);
        assert.ok(padBounds.min.z > bounds.min.z && padBounds.max.z < bounds.max.z);
      }
    }
  }
});

test('a far key brings the shoulder closer while the paw stays on the target', () => {
  const stage = new Group();
  const cat = model.makeCat(stage);
  const shoulder = cat.shoulders[1];
  const resting = new Vector3(0.71, 0.9, 0.51);
  const target = new Vector3(2.18, 0.88, 1.46);
  const paw = model.makeArm(cat.body, shoulder, resting, 1);
  const pawMesh = cat.body.getObjectByName('front paw');
  const neutral = cat.body.localToWorld(shoulder.clone());
  const position = new Vector3();
  paw.follow(target, 1);
  for (let frame = 0; frame < 60; frame += 1) {
    cat.leanToward(target, shoulder, 1 / 60);
    paw.follow(target, 1);
    assert.ok(pawMesh.getWorldPosition(position).distanceTo(target) < 1e-6);
  }
  const leaned = cat.body.localToWorld(shoulder.clone());
  assert.ok(leaned.distanceTo(target) < neutral.distanceTo(target) - 0.18);
  assert.ok(cat.head.rotation.z < -0.025);
  cat.leanToward(null, shoulder, 1);
  assert.ok(cat.body.localToWorld(shoulder.clone()).distanceTo(neutral) < 0.001);
});
