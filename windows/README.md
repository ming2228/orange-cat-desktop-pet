# 猫咪键盘 · Windows 原生版

Windows 版使用 C++20、Win32、Direct3D 11、DirectComposition、Direct2D 和 DirectWrite。
运行时不依赖 Node.js、浏览器、WebView 或 .NET。共享资源从仓库的 `assets/orange-cat/` 和 `assets/ui/` 打包复制；macOS 源码不参与 Windows 构建。

## 构建和启动

在项目根目录的 PowerShell 中执行：

```powershell
.\windows\bootstrap.ps1
.\windows\build.ps1 -Release
.\windows\dist\OrangeCat\OrangeCat.exe
```

`bootstrap.ps1` 将固定版本 w64devkit 2.11.0 下载并解压到 `windows/.tools/`，无需修改系统 PATH。
已有 MinGW-w64 g++ 工具链时也可直接构建。第三方头文件和许可证已经随源码提供。
发布时复制整个 `windows/dist/OrangeCat/` 文件夹，保留 `resources/`，不要只复制 EXE。

也提供 Visual Studio / Windows SDK 的 CMake 工程：

```powershell
cmake -S windows -B windows/build-msvc -A x64
cmake --build windows/build-msvc --config Release
```

目标为 Windows 10 1703 及以上、Windows 11 x64，显卡需支持 Direct3D feature level 11.0；硬件设备初始化失败时尝试 Windows WARP。
当前会话的实机验证使用本机 Windows 环境，尚未覆盖不同 Windows 版本、不同 GPU 和混合 DPI 多屏设备矩阵。

## 使用

- 程序常驻应用托盘，右键猫咪图标打开菜单。桌宠本体不抢焦点，不显示普通任务栏按钮。
- 默认显示内置橘猫、64 键键盘、不佩戴耳机；默认开启点击穿透；键鼠监控首次启动默认关闭，通过使用引导启用。
- 「桌宠位置 → 自由拖动」临时关闭穿透，通过顶部「↔ 按住拖动」调整，再点「完成」。位置按显示器保存。
- 「桌宠大小…」输入 160–1200 像素的渲染宽度；实际窗口受屏幕可用范围限制，保持 440:360 比例。macOS 源码使用点，Windows 按用户要求使用物理像素。
- 「鼠标移入隐藏」使用 0.18 秒透明度动画，移入渐隐、移出渐显；快速反向移动时从当前透明度接续动画。
- 「外观」切换四种皮肤及无麦/有麦耳机，「键盘类型」选择七种布局。
- 「全屏时自动隐藏」默认关闭。开启后按桌宠所在屏幕检测前台应用全屏，隐藏整个窗口并暂停渲染。退出全屏后恢复，手动隐藏状态保持不变。
- 连续 10 秒没有键鼠或耳机活动后入睡，睡稳后降到 15 FPS；首次输入只唤醒，起身后响应新输入。
- 睡眠 Z 与 macOS 共同读取 `assets/ui/sleep-z.png`，为从原路径、旋转、颜色和描边导出的 96×96 静态 PNG。每 1.05 秒发射一枚，两枚图标以 2.1 秒周期上浮、缩小至 42% 并淡出；按窗口缩放并限制边界，唤醒时清除。
- 耳机根据音频输出活动显示音符；内置猫咪的有麦耳机根据录音会话活动驱动口型。只查询会话状态，不录制音频。
- 「桌宠模型…」打开原生模型管理窗口。选择或拖入含 `model.json` 和 `pet.glb` 的文件夹，预览休息、按键、鼠标和睡觉，再点击「导入并使用」。也可切回内置橘猫或移除模型。
- 从「桌宠模型…」的下拉列表可直接启用内置小黄狗。启用后可在「外观 → 组件」开关面罩、外卖箱、头盔和耳机。戴耳机时，小黄狗会在系统播放音频时显示音符。
- 模型包格式见 [`../docs/external-models.md`](../docs/external-models.md)，可以导入仓库自带的 `examples/cream-bunny-model`。
- 设置位于 `%LOCALAPPDATA%/OrangeCat/settings.json`，导入模型位于同目录的 `Models/`。只有从菜单开启「登录时启动」后才写入当前用户的启动项。

完整对照结果见 [PARITY.md](PARITY.md)，测试证据见 [VALIDATION.md](VALIDATION.md)。

## 系统行为边界

- Windows 没有 macOS 输入监控授权面板，对应菜单保留但禁用；使用引导显示 Windows 实际监控状态。
- macOS 跨 Space 常驻目前未在 Windows 自动等价实现；Windows 任务视图可手动将窗口设为在所有桌面显示。

- 密码框暂停使用 UI Automation 的密码属性。无法获取状态或查询过期时保守暂停；它仍依赖目标应用提供信息，无法保证识别所有自绘密码控件及焦点切换瞬间。
- 全屏使用前台窗口的可见边界、显示器范围和系统独占全屏状态判断。最大化的普通有边框窗口不作为全屏。特殊游戏、反作弊环境和远程桌面需要另行验证。
- 音频按运行中的会话判断，静音流也可能触发音符；特殊驱动、独占访问和设备切换的覆盖范围需要实机验证。
- 跨平台还原目标为相同资源、相同相机和动作规则；系统字体、GPU 和桌面色彩管理可能造成细微画面差异。

## 验证

先构建，再运行：

```powershell
.\windows\test.ps1
npm test
```

原生检查覆盖物理键码、主键盘/小键盘、全屏边界、多屏坐标、隐藏状态恢复、唤醒输入过滤、短按、睡姿、资源完整性以及外部模型落点。
渲染检查导出七种键盘、四种皮肤、耳机、睡姿和奶油兔截图：

```powershell
.\windows\dist\OrangeCat\OrangeCat.exe --smoke-test "$PWD\windows\test-output\manual" "$PWD\examples\cream-bunny-model"
```

`test-output/` 不提交到 Git。`result.json` 表示程序执行成功，截图还需要检查；不能仅凭该文件认定视觉或所有机器兼容性通过。

开发预览：

```powershell
.\windows\dist\OrangeCat\OrangeCat.exe --preview
.\windows\build\test-surface.exe
```

预览使用临时设置、显示可供自动化工具选择的窗口、默认关闭穿透并开启全屏隐藏，不写入正式设置。
测试窗口按 F11 切换全屏，点击计数用于检查穿透，Esc 退出。

## 源码

| 文件 | 职责 |
| --- | --- |
| `src/app.cpp` | 托盘、菜单、桌宠生命周期、帧率、待机和窗口状态 |
| `src/platform.cpp` | Raw Input、密码属性查询、全屏判断、WASAPI、设置和启动项 |
| `src/renderer.cpp`、`shaders/pet.hlsl` | 内置资源、透明 GPU 渲染、共享光照和变形公式 |
| `src/motion.cpp` | 内置猫咪、键帽、鼠标、前爪、睡眠和唤醒动作 |
| `src/effects.hpp`、`src/renderer_effects.cpp` | 图片式睡眠 Z 的绘制、发射与漂浮，以及悬停渐隐渐显 |
| `src/external.cpp`、`src/renderer_external.cpp` | 原生 GLB 解析、动画、逆运动学、蒙皮、变形目标及材质 |
| `src/model_picker.cpp` | 模型导入、预览、切换和移除 |

`vendor/json.hpp` 为 nlohmann/json 3.12.0，`vendor/cgltf.h` 为 cgltf 1.15，均保留 MIT 许可证。
`app.ico` 重用原 macOS 图标的 PNG 图像，执行 `node windows/export-icon.mjs` 可重新封装生成。
