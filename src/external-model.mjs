import * as THREE from 'three';

const MAX_MANIFEST = 64 * 1024;
const MAX_GLB = 25 * 1024 * 1024;
const modelPlacement = new THREE.Vector3(0.045, 0, -0.13);
const yaw = new Map([['+Z', 0], ['-Z', Math.PI], ['+X', -Math.PI / 2], ['-X', Math.PI / 2]]);
const armRoles = ['shoulder', 'elbow', 'wrist', 'contact'];
const sides = ['left', 'right'];
const identifier = /^[A-Za-z0-9_]{1,64}$/;

function modelValidationError(format, ...values) {
  let index = 0;
  const error = new Error(format.replace(/%@/g, () => values[index++]));
  return Object.assign(error, { format, values });
}
export function parseModelManifest(text) {
  if (typeof text !== 'string' || new TextEncoder().encode(text).length > MAX_MANIFEST) {
    throw new Error('model.json 必须是 64 KiB 以内的 UTF-8 文本。');
  }
  let manifest;
  try {
    manifest = JSON.parse(text);
  } catch {
    throw new Error('model.json 不是有效的 JSON。');
  }
  if (manifest?.schemaVersion !== 1) throw new Error('model.json 的接入标准版本必须是 1。');
  if (typeof manifest.name !== 'string' || !manifest.name.trim() || [...manifest.name.trim()].length > 60 ||
    /[\u0000-\u001F\u007F]/u.test(manifest.name)) {
    throw new Error('model.json 的 name 必须是 1–60 个字符的模型名称。');
  }
  if (!yaw.has(manifest.forward)) throw new Error('forward 必须为 +Z、-Z、+X 或 -X。');
  if (!Number.isFinite(manifest.scale) || manifest.scale < 0.05 || manifest.scale > 20) {
    throw new Error('scale 必须是 0.05–20 之间的数字。');
  }
  const { workstationScale } = manifest;
  if (workstationScale !== undefined && (!Number.isFinite(workstationScale) || workstationScale < 0.75 || workstationScale > 1)) {
    throw new Error('workstationScale 必须是 0.75–1 之间的数字。');
  }
  const nodes = [manifest.seat, ...sides.flatMap((side) => armRoles.map((role) => manifest.arms?.[side]?.[role]))];
  if (nodes.some((name) => typeof name !== 'string' || !identifier.test(name))) {
    throw new Error('seat 和左右前肢的节点名称必须由英文字母、数字或下划线组成。');
  }
  if (new Set(nodes).size !== nodes.length) throw new Error('seat 和前肢控制节点必须各自唯一。');
  if (sides.some((side) => manifest.arms[side].followForearm !== undefined &&
    typeof manifest.arms[side].followForearm !== 'boolean')) {
    throw new Error('followForearm 必须为布尔值。');
  }
  const idle = manifest.animations?.idle;
  if (idle !== undefined && (typeof idle !== 'string' || !identifier.test(idle))) {
    throw new Error('animations.idle 必须是有效的动画片段名称。');
  }
  const sleep = manifest.animations?.sleep;
  if (sleep !== undefined && (typeof sleep !== 'string' || !identifier.test(sleep))) {
    throw new Error('animations.sleep 必须是有效的动画片段名称。');
  }
  const triggers = manifest.animations?.triggers;
  if (triggers !== undefined) {
    const invalid = () => new Error('动画触发器配置无效，请检查触发条件、组件和播放方式。');
    if (!Array.isArray(triggers) || triggers.length > 64) throw invalid();
    const components = manifest.appearance?.components;
    const seen = new Set();
    for (const entry of triggers) {
      if (!entry || !Array.isArray(components) || typeof entry.component !== 'string' ||
          !components.some(component => component?.id === entry.component) ||
          typeof entry.clip !== 'string' || !identifier.test(entry.clip) ||
          !((entry.trigger === 'componentShown' && entry.playback === 'once') ||
            (entry.trigger === 'musicPlaying' && entry.playback === 'loop'))) throw invalid();
      const key = entry.trigger + ':' + entry.component;
      if (seen.has(key)) throw invalid();
      seen.add(key);
    }
  }
  return { ...manifest, name: manifest.name.trim() };
}

