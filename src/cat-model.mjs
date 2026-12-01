import * as THREE from 'three';

const surface = (color, roughness = 0.82) => new THREE.MeshStandardMaterial({ color, roughness });
const coat = surface(0xe17d36);
const stripe = surface(0xad512a);
const cream = surface(0xffe6c4);
const warmCream = surface(0xffd8aa);
const earPink = surface(0xd98976);
const softPink = surface(0xedaa92);
const nose = surface(0xb65c56, 0.52);
const ink = surface(0x402623, 0.64);
const whisker = surface(0xffe7c8);
const fleck = surface(0xd29976);

const eyeRim = surface(0x573327, 0.58);
const iris = surface(0xb5793e, 0.57);
const pupil = surface(0x351e1b, 0.42);
const glint = new THREE.MeshBasicMaterial({ color: 0xfff6e2 });
const sage = surface(0x498474, 0.74);
const brass = surface(0xdb9e43, 0.46);
const brassShadow = surface(0x795026, 0.67);

const sphere = new THREE.SphereGeometry(1, 42, 30);
const point = (x, y, z) => new THREE.Vector3(x, y, z);

function mesh(parent, geometry, material) {
  const object = new THREE.Mesh(geometry, material);
  parent.add(object);
  return object;
}

function ellipsoid(parent, material, x, y, z, width, height, depth) {
  const object = mesh(parent, sphere, material);
  object.position.set(x, y, z);
  object.scale.set(width, height, depth);
  return object;
}

function roundedShape(parent, shape, material, depth, bevel) {
  return mesh(parent, new THREE.ExtrudeGeometry(shape, {
    depth, bevelEnabled: true, bevelSize: bevel, bevelThickness: bevel, bevelSegments: 6, curveSegments: 24,
  }), material);
}

function curvedLine(parent, material, coordinates, radius) {
  const curve = new THREE.CatmullRomCurve3(coordinates.map(([x, y, z]) => point(x, y, z)));
  return mesh(parent, new THREE.TubeGeometry(curve, 24, radius, 7), material);
}

function shapedSurface(parent, material, height, widthAt, depthAt) {
  const geometry = sphere.clone();
  const position = geometry.getAttribute('position');
  for (let i = 0; i < position.count; i += 1) {
    const vertical = position.getY(i);
    position.setXYZ(i, position.getX(i) * widthAt(vertical), vertical * height,
      position.getZ(i) * depthAt(vertical));
  }
  geometry.computeVertexNormals();
  mesh(parent, geometry, material);
  return (x, y) => {
    const vertical = THREE.MathUtils.clamp(y / height, -1, 1);
    return depthAt(vertical) * Math.sqrt(Math.max(0, 1 - vertical ** 2 - (x / widthAt(vertical)) ** 2));
  };
}

function surfacePatch(parent, material, outline, center, front, lift = 0.012) {
  const ring = outline.slice();
  if (ring[0].equals(ring.at(-1))) ring.pop();
  if (THREE.ShapeUtils.isClockWise(ring)) ring.reverse();
  const positions = [center.x, center.y, front(center.x, center.y) + lift];
  const indices = [];
  const bands = 9;
  const count = ring.length;
  for (let band = 1; band <= bands; band += 1) {
    const spread = band / bands;
    for (const edge of ring) {
      const x = THREE.MathUtils.lerp(center.x, edge.x, spread);
      const y = THREE.MathUtils.lerp(center.y, edge.y, spread);
      positions.push(x, y, front(x, y) + lift);
    }
    for (let i = 0; i < count; i += 1) {
      const next = (i + 1) % count;
      const outer = 1 + (band - 1) * count;
      if (band === 1) {
        indices.push(0, outer + i, outer + next);
      } else {
        const inner = outer - count;
        indices.push(inner + i, outer + i, outer + next, inner + i, outer + next, inner + next);
      }
    }
  }
  const geometry = new THREE.BufferGeometry();
  geometry.setAttribute('position', new THREE.Float32BufferAttribute(positions, 3));
  geometry.setIndex(indices);
  geometry.computeVertexNormals();
  mesh(parent, geometry, material);
}

function marking(parent, front, points, width) {
  const curve = new THREE.CubicBezierCurve(...points.map(([x, y]) => new THREE.Vector2(x, y)));
  const outer = [];
  const inner = [];
  for (let step = 0; step <= 20; step += 1) {
    const t = step / 20;
    const center = curve.getPoint(t);
    const tangent = curve.getTangent(t);
    const edge = new THREE.Vector2(-tangent.y, tangent.x).multiplyScalar(width * Math.sin(Math.PI * t) ** 0.72);
    outer.push(center.clone().add(edge));
    inner.push(center.clone().sub(edge));
  }
  surfacePatch(parent, stripe, outer.concat(inner.reverse().slice(1, -1)), curve.getPoint(0.5), front);
}

