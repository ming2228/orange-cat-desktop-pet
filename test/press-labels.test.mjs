import assert from 'node:assert/strict';
import test from 'node:test';
import { nativeKeyboardLayout, nativeKeyboardTypes } from '../scripts/native-keyboard-layouts.mjs';
import { keyBubbleLabel } from '../src/press-labels.mjs';

test('the bubbles name the physical keyboard keys in English for all layouts', () => {
  const examples = {
    KeyA: 'A', Digit2: '2', Escape: 'Escape', Backspace: 'Backspace', Space: 'Space',
    MetaLeft: 'Command', MetaRight: 'Command', AltLeft: 'Option', AltRight: 'Option',
    ShiftLeft: 'Shift', ShiftRight: 'Shift', ControlLeft: 'Control', ControlRight: 'Control',
    ArrowUp: 'Arrow Up', CapsLock: 'Caps Lock', PrintScreen: 'Print Screen', PageDown: 'Page Down',
    Backquote: 'Backtick', BracketLeft: 'Left Bracket', Slash: 'Slash',
    NumpadSubtract: 'Numpad Subtract', NumpadEnter: 'Numpad Enter', Numpad9: 'Numpad 9', F19: 'F19',
  };
  for (const [code, label] of Object.entries(examples)) assert.equal(keyBubbleLabel(code), label);
  for (const type of nativeKeyboardTypes) {
    for (const { code } of nativeKeyboardLayout(type).keys) assert.match(keyBubbleLabel(code), /^[A-Za-z0-9 ]+$/);
  }
});
