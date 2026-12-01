import { mkdir, writeFile } from 'node:fs/promises';
import { crc32, deflateSync } from 'node:zlib';
import * as THREE from 'three';

export const tiles = Object.freeze({
  head: 1, stripes: 2, torso: 3, bib: 4, rightEar: 5, leftEar: 6,
  rightArm: 7, leftArm: 8, paws: 9, tail: 10, whiskers: 11, freckles: 12,
});

const grid = 4;
const tileSize = 128;
const gutter = 4;

const furColors = new Map([
  [0xe17d36, 'coat'], [0xad512a, 'stripe'], [0xffe6c4, 'bib'], [0xffd8aa, 'bib'],
  [0xffe7c8, 'whiskers'], [0xd29976, 'freckles'], [0xca9378, 'freckles'],
]);

export function furTile(part, material) {
  switch (part) {
    case 'arm0': return tiles.rightArm;
    case 'arm1': return tiles.leftArm;
    case 'tail': return tiles.tail;
    case 'head':
    case 'body':
    case 'right ear':
    case 'left ear':
    case 'paw0':
    case 'paw1':
      break;
    default: return 0;
  }
  const tone = furColors.get(material.color.getHex());
  if (tone === 'coat') {
    return { head: tiles.head, body: tiles.torso, 'right ear': tiles.rightEar, 'left ear': tiles.leftEar }[part] ?? 0;
  }
  if (tone === 'bib' && part.startsWith('paw')) return tiles.paws;
  return tiles[tone === 'stripe' ? 'stripes' : tone] ?? 0;
}

export function atlasUV(tile, point) {
  let x = 0.5;
  let y = 0.5;
  if (tile === tiles.head || tile === tiles.stripes) {
    x = point.x / 1.90 + 0.5;
    y = 0.5 - point.y / 1.65;
  } else if (tile === tiles.torso) {
    x = point.x / 1.7 + 0.5;
    y = 1 - point.y / 1.99;
  }
  const toCell = value => (gutter + THREE.MathUtils.clamp(value, 0, 1) * (tileSize - 2 * gutter)) / tileSize;
  const offset = tile - 1;
  return [(offset % grid + toCell(x)) / grid, (Math.floor(offset / grid) + toCell(y)) / grid];
}

const palette = {
  black: { coat: 0x302d37, stripe: 0x27242e, bib: 0x37343d, paw: 0x32303a, whisker: 0x8b828b, freckle: 0x68606a },
  white: { coat: 0xf6f3ef, stripe: 0xebe5df, bib: 0xfffcf8, paw: 0xfaf7f3, whisker: 0xd9cec6, freckle: 0xd1b4a4 },
  calico: { coat: 0xf6f0e8, bib: 0xfff8ec, paw: 0xfff8ec, whisker: 0xdbc8ba, freckle: 0xd2a491 },
};
const calicoOrange = 0xe89855;
const calicoBlack = 0x322c33;
const warmShade = 0xae5b36;
const { smoothstep } = THREE.MathUtils;

function spot(x, y, centerX, centerY, width, height, phase) {
  const angle = Math.atan2((y - centerY) / height, (x - centerX) / width);
  const edge = 1 + 0.085 * Math.sin(angle * 3 + phase) + 0.048 * Math.sin(angle * 5 - phase);
  const radius = Math.hypot((x - centerX) / width, (y - centerY) / height) / edge;
  return 1 - smoothstep(radius, 0.965, 1.035);
}

