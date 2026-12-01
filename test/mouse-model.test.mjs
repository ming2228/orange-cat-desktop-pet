import assert from 'node:assert/strict';
import test from 'node:test';
import { Box3, Group, Vector3 } from 'three';
import { makeMouse, positionDesk } from '../src/model.mjs';
import { createPetMotion, restingInput } from '../src/motion.mjs';

test('the remodeled mouse fits on the pad at the corners of movement', () => {
  const { mousePad, mouse } = makeMouse(new Group());
  const pad = new Box3().setFromObject(mousePad.children[0]);
  const shape = new Box3();
  for (const x of [-0.37, 0.37]) {
    for (const z of [-0.30, 0.30]) {
      mouse.position.set(x, 0, z);
      shape.setFromObject(mouse);
      assert.ok(shape.min.x > pad.min.x && shape.max.x < pad.max.x);
      assert.ok(shape.min.z > pad.min.z && shape.max.z < pad.max.z);
      assert.ok(Math.abs(shape.min.y - pad.max.y) < 0.002, 'the mouse sits on the pad');
    }
  }
});

test('physical left and right clicks press the cat-facing button and move the paw to it in both layouts', () => {
  const stage = new Group();
  const keyboard = new Group();
  const { mousePad, mouse, controls, setButtons, pawContact } = makeMouse(stage);
  stage.add(keyboard);
  // The nose faces forward (+Z). Its left side is +X from behind the mouse.
  for (const hand of ['left', 'right']) {
    const motion = createPetMotion();
    positionDesk(keyboard, mousePad, hand, '104');
    for (const [mask, side, label] of [[1, 1, 'Left Click'], [2, -1, 'Right Click']]) {
      const input = motion.update({ ...restingInput, buttons: mask }, 1 / 60, hand);
      const button = controls.find((control) => control.mask === input.newButtons);
      const restY = button.target.position.y;
      setButtons(input.buttons | input.newButtons, 0.25);
      const origin = mouse.getWorldPosition(new Vector3());
      const center = button.target.getWorldPosition(new Vector3());
      assert.equal(button.label, label);
      assert.equal(Math.sign(center.x - origin.x), side);
      assert.ok(button.target.position.y < restY - 0.025);
      assert.equal(Math.sign(pawContact.x), side);
      motion.update(restingInput, 1 / 60, hand);
      setButtons(0, 0.25);
      assert.equal(pawContact.x, 0);
    }
  }
});

test('each mouse control depresses independently and has an English bubble label', () => {
  const { controls, setButtons } = makeMouse(new Group());
  assert.deepEqual(controls.map(({ label }) => label), ['Left Click', 'Right Click', 'Middle Click']);
  const resting = controls.map(({ target }) => target.position.y);
  for (const control of controls) {
    setButtons(control.mask, 0.25);
    for (const [index, current] of controls.entries()) {
      const travel = resting[index] - current.target.position.y;
      assert.ok(current === control ? travel > 0.025 : Math.abs(travel) < 0.0001);
    }
    setButtons(0, 0.25);
  }
});
