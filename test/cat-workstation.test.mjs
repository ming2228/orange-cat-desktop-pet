import assert from 'node:assert/strict';
import { readFile } from 'node:fs/promises';
import test from 'node:test';
import { Box3, Group, Vector3 } from 'three';
import * as model from '../src/model.mjs';
import { nativeKeyboardLayout, nativeKeyboardTypes } from '../scripts/native-keyboard-layouts.mjs';

test('the tabletop supports all exported keyboards and both mouse positions', async () => {
  const stage = new Group();
  const table = model.makeDesk(stage);
  const bounds = new Box3().setFromObject(table);
  const keyboard = new Group();
  const mousePad = model.makeMouse(stage).mousePad;
  const corner = new Vector3();
  for (const type of nativeKeyboardTypes) {
    const { width, depth } = nativeKeyboardLayout(type);
    const manifest = new URL('../assets/orange-cat/keyboard-' + type + '.json', import.meta.url);
    const { keyboardOffset } = JSON.parse(await readFile(manifest, 'utf8'));
    for (const mouseSide of [-1, 1]) {
      keyboard.position.set(-mouseSide * keyboardOffset, model.deskSurfaceY, 1.00);
      mousePad.position.set(mouseSide * 1.42, model.deskSurfaceY, 1.02);
      for (const angle of [0.07, 0.07 + Math.PI]) {
        keyboard.rotation.y = angle;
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
