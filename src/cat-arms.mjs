import * as THREE from 'three';

const coat = new THREE.Color(0xe17d36);
const cream = new THREE.Color(0xffe6c4);
const tabby = new THREE.Color(0xaf5227);
const fur = new THREE.MeshStandardMaterial({ vertexColors: true, roughness: 0.82 });
const pawFur = new THREE.MeshStandardMaterial({ color: cream, roughness: 0.85 });
const toeCrease = new THREE.MeshStandardMaterial({ color: 0xca9378, roughness: 0.9 });

const lengthSegments = 24;
const ringSegments = 18;
const { smoothstep } = THREE.MathUtils;

function pawSurface(x, y, z) {
  const lobes = 0.5 + 0.5 * Math.cos((x + 0.05) * Math.PI * 3.2);
  const toeShape = 0.019 * lobes * smoothstep(z, 0.52, 0.95);
  return new THREE.Vector3(
    x * 0.219 * (1 + 0.065 * z),
    y * (0.127 - 0.016 * z) - 0.009 * z,
    z * 0.175 + toeShape,
  );
}

const pawGeometry = new THREE.SphereGeometry(1, 40, 28);
const pawVertices = pawGeometry.attributes.position;
for (let index = 0; index < pawVertices.count; index += 1) {
  const position = pawSurface(pawVertices.getX(index), pawVertices.getY(index), pawVertices.getZ(index));
  pawVertices.setXYZ(index, position.x, position.y, position.z);
}
pawGeometry.computeVertexNormals();

const toeSeams = [-1, 1].map((side) => {
  const curvePoints = [0.65, 0.75, 0.85, 0.91].map((z) => {
    const x = side * (0.30 + (z - 0.65) * 0.24);
    const y = Math.sqrt(1 - x * x - z * z);
    const point = pawSurface(x, y, z);
    point.y += 0.0015;
    return point;
  });
  return new THREE.TubeGeometry(new THREE.CatmullRomCurve3(curvePoints), 12, 0.0045, 6, false);
});

function makePaw(parent, restingPaw) {
  const paw = new THREE.Group();
  paw.name = 'front paw';
  paw.position.copy(restingPaw);
  paw.add(new THREE.Mesh(pawGeometry, pawFur));
  for (const seam of toeSeams) paw.add(new THREE.Mesh(seam, toeCrease));
  parent.add(paw);
  return paw;
}

function makeLimbGeometry(outward) {
  const vertices = (lengthSegments + 1) * ringSegments;
  const positions = new THREE.Float32BufferAttribute(new Float32Array(vertices * 3), 3);
  const normals = new THREE.Float32BufferAttribute(new Float32Array(vertices * 3), 3);
  const colors = new THREE.Float32BufferAttribute(new Float32Array(vertices * 3), 3);
  positions.setUsage(THREE.DynamicDrawUsage);
  normals.setUsage(THREE.DynamicDrawUsage);

  const color = new THREE.Color();
  const indices = [];
  for (let ring = 0; ring <= lengthSegments; ring += 1) {
    const progress = ring / lengthSegments;
    for (let segment = 0; segment < ringSegments; segment += 1) {
      const index = ring * ringSegments + segment;
      const next = ring * ringSegments + (segment + 1) % ringSegments;
      if (ring < lengthSegments) {
        indices.push(index, next, index + ringSegments, next, next + ringSegments, index + ringSegments);
      }
      const outside = Math.cos(segment * 2 * Math.PI / ringSegments) * outward;
      const stripeCenter = 0.41 + 0.055 * outside;
      const stripe = (1 - smoothstep(Math.abs(progress - stripeCenter), 0.025, 0.075))
        * smoothstep(outside, -0.2, 0.8) * 0.70;
      const sock = smoothstep(progress + 0.065 * outside, 0.69, 0.9);
      color.copy(coat).lerp(tabby, stripe).lerp(cream, sock);
      colors.setXYZ(index, color.r, color.g, color.b);
    }
  }
  const geometry = new THREE.BufferGeometry();
  geometry.setAttribute('position', positions);
  geometry.setAttribute('normal', normals);
  geometry.setAttribute('color', colors);
  geometry.setIndex(indices);
  return geometry;
}