function earTwitch(age, duration) {
  if (age < 0 || age >= duration) return 0;
  return Math.sin(Math.PI * age / duration) ** 2;
}

function makeEar(head, side) {
  const silhouette = new THREE.Shape();
  silhouette.moveTo(-0.30, 0);
  silhouette.bezierCurveTo(-0.28, 0.18, -0.14, 0.44, 0.07, 0.58);
  silhouette.bezierCurveTo(0.14, 0.63, 0.19, 0.57, 0.20, 0.48);
  silhouette.bezierCurveTo(0.26, 0.30, 0.24, 0.10, 0.22, -0.04);
  silhouette.bezierCurveTo(0.05, -0.12, -0.16, -0.10, -0.30, 0);
  const ear = new THREE.Group();
  ear.name = side < 0 ? 'right ear' : 'left ear';
  ear.position.set(side * 0.59, 0.49, -0.11);
  const restingRoll = -side * 0.24;
  const restingYaw = side * 0.17;
  ear.rotation.set(0, restingYaw, restingRoll);
  ear.scale.x = side;
  ear.scale.y = 0.88;
  head.add(ear);

  roundedShape(ear, silhouette, coat, 0.13, 0.064);
  const lining = roundedShape(ear, silhouette, earPink, 0.027, 0.026);
  lining.scale.set(0.68, 0.74, 0.56);
  lining.position.set(0, 0.058, 0.183);
  curvedLine(ear, softPink, [[-0.11, 0.12, 0.204], [-0.067, 0.22, 0.217], [0.036, 0.35, 0.213]], 0.015);
  ellipsoid(ear, warmCream, -0.08, 0.10, 0.186, 0.109, 0.060, 0.036).rotation.z = 0.25;

  const { clamp, damp } = THREE.MathUtils;
  const idleOffset = side < 0 ? 0.8 : 3.9;
  const pressDelay = side < 0 ? 0 : 0.048;
  let lastPress = -Infinity;
  let turn = 0;

  return (time, dt, { mouseEngaged, mouseX, newKeys, newButtons }) => {
    const pointer = mouseEngaged ? clamp(mouseX / 0.45, -1, 1) : 0;
    turn = damp(turn, pointer * (pointer * side >= 0 ? 0.14 : 0.07), 9, dt);
    if ((newKeys.length || newButtons) && time - lastPress >= 0.33) lastPress = time;

    const press = earTwitch(time - lastPress - pressDelay, 0.26);
    const idle = earTwitch((time + idleOffset) % 7.1, 0.29);
    const sway = Math.sin(time * 1.55 + idleOffset);
    ear.rotation.set(
      0.025 * sway + 0.13 * press - 0.16 * idle,
      restingYaw + turn + side * 0.075 * idle,
      restingRoll + 0.018 * sway + side * (0.075 * press - 0.13 * idle),
    );
  };
}

