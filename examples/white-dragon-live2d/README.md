# 白龙娘 Live2D 拆分初稿

## 文件

- `white-dragon-live2d.psd` 有 46 个栅格图层。画布为 1448 × 1086，8 位 RGB，带 sRGB 配置和透明通道。图层从前景到背景按遮挡关系排列。
- `parts.zip` 内含逐件透明 PNG 和 `parts-layout.json`。JSON 记录裁边前的画布坐标、部件顺序和建议轴心。L 和 R 指角色自身的左右。
- `parts-overview.png` 是逐件检视图。`neutral.png` 是从分层数据合成的中立坐姿。

## 部件

- 脸部包括脸底、眉毛、左右眼白、虹膜、上睫毛、嘴、可见的尖耳和耳饰。
- 头发分刘海、左右侧发和左右后发，发饰与双角单独一层。
- 双臂各分上臂、上段衣袖、前臂衣袖、袖扣、腕饰和手。鼠标手与键盘手沿用原画姿态。
- 躯干、裙摆、大腿至小腿露出区域、鞋、双翼和整条尾巴各自分层。
- 台面、键盘、鼠标、鼠标垫独立。原有静止细线和零散边缘存入 `Edge_Details`。

台面和键鼠的遮挡区使用 ImageGen 补绘。脸底、袖口和翼根需要边绑定边检查遮挡边缘。此稿沿用原画的右手鼠标构图。左手换位和大幅度转身需要对应的手型、袖子及遮挡补绘。

## Cubism 绑定

把 PSD 导入 Cubism Editor 的建模工作区，确认各层转换为 ArtMesh，再按以下关系制作参数。 [Cubism PSD 导入手册](https://docs.live2d.com/en/cubism-editor-manual/psd-import/)

| 动作 | 建议参数与绑定 |
| --- | --- |
| 待机和眨眼 | `ParamBreath` 带动胸口，`ParamEyeLOpen` 和 `ParamEyeROpen` 用眼白与虹膜的裁切和上眼睑关键形状。后发、双翼和尾巴各自挂轻摆。 |
| 右手移动鼠标 | 肩、肘、腕按顺序建立旋转变形器。`ParamMouseX` 和 `ParamMouseY` 归一化为 −1 至 1，鼠标和手掌共用落点。 |
| 左手按键 | `ParamKeyReachX` 划分左、中、右三个伸手姿势，`ParamKeyPress` 用指尖下压姿势，键帽反馈交给程序绘制。 |

本机未找到 Cubism Editor。已用独立 PSD 读取器核对 46 层的名称、顺序、坐标和透明数据，并重合成验证。实际导入、变形器绑定和 `.moc3` 导出待在 Cubism Editor 中完成。 [嵌入格式导出手册](https://docs.live2d.com/en/cubism-editor-manual/export-moc3-motion3-files/)
