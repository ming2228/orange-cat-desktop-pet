import * as THREE from 'three';
import { GLTFLoader } from 'three/addons/loaders/GLTFLoader.js';
import { createExternalRig, inspectModelGlb, parseModelManifest, verifyNodeNames } from '../src/external-model.mjs';

// JavaScriptCore provides the ECMAScript runtime, without browser text or image APIs.
globalThis.TextDecoder ??= class {
  decode(bytes) {
    const string = globalThis.decodeModelUTF8(bytes);
    if (string === null) throw new Error('GLB 内的文本不是 UTF-8。');
    return string.replace(/^\uFEFF/, '');
  }
};
globalThis.TextEncoder ??= class {
  encode(text) {
    return new Uint8Array(encodeURIComponent(text).replace(/%[\dA-F]{2}/gi, 'x').length);
  }
};
// FileLoader constructs a controller even when all data comes from the GLB buffer.
globalThis.AbortController ??= class {};

function prepareMesh(mesh, matrixOffset, morphOffset) {
  const { geometry, material } = mesh;
  const { position, color } = geometry.attributes;
  const skinIndex = mesh.isSkinnedMesh ? geometry.attributes.skinIndex : null;
  const skinWeight = mesh.isSkinnedMesh ? geometry.attributes.skinWeight : null;
  if (!geometry.attributes.normal) geometry.computeVertexNormals();
  const { normal } = geometry.attributes;
  const morphCount = mesh.morphTargetInfluences?.length ?? 0;
  const deltas = morphCount ? new Float32Array(morphCount * position.count * 6) : null;
  for (let target = 0; target < morphCount; ++target) {
    const positionDelta = geometry.morphAttributes.position?.[target];
    const normalDelta = geometry.morphAttributes.normal?.[target];
    for (let vertex = 0; vertex < position.count; ++vertex) {
      let index = (target * position.count + vertex) * 6;
      for (const [attribute, base] of [[positionDelta, position], [normalDelta, normal]]) {
        for (let component = 0; component < 3; ++component) {
          deltas[index] = attribute ? attribute.getComponent(vertex, component)
            - (geometry.morphTargetsRelative ? 0 : base.getComponent(vertex, component)) : 0;
          if (!Number.isFinite(deltas[index++])) throw new Error('模型变形目标包含无效的数值。');
        }
      }
    }
  }
  const maps = [material.map, material.normalMap, material.roughnessMap, material.emissiveMap, material.aoMap];
  const uvs = maps.map(map => {
    map?.updateMatrix();
    return geometry.attributes[map?.channel ? 'uv' + map.channel : 'uv'];
  });
  const textureUV = new THREE.Vector2();
  const stride = 28;
  const vertices = new Float32Array(position.count * stride);
  for (let i = 0; i < position.count; ++i) {
    const start = i * stride;
    vertices.set([
      position.getX(i), position.getY(i), position.getZ(i),
      normal.getX(i), normal.getY(i), normal.getZ(i),
      (color?.getX(i) ?? 1) * material.color.r,
      (color?.getY(i) ?? 1) * material.color.g,
      (color?.getZ(i) ?? 1) * material.color.b,
      (color?.itemSize === 4 ? color.getW(i) : 1) * material.opacity,
      skinIndex?.getX(i) ?? 0, skinIndex?.getY(i) ?? 0, skinIndex?.getZ(i) ?? 0, skinIndex?.getW(i) ?? 0,
      skinWeight?.getX(i) ?? 1, skinWeight?.getY(i) ?? 0, skinWeight?.getZ(i) ?? 0, skinWeight?.getW(i) ?? 0,
    ], start);
    for (let slot = 0; slot < maps.length; slot++) {
      const uv = uvs[slot], map = maps[slot];
      textureUV.set(uv?.getX(i) ?? 0, uv?.getY(i) ?? 0);
      if (map) textureUV.applyMatrix3(map.matrix);
      vertices[start + 18 + slot * 2] = textureUV.x;
      vertices[start + 19 + slot * 2] = textureUV.y;
    }
  }
  const indices = new Uint32Array(geometry.index?.count ?? position.count);
  if (indices.length % 3 !== 0) throw new Error('模型的三角形索引数量无效。');
  for (let i = 0; i < indices.length; ++i) {
    const index = geometry.index?.getX(i) ?? i;
    if (!(index >= 0 && index < position.count)) throw new Error('模型的三角形索引超出顶点范围。');
    indices[i] = index;
  }
  const jointCount = mesh.isSkinnedMesh ? mesh.skeleton.bones.length : 1;
  if (!vertices.every(Number.isFinite)) throw new Error('模型网格包含无效的数值。');
  if (mesh.isSkinnedMesh && (!skinIndex || !skinWeight || vertices.some((value, index) =>
    index % stride >= 10 && index % stride <= 13 && !(Number.isInteger(value) && value >= 0 && value < jointCount)))) {
    throw new Error('模型引用了不存在的骨骼。');
  }
  return {
    vertices, indices, matrixOffset, jointCount, deltas, morphOffset, morphCount, vertexCount: position.count,
    maps: maps.map(map => map ? { image: map.image, wrapS: map.wrapS, wrapT: map.wrapT } : null),
    roughness: material.roughness ?? 1, metalness: material.metalness ?? 0,
    normalScale: material.normalScale?.toArray() ?? [1, 1], occlusion: material.aoMapIntensity ?? 1,
    alphaTest: material.alphaTest, transparent: material.transparent,
    unlit: Boolean(material.isMeshBasicMaterial), doubleSided: material.side === THREE.DoubleSide,
    emissive: material.emissive?.clone().multiplyScalar(material.emissiveIntensity).toArray() ?? [0, 0, 0],
  };
}

