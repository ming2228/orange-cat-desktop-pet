const keyNames = new Map([
  ['AltLeft', 'Option'],
  ['AltRight', 'Option'],
  ['MetaLeft', 'Command'],
  ['MetaRight', 'Command'],
  ['ControlLeft', 'Control'],
  ['ControlRight', 'Control'],
  ['ShiftLeft', 'Shift'],
  ['ShiftRight', 'Shift'],
  ['BracketLeft', 'Left Bracket'],
  ['BracketRight', 'Right Bracket'],
  ['Backquote', 'Backtick'],
  ['IntlBackslash', 'International Backslash'],
  ['IntlRo', 'Ro'],
  ['IntlYen', 'Yen'],
]);

export function keyBubbleLabel(code) {
  const character = /^(?:Key([A-Z])|Digit([0-9]))$/.exec(code);
  if (character) return character[1] ?? character[2];
  return keyNames.get(code)
    ?? (code.replace(/([a-z])([A-Z0-9])/g, '$1 $2').replace(/[^A-Za-z0-9 ]/g, '').trim() || 'Unknown Key');
}