export function inspectModelGlb(data) {
  let bytes = null;
  if (data instanceof ArrayBuffer) bytes = new Uint8Array(data);
  if (ArrayBuffer.isView(data)) bytes = new Uint8Array(data.buffer, data.byteOffset, data.byteLength);
  if (Array.isArray(data) && data.length <= MAX_GLB) bytes = Uint8Array.from(data);
  if (!bytes || bytes.byteLength < 20) throw new Error('pet.glb 的 GLB 文件头不完整。');
  if (bytes.byteLength > MAX_GLB) throw new Error('pet.glb 超过 25 MiB。');
  const header = new DataView(bytes.buffer, bytes.byteOffset, bytes.byteLength);
  const jsonLength = header.getUint32(12, true);
  if (header.getUint32(0, true) !== 0x46546c67 || header.getUint32(4, true) !== 2 ||
    header.getUint32(8, true) !== bytes.byteLength || header.getUint32(16, true) !== 0x4e4f534a ||
    jsonLength === 0 || jsonLength % 4 !== 0 || jsonLength > bytes.byteLength - 20) {
    throw new Error('pet.glb 的 GLB 2.0 文件头无效。');
  }
  let document;
  try {
    document = JSON.parse(new TextDecoder('utf-8', { fatal: true }).decode(bytes.subarray(20, 20 + jsonLength)));
  } catch {
    throw new Error('pet.glb 的 GLB 资源描述无法读取。');
  }
  if (document?.asset?.version !== '2.0') throw new Error('pet.glb 必须使用 glTF 2.0。');
  if ((document.buffers ?? []).some((buffer) => buffer.uri !== undefined) ||
    (document.images ?? []).some((item) => item.uri !== undefined || item.bufferView === undefined)) {
    throw new Error('pet.glb 必须内嵌全部网格和贴图。');
  }
  if ((document.images ?? []).some(({ mimeType }) => mimeType !== 'image/png' && mimeType !== 'image/jpeg')) {
    throw new Error('pet.glb 的内嵌贴图必须为 PNG 或 JPEG。');
  }
  if ((document.extensionsRequired ?? []).some((name) => /draco|meshopt|basisu/i.test(name))) {
    throw new Error('请导出无需 Draco、Meshopt 或 KTX2 解码的 pet.glb。');
  }
  if ((document.accessors ?? []).some(({ count }) => !Number.isSafeInteger(count) || count < 1 || count > 1_000_000)) {
    throw new Error('pet.glb 的网格或动画数据过大，或含有无效的数量。');
  }
  return { bytes, document };
}

export function verifyNodeNames(document, manifest) {
  const counts = new Map();
  for (const { name } of document.nodes ?? []) counts.set(name, (counts.get(name) ?? 0) + 1);
  for (const name of [manifest.seat, ...sides.flatMap((side) => armRoles.map((role) => manifest.arms[side][role]))]) {
    if (counts.get(name) !== 1) throw modelValidationError('pet.glb 中必须有一个名为 %@ 的节点。', name);
  }
}

function readArm(scene, names, side) {
  const nodes = armRoles.map((role) => {
    const node = scene.getObjectByName(names[role]);
    if (!node) throw modelValidationError('%@ 节点 %@ 不在默认场景中。', side + '.' + role, names[role]);
    return node;
  });
  const [shoulder, elbow, wrist, contact] = nodes;
  if (![shoulder, elbow, wrist].every((node) => node.isBone) ||
    elbow.parent !== shoulder || wrist.parent !== elbow || contact.parent !== wrist) {
    throw modelValidationError('%@ 的 shoulder、elbow、wrist 必须是直接相连的骨骼，contact 必须直属 wrist。', side);
  }
  return nodes;
}

