# 外部桌宠模型规范 v1

## 导入示例

1. 打开猫咪键盘，在菜单栏猫头菜单选择「桌宠模型…」。
2. 将 [奶油兔](../examples/cream-bunny-model) 文件夹从访达拖入「桌宠模型」窗口，或点「导入模型包…」选择它。一次可以导入一个文件夹，两个模型文件应位于文件夹顶层。
3. 在预览中试一下休息、按键、鼠标和睡觉，确认体型、落点和睡姿后点「导入并使用」。要换回橘猫，在同一窗口选择「内置橘猫」并点「使用此模型」。

奶油兔示例带有双前肢蒙皮、掌面落点、休息动画和睡姿。仓库已附带可直接导入的文件。若修改示例源码，可在项目根目录运行 `npm ci`，再生成对应的 `pet.glb`。

```sh
node scripts/generate-cream-bunny.mjs
```

## 文件夹结构

```text
my-pet/
├── model.json
└── pet.glb
```

- `model.json` 是 UTF-8 JSON，最大 64 KiB。
- `pet.glb` 是 glTF 2.0 二进制文件，最大 25 MiB。几何、蒙皮、动画和贴图都打包在 GLB 内。贴图使用内嵌 PNG 或 JPEG。导出时关闭依赖额外解码器的压缩，例如 Draco、Meshopt 和 KTX2 纹理。
- GLB 的单个数据访问器最多含 1,000,000 个元素，例如一个网格属性或一条动画轨道的采样数据。
- 文件名精确使用上述写法。导入时选择文件夹。

macOS 和 Windows 原生版支持基础色、金属度和粗糙度、法线、遮蔽和自发光贴图，以及蒙皮、骨骼动画和位置、法线变形目标。建议按 glTF 2.0 的标准金属度和粗糙度材质导出。原生版每张贴图最长边为 4096 像素，网格总计最多 100 万顶点和 300 万索引。

需要保留高饱和度配色的受光材质，可以在 GLB 的材质 `extras` 中设置 `"catKeyboardPreserveColor": true`。内置小黄狗的黄色外毛和腹部使用此设置，场景灯光仍提供明暗。

## model.json

```json
{
  "schemaVersion": 1,
  "name": "奶油兔",
  "forward": "+Z",
  "scale": 1,
  "seat": "Seat",
  "arms": {
    "left": {
      "shoulder": "L_Shoulder",
      "elbow": "L_Elbow",
      "wrist": "L_Wrist",
      "contact": "L_Contact"
    },
    "right": {
      "shoulder": "R_Shoulder",
      "elbow": "R_Elbow",
      "wrist": "R_Wrist",
      "contact": "R_Contact"
    }
  },
  "animations": {
    "idle": "Idle",
    "sleep": "Sleep"
  }
}
```

| 字段 | 要求 |
| --- | --- |
| `schemaVersion` | 数字 `1`。 |
| `name` | 桌宠模型窗口显示的名称。去掉首尾空白后为 1–60 个字符，可用中文等本地化文字。 |
| `forward` | GLB 中角色面朝的方向，取 `"+Z"`、`"-Z"`、`"+X"` 或 `"-X"`。 |
| `scale` | GLB 单位换算成桌宠场景单位的统一倍率，范围 `0.05` 至 `20`。 |
| `workstationScale` | 可选，台面、键盘和鼠标组的倍率，范围 `0.75` 至 `1`，默认 `1`。台面顶面的场景高度固定。 |
| `seat` | 坐姿定位节点的名称。节点放在角色臀部正下方的地面上。 |
| `arms.left`、`arms.right` | 分别填写角色自身的左、右前肢。每侧提供肩、肘、腕、掌面落点的 GLB 节点名称。 |
| `arms.left.followForearm`、`arms.right.followForearm` | 可选，布尔值，默认 `false`。设为 `true` 时，手掌按伸手方向适度调整水平朝向，掌面落点仍对准键鼠目标。 |
| `animations.idle` | 可选。清醒时循环播放的休息动画。 |
| `animations.sleep` | 可选。按清醒姿势到睡姿制作 GLB 动画，入睡时正向播放并定格在末帧，唤醒时反向播放。片段可调整前肢和面部姿势，座位标记及其祖先节点应保持静止。省略时，模型进入静止待机。 |
| `animations.triggers` | 可选。将 GLB 动画绑定到组件显示或系统音频播放。见下方耳机示例。 |