function makeTail(body) {
  const tail = new THREE.Group();
  tail.position.set(0.53, 0.42, -0.77);
  body.add(tail);
  const curve = new THREE.CatmullRomCurve3([
    point(0, 0, 0), point(0.43, 0.17, -0.21), point(0.87, 0.53, -0.34),
    point(1.02, 1.03, -0.37), point(0.92, 1.38, -0.29), point(0.75, 1.58, -0.13),
  ]);
  const sections = 80;
  const radial = 22;
  const geometry = new THREE.TubeGeometry(curve, sections, 1, radial, false);
  const positions = geometry.getAttribute('position');
  const normals = geometry.getAttribute('normal');
  const colors = [];
  const tone = new THREE.Color();
  const bands = [[0.22, 0.30], [0.41, 0.50], [0.59, 0.69], [0.77, 0.87]];
  for (let segment = 0; segment <= sections; segment += 1) {
    const t = segment / sections;
    const center = curve.getPointAt(t);
    const rounding = Math.sqrt(1 - THREE.MathUtils.smoothstep(t, 0.925, 1));
    const radius = (0.176 - 0.073 * t) * rounding;
    for (let side = 0; side <= radial; side += 1) {
      const index = segment * (radial + 1) + side;
      positions.setXYZ(index, center.x + normals.getX(index) * radius,
        center.y + normals.getY(index) * radius, center.z + normals.getZ(index) * radius);
      const wave = 0.015 * Math.sin(side / radial * Math.PI * 2);
      const amount = bands.reduce((weight, [start, end]) => Math.max(weight,
        THREE.MathUtils.smoothstep(t + wave, start, start + 0.020) *
        (1 - THREE.MathUtils.smoothstep(t + wave, end - 0.020, end))), 0);
      tone.copy(coat.color).lerp(stripe.color, amount);
      tone.lerp(warmCream.color, THREE.MathUtils.smoothstep(t + wave, 0.88, 0.93));
      colors.push(tone.r, tone.g, tone.b);
    }
  }
  geometry.setAttribute('color', new THREE.Float32BufferAttribute(colors, 3));
  geometry.computeVertexNormals();
  // Precompute two bends so the rings keep their stripes and the base stays attached.
  geometry.morphTargetsRelative = true;
  geometry.morphAttributes.position = [];
  geometry.morphAttributes.normal = [];
  const vertex = new THREE.Vector3();
  const { damp, clamp } = THREE.MathUtils;
  for (const offset of [point(-0.33, 0.17, 0.20), point(0.08, -0.32, 0.14)]) {
    const offsets = new THREE.Float32BufferAttribute(new Float32Array(positions.count * 3), 3);
    const bentPositions = positions.clone();
    for (let segment = 0; segment <= sections; segment += 1) {
      const flex = Math.max(0, (segment / sections - 0.18) / 0.82) ** 2;
      for (let side = 0; side <= radial; side += 1) {
        const index = segment * (radial + 1) + side;
        offsets.setXYZ(index, offset.x * flex, offset.y * flex, offset.z * flex);
        vertex.fromBufferAttribute(positions, index).addScaledVector(offset, flex);
        bentPositions.setXYZ(index, vertex.x, vertex.y, vertex.z);
      }
    }
    const bent = new THREE.BufferGeometry();
    bent.setIndex(geometry.index);
    bent.setAttribute('position', bentPositions);
    bent.computeVertexNormals();
    const bentNormals = bent.getAttribute('normal');
    for (let i = 0; i < bentNormals.count; i += 1) {
      bentNormals.setXYZ(i, bentNormals.getX(i) - normals.getX(i),
        bentNormals.getY(i) - normals.getY(i), bentNormals.getZ(i) - normals.getZ(i));
    }
    geometry.morphAttributes.position.push(offsets);
    geometry.morphAttributes.normal.push(bentNormals);
  }

  const fur = mesh(tail, geometry, new THREE.MeshStandardMaterial({ vertexColors: true, roughness: 0.82 }));
  let phase = 0;
  let activity = 0;
  let pointerLean = 0;
  let lastFlick = -Infinity;
  const flickDuration = 0.36;

  function animate(time, dt, { mouseEngaged, mouseX, keys, newKeys, newButtons }) {
    activity = damp(activity, mouseEngaged || keys.length ? 1 : 0, 5, dt);
    phase += (1.70 + activity * 1.35) * dt;
    pointerLean = damp(pointerLean, mouseEngaged ? clamp(mouseX / 0.5, -1, 1) * 0.10 : 0, 8, dt);
    tail.rotation.y = Math.sin(phase) * (0.14 + 0.08 * activity) - pointerLean;

    if ((newKeys.length || newButtons) && time - lastFlick >= flickDuration) lastFlick = time;
    const age = (time - lastFlick) / flickDuration;
    const flick = age < 1 ? Math.sin(Math.PI * age) ** 2 : 0;
    fur.morphTargetInfluences[0] = Math.sin(phase - 0.60) * (0.46 + 0.17 * activity) + 0.34 * flick;
    fur.morphTargetInfluences[1] = Math.sin(phase * 0.73 + 0.78) * 0.32 + 0.78 * flick;
  }

  return { tail, animate };
}

