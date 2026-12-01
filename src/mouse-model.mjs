import * as THREE from 'three';

const finish = (color, roughness) => new THREE.MeshStandardMaterial({ color, roughness });
const foot = finish(0xa3948d, 0.78);
const chassis = finish(0xccbbaa, 0.62);
const shell = finish(0xeee2d1, 0.62);
const buttons = finish(0xeee2d1, 0.65);
const rubber = finish(0x514746, 0.90);
const tread = finish(0x756965, 0.86);
const wheelHub = finish(0xb89e7d, 0.57);

function crown(x, z) {
  const hump = Math.exp(-(((z + 0.15) / 0.255) ** 2));
  return 0.319 + 0.079 * hump - 0.094 * (x / 0.26) ** 2 - 0.037 * Math.max(0, z / 0.40);
}

// Tessellate the panels from the center to the rim to carry the shell's curvature.
function curvedPanel(outline, centerX, centerZ, top, bottom, roundover) {
  const rim = outline.getPoints(12);
  if (rim[0].equals(rim.at(-1))) rim.pop();
  if (!THREE.ShapeUtils.isClockWise(rim)) rim.reverse();
  const positions = [0, top(centerX, centerZ), 0];
  const indices = [];
  const bands = 12;
  const count = rim.length;
  for (let band = 1; band <= bands; band += 1) {
    const outer = 1 + (band - 1) * count;
    const progress = band / bands;
    const edgeDrop = roundover * THREE.MathUtils.smoothstep(progress, 0.83, 1);
    for (const [index, edge] of rim.entries()) {
      const x = THREE.MathUtils.lerp(centerX, edge.x, progress);
      const z = THREE.MathUtils.lerp(centerZ, edge.y, progress);
      positions.push(x - centerX, top(x, z) - edgeDrop, z - centerZ);
      const next = (index + 1) % count;
      if (band === 1) {
        indices.push(0, outer + index, outer + next);
      } else {
        const inner = outer - count;
        indices.push(inner + index, outer + index, outer + next, inner + index, outer + next, inner + next);
      }
    }
  }

  const topRim = 1 + (bands - 1) * count;
  const bottomRim = topRim + count;
  for (const [index, edge] of rim.entries()) {
    positions.push(edge.x - centerX, bottom(edge.x, edge.y), edge.y - centerZ);
    const next = (index + 1) % count;
    indices.push(topRim + index, bottomRim + index, topRim + next,
      topRim + next, bottomRim + index, bottomRim + next);
  }

  const geometry = new THREE.BufferGeometry();
  geometry.setAttribute('position', new THREE.Float32BufferAttribute(positions, 3));
  geometry.setIndex(indices);
  geometry.computeVertexNormals();
  return geometry;
}

function footprint() {
  const shape = new THREE.Shape();
  shape.moveTo(0, -0.401);
  shape.bezierCurveTo(0.152, -0.401, 0.242, -0.320, 0.252, -0.193);
  shape.bezierCurveTo(0.264, -0.076, 0.229, 0.074, 0.235, 0.179);
  shape.bezierCurveTo(0.245, 0.326, 0.162, 0.398, 0, 0.399);
  shape.bezierCurveTo(-0.162, 0.398, -0.245, 0.326, -0.235, 0.179);
  shape.bezierCurveTo(-0.229, 0.074, -0.264, -0.076, -0.252, -0.193);
  shape.bezierCurveTo(-0.242, -0.320, -0.152, -0.401, 0, -0.401);
  return shape;
}

function palmShell() {
  const shape = new THREE.Shape();
  shape.moveTo(0, -0.400);
  shape.bezierCurveTo(0.151, -0.400, 0.241, -0.320, 0.251, -0.193);
  shape.bezierCurveTo(0.257, -0.140, 0.251, -0.082, 0.245, -0.049);
  shape.quadraticCurveTo(0.132, -0.019, 0, -0.025);
  shape.quadraticCurveTo(-0.132, -0.019, -0.245, -0.049);
  shape.bezierCurveTo(-0.251, -0.082, -0.257, -0.140, -0.251, -0.193);
  shape.bezierCurveTo(-0.241, -0.320, -0.151, -0.400, 0, -0.400);
  return shape;
}