export async function loadNativeModel(manifestText, data) {
  const manifest = parseModelManifest(manifestText);
  const { bytes, document } = inspectModelGlb(data);
  verifyNodeNames(document, manifest);
  const manager = new THREE.LoadingManager();
  manager.setURLModifier(() => { throw new Error('外部模型只能读取自身文件中的资源。'); });
  const images = [];
  const loader = new GLTFLoader(manager);
  loader.register(parser => ({
    name: 'nativeEmbeddedImages',
    loadTexture(index) {
      const definition = parser.json.textures[index];
      const source = parser.json.images[definition.source];
      const sampler = parser.json.samplers?.[definition.sampler];
      const address = mode => ({ 33071: THREE.ClampToEdgeWrapping, 33648: THREE.MirroredRepeatWrapping }[mode]
        ?? THREE.RepeatWrapping);
      images[definition.source] ??= parser.getDependency('bufferView', source.bufferView)
        .then(buffer => ({ data: new Uint8Array(buffer), index: definition.source }));
      return images[definition.source].then(image => {
        const texture = new THREE.Texture(image);
        texture.flipY = false;
        texture.wrapS = address(sampler?.wrapS);
        texture.wrapT = address(sampler?.wrapT);
        parser.associations.set(texture, { textures: index });
        return texture;
      });
    },
  }));
  const binary = bytes.byteOffset === 0 && bytes.byteLength === bytes.buffer.byteLength
    ? bytes.buffer : bytes.buffer.slice(bytes.byteOffset, bytes.byteOffset + bytes.byteLength);
  const parsed = await loader.parseAsync(binary, '');
  if (manifest.animations?.idle && parsed.animations.filter(clip => clip.name === manifest.animations.idle).length !== 1) {
    throw new Error('待机动画名称必须唯一。');
  }
  const rig = createExternalRig(parsed.scene, parsed.animations, manifest, parsed.scenes);
  let matrixCount = 0;
  let morphCount = 0;
  let morphValues = 0;
  let vertexCount = 0;
  let indexCount = 0;
  const meshes = [];
  const primitives = [];
  rig.root.traverse(mesh => {
    if (!mesh.isMesh) return;
    vertexCount += mesh.geometry.attributes.position.count;
    indexCount += mesh.geometry.index?.count ?? mesh.geometry.attributes.position.count;
    const targets = mesh.morphTargetInfluences?.length ?? 0;
    morphValues += targets * mesh.geometry.attributes.position.count * 6;
    if (vertexCount > 1_000_000 || indexCount > 3_000_000 || matrixCount > 8192 || meshes.length >= 512 ||
        targets > 64 || morphValues > 8_000_000) {
      throw new Error('模型的网格、骨骼或变形目标总量超过限制。');
    }
    const primitive = prepareMesh(mesh, matrixCount, morphCount);
    matrixCount += primitive.jointCount;
    morphCount += primitive.morphCount;
    meshes.push(mesh);
    primitives.push(primitive);
  });
  if (!meshes.length || matrixCount > 8192) throw new Error('模型没有可用网格，或骨骼总量超过限制。');
  const pose = new Float32Array(matrixCount * 16 + morphCount);
  const root = new THREE.Matrix4();
  const matrix = new THREE.Matrix4();
  return {
    primitives, matrixCount, poseLength: pose.length, workstationScale: rig.workstationScale,
    update(right, left, dt) {
      rig.update({ left: left ? new THREE.Vector3(...left) : null,
        right: right ? new THREE.Vector3(...right) : null, dt });
      rig.root.updateMatrixWorld(true);
      for (let i = 0; i < meshes.length; ++i) {
        const mesh = meshes[i];
        const { matrixOffset, morphCount, morphOffset } = primitives[i];
        if (morphCount) pose.set(mesh.morphTargetInfluences, matrixCount * 16 + morphOffset);
        if (!mesh.isSkinnedMesh) {
          mesh.matrixWorld.toArray(pose, matrixOffset * 16);
          continue;
        }
        const { bones, boneInverses } = mesh.skeleton;
        root.multiplyMatrices(mesh.matrixWorld, mesh.bindMatrixInverse);
        for (let joint = 0; joint < bones.length; ++joint) {
          matrix.copy(root).multiply(bones[joint].matrixWorld).multiply(boneInverses[joint]).multiply(mesh.bindMatrix);
          matrix.toArray(pose, (matrixOffset + joint) * 16);
        }
      }
      return pose;
    },
  };
}

globalThis.loadNativeModel = (manifest, glb, success, failure) => {
  loadNativeModel(manifest, glb).then(success, error =>
    failure(error?.format ?? error?.message ?? String(error), error?.values ?? []));
};
