import { invoke, isTauri } from '@tauri-apps/api/core';
import { listen } from '@tauri-apps/api/event';
import { createScene } from './scene.mjs';
import { createModelPreviewFrame } from './preview-input.mjs';

export { createModelPreviewFrame } from './preview-input.mjs';


const builtin = { id: null, name: '内置橘猫' };
async function readModel(id, manifest) {
  if (id === null) return null;
  const [{ loadExternalModel }, modelJson, glb] = await Promise.all([
    import('./external-model.mjs'),
    manifest ?? invoke('model_library_manifest', { id }),
    invoke('model_library_glb', { id }),
  ]);
  return loadExternalModel(modelJson, glb);
}

function errorText(prefix, error) {
  const detail = typeof error === 'string' ? error : error?.message;
  return detail?.trim() ? `${prefix} ${detail.trim()}` : prefix;
}

function discardDraft(item) {
  if (item?.draft) void invoke('model_library_discard', { id: item.id }).catch((error) => console.error(error));
}

export function startModelManager() {
  document.title = '桌宠模型';
  document.documentElement.classList.add('model-manager-window');
  document.body.innerHTML = `
    <main class="model-manager">
      <header class="model-manager-header">
        <div>
          <h1>桌宠模型</h1>
          <p>当前使用 <strong id="model-current"></strong></p>
        </div>
        <button type="button" id="model-import" disabled>导入模型包…</button>
      </header>

      <div class="model-manager-columns">
        <section class="model-manager-card model-manager-library" aria-labelledby="model-library-heading">
          <h2 id="model-library-heading">模型库</h2>
          <p id="model-drop-hint" hidden>可拖入含有 model.json 和 pet.glb 的文件夹。</p>
          <ul id="model-list"></ul>
        </section>

        <section class="model-manager-card model-manager-preview" aria-labelledby="model-preview-heading">
          <div class="model-manager-preview-header">
            <h2 id="model-preview-heading">模型预览</h2>
            <p id="model-preview-name"></p>
          </div>
          <div id="model-stage" role="img" aria-label="桌宠在键盘和鼠标前的 3D 预览"></div>
          <div class="model-manager-controls">
            <div class="model-manager-group" role="group" aria-labelledby="model-demo-heading">
              <span id="model-demo-heading">预览动作</span>
              <button type="button" data-demo="idle" aria-pressed="true">休息</button>
              <button type="button" data-demo="keyboard" aria-pressed="false">按键</button>
              <button type="button" data-demo="mouse" aria-pressed="false">移动鼠标</button>
            </div>
            <div class="model-manager-group" role="group" aria-labelledby="model-hand-heading">
              <span id="model-hand-heading">鼠标用手</span>
              <button type="button" data-hand="left" aria-pressed="false">左手</button>
              <button type="button" data-hand="right" aria-pressed="true">右手</button>
            </div>
          </div>
        </section>
      </div>

      <footer class="model-manager-footer">
        <p id="model-status" role="status" aria-atomic="true"></p>
        <div class="model-manager-actions">
          <button type="button" id="model-cancel" disabled>取消预览</button>
          <button type="button" id="model-apply" disabled>使用此模型</button>
        </div>
      </footer>
    </main>`;

  const manager = document.querySelector('.model-manager');
  const dropHint = document.querySelector('#model-drop-hint');
  const currentName = document.querySelector('#model-current');
  const previewName = document.querySelector('#model-preview-name');
  const list = document.querySelector('#model-list');
  const importButton = document.querySelector('#model-import');
  const cancelButton = document.querySelector('#model-cancel');
  const applyButton = document.querySelector('#model-apply');
  const status = document.querySelector('#model-status');
  const stage = document.querySelector('#model-stage');
  const demoButtons = [...document.querySelectorAll('[data-demo]')];
  const handButtons = [...document.querySelectorAll('[data-hand]')];
  const native = isTauri();

  let library = { selected: null, models: [] };
  let shown = builtin;
  let phase = 'initial';
  let request = 0;
  let rendererFailed = false;
  let demo = 'idle';
  let hand = 'right';
  let previousTime;
  let scene;
  let unlistenDrag;
  let closed = false;
  const sampleFrame = createModelPreviewFrame();
  const activeItem = () => library.models.find(({ id }) => id === library.selected) ?? builtin;
  const isCandidate = () => shown.draft || shown.id !== library.selected;

  function setStatus(message = '', error = false) {
    status.textContent = message;
    status.toggleAttribute('data-error', error);
  }

  function updateControls() {
    const busy = phase !== 'idle';
    currentName.textContent = activeItem().name;
    previewName.textContent = shown.name;
    importButton.disabled = !native || busy || rendererFailed;
    if (importButton.disabled) manager.removeAttribute('data-file-drag');
    cancelButton.disabled = rendererFailed || !(
      phase === 'preview' || phase === 'pick' || (!busy && isCandidate())
    );
    applyButton.disabled = !native || busy || rendererFailed || !isCandidate();
    applyButton.textContent = shown.draft ? '导入并使用' : '使用此模型';
    for (const button of [...demoButtons, ...handButtons]) button.disabled = rendererFailed;
    for (const [index, button] of [...list.querySelectorAll('button')].entries()) {
      const modelId = index === 0 ? null : library.models[index - 1].id;
      button.disabled = busy || rendererFailed;
      button.setAttribute('aria-pressed', String(!shown.draft && modelId === shown.id));
    }
  }

  function updateList() {
    list.replaceChildren();
    for (const item of [builtin, ...library.models]) {
      const row = document.createElement('li');
      const button = document.createElement('button');
      const name = document.createElement('span');
      button.type = 'button';
      name.textContent = item.name;
      button.append(name);
      if (item.id === library.selected) {
        const active = document.createElement('span');
        active.className = 'model-manager-active';
        active.textContent = '使用中';
        button.append(active);
      }
      button.addEventListener('click', () => select(item));
      row.append(button);
      list.append(row);
    }
    updateControls();
  }

  function render(now) {
    const dt = previousTime === undefined
      ? 1 / 60
      : Math.min(0.05, Math.max(0, (now - previousTime) / 1000));
    previousTime = now;
    scene.render(sampleFrame(demo, now / 1000, hand), now / 1000, dt, { mouseHand: hand });
  }

  function stopPreview(error) {
    if (rendererFailed) return;
    rendererFailed = true;
    request++;
    scene?.animate(null);
    if (phase !== 'apply') discardDraft(shown);
    phase = 'idle';
    setStatus(errorText('无法显示 3D 预览。请关闭窗口后重试。', error), true);
    updateControls();
  }

  function startRequest(nextPhase, message) {
    phase = nextPhase;
    setStatus(message);
    updateControls();
    return ++request;
  }

  function endRequest(token) {
    if (token !== request) return;
    phase = 'idle';
    updateControls();
  }

  async function show(item, token, manifest) {
    const model = await readModel(item.id, manifest);
    if (token !== request) {
      model?.dispose();
      return false;
    }
    const previous = shown;
    scene.setExternalModel(model);
    try {
      render(performance.now());
      shown = item;
    } catch (error) {
      scene.setExternalModel(null);
      shown = builtin;
      throw error;
    } finally {
      if (shown !== previous) discardDraft(previous);
    }
    return true;
  }

  async function restore(token, message = '', failed = false) {
    try {
      const active = activeItem();
      if ((shown.draft || shown.id !== active.id) && !await show(active, token)) return;
      if (token === request) setStatus(message, failed);
    } catch (error) {
      if (token !== request) return;
      discardDraft(shown);
      scene.setExternalModel(null);
      shown = builtin;
      setStatus(errorText(`${message ? `${message} ` : ''}无法加载当前模型，正在预览内置橘猫。`, error), true);
    }
  }

  async function select(item) {
    if (phase !== 'idle' || rendererFailed || (!shown.draft && shown.id === item.id)) return;
    const token = startRequest('preview', '正在加载预览…');
    try {
      if (await show(item, token) && token === request) setStatus();
    } catch (error) {
      if (token === request) await restore(token, errorText('无法预览模型。', error), true);
    } finally {
      endRequest(token);
    }
  }

  async function importPackage(openDraft, initialPhase, message) {
    if (importButton.disabled) return;
    const token = startRequest(initialPhase, message);
    let draft;
    let installed = false;
    try {
      const result = await openDraft();
      if (!result) {
        if (token === request) setStatus();
        return;
      }
      draft = { id: result.id, draft: true };
      if (token !== request) return;
      phase = 'preview';
      setStatus('正在检查并预览模型…');
      updateControls();
      draft.name = JSON.parse(result.manifest).name?.trim();
      installed = await show(draft, token, result.manifest);
      if (installed && token === request) setStatus('预览就绪。确认后会保存并启用此模型。');
    } catch (error) {
      if (token === request) await restore(token, errorText('导入失败。', error), true);
    } finally {
      if (!installed) discardDraft(draft);
      endRequest(token);
    }
  }

  function onModelDrag({ payload }) {
    manager.toggleAttribute('data-file-drag', payload.kind === 'enter' && !importButton.disabled);
    if (importButton.disabled) return;
    if (payload.kind === 'drop') {
      void importPackage(
        () => invoke('model_library_take_drop', { token: payload.token }),
        'preview',
        '正在读取拖入的模型包…',
      );
    } else if (payload.kind === 'error') {
      setStatus(payload.message, true);
    }
  }

  async function cancel() {
    if (cancelButton.disabled) return;
    const token = startRequest('restore', '正在恢复当前模型的预览…');
    try {
      await restore(token);
    } finally {
      endRequest(token);
    }
  }

  async function apply() {
    if (applyButton.disabled) return;
    const token = startRequest('apply', '正在应用模型…');
    try {
      const updated = await invoke('model_library_apply', { id: shown.id });
      if (token !== request) return;
      library = updated;
      shown = activeItem();
      updateList();
      setStatus(`已使用${shown.name}。`);
    } catch (error) {
      if (token === request) setStatus(errorText('无法应用模型。', error), true);
    } finally {
      endRequest(token);
    }
  }

  async function initialize() {
    const token = request;
    try {
      if (!native) {
        if (!rendererFailed) setStatus('请在橘猫桌宠 App 中导入模型包。');
        return;
      }
      if (!rendererFailed) setStatus('正在读取模型库…');
      const stored = await invoke('model_library_list');
      if (token !== request) return;
      library = stored;
      updateList();
      if (!rendererFailed) await restore(token);
    } catch (error) {
      if (token === request && !rendererFailed) setStatus(errorText('无法读取模型库。', error), true);
    } finally {
      endRequest(token);
    }
  }

  for (const button of demoButtons) {
    button.addEventListener('click', () => {
      demo = button.dataset.demo;
      for (const option of demoButtons) option.setAttribute('aria-pressed', String(option === button));
    });
  }
  for (const button of handButtons) {
    button.addEventListener('click', () => {
      hand = button.dataset.hand;
      for (const option of handButtons) option.setAttribute('aria-pressed', String(option === button));
    });
  }
  importButton.addEventListener('click', () => {
    void importPackage(
      () => invoke('model_library_pick'),
      'pick',
      '请选择包含 model.json 和 pet.glb 的文件夹。',
    );
  });
  cancelButton.addEventListener('click', cancel);
  applyButton.addEventListener('click', apply);
  window.addEventListener('pagehide', () => {
    closed = true;
    void unlistenDrag?.().catch(console.error);
    request++;
    scene?.animate(null);
    if (phase !== 'apply') discardDraft(shown);
  }, { once: true });
  if (native) {
    void listen('model-library-drag', onModelDrag, { target: 'models' }).then((unlisten) => {
      if (closed) return unlisten();
      unlistenDrag = unlisten;
      dropHint.hidden = false;
    }).catch(console.error);
  }

  updateList();
  try {
    scene = createScene(stage);
    render(performance.now());
    stage.querySelector('canvas').addEventListener('webglcontextlost', () => stopPreview(), { once: true });
    scene.animate((now) => {
      try {
        render(now);
      } catch (error) {
        stopPreview(error);
      }
    });
  } catch (error) {
    stopPreview(error);
  }
  void initialize();
}
