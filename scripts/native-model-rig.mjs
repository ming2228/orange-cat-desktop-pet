import * as THREE from 'three';
import { GLTFLoader } from 'three/addons/loaders/GLTFLoader.js';
import { createExternalRig, inspectModelGlb, parseModelManifest, verifyNodeNames } from '../src/external-model.mjs';
import { componentNodeIndex, prepareAppearance, textureMap } from './native-model-appearance.mjs';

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
  const armSide = mesh.userData.catKeyboardCurveArm;
  const curveArm = armSide === 'right' ? 1 : armSide === 'left' ? 2 : null;
  if (armSide !== undefined && (
    curveArm === null || !mesh.isSkinnedMesh || maps.some(Boolean) ||
    material.transparent || morphCount || geometry.attributes.uv?.itemSize !== 2 ||
    geometry.attributes.uv.count !== position.count
  )) {
    throw new Error('曲线前肢的模型配置无效。');
  }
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
    maps: maps.map(map => map ? textureMap(map) : null),
    roughness: material.roughness ?? 1, metalness: material.metalness ?? 0,
    normalScale: material.normalScale?.toArray() ?? [1, 1], occlusion: material.aoMapIntensity ?? 1,
    alphaTest: material.alphaTest, transparent: material.transparent,
    unlit: Boolean(material.isMeshBasicMaterial), doubleSided: material.side === THREE.DoubleSide,
    preserveColor: material.userData.catKeyboardPreserveColor === true, curveArm,
    emissive: material.emissive?.clone().multiplyScalar(material.emissiveIntensity).toArray() ?? [0, 0, 0],
  };
}