function verifySkin(scene, arms) {
  const unweighted = new Set(arms.flatMap((nodes) => nodes.slice(0, 3)));
  scene.traverse((object) => {
    if (!object.isSkinnedMesh) return;
    const joints = object.geometry.getAttribute('skinIndex');
    const weights = object.geometry.getAttribute('skinWeight');
    const bones = object.skeleton.bones;
    if (!joints || !weights) return;
    const relevant = new Set(bones.filter((bone) => unweighted.has(bone)));
    for (let vertex = 0; vertex < weights.count && relevant.size; vertex += 1) {
      for (let component = 0; component < 4; component += 1) {
        if (weights.getComponent(vertex, component) <= 0) continue;
        const bone = bones[joints.getComponent(vertex, component)];
        relevant.delete(bone);
        unweighted.delete(bone);
      }
    }
  });
  if (unweighted.size) {
    throw modelValidationError('前肢骨骼需要绑定网格权重：%@。', [...unweighted].map((bone) => bone.name).join('、'));
  }
}

function makeArmSolver(nodes, side, followForearm) {
  const [shoulder, elbow, wrist, contact] = nodes;
  const bindRotations = nodes.slice(0, 3).map((node) => node.quaternion.clone());
  const start = shoulder.getWorldPosition(new THREE.Vector3());
  const joint = elbow.getWorldPosition(new THREE.Vector3());
  const end = wrist.getWorldPosition(new THREE.Vector3());
  const upper = start.distanceTo(joint);
  const lower = joint.distanceTo(end);
  const armLength = upper + lower;
  const weightlessScale = new THREE.Vector3();

  for (const node of nodes.slice(0, 3)) {
    const scale = node.getWorldScale(weightlessScale);
    if (!Number.isFinite(scale.x + scale.y + scale.z) || scale.x <= 0 || scale.y <= 0 || scale.z <= 0 ||
      Math.abs(scale.x - scale.y) > 0.001 * scale.x || Math.abs(scale.x - scale.z) > 0.001 * scale.x) {
      throw modelValidationError('%@ 的前肢骨骼需要正数、等比缩放。', side);
    }
  }
  if (!Number.isFinite(armLength) || Math.min(upper, lower) < 0.001) {
    throw modelValidationError('%@ 的肩、肘、腕节点之间需要非零距离。', side);
  }

  const contactPosition = contact.getWorldPosition(new THREE.Vector3());
  const aimed = contactPosition.clone();
  const desired = new THREE.Vector3();
  const direction = new THREE.Vector3();
  const bend = new THREE.Vector3();
  const elbowTarget = new THREE.Vector3();
  const wristTarget = new THREE.Vector3();
  const from = new THREE.Vector3();
  const to = new THREE.Vector3();
  const pivot = new THREE.Vector3();
  const wristOrientation = new THREE.Quaternion();
  const delta = new THREE.Quaternion();
  const rotation = new THREE.Quaternion();
  const parentRotation = new THREE.Quaternion();
  const fallbackBend = new THREE.Vector3(side === 'left' ? 0.65 : -0.65, -1, 0);
  const up = new THREE.Vector3(0, 1, 0);

  function pointBone(bone, next, target) {
    bone.getWorldPosition(pivot);
    next.getWorldPosition(from).sub(pivot).normalize();
    to.copy(target).sub(pivot).normalize();
    delta.setFromUnitVectors(from, to);
    bone.getWorldQuaternion(rotation);
    bone.parent.getWorldQuaternion(parentRotation).invert();
    bone.quaternion.copy(parentRotation.multiply(delta.multiply(rotation)));
  }

  return (target, dt) => {
    for (let i = 0; i < bindRotations.length; i += 1) nodes[i].quaternion.copy(bindRotations[i]);
    shoulder.getWorldPosition(start);
    elbow.getWorldPosition(joint);
    wrist.getWorldPosition(end);
    wrist.getWorldQuaternion(wristOrientation);
    contact.getWorldPosition(contactPosition);
    aimed.lerp(target ?? contactPosition, 1 - Math.exp(-27 * dt));
    if (aimed.distanceToSquared(contactPosition) < 1e-8) return;

    // Solve for the wrist after rotating the offset to the actual contact point.
    desired.copy(contactPosition).sub(end);
    if (followForearm) {
      const restHeading = Math.atan2(contactPosition.x - joint.x, contactPosition.z - joint.z);
      const targetHeading = Math.atan2(aimed.x - joint.x, aimed.z - joint.z);
      const difference = targetHeading - restHeading;
      const turn = Math.atan2(Math.sin(difference), Math.cos(difference));
      delta.setFromAxisAngle(up, THREE.MathUtils.clamp(turn, -0.70, 0.70));
      desired.applyQuaternion(delta);
      wristOrientation.premultiply(delta);
    }
    desired.negate().add(aimed);
    direction.copy(desired).sub(start);
    const distance = direction.length();
    if (distance < 1e-6) direction.copy(end).sub(start);
    if (direction.lengthSq() < 1e-12) direction.set(0, 0, 1);
    direction.normalize();
    const reach = THREE.MathUtils.clamp(distance, Math.abs(upper - lower) + 1e-5, armLength - 1e-5);
    bend.copy(joint).sub(start).addScaledVector(direction, -bend.dot(direction));
    if (bend.lengthSq() < 1e-8) {
      bend.copy(fallbackBend).addScaledVector(direction, -fallbackBend.dot(direction));
    }
    if (bend.lengthSq() < 1e-8) bend.crossVectors(direction, to.set(0, 0, 1));
    bend.normalize();
    const projection = (upper * upper - lower * lower + reach * reach) / (2 * reach);
    const height = Math.sqrt(Math.max(0, upper * upper - projection * projection));
    elbowTarget.copy(start).addScaledVector(direction, projection).addScaledVector(bend, height);
    wristTarget.copy(start).addScaledVector(direction, reach);
    pointBone(shoulder, elbow, elbowTarget);
    pointBone(elbow, wrist, wristTarget);
    elbow.getWorldQuaternion(parentRotation).invert();
    wrist.quaternion.copy(parentRotation.multiply(wristOrientation));
  };
}

