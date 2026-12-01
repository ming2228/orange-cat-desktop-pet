import { invoke, isTauri } from '@tauri-apps/api/core';
import { listen } from '@tauri-apps/api/event';
import { createPetMotion, restingInput } from './motion.mjs';
import { createScene } from './scene.mjs';
import { browserInput } from './preview-input.mjs';
import './style.css';

async function syncExternalModel(overlay, container) {
  const notice = document.querySelector('#render-error');
  const builtinLabel = container.getAttribute('aria-label');
  let revision = 0;
  async function select(id) {
    const request = ++revision;
    notice.hidden = true;
    if (id === null) {
      overlay.setExternalModel(null);
      container.setAttribute('aria-label', builtinLabel);
      return;
    }
    try {
      const [{ loadExternalModel }, manifest, bytes] = await Promise.all([
        import('./external-model.mjs'),
        invoke('model_library_manifest', { id }),
        invoke('model_library_glb', { id }),
      ]);
      const model = await loadExternalModel(manifest, bytes);
      if (request !== revision) {
        model.dispose();
        return;
      }
      overlay.setExternalModel(model);
      container.setAttribute('aria-label', '正在操作鼠标和键盘的自定义桌宠');
    } catch (error) {
      if (request !== revision) return;
      overlay.setExternalModel(null);
      container.setAttribute('aria-label', builtinLabel);
      notice.textContent = '自定义模型无法加载，已显示默认橘猫。可以在「桌宠模型…」重新选择。';
      notice.hidden = false;
      console.error(error);
    }
  }
  try {
    await listen('model-selection-changed', ({ payload }) => { void select(payload); });
  } catch (error) {
    console.error(error);
  }
  const request = revision;
  const { selected } = await invoke('model_library_list');
  if (request === revision) await select(selected);
}

function start() {
  const container = document.querySelector('#pet');
  const overlay = createScene(container);
  if (isTauri()) void syncExternalModel(overlay, container).catch(console.error);
  const motion = createPetMotion();
  const readInput = isTauri() ? () => invoke('input_frame') : browserInput();
  const positionControls = document.querySelector('#position-controls');
  const finishPosition = document.querySelector('#finish-position');
  const positionError = document.querySelector('#position-error');
  finishPosition.addEventListener('click', async () => {
    finishPosition.disabled = true;
    positionError.hidden = true;
    try {
      await invoke('finish_position');
      positionControls.hidden = true;
    } catch {
      positionError.hidden = false;
    } finally {
      finishPosition.disabled = false;
    }
  });
  let frame = restingInput;
  let desk = {};
  let previous = null;
  let pending = false;

  overlay.animate((now) => {
    const seconds = previous === null ? 1 / 60 : Math.min((now - previous) / 1000, 0.05);
    previous = now;
    overlay.render(motion.update(frame, seconds, desk.mouseHand), now / 1000, seconds, desk);
    if (frame.dx || frame.dy || frame.buttonPresses || frame.keyPresses?.length) {
      frame = { ...frame, dx: 0, dy: 0, buttonPresses: 0, keyPresses: [] };
    }

    if (!pending) {
      pending = true;
      Promise.resolve(readInput()).then((sample) => {
        frame = sample;
        desk = {
          keyboardOrientation: sample.keyboardOrientation,
          keyboardType: sample.keyboardType,
          mouseHand: sample.mouseHand,
          pressBubbles: sample.pressBubbles,
        };
        positionControls.hidden = !sample.positionEditing;
        if (positionControls.hidden) positionError.hidden = true;
      }).catch(() => {
        frame = restingInput;
      }).finally(() => {
        pending = false;
      });
    }
  });
}

const page = new URLSearchParams(window.location.search);
if (page.get('dragon2d') === '1') {
  import('./white-dragon-preview.mjs')
    .then(({ startWhiteDragonPreview }) => startWhiteDragonPreview())
    .catch((error) => {
      const message = document.querySelector('#render-error');
      message.textContent = '白龙娘 2D 预览无法加载。';
      message.hidden = false;
      console.error(error);
    });
} else if (page.get('models') === '1') {
  Promise.all([import('./model-manager.mjs'), import('./model-manager.css')])
    .then(([{ startModelManager }]) => startModelManager())
    .catch((error) => {
      const message = document.querySelector('#render-error');
      message.textContent = '无法打开桌宠模型窗口。请关闭窗口后重试。';
      message.hidden = false;
      console.error(error);
    });
} else if (page.get('guide') === '1') {
  Promise.all([import('./guide.mjs'), import('./guide.css')])
    .then(([{ startGuide }]) => startGuide())
    .catch((error) => {
      const message = document.querySelector('#render-error');
      message.textContent = '无法打开使用引导。请关闭窗口后重试。';
      message.hidden = false;
      console.error(error);
    });
} else {
  try {
    start();
  } catch (error) {
    document.querySelector('#render-error').hidden = false;
    console.error(error);
  }
}