function leftButton() {
  const shape = new THREE.Shape();
  shape.moveTo(0.054, -0.010);
  shape.quadraticCurveTo(0.147, -0.009, 0.243, -0.034);
  shape.bezierCurveTo(0.238, 0.042, 0.226, 0.101, 0.234, 0.179);
  shape.bezierCurveTo(0.244, 0.326, 0.161, 0.398, 0.010, 0.398);
  shape.lineTo(0.010, 0.200);
  shape.quadraticCurveTo(0.010, 0.176, 0.029, 0.172);
  shape.quadraticCurveTo(0.054, 0.165, 0.054, 0.145);
  shape.closePath();
  const geometry = curvedPanel(shape, 0.128, 0.18, crown, (x, z) => crown(x, z) - 0.032, 0.012);
  const button = new THREE.Mesh(geometry, buttons);
  button.position.set(0.128, 0, 0.18);
  return button;
}

function scrollWheel() {
  const group = new THREE.Group();
  group.position.set(0, 0.313, 0.076);
  const tire = new THREE.Mesh(new THREE.CylinderGeometry(0.060, 0.060, 0.070, 40), rubber);
  tire.rotation.z = Math.PI / 2;
  const hub = new THREE.Mesh(new THREE.CylinderGeometry(0.041, 0.041, 0.077, 32), wheelHub);
  hub.rotation.z = Math.PI / 2;
  group.add(tire, hub);
  const ridge = new THREE.BoxGeometry(0.058, 0.005, 0.007);
  for (let index = 0; index < 18; index += 1) {
    const angle = index * Math.PI / 9;
    const grip = new THREE.Mesh(ridge, tread);
    grip.position.set(0, Math.cos(angle) * 0.060, Math.sin(angle) * 0.060);
    grip.rotation.x = angle;
    group.add(grip);
  }
  return group;
}

export function makeMouseModel(parent, padHeight) {
  const mouse = new THREE.Group();
  const outline = footprint();
  const rear = new THREE.Mesh(curvedPanel(palmShell(), 0, -0.193, crown, (x, z) => crown(x, z) - 0.066, 0.036), shell);
  rear.position.z = -0.193;
  // The cat uses the mouse from behind its nose (+Z), so its left button is on +X.
  const left = leftButton();
  const right = left.clone();
  right.position.x *= -1;
  right.scale.x = -1;
  const wheel = scrollWheel();
  const rim = new THREE.Mesh(curvedPanel(outline, 0, 0, () => padHeight + 0.026, () => padHeight, 0.006), foot);
  rim.scale.set(1.008, 1, 1.008);
  const body = new THREE.Mesh(curvedPanel(outline, 0, 0, (x, z) => crown(x, z) - 0.058,
    () => padHeight + 0.017, 0.012), chassis);
  mouse.add(
    rim, body, rear, left, right, wheel,
  );
  parent.add(mouse);

  const controls = [
    { mask: 1, label: 'Left Click', target: left, travel: 0.031 },
    { mask: 2, label: 'Right Click', target: right, travel: 0.031 },
    { mask: 4, label: 'Middle Click', target: wheel, travel: 0.039 },
  ];
  const restingHeights = controls.map(({ target }) => target.position.y);
  const restingContact = crown(0, -0.12) + 0.122;
  const pawContact = new THREE.Vector3(0, restingContact, -0.12);

  function setButtons(pressed, dt) {
    let active = 0;
    let contactX = 0;
    for (const [index, { mask, target, travel }] of controls.entries()) {
      const down = Boolean(pressed & mask);
      const height = restingHeights[index] - (down ? travel : 0);
      target.position.y = THREE.MathUtils.damp(target.position.y, height, 42, dt);
      if (down) {
        active += 1;
        contactX += target.position.x;
      }
    }
    pawContact.set(active ? contactX * 0.68 / active : 0, restingContact - (active ? 0.031 : 0),
      active ? -0.045 : -0.12);
  }

  return { mouse, controls, setButtons, pawContact };
}
