import { invoke } from '@tauri-apps/api/core';

const permissionActions = {
  guide_enable: '启用输入监控',
  guide_open_settings: '打开系统设置',
};

export function describeGuideStatus(status) {
  const authorized = Boolean(status?.inputMonitoring && status.permissionGranted);
  const checks = {
    keyboard: authorized && Boolean(status.keyboardSeen),
    mouse: authorized && Boolean(status.mouseSeen),
  };
  let action = null;
  let permissionText = '正在检查输入监控状态…';
  if (status && !status.inputMonitoring) {
    action = 'guide_enable';
    permissionText = '输入监控尚未开启。开启后，请在 macOS 系统设置中允许橘猫桌宠。';
  } else if (status && !status.permissionGranted) {
    action = 'guide_open_settings';
    permissionText = '请在「隐私与安全性 → 输入监控」允许橘猫桌宠。若系统要求，请退出并重新打开。';
  } else if (authorized) {
    permissionText = '输入监控已授权。';
  }
  return { action, permissionText, checks, canFinish: checks.keyboard && checks.mouse };
}

export function startGuide() {
  document.title = '橘猫桌宠使用引导';
  document.documentElement.classList.add('guide-window');
  document.body.innerHTML = `
    <main class="guide">
      <header class="guide-intro">
        <h1>设置橘猫桌宠</h1>
        <p>让橘猫在你使用其他 App 时，跟着键盘和鼠标一起动。</p>
      </header>

      <section class="guide-card" aria-labelledby="guide-permission-heading">
        <h2 id="guide-permission-heading">开启输入监控</h2>
        <p id="guide-permission" role="status"></p>
        <button type="button" class="guide-control" id="guide-permission-action" hidden></button>
      </section>

      <section class="guide-card" aria-labelledby="guide-test-heading">
        <h2 id="guide-test-heading">测试键鼠联动</h2>
        <p>切到访达或其他 App，按一下 <kbd>W</kbd>，再移动鼠标。</p>
        <div class="guide-checks" role="status">
          <div class="guide-check" id="guide-keyboard">
            <strong>键盘</strong><span>等待按键</span>
          </div>
          <div class="guide-check" id="guide-mouse">
            <strong>鼠标</strong><span>等待移动</span>
          </div>
        </div>
      </section>

      <p id="guide-error" class="guide-error" role="alert" hidden></p>
      <footer class="guide-footer">
        <button type="button" class="guide-control guide-quiet" id="guide-skip">稍后再说</button>
        <button type="button" class="guide-control guide-primary" id="guide-finish" disabled>完成</button>
      </footer>
    </main>`;

  const permission = document.querySelector('#guide-permission');
  const permissionAction = document.querySelector('#guide-permission-action');
  const keyboard = document.querySelector('#guide-keyboard');
  const mouse = document.querySelector('#guide-mouse');
  const finish = document.querySelector('#guide-finish');
  const skip = document.querySelector('#guide-skip');
  const error = document.querySelector('#guide-error');
  let status = null;
  let polling = false;
  let busy = false;

  function render() {
    const view = describeGuideStatus(status);
    if (permission.textContent !== view.permissionText) permission.textContent = view.permissionText;
    permissionAction.hidden = !view.action;
    if (view.action && permissionAction.textContent !== permissionActions[view.action]) {
      permissionAction.textContent = permissionActions[view.action];
    }
    permissionAction.disabled = busy;
    finish.disabled = busy || !view.canFinish;
    skip.disabled = busy;

    for (const [element, detected, waiting] of [
      [keyboard, view.checks.keyboard, '等待按键'],
      [mouse, view.checks.mouse, '等待移动'],
    ]) {
      element.classList.toggle('guide-detected', detected);
      const state = element.querySelector('span');
      const text = detected ? '已检测到' : waiting;
      if (state.textContent !== text) state.textContent = text;
    }
  }

  function showError(message) {
    error.hidden = !message;
    if (error.textContent !== message) error.textContent = message;
  }

  async function refresh() {
    if (busy || polling) return;
    const oldStatus = status;
    polling = true;
    try {
      status = await invoke('guide_status');
      if (!oldStatus && !busy) showError('');
    } catch {
      status = null;
      if (!busy) showError('暂时无法读取授权状态。请稍候重试。');
    } finally {
      polling = false;
      render();
    }
  }

  async function runAction(command) {
    if (busy || !command) return;
    busy = true;
    showError('');
    render();
    try {
      await invoke(command);
      if (command === 'guide_finish') window.clearInterval(timer);
    } catch {
      showError('暂时无法完成操作。请重试。');
    } finally {
      busy = false;
      render();
      if (command !== 'guide_finish') void refresh();
    }
  }

  permissionAction.addEventListener('click', () => void runAction(describeGuideStatus(status).action));
  finish.addEventListener('click', () => void runAction('guide_finish'));
  skip.addEventListener('click', () => void runAction('guide_finish'));
  const timer = window.setInterval(refresh, 450);
  window.addEventListener('pagehide', () => window.clearInterval(timer), { once: true });
  render();
  void refresh();
}
