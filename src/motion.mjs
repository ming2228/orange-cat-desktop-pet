export const restingInput = Object.freeze({ keys: Object.freeze([]), dx: 0, dy: 0, buttons: 0 });

const clamp = (value, limit) => Math.min(limit, Math.max(-limit, value));

export function createPetMotion() {
  let targetX = 0;
  let targetZ = 0;
  let mouseX = 0;
  let mouseZ = 0;
  let sinceMovement = 0;
  let mouseEngaged = false;
  let previousKeys = new Set();
  let previousButtons = 0;

  return {
    update({ keys, keyPresses, dx, dy, buttons, buttonPresses = 0, protectedInput }, seconds, mouseHand) {
      if (protectedInput) {
        targetX = targetZ = mouseX = mouseZ = sinceMovement = 0;
        mouseEngaged = false;
        previousKeys.clear();
        previousButtons = 0;
        return {
          keys: restingInput.keys, newKeys: restingInput.keys, reach: null, mouseX, mouseZ,
          buttons: 0, newButtons: 0, mouseEngaged, protectedInput: true,
        };
      }
      const newKeys = keyPresses ?? keys.filter((key) => !previousKeys.has(key));
      const newButtons = (buttons & ~previousButtons) | buttonPresses;
      previousKeys = new Set(keys);
      previousButtons = buttons;
      const dt = Math.min(seconds, 0.05);
      const moved = dx !== 0 || dy !== 0;
      sinceMovement = moved || newButtons ? 0 : sinceMovement + dt;
      if (moved || buttons || newButtons) mouseEngaged = true;
      const returning = sinceMovement > 0.65 && buttons === 0;
      if (moved) {
        // The cat faces the viewer, so its desk axes are rotated 180 degrees.
        targetX = clamp(targetX - dx * 0.008, 0.37);
        targetZ = clamp(targetZ - dy * 0.008, 0.30);
      } else if (returning) {
        const returnRate = Math.exp(-4 * dt);
        targetX *= returnRate;
        targetZ *= returnRate;
      }
      const follow = 1 - Math.exp(-29 * dt);
      mouseX += (targetX - mouseX) * follow;
      mouseZ += (targetZ - mouseZ) * follow;
      if (returning && Math.hypot(mouseX, mouseZ) <= 0.015) {
        targetX = targetZ = mouseX = mouseZ = 0;
        mouseEngaged = false;
      }
      const horizontalOffset = mouseHand === 'left' ? -mouseX : mouseX;
      return {
        mouseX: horizontalOffset, mouseZ, buttons, keys, reach: keys.at(-1) ?? null,
        newKeys, newButtons, mouseEngaged, protectedInput: false,
      };
    },
  };
}
