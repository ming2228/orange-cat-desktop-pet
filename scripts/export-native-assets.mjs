import { mkdir, writeFile } from 'node:fs/promises';
import * as THREE from 'three';
import { getDFGLUT } from 'three/src/renderers/shaders/DFGLUTData.js';
import { deskSurfaceY, makeArm, makeCat, makeDesk, makeKeyboard, makeMouse } from '../src/model.mjs';
import { keyBubbleLabel } from '../src/press-labels.mjs';
import { nativeKeyboardLayout, nativeKeyboardTypes } from './native-keyboard-layouts.mjs';
import { atlasUV, exportAppearance, furTile, makeHeadphones, makeMicrophoneBoom, makeSpeakingMouth } from './native-cat-appearance.mjs';

const destination = new URL('../assets/orange-cat/', import.meta.url);
const armRingSize = 18;
const armRingCount = 24;
const vertexFields = 13;
const shadowPlanes = {
  stage: [0, -0.48, 3.2, 2.35],
  workstation: [0.08, 0.90, 5.5, 2.4],
  keyboard: [0.006, 0, 3.04, 1.43],
  'mouse pad': [0.006, 0, 1.73, 1.62],
};

class SceneExport {
  parts = [];
  labels = [];
  vertices = [];
  indices = [];
  transparent = [];
  registered = new Set();

  add(node, name, parent = null, { deforms = 0, label, bubble, component = false } = {}) {
    this.registered.add(node);
    node.updateWorldMatrix(true, false);
    this.parts.push({ node, name, parent, matrix: node.matrix.toArray(), deforms, label, bubble, component,
      mirrored: node.matrixWorld.determinant() < 0 });
  }

  appendMesh(mesh, matrix, part, materialIndex) {
    const { geometry } = mesh;
    const { position, normal, color, uv } = geometry.attributes;
    const normalMatrix = new THREE.Matrix3().getNormalMatrix(matrix);
    const group = Array.isArray(mesh.material) ? geometry.groups[materialIndex] : null;
    const material = group ? mesh.material[group.materialIndex] : mesh.material;
    const isLegend = Boolean(part.label && material.isMeshBasicMaterial);
    const isWood = material.map?.isDataTexture;
    const style = isLegend ? 1 : isWood ? 2 : mesh.userData.restingMouth ? 9
      : part.deforms || (material.isMeshBasicMaterial ? 6 : 0);
    const skin = furTile(part.name, material);
    const materialBits = style | Math.round((material.roughness ?? 1) * 10_000) << 8 | skin << 24;
    const tint = material.color;
    const mapping = geometry.index ? null : new Map();
    const indices = [];
    const base = this.vertices.length / vertexFields;
    if (style === 5) {
      this.tailVertexStart = base;
      this.tailNormals = geometry.morphAttributes.normal.flatMap(attribute => [...attribute.array]);
    }
    const point = new THREE.Vector3();
    const direction = new THREE.Vector3();
    const labelIndex = isLegend ? this.labels.indexOf(part.label) : 0;
    const first = group && !geometry.index ? group.start : 0;
    const limit = group && !geometry.index ? group.start + group.count : position.count;

    for (let i = first; i < limit; i++) {
      point.fromBufferAttribute(position, i).applyMatrix4(matrix);
      direction.fromBufferAttribute(normal, i).applyNormalMatrix(normalMatrix);
      let u = uv?.getX(i) ?? 0;
      let v = uv?.getY(i) ?? 0;
      if (isLegend) {
        u = (labelIndex % 16 + u) / 16;
        v = (Math.floor(labelIndex / 16) + 1 - v) / Math.ceil(this.labels.length / 16);
      } else if (isWood) {
        u = u * material.map.repeat.x + material.map.offset.x;
        v = v * material.map.repeat.y + material.map.offset.y;
      } else if (style === 3 || style === 4) {
        u = Math.floor(i / armRingSize) / armRingCount;
        v = (i % armRingSize) * 2 * Math.PI / armRingSize;
      } else if (skin && style !== 5) {
        [u, v] = atlasUV(skin, point);
      }
      const vertex = [...point, ...direction,
        tint.r * (color?.getX(i) ?? 1), tint.g * (color?.getY(i) ?? 1),
        tint.b * (color?.getZ(i) ?? 1), u, v, part.id, materialBits];
      if (mapping) {
        const key = vertex.slice(0, 11).map(value => Math.round(value * 1e5)).join(',');
        const existing = mapping.get(key);
        if (existing !== undefined) {
          indices.push(existing);
          continue;
        }
        const index = this.vertices.length / vertexFields;
        mapping.set(key, index);
        indices.push(index);
      }
      this.vertices.push(...vertex);
    }

    const indexStart = geometry.index ? group?.start ?? 0 : first;
    const indexCount = group?.count ?? geometry.index?.count ?? position.count;
    const target = style === 1 || style === 7 ? this.transparent : this.indices;
    const reverse = part.mirrored !== (matrix.determinant() < 0);
    const at = i => geometry.index ? base + geometry.index.getX(i) : indices[i - first];
    for (let i = indexStart; i < indexStart + indexCount; i += 3) {
      target.push(at(i), at(i + (reverse ? 2 : 1)), at(i + (reverse ? 1 : 2)));
    }
  }