function idleAction(mixer, clips, idleName, seat, arms) {
  if (!idleName) return null;
  const clip = clips.find(({ name }) => name === idleName);
  if (!clip || !clip.tracks.length) throw modelValidationError('找不到待机动画 %@。', idleName);
  const fixed = new Set();
  for (const control of [seat, ...arms.flat()]) {
    for (let node = control; node; node = node.parent) fixed.add(node.name);
  }
  if (clip.tracks.some((track) => fixed.has(THREE.PropertyBinding.parseTrackName(track.name).nodeName))) {
    throw new Error('待机动画需避开座位标记、前肢控制节点及其共同祖先。');
  }
  return mixer.clipAction(clip).play();
}

function sleepAnimation(mixer, clips, name, seat, idle) {
  if (!name) return null;
  const matches = clips.filter(clip => clip.name === name);
  if (matches.length !== 1 || !matches[0].tracks.length) {
    throw modelValidationError('找不到唯一的睡姿动画 %@。', name);
  }
  const clip = matches[0];
  const fixed = new Set();
  for (let node = seat; node; node = node.parent) {
    fixed.add(node.name);
    fixed.add(node.uuid);
  }
  if (clip.tracks.some(track => fixed.has(THREE.PropertyBinding.parseTrackName(track.name).nodeName))) {
    throw new Error('睡姿动画需避开座位标记及其祖先节点。');
  }
  const action = mixer.clipAction(idle?.getClip() === clip ? clip.clone() : clip).setLoop(THREE.LoopOnce, 1);
  action.clampWhenFinished = true;
  return { action, duration: clip.duration };
}

