export function browserInput() {
  const keys = new Set();
  const keyPresses = new Set();
  let dx = 0;
  let dy = 0;
  let buttons = 0;
  let buttonPresses = 0;
  const virtualCodes = { F13: 'PrintScreen', F14: 'ScrollLock', F15: 'Pause' };
  window.addEventListener('keydown', (event) => {
    const key = virtualCodes[event.code] ?? event.code;
    if (!keys.has(key)) keyPresses.add(key);
    keys.add(key);
  });
  window.addEventListener('keyup', (event) => keys.delete(virtualCodes[event.code] ?? event.code));
  window.addEventListener('blur', () => {
    keys.clear();
    keyPresses.clear();
    buttons = 0;
    buttonPresses = 0;
  });
  for (const type of ['pointerdown', 'pointerup', 'pointermove']) {
    window.addEventListener(type, (event) => {
      const nextButtons = event.buttons & 7;
      buttonPresses |= nextButtons & ~buttons;
      buttons = nextButtons;
      if (type === 'pointermove') {
        dx += event.movementX;
        dy += event.movementY;
      }
    });
  }
  return () => {
    const sample = {
      keys: [...new Set([...keyPresses, ...keys])], keyPresses: [...keyPresses], dx, dy, buttons, buttonPresses,
    };
    keyPresses.clear();
    dx = 0;
    dy = 0;
    buttonPresses = 0;
    return sample;
  };
}

const demoKeys = ['KeyW', 'KeyA', 'KeyS', 'KeyD'];
const emptyKeys = Object.freeze([]);

export function createModelPreviewFrame() {
  let previousMode;
  let started = 0;
  let previousKey = null;
  return (mode, time, hand) => {
    if (mode !== previousMode) {
      previousMode = mode;
      previousKey = null;
      started = time;
    }
    const elapsed = Math.max(0, time - started);
    const beat = elapsed / 0.6;
    const key = mode === 'keyboard' && beat % 1 < 0.52
      ? demoKeys[Math.floor(beat) % demoKeys.length]
      : null;
    const mouseEngaged = mode === 'mouse';
    const frame = {
      keys: key ? [key] : emptyKeys,
      newKeys: key && key !== previousKey ? [key] : emptyKeys,
      reach: key,
      buttons: 0,
      newButtons: 0,
      mouseX: mouseEngaged ? (hand === 'left' ? -1 : 1) * Math.sin(elapsed * 2.4) * 0.29 : 0,
      mouseZ: mouseEngaged ? Math.sin(elapsed * 3.1) * 0.21 : 0,
      mouseEngaged,
      protectedInput: false,
    };
    previousKey = key;
    return frame;
  };
}