export function makeArm(parent, shoulder, restingPaw, outward) {
  const pawWorld = restingPaw.clone();
  const pawLocal = parent.worldToLocal(restingPaw.clone());
  const paw = makePaw(parent, pawLocal);
  const geometry = makeLimbGeometry(outward);
  const limb = new THREE.Mesh(geometry, fur);
  limb.name = 'front limb';
  // The curve's bounds change as the paw reaches across the desk.
  limb.frustumCulled = false;
  parent.add(limb);

  const start = shoulder.clone();
  // Keep the curve's direction at the shoulder stable as the paw reaches across the desk.
  const exit = start.clone().add(new THREE.Vector3(0.19 * outward, -0.14, 0.23));
  const curve = new THREE.CubicBezierCurve3(start, exit, new THREE.Vector3(), new THREE.Vector3());
  const along = new THREE.Vector3();
  const center = new THREE.Vector3();
  const tangent = new THREE.Vector3();
  const width = new THREE.Vector3();
  const depth = new THREE.Vector3();
  const position = new THREE.Vector3();
  const normal = new THREE.Vector3();
  const up = new THREE.Vector3(0, 1, 0);
  const sideways = new THREE.Vector3(1, 0, 0);
  const firstSpan = new THREE.Vector3().subVectors(exit, start);
  const middleSpan = new THREE.Vector3();
  const lastSpan = new THREE.Vector3();
  const ring = Array.from({ length: ringSegments }, (_, index) => {
    const angle = index * 2 * Math.PI / ringSegments;
    return [Math.cos(angle), Math.sin(angle)];
  });

  function updateLimb() {
    along.subVectors(paw.position, start);
    const length = along.length();
    const bend = smoothstep(length, 0.08, 0.62);
    curve.v3.copy(paw.position);
    curve.v3.z -= 0.065 * bend;
    curve.v3.y += 0.025 * bend;
    if (length < 0.05) curve.v3.z += 0.05;
    curve.v2.copy(start).lerp(curve.v3, 0.72);
    curve.v2.x += 0.09 * outward * bend;
    curve.v2.y += 0.10 * bend;

    middleSpan.subVectors(curve.v2, curve.v1);
    lastSpan.subVectors(curve.v3, curve.v2);
    const { position: positions, normal: normals } = geometry.attributes;

    for (let index = 0; index <= lengthSegments; index += 1) {
      const progress = index / lengthSegments;
      const remaining = 1 - progress;
      curve.getPoint(progress, center);
      tangent.copy(firstSpan).multiplyScalar(remaining * remaining)
        .addScaledVector(middleSpan, 2 * remaining * progress)
        .addScaledVector(lastSpan, progress * progress);
      if (tangent.lengthSq() < 1e-8) tangent.set(0, 0, 1);
      tangent.normalize();
      width.crossVectors(up, tangent);
      if (width.lengthSq() < 1e-8) width.copy(sideways);
      width.normalize();
      depth.crossVectors(tangent, width);

      const radius = 0.184 - 0.052 * smoothstep(progress, 0, 1);
      const wrist = 1 - 0.17 * smoothstep(progress, 0.77, 1);
      for (let segment = 0; segment < ringSegments; segment += 1) {
        const [x, y] = ring[segment];
        const vertex = index * ringSegments + segment;
        position.copy(center).addScaledVector(width, x * radius).addScaledVector(depth, y * radius * wrist);
        normal.copy(width).multiplyScalar(x).addScaledVector(depth, y / wrist).normalize();
        positions.setXYZ(vertex, position.x, position.y, position.z);
        normals.setXYZ(vertex, normal.x, normal.y, normal.z);
      }
    }
    positions.needsUpdate = true;
    normals.needsUpdate = true;
    paw.rotation.y = THREE.MathUtils.clamp(Math.atan2(along.x, Math.max(0.30, along.z)) * 0.30, -0.34, 0.34);
  }

  updateLimb();
  return {
    follow(target, factor) {
      // Smooth in world space so the paw can stay on a key while the body leans.
      const settled = pawWorld.distanceToSquared(target) < 1e-9;
      pawWorld.lerp(target, settled ? 1 : factor);
      parent.worldToLocal(pawLocal.copy(pawWorld));
      if (paw.position.equals(pawLocal)) return;
      paw.position.copy(pawLocal);
      updateLimb();
    },
  };
}