function disposeScenes(scenes) {
  const geometry = new Set();
  const materials = new Set();
  const textures = new Set();
  const images = new Set();
  const skeletons = new Set();
  for (const scene of scenes) {
    scene.traverse((object) => {
      if (object.geometry) geometry.add(object.geometry);
      if (object.skeleton) skeletons.add(object.skeleton);
      if (!object.material) return;
      for (const entry of Array.isArray(object.material) ? object.material : [object.material]) {
        materials.add(entry);
        for (const property of Object.values(entry)) if (property?.isTexture) textures.add(property);
      }
    });
  }
  for (const entry of geometry) entry.dispose();
  for (const entry of skeletons) entry.dispose();
  for (const entry of materials) entry.dispose();
  for (const entry of textures) {
    if (typeof entry.source.data?.close === 'function') images.add(entry.source.data);
    entry.dispose();
  }
  for (const entry of images) entry.close();
}

export function createExternalRig(scene, clips, manifest, scenes = [scene]) {
  const seat = scene.getObjectByName(manifest.seat);
  if (!seat) throw modelValidationError('找不到坐姿标记 %@。', manifest.seat);
  const arms = sides.map((side) => readArm(scene, manifest.arms[side], side));
  for (const [index, nodes] of arms.entries()) {
    for (const control of [seat, arms[1 - index][0]]) {
      for (let parent = control; parent; parent = parent.parent) {
        if (nodes.includes(parent)) throw new Error('坐姿标记与两条前肢必须是独立的节点分支。');
      }
    }
  }
  verifySkin(scene, arms);
  const mixer = new THREE.AnimationMixer(scene);
  const idle = idleAction(mixer, clips, manifest.animations?.idle, seat, arms);
  const sleep = sleepAnimation(mixer, clips, manifest.animations?.sleep, seat, idle);
  const root = new THREE.Group();
  root.name = 'external pet';
  root.rotation.y = yaw.get(manifest.forward);
  root.scale.setScalar(manifest.scale);
  root.add(scene);
  const seatPosition = seat.getWorldPosition(new THREE.Vector3());
  if (!Number.isFinite(seatPosition.x + seatPosition.y + seatPosition.z)) {
    throw new Error('坐姿标记的坐标无效。');
  }
  root.position.copy(modelPlacement).sub(seatPosition);
  root.updateMatrixWorld(true);
  const shoulderPosition = new THREE.Vector3();
  for (const [i, side] of sides.entries()) {
    arms[i][0].getWorldPosition(shoulderPosition);
    if ((shoulderPosition.x - modelPlacement.x) * (side === 'left' ? 1 : -1) <= 0) {
      throw new Error('两条前肢的左右或 forward 朝向有误。左右以角色自身为准。');
    }
  }
  const [moveLeft, moveRight] = arms.map((arm, index) => {
    const side = sides[index];
    return makeArmSolver(arm, side, manifest.arms[side].followForearm);
  });
  let disposed = false;
  let previousProgress = 0;
  return {
    root,
    workstationScale: manifest.workstationScale ?? 1,
    update({ left, right, dt, sleepProgress = 0 }) {
      if (sleepProgress === 1 && previousProgress === 1) return;

      if (sleep && sleepProgress > 0) {
        if (previousProgress === 0) {
          moveLeft(null, 1);
          moveRight(null, 1);
          sleep.action.reset().play();
          sleep.action.paused = true;
        }
        const blend = THREE.MathUtils.smoothstep(sleepProgress, 0, 0.25);
        idle?.setEffectiveWeight(1 - blend);
        sleep.action.setEffectiveWeight(blend);
        sleep.action.time = sleep.duration * sleepProgress;
        mixer.update(dt);
      } else {
        if (sleep && previousProgress > 0) {
          sleep.action.stop();
          idle?.setEffectiveWeight(1);
        }
        mixer.update(dt);
        const step = sleepProgress === 1 ? 1 : dt;
        moveLeft(sleepProgress > 0 ? null : left, step);
        moveRight(sleepProgress > 0 ? null : right, step);
      }
      previousProgress = sleepProgress;
    },
    dispose() {
      if (disposed) return;
      disposed = true;
      root.removeFromParent();
      mixer.stopAllAction();
      mixer.uncacheRoot(scene);
      disposeScenes(scenes);
    },
  };
}
