import { createPetMotion } from './motion.mjs';
import { browserInput, createModelPreviewFrame } from './preview-input.mjs';
import { createWhiteDragon2D } from './white-dragon-2d.mjs';
import './white-dragon-preview.css';

export async function startWhiteDragonPreview() {
  document.title = '白龙娘 · 2D 桌宠';
  document.documentElement.classList.add('dragon-preview-page');
  const preview = document.querySelector('#pet');
  preview.removeAttribute('aria-label');
  preview.classList.add('dragon-preview');
  preview.innerHTML = `
    <header class="dragon-preview-header">
      <div>
        <h1>白龙娘 <span>2D</span></h1>
        <p>在页面里按键、移动或点击鼠标。</p>
      </div>
      <div class="dragon-preview-controls" role="group" aria-label="动作预览">
        <button type="button" data-mode="live" aria-pressed="true">实时键鼠</button>
        <button type="button" data-mode="idle" aria-pressed="false">待机</button>
        <button type="button" data-mode="keyboard" aria-pressed="false">按键</button>
        <button type="button" data-mode="mouse" aria-pressed="false">移动鼠标</button>
      </div>
    </header>
    <div class="dragon-preview-stage" aria-busy="true">
      <p class="dragon-preview-loading" role="status">正在加载立绘</p>
    </div>`;

  const stage = preview.querySelector('.dragon-preview-stage');
  const renderer = await createWhiteDragon2D(stage);
  stage.querySelector('.dragon-preview-loading').remove();
  stage.setAttribute('aria-busy', 'false');

  const readInput = browserInput();
  const motion = createPetMotion();
  const demoFrame = createModelPreviewFrame();
  const buttons = [...preview.querySelectorAll('[data-mode]')];
  let mode = 'live';
  let previous;
  for (const button of buttons) {
    button.addEventListener('click', () => {
      mode = button.dataset.mode;
      for (const control of buttons) control.setAttribute('aria-pressed', String(control === button));
    });
  }
  function draw(now) {
    const time = now / 1000;
    const dt = previous === undefined ? 1 / 60 : Math.min(time - previous, 0.05);
    previous = time;
    const live = motion.update(readInput(), dt, 'right');
    const simulated = demoFrame(mode, time, 'right');
    renderer.render(mode === 'live' ? live : simulated, time, dt);
    requestAnimationFrame(draw);
  }
  requestAnimationFrame(draw);
}