function exportRig(root, meshes, clips, manifest, musicNoteAnchors) {
  const nodes = [];
  const ids = new Map();
  root.traverse(node => {
    ids.set(node, nodes.length);
    nodes.push({
      parent: ids.get(node.parent) ?? -1,
      position: node.position.toArray(), rotation: node.quaternion.toArray(), scale: node.scale.toArray(),
      weights: node.morphTargetInfluences ?? [],
    });
  });
  function animation(clip) {
    if (!clip) return null;
    const properties = { position: 'position', quaternion: 'rotation', scale: 'scale', morphTargetInfluences: 'weights' };
    return {
      duration: clip.duration,
      tracks: clip.tracks.flatMap(track => {
        const binding = THREE.PropertyBinding.parseTrackName(track.name);
        const node = ids.get(THREE.PropertyBinding.findNode(root.children[0], binding.nodeName));
        const property = properties[binding.propertyName];
        if (node === undefined || !property) return [];
        const interpolation = track.createInterpolant.isInterpolantFactoryMethodGLTFCubicSpline
          ? 'cubic' : track.getInterpolation() === THREE.InterpolateDiscrete ? 'step' : 'linear';
        return [{ node, property, interpolation, times: Array.from(track.times), values: Array.from(track.values) }];
      }),
    };
  }
  const arms = ['left', 'right'].map(side => ({
    nodes: ['shoulder', 'elbow', 'wrist', 'contact'].map(role => ids.get(root.getObjectByName(manifest.arms[side][role]))),
    followForearm: manifest.arms[side].followForearm ?? false,
  }));
  let triggerAnimations = null;
  if (manifest.animations?.triggers?.length) {
    const protectedNodes = new Set();
    for (let node of [ids.get(root.getObjectByName(manifest.seat)), ...arms.flatMap(arm => arm.nodes)]) {
      while (node >= 0 && !protectedNodes.has(node)) {
        protectedNodes.add(node);
        node = nodes[node].parent;
      }
    }
    const referencedClips = new Map();
    const bindings = manifest.animations.triggers.map(({ trigger, component, clip: name }) => {
      if (!referencedClips.has(name)) {
        const matches = clips.filter(clip => clip.name === name);
        const clip = matches.length === 1 ? animation(matches[0]) : null;
        if (!clip?.tracks.length || !Number.isFinite(clip.duration) || clip.duration <= 0 ||
            clip.tracks.length !== matches[0].tracks.length) {
          throw new Error('触发动画片段无效，请检查名称、时长及动画节点。');
        }
        if (clip.tracks.some(track => protectedNodes.has(track.node))) {
          throw new Error('触发动画需避开座位标记、前肢控制节点及其祖先。');
        }
        referencedClips.set(name, { index: referencedClips.size, clip });
      }
      return { trigger, component, clip: referencedClips.get(name).index };
    });
    triggerAnimations = { bindings, clips: Array.from(referencedClips.values(), entry => entry.clip) };
  }
  return {
    nodes,
    meshes: meshes.map(mesh => ({
      node: ids.get(mesh),
      skin: mesh.isSkinnedMesh ? {
        joints: mesh.skeleton.bones.map(node => ids.get(node)),
        inverseBinds: mesh.skeleton.boneInverses.map(matrix => matrix.toArray()),
        bind: mesh.bindMatrix.toArray(),
        detachedInverse: mesh.bindMode === THREE.DetachedBindMode ? mesh.bindMatrixInverse.toArray() : null,
      } : null,
    })),
    arms,
    idle: animation(clips.find(clip => clip.name === manifest.animations?.idle)),
    sleep: animation(clips.find(clip => clip.name === manifest.animations?.sleep)),
    triggerAnimations,
    musicNoteAnchors: musicNoteAnchors.map(({ component, anchors }) => ({
      component, nodes: anchors.map(node => ids.get(node)),
    })),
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
    name: 'nativeModelResources',
    beforeRoot() {
      const needsStableAnimationNames = Boolean(
        manifest.animations?.idle || manifest.animations?.sleep || manifest.animations?.triggers?.length,
      );
      const nodes = parser.json.nodes ?? [];
      if (needsStableAnimationNames) {
        const usedNames = new Set(nodes.map(node => THREE.PropertyBinding.sanitizeNodeName(node.name ?? '')));
        nodes.forEach((node, index) => {
          if (node.name) return;
          // Animation bindings and the active scene can refer to separate copies of this node.
          let name = '__catKeyboardUnnamed_' + index;
          while (usedNames.has(name)) name += '_';
          usedNames.add(name);
          node.name = name;
        });
      }
      if (!manifest.appearance?.components?.length) return;
      // Three.js copies userData when a node is shared by multiple scenes.
      nodes.forEach((node, index) => {
        node.extras = { ...node.extras, [componentNodeIndex]: index };
      });
    },
    loadTexture(index) {
      const definition = parser.json.textures[index];
      const source = parser.json.images[definition.source];
      const sampler = parser.json.samplers?.[definition.sampler];
      const address = mode => ({ 33071: THREE.ClampToEdgeWrapping, 33648: THREE.MirroredRepeatWrapping }[mode]
        ?? THREE.RepeatWrapping);
      const filter = {
        9728: THREE.NearestFilter, 9729: THREE.LinearFilter,
        9984: THREE.NearestMipmapNearestFilter, 9985: THREE.LinearMipmapNearestFilter,
        9986: THREE.NearestMipmapLinearFilter, 9987: THREE.LinearMipmapLinearFilter,
      };
      images[definition.source] ??= parser.getDependency('bufferView', source.bufferView)
        .then(buffer => ({ data: new Uint8Array(buffer), index: definition.source }));
      return images[definition.source].then(image => {
        const texture = new THREE.Texture(image);
        texture.flipY = false;
        texture.wrapS = address(sampler?.wrapS);
        texture.wrapT = address(sampler?.wrapT);
        texture.minFilter = filter[sampler?.minFilter] ?? THREE.LinearMipmapLinearFilter;
        texture.magFilter = sampler?.magFilter === 9728 ? THREE.NearestFilter : THREE.LinearFilter;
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
  const appearance = await prepareAppearance(manifest.appearance, document, parsed.parser, parsed.scene);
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
    const primitive = { ...prepareMesh(mesh, matrixCount, morphCount), ...appearance.meshes.get(mesh) };
    matrixCount += primitive.jointCount;
    morphCount += primitive.morphCount;
    meshes.push(mesh);
    primitives.push(primitive);
  });
  if (!meshes.length || matrixCount > 8192) throw new Error('模型没有可用网格，或骨骼总量超过限制。');
  const curveArms = primitives.map(primitive => primitive.curveArm).filter(arm => arm !== null);
  if (curveArms.length && (curveArms.length !== 2 || !curveArms.includes(1) || !curveArms.includes(2))) {
    throw new Error('曲线前肢的模型配置无效。');
  }
  const pose = new Float32Array(matrixCount * 16 + morphCount);
  const root = new THREE.Matrix4();
  const matrix = new THREE.Matrix4();
  let previousProgress = 0;
  return {
    primitives, matrixCount, poseLength: pose.length, workstationScale: rig.workstationScale,
    appearance: appearance.catalog,
    rigData: exportRig(rig.root, meshes, parsed.animations, manifest, appearance.musicNoteAnchors),
    update(right, left, dt, sleepProgress = 0) {
      if (sleepProgress === 1 && previousProgress === 1) return pose;
      rig.update({ left: left ? new THREE.Vector3(...left) : null,
        right: right ? new THREE.Vector3(...right) : null, dt, sleepProgress });
      previousProgress = sleepProgress;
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
