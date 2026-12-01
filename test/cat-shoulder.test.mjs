import assert from 'node:assert/strict';
import test from 'node:test';
import { Box3, DoubleSide, Group, Mesh, Raycaster, Vector3 } from 'three';
import { makeArm, makeCat } from '../src/model.mjs';

test('the seated silhouette has a tall chest beneath a smaller head', () => {
  const stage = new Group();
  const cat = makeCat(stage);
  const torso = stage.getObjectByName('torso');
  const chest = new Box3().setFromObject(torso).getSize(new Vector3());
  const head = new Box3().setFromObject(cat.head).getSize(new Vector3());
  assert.ok(chest.y > chest.x * 1.35, 'the seated chest is taller than it is wide');
  assert.ok(chest.y > head.y * 1.12, 'the chest is taller than the head including the ears');
});

test('both front legs start inside the torso at rest and throughout long reaches', () => {
  const stage = new Group();
  const cat = makeCat(stage);
  const torso = stage.getObjectByName('torso').children[0];
  stage.updateMatrixWorld(true);
  const torsoBounds = new Box3().setFromObject(torso);
  for (const shoulder of cat.shoulders) {
    const height = cat.body.localToWorld(shoulder.clone()).y;
    const position = (height - torsoBounds.min.y) / (torsoBounds.max.y - torsoBounds.min.y);
    assert.ok(position > 0.7 && position < 0.8, 'front legs start at shoulder height');
  }
  const material = torso.material.clone();
  material.side = DoubleSide;
  const shell = new Mesh(torso.geometry, material);
  shell.matrixWorld.copy(torso.matrixWorld);
  const ray = new Raycaster();
  const forward = new Vector3(0, 0, 1);
  const origin = new Vector3();
  const vertex = new Vector3();

  for (const [index, side] of [-1, 1].entries()) {
    const rest = new Vector3(side * 0.74, 0.54, 0.51);
    const targets = [rest, new Vector3(side * 1.85, 0.44, 1.40), new Vector3(-side * 2.40, 0.38, 0.36)];
    let baseline;
    for (const target of targets) {
      makeArm(cat.body, cat.shoulders[index], target, side);
      const limb = cat.body.children.at(-1).geometry;
      const vertices = limb.getAttribute('position');
      // The third corner of the first triangle starts the second ring.
      const rootSize = limb.index.getX(2);
      const root = [];
      for (let i = 0; i < rootSize; i += 1) {
        vertex.fromBufferAttribute(vertices, i).applyMatrix4(cat.body.matrixWorld);
        ray.set(origin.set(vertex.x, vertex.y, -2), forward);
        const hits = ray.intersectObject(shell);
        assert.ok(hits.length >= 2 && hits[0].point.z + 0.01 < vertex.z && vertex.z < hits.at(-1).point.z - 0.01,
          `side ${side} root vertex ${i} emerged from the torso at paw position ${target.toArray()}`);
        root.push(vertex.toArray());
      }
      if (baseline) assert.deepEqual(root, baseline, 'paw movement should not rotate the shoulder opening');
      baseline = root;
      cat.body.remove(...cat.body.children.slice(-2));
    }
  }
  material.dispose();
});