function paint(target, skin, tile, x, y, tint) {
  const base = palette[skin];
  if (tile === tiles.bib) return target.setHex(base.bib);
  if (tile === tiles.paws) return target.setHex(base.paw);
  if (tile === tiles.whiskers) return target.setHex(base.whisker);
  if (tile === tiles.freckles) return target.setHex(base.freckle);
  if (skin !== 'calico') {
    if (tile === tiles.stripes) return target.setHex(base.stripe);
    target.setHex(base.coat);
    if (tile === tiles.rightArm || tile === tiles.leftArm) {
      return target.lerp(tint.setHex(base.paw), smoothstep(x, 0.54, 0.87));
    }
    if (tile === tiles.tail) {
      const band = 0.16 + 0.16 * (1 + Math.sin(x * 30));
      target.lerp(tint.setHex(base.stripe), band);
      return target.lerp(tint.setHex(base.paw), smoothstep(x, 0.86, 0.97));
    }
    return target;
  }

  target.setHex(base.coat);
  if (tile === tiles.head || tile === tiles.stripes) {
    const dark = spot(x, y, 0.17, 0.25, 0.29, 0.36, 0.9);
    const orange = spot(x, y, 0.82, 0.22, 0.25, 0.38, 2.1);
    target.lerp(tint.setHex(calicoOrange), orange).lerp(tint.setHex(calicoBlack), dark);
    if (tile === tiles.stripes) target.lerp(tint.setHex(warmShade), orange * 0.25);
  } else if (tile === tiles.torso) {
    target.lerp(tint.setHex(calicoOrange), spot(x, y, 0.86, 0.36, 0.31, 0.26, 0.2));
    target.lerp(tint.setHex(calicoBlack), spot(x, y, 0.17, 0.65, 0.27, 0.25, 1.3));
  } else if (tile === tiles.rightEar || tile === tiles.leftEar) {
    target.setHex(tile === tiles.rightEar ? calicoBlack : calicoOrange);
  } else if (tile === tiles.rightArm || tile === tiles.leftArm) {
    const dark = tile === tiles.rightArm;
    target.lerp(tint.setHex(dark ? calicoBlack : calicoOrange), 1 - smoothstep(x, dark ? 0.34 : 0.52, dark ? 0.48 : 0.67));
    target.lerp(tint.setHex(base.paw), smoothstep(x, 0.70, 0.94));
  } else if (tile === tiles.tail) {
    target.lerp(tint.setHex(calicoBlack), 1 - smoothstep(x, 0.25, 0.33));
    target.lerp(tint.setHex(calicoOrange), smoothstep(x, 0.22, 0.33) * (1 - smoothstep(x, 0.62, 0.69)));
    target.lerp(tint.setHex(calicoBlack), smoothstep(x, 0.59, 0.66) * (1 - smoothstep(x, 0.83, 0.91)));
  }
  return target;
}

function chunk(type, bytes) {
  const name = Buffer.from(type, 'ascii');
  const content = Buffer.concat([name, bytes]);
  const header = Buffer.alloc(4);
  const checksum = Buffer.alloc(4);
  header.writeUInt32BE(bytes.length);
  checksum.writeUInt32BE(crc32(content));
  return Buffer.concat([header, content, checksum]);
}

function makeTexture(skin) {
  const size = grid * tileSize;
  const rows = Buffer.alloc(size * (1 + size * 3));
  const color = new THREE.Color();
  const tint = new THREE.Color();
  for (let y = 0; y < size; y++) {
    let offset = y * (1 + size * 3) + 1;
    for (let x = 0; x < size; x++) {
      const tile = Math.floor(y / tileSize) * grid + Math.floor(x / tileSize) + 1;
      const unit = value => THREE.MathUtils.clamp((value % tileSize - gutter) / (tileSize - 2 * gutter), 0, 1);
      paint(color, skin, tile, unit(x), unit(y), tint).convertLinearToSRGB();
      for (const channel of color) rows[offset++] = Math.round(channel * 255);
    }
  }
  const header = Buffer.alloc(13);
  header.writeUInt32BE(size, 0);
  header.writeUInt32BE(size, 4);
  header[8] = 8;
  header[9] = 2;
  return Buffer.concat([
    Buffer.from([137, 80, 78, 71, 13, 10, 26, 10]), chunk('IHDR', header),
    chunk('sRGB', Buffer.from([0])), chunk('IDAT', deflateSync(rows)), chunk('IEND', Buffer.alloc(0)),
  ]);
}

