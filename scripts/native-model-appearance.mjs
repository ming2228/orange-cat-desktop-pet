const identifier = /^[A-Za-z0-9_-]{1,64}$/;
export const componentNodeIndex = '__catKeyboardSourceNodeIndex';

export function textureMap(texture) {
  const { image, wrapS, wrapT, minFilter, magFilter } = texture;
  return { image, wrapS, wrapT, minFilter, magFilter };
}

export async function prepareAppearance(appearance, document, parser, scene) {
  const invalid = () => new Error('模型外观配置无效，请检查皮肤、贴图和组件节点。');
  const object = value => value !== null && typeof value === 'object' && !Array.isArray(value);
  function options(value, max, reserved = []) {
    if (!Array.isArray(value) || value.length > max) throw invalid();
    const seen = new Set(reserved);
    for (const entry of value) {
      if (!object(entry) || typeof entry.id !== 'string' || !identifier.test(entry.id) || seen.has(entry.id) ||
          typeof entry.name !== 'string' || !entry.name.trim() || entry.name.trim().length > 60 ||
          /[\u0000-\u001f\u007f]/u.test(entry.name)) throw invalid();
      seen.add(entry.id);
    }
    return value;
  }

  if (appearance !== undefined && !object(appearance)) throw invalid();
  const skins = options(appearance?.skins ?? [], 16, ['original']);
  const components = options(appearance?.components ?? [], 32);
  const defaultSkin = appearance?.defaultSkin ?? 'original';
  if (defaultSkin !== 'original' && !skins.some(skin => skin.id === defaultSkin)) throw invalid();

  const meshes = new Map();
  const nodes = new Map();
  scene.traverse(node => {
    const index = node.userData[componentNodeIndex];
    if (index !== undefined) nodes.set(index, node);
    if (node.isMesh) meshes.set(node, { alternateMaps: [], componentIDs: [] });
  });

  const findUnique = (entries, name) => {
    if (typeof name !== 'string' || !name) throw invalid();
    const index = entries?.findIndex(entry => entry.name === name) ?? -1;
    if (index < 0 || entries.findLastIndex(entry => entry.name === name) !== index) throw invalid();
    return index;
  };

  for (const skin of skins) {
    if (!Array.isArray(skin.textures) || !skin.textures.length || skin.textures.length > 32) throw invalid();
    const known = new Set();
    for (const item of skin.textures) {
      if (!object(item) || !Number.isInteger(item.texture) || !document.textures?.[item.texture]) throw invalid();
      const material = findUnique(document.materials, item.material);
      if (known.has(material)) throw invalid();
      known.add(material);
      const texture = await parser.getDependency('texture', item.texture);
      if (!texture?.image) throw invalid();
      let matched = false;
      for (const [mesh, bindings] of meshes) {
        if (parser.associations.get(mesh.material)?.materials !== material) continue;
        const channel = mesh.material.map?.channel ?? 0;
        if (!mesh.geometry.attributes[channel ? 'uv' + channel : 'uv']) throw invalid();
        bindings.alternateMaps.push({ id: skin.id, ...textureMap(texture) });
        matched = true;
      }
      if (!matched) throw invalid();
    }
  }

  const usedNodes = new Set();
  const musicNoteAnchors = [];
  for (const component of components) {
    if (component.defaultVisible !== undefined && typeof component.defaultVisible !== 'boolean') throw invalid();
    if (!Array.isArray(component.nodes) || !component.nodes.length || component.nodes.length > 32) throw invalid();
    const componentRoots = component.nodes.map(name => nodes.get(findUnique(document.nodes, name)));
    for (const node of componentRoots) {
      if (!node || usedNodes.has(node)) throw invalid();
      usedNodes.add(node);
      let matched = false;
      node.traverse(child => {
        const bindings = meshes.get(child);
        if (!bindings) return;
        if (!bindings.componentIDs.includes(component.id)) bindings.componentIDs.push(component.id);
        matched = true;
      });
      if (!matched) throw invalid();
    }
    if (component.musicNoteAnchors !== undefined) {
      const names = component.musicNoteAnchors;
      if (!Array.isArray(names) || names.length !== 2 || names[0] === names[1]) throw invalid();
      const anchors = names.map(name => nodes.get(findUnique(document.nodes, name)));
      const belongsToComponent = anchor => {
        for (let node = anchor; node; node = node.parent) {
          if (componentRoots.includes(node)) return true;
        }
        return false;
      };
      if (!anchors.every(belongsToComponent)) throw invalid();
      musicNoteAnchors.push({ component: component.id, anchors });
    }
  }

  return {
    meshes,
    musicNoteAnchors,
    catalog: {
      skins: skins.map(({ id, name }) => ({ id, name: name.trim() })),
      components: components.map(({ id, name, defaultVisible }) => ({ id, name: name.trim(), defaultVisible: defaultVisible ?? false })),
      defaultSkin,
    },
  };
}
