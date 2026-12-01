import assert from 'node:assert/strict';
import test from 'node:test';
import { Group, Vector3 } from 'three';
import { makeCat } from '../src/model.mjs';

test('the exported tail has two bends with an anchored root', () => {
  const mesh = makeCat(new Group()).tail.children[0];
  const root = new Vector3();
  const tip = new Vector3();
  const bends = mesh.geometry.morphAttributes.position;
  assert.equal(bends?.length, 2);
  for (const bend of bends) {
    assert.equal(root.fromBufferAttribute(bend, 0).length(), 0);
    assert.ok(tip.fromBufferAttribute(bend, bend.count - 1).length() > 0.20);
  }

  assert.equal(mesh.geometry.morphAttributes.normal.length, bends.length);
});
