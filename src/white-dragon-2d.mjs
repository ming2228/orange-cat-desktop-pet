import { keyboardLayout } from './keyboard-layouts.mjs';
import { keyBubbleLabel } from './press-labels.mjs';

const artUrl = new URL('./assets/white-dragon-2d.png', import.meta.url).href;
const keyboard = keyboardLayout('64');
const keys = new Map(keyboard.keys.map((key) => [key.code, key]));
const clamp = (value, low, high) => Math.min(Math.max(value, low), high);
const mix = (start, end, amount) => start + (end - start) * amount;
const still = Object.freeze({ keyboardX: 0, keyboardY: 0, mouseX: 0, mouseY: 0 });

export function paintedKey(code) {
  const key = keys.get(code);
  if (!key) return undefined;
  const column = 0.5 + key.x / keyboard.width;
  const row = (key.z + 0.384) / 0.768;
  const left = mix(578, 555, row);
  const right = mix(841, 853, row);
  return { x: mix(left, right, column), y: mix(625, 646, row), width: key.width / keyboard.width * (right - left) };
}

export function dragon2dPose(frame) {
  if (frame.protectedInput) return still;
  const key = paintedKey(frame.reach);
  return {
    keyboardX: key ? clamp((key.x - 753) * 0.19, -24, 20) : 0,
    keyboardY: frame.reach ? 4 : 0,
    mouseX: frame.mouseEngaged ? clamp(frame.mouseX ?? 0, -0.37, 0.37) * 48 : 0,
    mouseY: frame.mouseEngaged
      ? clamp(frame.mouseZ ?? 0, -0.30, 0.30) * 27 + ((frame.buttons | frame.newButtons) & 3 ? 2.7 : 0) : 0,
  };
}

function feather(value, start, fullStart, fullEnd, end) {
  const progress = clamp(Math.min((value - start) / (fullStart - start), (end - value) / (end - fullEnd)), 0, 1);
  return progress * progress * (3 - 2 * progress);
}

// The hand and the device share one painted patch. Pin the patch border
// to its original pixels so the sleeve bends without pulling the torso.
function createWarp(image, horizontal, vertical) {
  const [x, , , right] = horizontal;
  const [y, , , bottom] = vertical;
  const width = right - x + 1;
  const height = bottom - y + 1;
  const patch = document.createElement('canvas');
  patch.width = width;
  patch.height = height;
  const context = patch.getContext('2d', { willReadFrequently: true });
  context.drawImage(image, x, y, width, height, 0, 0, width, height);
  const source = context.getImageData(0, 0, width, height).data;
  const warped = context.createImageData(width, height);
  const weights = new Float32Array(width * height);
  for (let row = 0; row < height; row += 1) {
    for (let column = 0; column < width; column += 1) {
      weights[row * width + column] = feather(x + column, ...horizontal) * feather(y + row, ...vertical);
    }
  }
  let previousX = Infinity;
  let previousY = Infinity;
  return (destination, dx, dy) => {
    if (Math.abs(dx) < 0.1 && Math.abs(dy) < 0.1) return;
    if (Math.abs(previousX - dx) >= 0.15 || Math.abs(previousY - dy) >= 0.15) {
      for (let row = 0; row < height; row += 1) {
        for (let column = 0; column < width; column += 1) {
          const index = row * width + column;
          const weight = weights[index];
          const sourceX = clamp(column - dx * weight, 0, width - 1);
          const sourceY = clamp(row - dy * weight, 0, height - 1);
          const left = Math.floor(sourceX);
          const top = Math.floor(sourceY);
          const right = Math.min(left + 1, width - 1);
          const bottom = Math.min(top + 1, height - 1);
          const first = (top * width + left) * 4;
          const next = (bottom * width + left) * 4;
          const fx = sourceX - left;
          const fy = sourceY - top;
          const offset = (right - left) * 4;
          for (let channel = 0; channel < 4; channel += 1) {
            const upper = mix(source[first + channel], source[first + offset + channel], fx);
            const lower = mix(source[next + channel], source[next + offset + channel], fx);
            warped.data[index * 4 + channel] = mix(upper, lower, fy);
          }
        }
      }
      context.putImageData(warped, 0, 0);
      previousX = dx;
      previousY = dy;
    }
    destination.drawImage(patch, x, y);
  };
}

function showBubble(context, { code, born }, time) {
  const age = time - born;
  const point = paintedKey(code) ?? { x: 702, y: 628 };
  const label = keyBubbleLabel(code);
  context.save();
  context.globalAlpha = clamp(Math.min(age / 0.07, (0.65 - age) / 0.24), 0, 1);
  context.font = '600 26px system-ui, sans-serif';
  context.textAlign = 'center';
  context.textBaseline = 'middle';
  const width = context.measureText(label).width + 29;
  const y = point.y - 58 - age * 42;
  context.fillStyle = '#fffaff';
  context.strokeStyle = '#b8a3c9';
  context.lineWidth = 1.5;
  context.beginPath();
  context.roundRect(point.x - width / 2, y - 18, width, 36, 13);
  context.fill();
  context.stroke();
  context.fillStyle = '#593b70';
  context.fillText(label, point.x, y);
  context.restore();
}

export async function createWhiteDragon2D(container) {
  const image = new Image();
  image.src = artUrl;
  await image.decode();
  const canvas = document.createElement('canvas');
  canvas.width = image.naturalWidth;
  canvas.height = image.naturalHeight + 20;
  canvas.setAttribute('role', 'img');
  canvas.setAttribute('aria-label', '白龙娘坐在矮台面前操作键盘和鼠标');
  const context = canvas.getContext('2d');
  if (!context) throw new Error('Canvas 2D is unavailable');
  container.append(canvas);
  const warpMouse = createWarp(image, [347, 405, 487, 592], [526, 576, 653, 690]);
  const warpKeyboard = createWarp(image, [653, 708, 823, 923], [530, 580, 627, 647]);
  const displacement = { ...still };
  const reducedMotion = window.matchMedia('(prefers-reduced-motion: reduce)');
  let bubbles = [];

  return {
    render(frame, time, dt) {
      const target = dragon2dPose(frame);
      const ease = 1 - Math.exp(-23 * dt);
      for (const axis of Object.keys(still)) displacement[axis] = mix(displacement[axis], target[axis], ease);
      if (frame.protectedInput) {
        Object.assign(displacement, still);
        bubbles = [];
      } else {
        bubbles = bubbles.filter(({ born }) => time - born < 0.65);
        for (const code of frame.newKeys ?? []) bubbles.push({ code, born: time });
        bubbles = bubbles.slice(-3);
      }
      context.clearRect(0, 0, canvas.width, canvas.height);
      context.save();
      context.translate(0, 10 + (reducedMotion.matches ? 0 : Math.sin(time * 2.1) * 2));
      context.drawImage(image, 0, 0);
      warpMouse(context, displacement.mouseX, displacement.mouseY);
      warpKeyboard(context, displacement.keyboardX, displacement.keyboardY);

      for (const code of frame.keys ?? []) {
        const spot = paintedKey(code);
        if (!spot || frame.protectedInput) continue;
        const depth = 5;
        context.fillStyle = '#f7ddff9c';
        context.beginPath();
        context.roundRect(spot.x - spot.width * 0.49, spot.y - depth / 2, spot.width * 0.98, depth, 2);
        context.fill();
      }
      for (const bubble of bubbles) showBubble(context, bubble, time);
      context.restore();
    },
  };
}