function makeTorso(body) {
  const torso = new THREE.Group();
  torso.name = 'torso';
  torso.position.set(0, 1.00, -0.38);
  body.add(torso);
  const front = shapedSurface(torso, coat, 0.99,
    (y) => 0.62 - 0.18 * y + 0.075 * Math.exp(-((y - 0.34) ** 2) / 0.22),
    (y) => 0.64 - 0.055 * y);
  const bib = new THREE.Shape();
  bib.moveTo(0, 0.78);
  bib.bezierCurveTo(0.16, 0.76, 0.28, 0.61, 0.32, 0.39);
  bib.bezierCurveTo(0.39, 0.12, 0.44, -0.18, 0.42, -0.40);
  bib.bezierCurveTo(0.37, -0.63, 0.23, -0.75, 0, -0.77);
  bib.bezierCurveTo(-0.23, -0.75, -0.37, -0.63, -0.42, -0.40);
  bib.bezierCurveTo(-0.44, -0.18, -0.39, 0.12, -0.32, 0.39);
  bib.bezierCurveTo(-0.28, 0.61, -0.16, 0.76, 0, 0.78);
  surfacePatch(torso, cream, bib.getPoints(16), new THREE.Vector2(0, -0.06), front);

  for (const side of [-1, 1]) {
    const haunch = ellipsoid(body, coat, side * 0.48, 0.34, -0.41, 0.31, 0.31, 0.50);
    haunch.rotation.y = side * 0.21;
    const hindPaw = ellipsoid(body, warmCream, side * 0.46, 0.13, 0.014, 0.22, 0.12, 0.27);
    hindPaw.rotation.y = side * 0.29;
    for (const offset of [-0.067, 0.067]) {
      curvedLine(body, fleck, [[side * 0.46 + offset, 0.20, 0.21],
        [side * 0.46 + offset, 0.17, 0.252], [side * 0.46 + offset, 0.135, 0.268]], 0.008);
    }
  }

  const collar = mesh(body, new THREE.TorusGeometry(0.41, 0.033, 12, 56), sage);
  collar.rotation.x = Math.PI / 2;
  collar.position.set(0, 1.64, -0.325);
  collar.scale.y = 1.10;
  ellipsoid(body, brass, 0, 1.575, 0.155, 0.058, 0.062, 0.033);
  curvedLine(body, brassShadow, [[-0.028, 1.555, 0.183], [0, 1.544, 0.191], [0.028, 1.555, 0.183]], 0.006);
  return torso;
}

function makeEyes(head, front) {
  const oval = (x, y, width, height) =>
    new THREE.EllipseCurve(x, y, width, height).getPoints(48).slice(0, -1);
  const outline = new THREE.Shape();
  outline.moveTo(-0.209, -0.022);
  outline.bezierCurveTo(-0.216, 0.103, -0.136, 0.190, -0.036, 0.197);
  outline.bezierCurveTo(0.095, 0.214, 0.195, 0.140, 0.206, 0.015);
  outline.bezierCurveTo(0.222, -0.117, 0.123, -0.212, -0.006, -0.217);
  outline.bezierCurveTo(-0.128, -0.223, -0.201, -0.144, -0.209, -0.022);
  return [-1, 1].map((side) => {
    const eye = new THREE.Group();
    const x = side * 0.376;
    const y = 0.067;
    const z = front(x, y);
    eye.position.set(x, y, z);
    head.add(eye);
    const lens = (dx, dy) => front(x + dx, y + dy) - z + Math.max(0, 0.012 - 0.24 * (dx * dx + dy * dy));
    const layer = (material, points, cx, cy, lift) =>
      surfacePatch(eye, material, points, new THREE.Vector2(cx, cy), lens, lift);
    layer(eyeRim, outline.getPoints(14), 0, 0, 0.014);
    layer(iris, oval(0, -0.022, 0.187, 0.181), 0, -0.022, 0.019);
    layer(pupil, oval(-0.008, 0.012, 0.180, 0.170), -0.008, 0.012, 0.024);
    layer(glint, oval(-0.070, 0.074, 0.040, 0.044), -0.070, 0.074, 0.030);
    layer(glint, oval(0.052, -0.066, 0.016, 0.018), 0.052, -0.066, 0.030);
    return eye;
  });
}