清单引用的节点和动画名称必须与 GLB 一致，在 GLB 内各自唯一，使用 1–64 个英文字母、数字或下划线，区分大小写。被引用的节点都放在 GLB 的默认场景中。两侧前肢各自使用独立的骨骼和落点。

## 可选外观

模型包可以在 `model.json` 增加 `appearance`。原生版按模型保存外观选择。没有这个字段的旧模型包仍可导入。

```json
{
  "appearance": {
    "defaultSkin": "original",
    "skins": [
      {
        "id": "dark",
        "name": "深色",
        "textures": [{ "material": "Body", "texture": 1 }]
      }
    ],
    "components": [
      {
        "id": "headset",
        "name": "耳机",
        "nodes": ["Headset"],
        "defaultVisible": false,
        "musicNoteAnchors": ["NoteLeft", "NoteRight"]
      }
    ]
  }
}
```

- `skins` 和 `components` 可以分别提供。每个选项使用稳定、唯一的 `id` 和显示名称 `name`。
- 皮肤中的 `material` 对应 GLB 中唯一的材质名。`texture` 是 GLB 的 `textures` 数组下标，从 0 开始。替换的是基础色贴图，沿用原材质的 UV 和颜色因子，使用替换贴图自身的采样设置。贴图须内嵌在 GLB 中。
- `original` 是内置的「原始外观」选项。省略 `defaultSkin` 时使用原始外观，也可以指定某个皮肤的 `id` 作为默认值。
- 组件的每个 `nodes` 条目对应 GLB 默认场景里的一个唯一节点名。隐藏组件会隐藏这些节点下的网格。嵌套组件的网格在其所属组件都显示时才会绘制。省略 `defaultVisible` 时，组件默认隐藏。
- 可用可选字段 `musicNoteAnchors` 在 macOS 和 Windows 上启用内置音符效果。填写两个不同的节点名，两个节点都要位于该组件分支中，可使用耳罩外侧的空节点。多个带音符的组件同时可见时，使用清单中第一个组件的音符起点。

## 动画触发器

在 `pet.glb` 导出 `HeadsetPutOn` 和 `HeadsetMusic` 两个片段，再把下面的配置合并到现有 `model.json`。保留已有的 `animations.idle` 和 `animations.sleep`。

```json
{
  "appearance": {
    "components": [
      { "id": "headset", "name": "耳机", "nodes": ["Headset"], "defaultVisible": false }
    ]
  },
  "animations": {
    "triggers": [
      {
        "trigger": "componentShown",
        "component": "headset",
        "clip": "HeadsetPutOn",
        "playback": "once"
      },
      {
        "trigger": "musicPlaying",
        "component": "headset",
        "clip": "HeadsetMusic",
        "playback": "loop"
      }
    ]
  }
}
```

| `trigger` | `playback` | 播放规则 |
| --- | --- | --- |
| `componentShown` | `once` | 用户在「外观 → 组件」中把耳机从隐藏切换为显示时，播一次戴入动作。启动时恢复保存的佩戴状态，或导入时显示默认组件，会直接进入对应外观。 |
| `musicPlaying` | `loop` | 耳机可见、角色清醒且 App 检测到系统音频输出活动时循环播放。系统音频活动也包括视频等声音。音频活动结束或耳机隐藏后，退出循环。 |

