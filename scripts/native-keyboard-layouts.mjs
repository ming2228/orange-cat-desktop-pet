import { addRow, keyboardLayout, mainRows, numberPad } from '../src/keyboard-layouts.mjs';

const functions = Array.from({ length: 12 }, (_, index) => {
  const name = 'F' + (index + 1);
  return [name, name];
});
const arrows = [['ArrowLeft', '←'], ['ArrowDown', '↓'], ['ArrowRight', '→']];
const rowWidth = row => row.reduce((width, [, , keyWidth = 1]) => width + keyWidth, 0);

function compact(type) {
  const mac = type === 'mac';
  const full = type === '100';
  const unit = mac ? 0.160 : full ? 0.137 : 0.155;
  const widthUnits = mac ? 15 : full ? 20.25 : 16.45;
  const keys = [];
  const place = (row, x, z, depth = 0.153) => addRow(keys, row, x - widthUnits / 2, z, unit, 0.018, depth);
  const navigation = [['Delete', 'Del'], ['Home', 'Home'], ['PageUp', 'Pg↑'], ['PageDown', 'Pg↓'], ['End', 'End']];
  if (mac) {
    place([['Escape', 'Esc', 1.15], ...functions.map(([code, label]) => [code, label, 1.155])], 0, -0.52);
    mainRows.slice(0, 4).forEach((row, index) => place(row, 0, -0.32 + index * 0.20));
    place([['Fn', 'fn'], ['ControlLeft', '⌃'], ['AltLeft', '⌥'], ['MetaLeft', '⌘', 1.4],
      ['Space', '', 5.2], ['MetaRight', '⌘', 1.4], ['AltRight', '⌥']], 0, 0.48);
    place([arrows[0]], 12, 0.48);
    place([['ArrowUp', '↑']], 13, 0.435, 0.075);
    place([arrows[1]], 13, 0.525, 0.075);
    place([arrows[2]], 14, 0.48);
  } else {
    place([['Escape', 'Esc'], ...functions], 0, -0.54);
    place([['Insert', 'Ins']], 13.95, -0.54);
    const rows = mainRows.slice(0, 3).map(row => [...row]);
    rows.push([...mainRows[3].slice(0, -1), ['ShiftRight', '⇧', 1.75], ['ArrowUp', '↑']]);
    rows.push([['ControlLeft', '⌃', 1.25], ['MetaLeft', '⌘', 1.25], ['AltLeft', '⌥', 1.25],
      ['Space', '', 6.25], ['AltRight', '⌥'], ['Fn', 'fn'], ['ControlRight', '⌃'], ...arrows]);
    if (full) {
      place([navigation[0], navigation[1], navigation[2], navigation[3], navigation[4]], 14.95, -0.54);
    } else {
      place([['PrintScreen', 'Prt']], 12.95, -0.54);
      place([navigation[0]], 15.15, -0.54);
    }
    rows.forEach((row, index) => {
      const z = -0.29 + index * 0.20;
      place(row, 0, z);
      if (full) {
        const padRow = index === 4 ? [['Numpad0', '0'], ['NumpadDecimal', '.']] : numberPad[index];
        place(padRow, 16.25, z);
      } else if (index < 4) {
        place([navigation[index + 1]], Math.max(15.15, rowWidth(row) + 0.15), z);
      }
    });
  }
  return { width: widthUnits * unit + 0.10, depth: 1.29, keys, lowProfile: mac };
}

function tenkeyless() {
  const original = keyboardLayout('104');
  const keys = original.keys.filter(key => key.code !== 'NumLock' && !key.code.startsWith('Numpad'));
  const left = Math.min(...keys.map(key => key.x - key.width / 2));
  const right = Math.max(...keys.map(key => key.x + key.width / 2));
  const zoom = 1.15;
  return { width: (right - left) * zoom + 0.10, depth: original.depth, keys: keys.map(key => ({
    ...key, x: (key.x - (left + right) / 2) * zoom, width: key.width * zoom,
  })) };
}

export const nativeKeyboardTypes = ['64', 'mac', '84', '87', '100', '104', '108'];

export function nativeKeyboardLayout(type) {
  if (type === '87') return tenkeyless();
  if (['mac', '84', '100'].includes(type)) return compact(type);
  return keyboardLayout(type);
}