  async save(name, metadata = {}) {
    this.labels = [...new Set(this.parts.flatMap(part => part.label ? [part.label] : []))];
    let baseOpaqueIndexCount;
    let characterStart, characterEnd;
    for (const [id, part] of this.parts.entries()) {
      part.id = id;
      const visit = (node, matrix) => {
        if (node.isMesh) {
          const count = Array.isArray(node.material) ? node.geometry.groups.length : 1;
          for (let i = 0; i < count; i++) this.appendMesh(node, matrix, part, i);
        }
        for (const child of node.children) {
          if (this.registered.has(child)) continue;
          child.updateMatrix();
          visit(child, matrix.clone().multiply(child.matrix));
        }
      };
      const begin = this.indices.length;
      if (part.name === 'body') characterStart = begin;
      if (part.name === 'mouse pad' && characterStart !== undefined) characterEnd = begin;
      const transparentCount = this.transparent.length;
      visit(part.node, new THREE.Matrix4());
      if (part.component) {
        if (transparentCount !== this.transparent.length || begin === this.indices.length) {
          throw new Error('Appearance component must contain opaque geometry: ' + part.name);
        }
        baseOpaqueIndexCount ??= begin;
        part.componentRange = { start: begin, count: this.indices.length - begin };
      } else if (baseOpaqueIndexCount !== undefined && this.indices.length !== begin) {
        throw new Error('Appearance components must come after the base scene');
      }
    }

    const vertexCount = this.vertices.length / vertexFields;
    const indexCount = this.indices.length + this.transparent.length;
    const data = Buffer.allocUnsafe(vertexCount * 52 + indexCount * 4);
    let offset = 0;
    for (const [i, value] of this.vertices.entries()) {
      offset = i % vertexFields >= 11 ? data.writeUInt32LE(value, offset) : data.writeFloatLE(value, offset);
    }
    for (const index of this.indices) offset = data.writeUInt32LE(index, offset);
    for (const index of this.transparent) offset = data.writeUInt32LE(index, offset);

    const manifest = {
      version: 2, vertexCount, indexCount, opaqueIndexCount: this.indices.length, baseOpaqueIndexCount, labels: this.labels,
      characterRange: characterEnd === undefined ? undefined : { start: characterStart, count: characterEnd - characterStart },
      tailVertexStart: this.tailVertexStart, tailVertexCount: this.tailNormals?.length / 6 || undefined, ...metadata,
      parts: this.parts.map(({ name, parent, matrix, bubble, componentRange }) => ({ name, parent, matrix, bubble, componentRange })),
    };
    await writeFile(new URL(name + '.mesh', destination), data);
    await writeFile(new URL(name + '.json', destination), JSON.stringify(manifest) + '\n');
    if (this.tailNormals) {
      const normals = Buffer.allocUnsafe(this.tailNormals.length * 4);
      for (const [i, value] of this.tailNormals.entries()) normals.writeFloatLE(value, i * 4);
      await writeFile(new URL('tail-normals.bin', destination), normals);
    }
  }
}