export async function exportAppearance(destination) {
  const assets = new URL('appearance/', destination);
  await mkdir(assets, { recursive: true });
  const skins = [
    { id: 'orange', name: '橘猫' },
    { id: 'black', name: '黑猫', texture: 'black.png' },
    { id: 'white', name: '白猫', texture: 'white.png' },
    { id: 'calico', name: '三花猫', texture: 'calico.png' },
  ];
  for (const { id, texture } of skins) {
    if (texture) await writeFile(new URL(texture, assets), makeTexture(id));
  }
  const manifest = {
    model: 'orange-cat', defaultSkin: 'orange', skins,
    components: [
      { id: 'headphones', name: '无麦耳机', parts: ['headphones'], exclusiveGroup: 'headphones', defaultVisible: false },
      { id: 'headset', name: '有麦耳机', parts: ['headphones', 'headphones-boom'], exclusiveGroup: 'headphones', defaultVisible: false },
    ],
  };
  await writeFile(new URL('appearance.json', assets), JSON.stringify(manifest, null, 2) + '\n');
}

export function makeSpeakingMouth(head) {
  // Keep the original smile meshes and their draw order for the resting pose.
  const lips = head.children.filter(mesh => mesh.geometry?.type === 'TubeGeometry'
    && mesh.material.color.getHex() === 0x402623 && mesh.geometry.parameters.path.points.length === 4);
  if (lips.length !== 2) throw new Error('Could not locate the two resting smile meshes');
  for (const lip of lips) lip.userData.restingMouth = true;

  const group = new THREE.Group();
  group.position.set(0, -0.258, 0.755);
  head.add(group);
  const add = (shape, color, depth) => {
    const mesh = new THREE.Mesh(new THREE.ShapeGeometry(shape, 14), new THREE.MeshStandardMaterial({
      color, roughness: 0.76,
    }));
    mesh.position.z = depth;
    group.add(mesh);
  };

  const mouth = new THREE.Shape();
  mouth.moveTo(0, 0.002);
  mouth.bezierCurveTo(0.068, -0.026, 0.150, -0.025, 0.145, -0.054);
  mouth.bezierCurveTo(0.140, -0.101, 0.088, -0.154, 0, -0.157);
  mouth.bezierCurveTo(-0.088, -0.154, -0.140, -0.101, -0.145, -0.054);
  mouth.bezierCurveTo(-0.150, -0.025, -0.068, -0.026, 0, 0.002);
  add(mouth, 0x321c23, 0);

  const tongue = new THREE.Shape();
  tongue.moveTo(-0.066, -0.125);
  tongue.bezierCurveTo(-0.045, -0.091, -0.011, -0.093, 0, -0.101);
  tongue.bezierCurveTo(0.011, -0.093, 0.045, -0.091, 0.066, -0.125);
  tongue.bezierCurveTo(0.051, -0.142, -0.051, -0.142, -0.066, -0.125);
  add(tongue, 0xce817d, 0.003);
  return group;
}

