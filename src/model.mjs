import * as THREE from 'three';
import { RoundedBoxGeometry } from 'three/addons/geometries/RoundedBoxGeometry.js';
import { keyboardLayout } from './keyboard-layouts.mjs';
import { makeMouseModel } from './mouse-model.mjs';

export { makeArm } from './cat-arms.mjs';
export { makeCat } from './cat-model.mjs';

const material = (color, roughness = 0.78) => new THREE.MeshStandardMaterial({ color, roughness });
const lilac = material(0xa78fc4);
const keyPlate = material(0x635178);
const keyColor = material(0xd9cae9);
const specialKey = material(0xe59c65);
export const deskSurfaceY = 0.42;

function box(parent, surface, x, y, z, width, height, depth, radius) {
  const mesh = new THREE.Mesh(new RoundedBoxGeometry(width, height, depth, 3, radius), surface);
  mesh.position.set(x, y, z);
  parent.add(mesh);
  return mesh;
}

function woodGrain(width, depth) {
  const size = 128;
  const pixels = new Uint8Array(size * size * 4);
  for (let y = 0; y < size; y += 1) {
    for (let x = 0; x < size; x += 1) {
      const bend = 1.9 * Math.sin(x / 23 + y / 19) + 0.55 * Math.sin(x / 9);
      const grain = Math.sin(y * 0.83 + bend) + 0.45 * Math.sin(y * 1.72 - bend * 0.4);
      pixels.set([229 + 4 * grain, 192 + 5 * grain, 150 + 5 * grain, 255], (y * size + x) * 4);
    }
  }
  const texture = new THREE.DataTexture(pixels, size, size);
  texture.colorSpace = THREE.SRGBColorSpace;
  texture.repeat.set(1 / width, 1 / depth);
  texture.offset.set(0.5, 0.5);
  texture.magFilter = THREE.LinearFilter;
  texture.minFilter = THREE.LinearMipmapLinearFilter;
  texture.generateMipmaps = true;
  texture.needsUpdate = true;
  return texture;
}

export function makeDesk(parent) {
  const width = 5.02;
  const depth = 1.90;
  const bevel = 0.047;
  const thickness = 0.145;
  const x = width / 2 - bevel;
  const z = depth / 2 - bevel;
  const corner = 0.20;
  const outline = new THREE.Shape();
  outline.moveTo(-x + corner, -z);
  outline.lineTo(x - corner, -z);
  outline.quadraticCurveTo(x, -z, x, -z + corner);
  outline.lineTo(x, z - corner);
  outline.quadraticCurveTo(x, z, x - corner, z);
  outline.lineTo(-x + corner, z);
  outline.quadraticCurveTo(-x, z, -x, z - corner);
  outline.lineTo(-x, -z + corner);
  outline.quadraticCurveTo(-x, -z, -x + corner, -z);
  const geometry = new THREE.ExtrudeGeometry(outline, {
    depth: thickness - bevel * 2, bevelSize: bevel, bevelThickness: bevel, bevelSegments: 5, curveSegments: 12,
  });
  const top = new THREE.MeshStandardMaterial({ map: woodGrain(width, depth), roughness: 0.83 });
  const tabletop = new THREE.Mesh(geometry, [top, material(0xd2a371)]);
  tabletop.name = 'tabletop';
  tabletop.rotation.x = -Math.PI / 2;
  tabletop.position.set(0, deskSurfaceY - thickness + bevel, 1.02);
  parent.add(tabletop);
  return tabletop;
}

const keyLegends = new Map();

function keyLabel(text) {
  if (keyLegends.has(text)) return keyLegends.get(text);
  const canvas = document.createElement('canvas');
  const size = 256;
  canvas.width = canvas.height = size;
  const ink = canvas.getContext('2d');
  ink.fillStyle = '#2e2039';
  ink.font = '700 188px -apple-system, sans-serif';
  ink.textAlign = 'center';
  ink.textBaseline = 'middle';
  ink.fillText(text, size / 2, size / 2, size * 0.92);

  const texture = new THREE.CanvasTexture(canvas);
  texture.colorSpace = THREE.SRGBColorSpace;
  texture.anisotropy = 4;
  const legend = new THREE.MeshBasicMaterial({
    map: texture, transparent: true, depthWrite: false, toneMapped: false,
  });
  keyLegends.set(text, legend);
  return legend;
}

export function orientKeyboard(keyboard, orientation) {
  keyboard.rotation.y = orientation === 'screen' ? 0.07 : 0.07 + Math.PI;
}

export function positionDesk(keyboard, mousePad, mouseHand, keyboardType) {
  // The front-facing cat's right paw is on the left side of the scene.
  const mouseSide = mouseHand === 'left' ? 1 : -1;
  const keyboardOffset = keyboardLayout(keyboardType).width > 2.69 ? 0.91 : 0.80;
  keyboard.position.set(-keyboardOffset * mouseSide, deskSurfaceY, 1.00);
  mousePad.position.set(1.42 * mouseSide, deskSurfaceY, 1.02);
  return mouseSide;
}

export function makeKeyboard(parent, type) {
  const keyboard = new THREE.Group();
  parent.add(keyboard);
  const layout = keyboardLayout(type);
  box(keyboard, lilac, 0, 0.12, 0, layout.width, 0.24, layout.depth, 0.087);
  box(keyboard, keyPlate, 0, 0.247, 0, layout.width - 0.055, 0.030, layout.depth - 0.055, 0.015);

  const keys = new Map();
  const highlight = new Set(['KeyW', 'KeyA', 'KeyS', 'KeyD', 'Space']);
  for (const { code, label, x, z, width, depth } of layout.keys) {
    const key = new THREE.Group();
    key.position.set(x, 0.280, z);
    // Keep the top at y = 0.055 so the existing press and paw targets still match the keycap.
    box(key, highlight.has(code) ? specialKey : keyColor, 0, 0.019, 0, width, 0.072, depth, 0.014);
    if (label) {
      const labelWidth = Math.min(0.19, width * 0.84);
      const labelDepth = Math.min(0.14, depth * 0.86);
      const geometry = new THREE.PlaneGeometry(labelWidth, labelDepth);
      const legend = new THREE.Mesh(geometry, keyLabel(label));
      legend.rotation.x = -Math.PI / 2;
      legend.position.y = 0.056;
      key.add(legend);
    }
    keyboard.add(key);
    keys.set(code, key);
  }
  return { keyboard, keys };
}

export function makeMouse(parent) {
  const mousePad = new THREE.Group();
  parent.add(mousePad);
  const padHeight = 0.112;
  box(mousePad, lilac, 0, padHeight / 2, 0, 1.53, padHeight, 1.43, 0.047);
  return { mousePad, ...makeMouseModel(mousePad, padHeight) };
}
