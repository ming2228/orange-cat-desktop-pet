import test from 'node:test';
import assert from 'node:assert/strict';
import { describeGuideStatus } from '../src/guide.mjs';

test('the guide directs users to enable monitoring before opening system permission settings', () => {
  assert.equal(describeGuideStatus({ inputMonitoring: false, permissionGranted: false }).action, 'guide_enable');
  assert.equal(describeGuideStatus({ inputMonitoring: true, permissionGranted: false }).action, 'guide_open_settings');
  assert.equal(describeGuideStatus({ inputMonitoring: false, permissionGranted: true }).action, 'guide_enable');
});

test('the guide counts keyboard and mouse checks only while monitoring is on and authorized', () => {
  const detected = { inputMonitoring: true, permissionGranted: true, keyboardSeen: true, mouseSeen: true };
  assert.deepEqual(describeGuideStatus(detected).checks, { keyboard: true, mouse: true });
  assert.equal(describeGuideStatus(detected).canFinish, true);
  assert.equal(describeGuideStatus({ ...detected, mouseSeen: false }).canFinish, false);
  for (const state of [{ ...detected, permissionGranted: false }, { ...detected, inputMonitoring: false }]) {
    assert.deepEqual(describeGuideStatus(state).checks, { keyboard: false, mouse: false });
    assert.equal(describeGuideStatus(state).canFinish, false);
  }
});