function addShadow(scene, parent, name, part) {
  const [y, z, width, depth] = shadowPlanes[name];
  const plane = new THREE.Mesh(new THREE.PlaneGeometry(width, depth), new THREE.MeshBasicMaterial());
  plane.rotation.x = -Math.PI / 2;
  plane.position.set(0, y, z);
  parent.add(plane);
  scene.add(plane, 'shadow ' + name, part, { deforms: 7 });
}

await mkdir(destination, { recursive: true });
const root = new THREE.Group();
const desk = makeDesk(root);
const cat = makeCat(root);
const device = makeMouse(root);
const scene = new SceneExport();
scene.add(desk, 'desk');
scene.add(cat.body, 'body');
scene.add(cat.head, 'head', 'body');
scene.add(cat.tail, 'tail', 'body', { deforms: 5 });
for (const ear of cat.head.children.filter(node => node.name.endsWith(' ear'))) {
  scene.add(ear, ear.name, 'head');
}
for (const [index, eye] of cat.eyes.entries()) scene.add(eye, 'eye' + index, 'head');
scene.add(cat.sleepingEyes, 'sleeping-eyes', 'head', { deforms: 10 });
scene.add(makeSpeakingMouth(cat.head), 'speaking-mouth', 'head', { deforms: 8 });

for (const [index, shoulder] of cat.shoulders.entries()) {
  const side = index === 0 ? -1 : 1;
  const start = cat.body.children.length;
  makeArm(cat.body, shoulder, new THREE.Vector3(side * 0.57, deskSurfaceY + 0.28, 0.16), side);
  const [paw, limb] = cat.body.children.slice(start);
  scene.add(paw, 'paw' + index, 'body');
  scene.add(limb, 'arm' + index, 'body', { deforms: 3 + index });
}
scene.add(device.mousePad, 'mouse pad');
scene.add(device.mouse, 'mouse', 'mouse pad');
for (const { mask, target, label } of device.controls) scene.add(target, 'button' + mask, 'mouse', { bubble: label });
addShadow(scene, root, 'stage', null);
addShadow(scene, root, 'workstation', null);
addShadow(scene, device.mousePad, 'mouse pad', 'mouse pad');
const headphones = makeHeadphones(cat.head);
scene.add(headphones.group, 'headphones', 'head', { component: true });
scene.add(makeMicrophoneBoom(cat.head), 'headphones-boom', 'head', { component: true });
await scene.save('scene', {
  shoulders: cat.shoulders.map(shoulder => shoulder.toArray()),
  mouseContact: device.pawContact.toArray(),
  musicNoteAnchors: headphones.noteAnchors,
  bubbleLabels: Object.fromEntries(nativeKeyboardTypes.flatMap(type =>
    nativeKeyboardLayout(type).keys.map(({ code }) => [code, keyBubbleLabel(code)]))),
});
const wood = desk.material[0].map.image.data;
await writeFile(new URL('wood.rgba', destination), wood);
const dfg = getDFGLUT().image.data;
const lookup = Buffer.allocUnsafe(dfg.length * 2);
for (const [i, value] of dfg.entries()) lookup.writeUInt16LE(value, i * 2);
await writeFile(new URL('dfg.rg16f', destination), lookup);
await exportAppearance(destination);

for (const type of nativeKeyboardTypes) {
  const layout = nativeKeyboardLayout(type);
  const { keyboard, keys } = makeKeyboard(new THREE.Group(), layout);
  const data = new SceneExport();
  data.add(keyboard, 'keyboard');
  for (const { code, label } of layout.keys) {
    data.add(keys.get(code), code, 'keyboard', { label, bubble: keyBubbleLabel(code) });
  }
  addShadow(data, keyboard, 'keyboard', 'keyboard');
  await data.save('keyboard-' + type, { keyboardOffset: layout.width > 2.69 ? 0.91 : 0.80 });
}