export function makeHeadphones(head) {
  const group = new THREE.Group();
  const noteAnchors = [];
  head.add(group);
  const paint = (color, roughness = 0.69) => new THREE.MeshStandardMaterial({ color, roughness });
  const shell = paint(0x373243);
  const fabric = paint(0x211e2b, 0.86);
  const panel = paint(0x70668b, 0.53);
  const trim = paint(0xc5a68a, 0.49);
  const arc = [
    [-0.862, 0.498, -0.081], [-0.804, 0.650, -0.236], [-0.593, 0.765, -0.295],
    [-0.301, 0.858, -0.301], [0, 0.891, -0.278], [0.301, 0.858, -0.301],
    [0.593, 0.765, -0.295], [0.804, 0.650, -0.236], [0.862, 0.498, -0.081],
  ];
  band(group, arc, shell, 0.031, 0.073);
  band(group, arc.slice(2, -2).map(([x, y, z]) => [x, y - 0.030, z]), fabric, 0.023, 0.058);

  for (const side of [-1, 1]) {
    const earcup = new THREE.Group();
    earcup.position.set(0.794 * side, 0.337, 0.052);
    earcup.rotation.y = -0.25 * side;
    earcup.rotation.z = 0.19 * side;
    group.add(earcup);
    earcup.updateMatrix();
    noteAnchors.push(new THREE.Vector3(side * 0.24, 0.035, 0.045).applyMatrix4(earcup.matrix).toArray());
    const cap = (x, y, z, width, height, depth, material) =>
      ellipsoid(earcup, material, [side * x, y, z], [width, height, depth]);
    cap(0, 0, 0, 0.148, 0.257, 0.214, fabric);
    cap(0.092, 0, 0, 0.106, 0.241, 0.198, shell);
    cap(0.161, 0, 0, 0.060, 0.180, 0.152, trim);
    cap(0.190, 0, 0, 0.050, 0.166, 0.137, panel);
    cap(0.231, 0, 0.005, 0.013, 0.035, 0.029, trim);
    cap(0.115, 0.160, -0.046, 0.070, 0.072, 0.065, shell);
    band(group, [
      [0.831 * side, 0.556, -0.153], [0.872 * side, 0.501, -0.078], [0.890 * side, 0.465, 0.023],
    ], trim, 0.022, 0.027);
  }
  return { group, noteAnchors };
}

export function makeMicrophoneBoom(head) {
  const group = new THREE.Group();
  head.add(group);
  const shell = new THREE.MeshStandardMaterial({ color: 0x4f465c, roughness: 0.68 });
  const cushion = new THREE.MeshStandardMaterial({ color: 0x24212e, roughness: 0.88 });
  const rim = new THREE.MeshStandardMaterial({ color: 0xd8ad86, roughness: 0.56 });
  ellipsoid(group, rim, [0.982, 0.252, 0.192], [0.049, 0.049, 0.043]);
  band(group, [[0.992, 0.245, 0.202], [1.007, 0.126, 0.392], [0.941, -0.036, 0.607],
    [0.775, -0.176, 0.782], [0.577, -0.252, 0.859], [0.446, -0.276, 0.897]], shell, 0.026, 0.026);
  // A light collar separates the boom from the foam grille near the mouth.
  ellipsoid(group, rim, [0.480, -0.269, 0.892], [0.035, 0.036, 0.035]);
  ellipsoid(group, cushion, [0.397, -0.281, 0.906], [0.091, 0.042, 0.048]);
  return group;
}

const accessorySphere = new THREE.SphereGeometry(1, 32, 22);

function ellipsoid(parent, material, position, scale) {
  const mesh = new THREE.Mesh(accessorySphere, material);
  mesh.position.set(...position);
  mesh.scale.set(...scale);
  parent.add(mesh);
}

function band(parent, coords, material, width, depth) {
  const path = new THREE.CatmullRomCurve3(coords.map(point => new THREE.Vector3(...point)));
  const rings = 40;
  const sides = 14;
  const geometry = new THREE.TubeGeometry(path, rings, 1, sides, false);
  const positions = geometry.attributes.position;
  for (let ring = 0; ring <= rings; ring++) {
    const center = path.getPointAt(ring / rings);
    for (let side = 0; side <= sides; side++) {
      const i = ring * (sides + 1) + side;
      positions.setXYZ(i, center.x + (positions.getX(i) - center.x) * width,
        center.y + (positions.getY(i) - center.y) * width, center.z + (positions.getZ(i) - center.z) * depth);
    }
  }
  geometry.computeVertexNormals();
  parent.add(new THREE.Mesh(geometry, material));
}
