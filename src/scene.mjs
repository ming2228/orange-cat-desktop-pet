import * as THREE from 'three';
import { deskSurfaceY, makeArm, makeCat, makeDesk, makeKeyboard, makeMouse, orientKeyboard, positionDesk } from './model.mjs';
import { keyBubbleLabel } from './press-labels.mjs';

function addShadows(stage, workstation, keyboard, mousePad) {
  const canvas = document.createElement('canvas');
  canvas.width = canvas.height = 128;
  const ink = canvas.getContext('2d');
  const gradient = ink.createRadialGradient(64, 64, 0, 64, 64, 62);
  gradient.addColorStop(0, 'rgba(52,32,46,.29)');
  gradient.addColorStop(0.45, 'rgba(52,32,46,.15)');
  gradient.addColorStop(1, 'rgba(52,32,46,0)');
  ink.fillStyle = gradient;
  ink.fillRect(0, 0, 128, 128);

  const texture = new THREE.CanvasTexture(canvas);
  texture.colorSpace = THREE.SRGBColorSpace;
  const shadow = new THREE.MeshBasicMaterial({ map: texture, transparent: true, depthWrite: false });
  for (const [parent, y, z, width, depth] of [
    [stage, 0, -0.48, 3.2, 2.35],
    [workstation, 0.08, 0.90, 5.5, 2.4],
    [keyboard, 0.006, 0, 3.04, 1.43],
    [mousePad, 0.006, 0, 1.73, 1.62],
  ]) {
    const plane = new THREE.Mesh(new THREE.PlaneGeometry(width, depth), shadow);
    plane.rotation.x = -Math.PI / 2;
    plane.position.set(0, y, z);
    parent.add(plane);
  }
}

