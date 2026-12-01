const letters = (text) => [...text].map((letter) => ['Key' + letter, letter]);
const digits = [...'1234567890'].map((digit) => ['Digit' + digit, digit]);

const compactRows = [
  [['Escape', 'Esc'], ...digits, ['Minus', '−'], ['Equal', '='], ['Backspace', '⌫', 1.7]],
  [['Tab', '⇥', 1.4], ...letters('QWERTYUIOP'), ['BracketLeft', '['], ['BracketRight', ']'], ['Backslash', '\\', 1.3]],
  [['CapsLock', '⇪', 1.6], ...letters('ASDFGHJKL'), ['Semicolon', ';'], ['Quote', "'"], ['Enter', '↵', 2.1]],
  [['ShiftLeft', '⇧', 2], ...letters('ZXCVBNM'), ['Comma', ','], ['Period', '.'], ['Slash', '/'], ['ShiftRight', '⇧', 2.7]],
  [['ControlLeft', '⌃', 1.2], ['AltLeft', '⌥', 1.1], ['MetaLeft', '⌘', 1.3], ['Space', '', 4.4], ['MetaRight', '⌘', 1.3], ['AltRight', '⌥', 1.1], ['ControlRight', '⌃'], ['ArrowLeft', '←'], ['ArrowDown', '↓'], ['ArrowUp', '↑'], ['ArrowRight', '→']],
];

export function addRow(keys, row, start, z, unit, padding, depth) {
  let edge = start;
  for (const [code, label, width = 1, rows = 1] of row) {
    keys.push({
      code, label,
      x: (edge + width / 2) * unit,
      z: z + (rows - 1) * 0.10,
      width: width * unit - padding,
      depth: depth + (rows - 1) * 0.20,
    });
    edge += width;
  }
}

function compactLayout() {
  const keys = [];
  for (const [index, row] of compactRows.entries()) {
    const width = row.reduce((sum, [, , units = 1]) => sum + units, 0);
    addRow(keys, row, -width / 2, (index - 2) * 0.192, 0.169, 0.024, 0.160);
  }
  return { width: 2.69, depth: 1.15, keys };
}

export const mainRows = [
  [['Backquote', '\u0060'], ...digits, ['Minus', '−'], ['Equal', '='], ['Backspace', '⌫', 2]],
  [['Tab', '⇥', 1.5], ...letters('QWERTYUIOP'), ['BracketLeft', '['], ['BracketRight', ']'], ['Backslash', '\\', 1.5]],
  [['CapsLock', '⇪', 1.75], ...letters('ASDFGHJKL'), ['Semicolon', ';'], ['Quote', "'"], ['Enter', '↵', 2.25]],
  [['ShiftLeft', '⇧', 2.25], ...letters('ZXCVBNM'), ['Comma', ','], ['Period', '.'], ['Slash', '/'], ['ShiftRight', '⇧', 2.75]],
  [['ControlLeft', '⌃', 1.25], ['MetaLeft', '⌘', 1.25], ['AltLeft', '⌥', 1.25], ['Space', '', 6.25], ['AltRight', '⌥', 1.25], ['MetaRight', '⌘', 1.25], ['ContextMenu', 'Menu', 1.25], ['ControlRight', '⌃', 1.25]],
];
export const numberPad = [
  [['NumLock', 'Num'], ['NumpadDivide', '/'], ['NumpadMultiply', '×'], ['NumpadSubtract', '−']],
  [['Numpad7', '7'], ['Numpad8', '8'], ['Numpad9', '9'], ['NumpadAdd', '+', 1, 2]],
  [['Numpad4', '4'], ['Numpad5', '5'], ['Numpad6', '6']],
  [['Numpad1', '1'], ['Numpad2', '2'], ['Numpad3', '3'], ['NumpadEnter', '↵', 1, 2]],
  [['Numpad0', '0', 2], ['NumpadDecimal', '.']],
];

function fullLayout(extended) {
  const keys = [];
  const fnRow = -0.55;
  const place = (row, x, z) => addRow(keys, row, x - 11.56, z, 0.122, 0.014, 0.166);
  const functions = (first, length) => Array.from({ length }, (_, index) => {
    const name = 'F' + (first + index);
    return [name, name];
  });
  place([['Escape', 'Esc']], 0, fnRow);
  for (let group = 0; group < 3; group += 1) {
    place(functions(1 + 4 * group, 4), 1.72 + 4.46 * group, fnRow);
  }
  place([['PrintScreen', 'Prt'], ['ScrollLock', 'Scr'], ['Pause', 'Pau']], 15.42, fnRow);

  for (const [index, row] of mainRows.entries()) {
    const z = -0.30 + index * 0.20;
    place(row, 0, z);
    place(numberPad[index], 19.12, z);
  }
  place([['Insert', 'Ins'], ['Home', 'Home'], ['PageUp', 'Pg↑']], 15.42, -0.30);
  place([['Delete', 'Del'], ['End', 'End'], ['PageDown', 'Pg↓']], 15.42, -0.10);
  place([['ArrowUp', '↑']], 16.42, 0.30);
  place([['ArrowLeft', '←'], ['ArrowDown', '↓'], ['ArrowRight', '→']], 15.42, 0.50);

  if (extended) place(functions(16, 4), 19.12, fnRow);
  return { width: 2.90, depth: 1.29, keys };
}

const layouts = {
  64: compactLayout(),
  104: fullLayout(false),
  108: fullLayout(true),
};

export function keyboardLayout(type) {
  return layouts[type] ?? layouts[64];
}