- `component` 填组件的 `id`。每个组件对每种触发条件最多声明一次。
- App 按网格的实际可见状态判断触发条件。隐藏外层组件使耳机完全不可见时，也会取消耳机的动画。
- `clip` 填 GLB 中唯一的动画名，片段须有正时长，轨道目标须位于默认场景中。轨道可以控制配件或角色其他部位，例如头部，但应避开座位标记、前肢控制节点及其祖先。
- 音频已在播放时戴上耳机，先播完戴入动作，再根据音频状态决定是否进入循环。摘下耳机立即取消该组件的触发动画。
- 触发动画与清醒动画控制同一轨道时，以触发动画为准。一次性动画优先于循环动画，结束后交回相应的循环或清醒动画。让戴入动作的末帧与正常佩戴姿势对齐，并让循环动画首尾衔接。

## 制作模型

1. 用坐姿制作角色，导出的 GLB 使用 Y 轴向上。桌宠会将角色正面转向场景的 `+Z`，并把 `seat` 对齐到场景坐标 `(0.045, 0, -0.13)`。对齐后，角色自己的左侧是 `+X`，右侧是 `-X`。
2. 为两只前肢分别绑定 `肩 → 肘 → 腕 → 掌面落点`。每个节点必须是前一个节点的直接子节点。肩、肘、腕是有实际顶点权重的蒙皮关节，落点可以用空节点，放到接触键面或鼠标时应贴合的掌面位置。给肘部保留轻微弯曲，肩到肘、肘到腕都要有长度，骨骼使用正数等比缩放。可参考奶油兔的场景尺度，角色高约 3.1，单侧肩至肘加肘至腕的长度约 1.6。超出前肢可达范围的键鼠点会限制在可达位置。
3. 如需空闲动画，可为头、耳、尾等细节加关键帧。坐姿节点、前肢节点及这些节点的祖先保持静止，由应用定位角色并驱动前肢。
4. 导出 GLB 并填写清单。如果使用 Blender，在 glTF 2.0 导出器选 glTF Binary (`.glb`) 格式，勾选 `Y Up`，导出蒙皮与所需动画。重新检查导出后的节点名称、层级及正面方向，再填写 `forward`。可参阅 [Blender glTF 2.0 导出文档](https://docs.blender.org/manual/en/latest/addons/scene_gltf2.html)。
5. 导入模型，在预览里检查角色是否坐在桌后、掌面是否贴合键鼠，以及前肢弯曲时蒙皮是否自然。切换菜单中的鼠标用手，用桌面键鼠确认另一侧也能跟随。

macOS 和 Windows 的内置小黄狗沿用内置橘猫的前爪轨迹和前肢曲线。外部模型也可以采用这种画法。左右前肢各用一个不透明的蒙皮网格，并在 GLB 节点的 `extras` 中写入 `catKeyboardCurveArm`，值分别为 `left` 和 `right`。网格的 `TEXCOORD_0` 记录从肩到腕的曲线进度和绕管一周的角度，两者均为 0 至 1。掌部网格挂在腕骨原点。曲线网格使用材质颜色，仍需保留清单里的前肢骨骼与掌面落点。

## 导入失败时

| 现象 | 检查 |
| --- | --- |
| 提示缺少文件或文件太大 | 确认选中的是同时含有 `model.json` 和 `pet.glb` 的目录，且两文件均在体积上限内。 |
| 提示找不到节点、动画或前肢结构无效 | 核对导出后的名称、直接父子关系、骨骼蒙皮和权重。未导出的可选片段可以从 `animations` 中删除对应字段。 |
| 提示动画触发器或片段无效 | 检查组件 ID、触发条件和播放方式，确认片段名唯一、时长大于零，且轨道目标在 GLB 默认场景中。 |
| GLB 无法读取 | 用 glTF 2.0 二进制格式重新导出，内嵌全部资源，关闭依赖额外解码器的选项。 |
| 模型方向、比例或接触位置不合适 | 检查 `forward`、`scale` 和 `seat`。角色坐姿正确但只有掌面偏移时，调整对应的 `contact`。 |