export function createScene(container) {
  const renderer = new THREE.WebGLRenderer({ alpha: true, antialias: true });
  renderer.setClearColor(0x000000, 0);
  renderer.setPixelRatio(Math.min(window.devicePixelRatio, 2));
  renderer.outputColorSpace = THREE.SRGBColorSpace;
  renderer.toneMapping = THREE.ACESFilmicToneMapping;
  renderer.toneMappingExposure = 1.10;
  renderer.domElement.setAttribute('aria-hidden', 'true');
  container.append(renderer.domElement);
  const bubbles = document.createElement('div');
  bubbles.className = 'press-bubbles';
  bubbles.setAttribute('aria-hidden', 'true');
  container.append(bubbles);

  const scene = new THREE.Scene();
  const camera = new THREE.OrthographicCamera(-3, 3, 2, -2, 0.1, 45);
  camera.position.set(2.50, 4.90, 9.40);
  camera.lookAt(-0.04, 1.48, 0.34);
  camera.updateMatrixWorld();

  scene.add(new THREE.HemisphereLight(0xfff2e4, 0x8c789b, 2.05));
  const keyLight = new THREE.DirectionalLight(0xffe3c2, 2.60);
  keyLight.position.set(-3.5, 6, 4.5);
  scene.add(keyLight);
  const rim = new THREE.DirectionalLight(0xe4deff, 1.55);
  rim.position.set(3.5, 3, -4);
  scene.add(rim);

  const stage = new THREE.Group();
  scene.add(stage);
  const workstation = new THREE.Group();
  stage.add(workstation);
  makeDesk(workstation);
  const cat = makeCat(stage);
  const headRestY = cat.head.position.y;
  const keyboard = new THREE.Group();
  workstation.add(keyboard);
  const keyboards = new Map();
  let activeKeyboard;
  const { mousePad, mouse, controls, setButtons, pawContact } = makeMouse(workstation);
  addShadows(stage, workstation, keyboard, mousePad);
  const keyboardRest = new THREE.Vector3(0.56, deskSurfaceY + 0.28, 0.16);
  const mouseIdle = new THREE.Vector3(-0.58, deskSurfaceY + 0.28, 0.16);
  const rightPaw = makeArm(cat.body, cat.shoulders[0], mouseIdle, -1);
  const leftPaw = makeArm(cat.body, cat.shoulders[1], keyboardRest, 1);
  let externalModel = null;
  const keyboardTarget = new THREE.Vector3();
  const mouseTarget = new THREE.Vector3();
  const bubblePoint = new THREE.Vector3();

  function showPress(target, label) {
    target.getWorldPosition(bubblePoint);
    bubblePoint.y += 0.14;
    bubblePoint.project(camera);
    const { clientWidth: width, clientHeight: height } = container;
    const bubble = document.createElement('span');
    bubble.className = 'press-bubble';
    bubble.textContent = label;
    bubble.addEventListener('animationend', () => bubble.remove(), { once: true });
    if (bubbles.childElementCount >= 8) bubbles.firstElementChild.remove();
    const earlier = [...bubbles.children];
    bubbles.append(bubble);
    const bubbleWidth = bubble.offsetWidth;
    const bubbleHeight = bubble.offsetHeight;
    const margin = Math.min(width / 2, bubbleWidth / 2 + 4);
    const x = THREE.MathUtils.clamp((bubblePoint.x + 1) * width / 2, margin, width - margin);
    const minY = Math.ceil(bubbleHeight * 1.9);
    let y = Math.max((1 - bubblePoint.y) * height / 2, minY);
    for (const other of earlier.reverse()) {
      const horizontalGap = (bubbleWidth + other.offsetWidth) / 2 + 3;
      const verticalGap = Math.max(bubbleHeight, other.offsetHeight) + 4;
      const otherY = Number.parseFloat(other.style.top);
      if (Math.abs(x - Number.parseFloat(other.style.left)) < horizontalGap && Math.abs(y - otherY) < verticalGap) {
        y = Math.max(minY, otherY - verticalGap);
      }
    }
    bubble.style.left = x + 'px';
    bubble.style.top = y + 'px';
  }

  function resize() {
    const { clientWidth: width, clientHeight: height } = container;
    const aspect = Math.max(width, 1) / Math.max(height, 1);
    const halfHeight = Math.max(2.10, 2.86 / aspect);
    camera.left = -halfHeight * aspect;
    camera.right = halfHeight * aspect;
    camera.top = halfHeight;
    camera.bottom = -halfHeight;
    camera.updateProjectionMatrix();
    renderer.setSize(width, height);
  }
  resize();
  new ResizeObserver(resize).observe(container);

  return {
    setExternalModel(next) {
      if (next === externalModel) return;
      externalModel?.dispose();
      externalModel = next;
      cat.body.visible = !next;
      const scale = next?.workstationScale ?? 1;
      // Scale the tabletop and devices around the tabletop height.
      workstation.scale.setScalar(scale);
      workstation.position.y = deskSurfaceY * (1 - scale);
      if (next) stage.add(next.root);
    },
    render(frame, time, dt, { keyboardOrientation, keyboardType = '64', mouseHand, pressBubbles = true }) {
      if (!keyboards.has(keyboardType)) {
        keyboards.set(keyboardType, makeKeyboard(keyboard, keyboardType));
      }
      const layout = keyboards.get(keyboardType);
      if (activeKeyboard !== layout) {
        if (activeKeyboard) activeKeyboard.keyboard.visible = false;
        layout.keyboard.visible = true;
        activeKeyboard = layout;
      }
      const { keys } = layout;
      orientKeyboard(keyboard, keyboardOrientation);
      const mouseSide = positionDesk(keyboard, mousePad, mouseHand, keyboardType);
      const mouseArm = mouseSide < 0 ? rightPaw : leftPaw;
      const keyboardArm = mouseSide < 0 ? leftPaw : rightPaw;
      const pressed = new Set(frame.keys);
      for (const [code, key] of keys) {
        const down = pressed.has(code);
        key.position.y = THREE.MathUtils.damp(key.position.y, down ? 0.226 : 0.280, 35, dt);
      }

      mouse.position.set(frame.mouseX, 0, frame.mouseZ);
      const mouseButtons = frame.buttons | frame.newButtons;
      setButtons(mouseButtons, dt);

      if (!pressBubbles || frame.protectedInput) {
        bubbles.replaceChildren();
      } else {
        for (const code of frame.newKeys) {
          showPress(keys.get(code) ?? keyboard, keyBubbleLabel(code));
        }
        for (const { mask, target, label } of controls) {
          if (frame.newButtons & mask) showPress(target, label);
        }
      }

      const reach = keys.get(frame.reach);
      keyboardTarget.copy(keyboardRest);
      keyboardTarget.x *= -mouseSide;
      if (reach) {
        reach.getWorldPosition(keyboardTarget);
        keyboardTarget.y += 0.160 * workstation.scale.y;
      }
      if (frame.mouseEngaged) {
        mouse.localToWorld(mouseTarget.copy(pawContact));
      } else {
        mouseTarget.copy(mouseIdle);
        mouseTarget.x *= -mouseSide;
      }
      if (externalModel) {
        // The custom model targets actual contact points. The built-in pivots are paw centers.
        keyboardTarget.y -= 0.105 * workstation.scale.y;
        mouseTarget.y -= 0.122 * workstation.scale.y;
        const typing = reach ? keyboardTarget : null;
        const pointing = frame.mouseEngaged ? mouseTarget : null;
        externalModel.update({
          left: mouseSide < 0 ? typing : pointing,
          right: mouseSide < 0 ? pointing : typing,
          dt,
        });
      } else {
        cat.leanToward(reach ? keyboardTarget : null, cat.shoulders[mouseSide < 0 ? 1 : 0], dt);
        keyboardArm.follow(keyboardTarget, 1 - Math.exp(-31 * dt));
        mouseArm.follow(mouseTarget, 1 - Math.exp(-45 * dt));

        cat.animateTail(time, dt, frame);
        cat.animateEars(time, dt, frame);
        cat.head.position.y = headRestY + Math.sin(time * 2.0) * 0.026;
        cat.head.rotation.y = THREE.MathUtils.damp(cat.head.rotation.y, frame.mouseX * 0.27, 15, dt);
        const blink = Math.max(0, 1 - Math.abs(time % 4.6 - 4.30) / 0.115);
        for (const eye of cat.eyes) eye.scale.y = 1 - 0.91 * blink;
      }

      renderer.render(scene, camera);
    },
    animate(handler) {
      renderer.setAnimationLoop(handler);
    },
  };
}
