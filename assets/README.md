# 桌宠共享资源

`orange-cat/` 包含内置橘猫、桌面、鼠标和七种键盘布局。各平台项目可按同一格式读取并打包。macOS 构建直接使用已导出的文件。

`yellow-dog/` 包含内置小黄狗的 `model.json` 和 `pet.glb`，包括四个配件及动作。macOS 打包时复制整个目录到 `Contents/Resources/yellow-dog/`。

`CatKeyboard.icns` 是 macOS 应用图标。打包时复制到 `Contents/Resources/`，由应用的 `Info.plist` 引用。

`src/` 包含模型几何、键盘布局以及外部模型包的校验和动作逻辑。内置场景由 `scripts/export-native-assets.mjs` 导出，外部模型动作模块在打包时编译。

从仓库根目录重新导出资产需要 Node.js 和项目依赖。

```sh
npm ci
node scripts/export-native-assets.mjs
node scripts/generate-yellow-dog.mjs
```

同名 JSON 记录顶点数、索引数、节点变换、父子关系和键帽标签。`.mesh` 按小端序保存顶点与三角形索引。每个顶点占 52 字节，依次保存位置、法线、线性 RGB 和 UV 的 11 个 32 位浮点数，再保存两个无符号 32 位整数，分别为节点编号与材质。第二版格式的材质低 8 位保存渲染样式，中间 16 位保存乘以 10000 后取整的粗糙度，高 8 位保存皮肤图块编号，0 表示沿用网格颜色。尾部的无符号 32 位索引从零开始，不透明三角形的索引排在透明三角形之前。可选组件的索引范围记录在对应节点的 `componentRange` 中。

原木纹在 `wood.rgba`，尾巴混合法线在 `tail-normals.bin`，材质的 DFG 查找表在 `dfg.rg16f`。光照和着色公式见 [Metal 着色器](../macos/Pet.metal)。查找表和着色器中的部分算法沿用 [Three.js 的 MIT 许可](three-LICENSE.txt)。

`orange-cat/appearance/appearance.json` 定义内置模型的外观选项。每个皮肤记录稳定 ID、菜单名称和可选 PNG。橘猫皮肤使用网格颜色，其他皮肤使用同一套 UV 图集。每个组件记录稳定 ID、菜单名称、网格节点列表和默认显隐。同一个 `exclusiveGroup` 中的组件互斥。无麦和有麦两款耳机共用头部上的耳机网格，有麦款加上麦杆网格。当前 PNG 图集和配件网格由 [外观资源脚本](../scripts/native-cat-appearance.mjs) 随内置模型重新导出。打包时整个目录进入 `.app`。

`scene.json` 的 `musicNoteAnchors` 保存两个耳罩在耳机节点坐标系内的位置。原生版用它们投影音符的起点。`characterRange` 标记内置猫咪的索引范围，原生版渲染外部模型时会跳过该范围。