function makeFace(head, front) {
  const mask = new THREE.Shape();
  mask.moveTo(0, -0.203);
  mask.bezierCurveTo(0.10, -0.135, 0.23, -0.124, 0.34, -0.176);
  mask.bezierCurveTo(0.52, -0.197, 0.65, -0.203, 0.68, -0.287);
  mask.bezierCurveTo(0.71, -0.43, 0.44, -0.56, 0.20, -0.62);
  mask.bezierCurveTo(0.07, -0.68, -0.07, -0.68, -0.20, -0.62);
  mask.bezierCurveTo(-0.44, -0.56, -0.71, -0.43, -0.68, -0.287);
  mask.bezierCurveTo(-0.65, -0.203, -0.52, -0.197, -0.34, -0.176);
  mask.bezierCurveTo(-0.23, -0.124, -0.10, -0.135, 0, -0.203);
  surfacePatch(head, cream, mask.getPoints(22), new THREE.Vector2(0, -0.36), front);

  for (const side of [-1, 1]) {
    marking(head, front, [[0.02 * side, 0.45], [0.12 * side, 0.54], [0.23 * side, 0.61], [0.36 * side, 0.60]], 0.035);
    marking(head, front, [[0.19 * side, 0.43], [0.27 * side, 0.49], [0.44 * side, 0.53], [0.60 * side, 0.49]], 0.049);
    marking(head, front, [[0.90 * side, 0.17], [0.83 * side, 0.14], [0.71 * side, 0.10], [0.64 * side, 0.045]], 0.039);
    marking(head, front, [[0.89 * side, -0.065], [0.82 * side, -0.079], [0.74 * side, -0.105], [0.65 * side, -0.13]], 0.032);

    ellipsoid(head, cream, side * 0.178, -0.231, 0.582, 0.25, 0.14, 0.145);
    for (const [x, y, z, radius] of [[0.187, -0.217, 0.728, 0.013], [0.239, -0.228, 0.723, 0.010], [0.22, -0.264, 0.719, 0.010]]) {
      ellipsoid(head, fleck, side * x, y, z, radius, radius, 0.006);
    }
    for (const offset of [0, -0.055]) {
      curvedLine(head, whisker, [
        [side * 0.35, -0.241 + offset, 0.712],
        [side * 0.54, -0.255 + offset, 0.671],
        [side * 0.713, -0.239 + offset * 1.4, 0.603],
      ], 0.007);
    }
    curvedLine(head, ink, [[0, -0.256, 0.738], [side * 0.075, -0.302, 0.719],
      [side * 0.145, -0.313, 0.709], [side * 0.208, -0.28, 0.720]], 0.014);
  }

  const triangle = new THREE.Shape();
  triangle.moveTo(-0.068, 0.023);
  triangle.bezierCurveTo(-0.027, 0.048, 0.027, 0.048, 0.068, 0.023);
  triangle.bezierCurveTo(0.083, 0.007, 0.055, -0.017, 0.020, -0.046);
  triangle.quadraticCurveTo(0, -0.062, -0.020, -0.046);
  triangle.bezierCurveTo(-0.055, -0.017, -0.083, 0.007, -0.068, 0.023);
  const noseMesh = roundedShape(head, triangle, nose, 0.025, 0.014);
  noseMesh.position.set(0, -0.167, 0.713);
  curvedLine(head, ink, [[0, -0.199, 0.734], [0, -0.229, 0.75], [0, -0.256, 0.738]], 0.012);
}

export function makeCat(parent) {
  const body = new THREE.Group();
  const restingX = 0.045;
  body.position.set(restingX, 0, -0.13);
  parent.add(body);
  const { tail, animate: animateTail } = makeTail(body);
  const torso = makeTorso(body);
  // Keep both arm openings in torso space so they move with the body.
  const shoulders = [-1, 1].map((side) =>
    point(0.31 * side, 0.45, 0.13).add(torso.position));

  const head = new THREE.Group();
  head.position.set(0, 2.24, -0.32);
  head.scale.set(0.82, 0.87, 0.86);
  body.add(head);
  const animateRightEar = makeEar(head, -1);
  const animateLeftEar = makeEar(head, 1);
  function animateEars(time, dt, frame) {
    animateRightEar(time, dt, frame);
    animateLeftEar(time, dt, frame);
  }
  const front = shapedSurface(head, coat, 0.775,
    (y) => 0.99 * (1 - 0.060 * y + 0.080 * Math.exp(-((y + 0.31) ** 2) / 0.16)),
    (y) => 0.69 + 0.055 * Math.exp(-((y + 0.16) ** 2) / 0.24));
  makeFace(head, front);
  const eyes = makeEyes(head, front);
  const { clamp, damp, smoothstep } = THREE.MathUtils;

  function leanToward(target, shoulder, dt) {
    const distance = target ? Math.hypot(
      target.x - restingX - shoulder.x, target.z - body.position.z - shoulder.z,
    ) : 0;
    const reach = smoothstep(distance, 1.00, 2.42);
    const across = target ? clamp((target.x - restingX) / 1.65, -1, 1) * reach : 0;
    head.rotation.z = damp(head.rotation.z, -0.10 * across, 18, dt);
    head.rotation.x = damp(head.rotation.x, 0.06 * reach, 18, dt);
    body.rotation.x = damp(body.rotation.x, 0.17 * reach, 9, dt);
    body.rotation.z = damp(body.rotation.z, -0.13 * across, 9, dt);
    body.position.x = damp(body.position.x, restingX + 0.23 * across, 9, dt);
  }

  return { body, tail, head, eyes, shoulders, leanToward, animateTail, animateEars };
}
