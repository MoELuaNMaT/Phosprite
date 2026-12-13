# Phosprite 界面图标重绘清单与方案

**建议：由我在 16×16 像素网格上逐枚绘制。先看 16 枚样稿，再决定整批制作。** 本文是盘点和提案，不变更现行设计约定。

## 盘点口径

- 范围：[项目配置](../project.godot) 标记为 v1.2-stable、Godot 4.7。覆盖作品库、编辑器 UI1 / UI3 / UI4、设置、弹窗、工具、预览、单帧和动画视图。不同布局、设备、图层类型和主题显示的子集不同。
- 依据：静态核对场景、脚本、主题、插件、按名称或资源编号加载的图片、运行时绘图和字符按钮。尚未逐屏运行。下表共 **7 个区域、50 组**，编号用于逐组验收，并非 50 张图片。相同功能只绘一套；不同功能即使当前共用原图也分别列出。
- [旧登记表](ui_visual_v1/icon_registry.csv) 记录 78 个设计项，不等于现有覆盖范围。[Q 图标表](../src/UI/DesignSystem/PhospriteQIcons.gd) 登记 79 个 PNG，其中 24 个工具图；[实际工具注册表](../src/Autoload/Tools.gd) 有 25 个。两套数字不可相加。[顶部与画廊加载器](../src/UI/DesignSystem/PhospriteStage2Icons.gd) 复用其中 9 个文件。
- 下表列的是图形和状态，不把原有文字命令、数值输入、作品和笔刷内容改成图标。引擎自动提供的图标、隐藏项和品牌标记另列，避免按目录批量覆盖。

## 先解决辨识问题

逐文件比对 Q 图标，79 个文件有 69 种不同的文件内容。下列 10 对文件各自完全相同。相同不一定有错，关键是用户是否要区分两个动作。

| 处理 | 图标文件名（省略 .png） | 原因 |
|---|---|---|
| 分开 | `ellipse_select` / `ellipse` | 一个创建选区，一个绘制像素。 |
| 分开 | `gradient` / `shading` | 一个铺设过渡，一个调整明暗。 |
| 分开 | `copy_item` / `onion_skin` | 一个复制内容，一个显示邻帧。 |
| 分开 | `isometric_box` / `polygon_select` | 立体盒与平面选框不同。 |
| 分开 | `rectangle` / `shape_3d_edit` | 平面轮廓与立体编辑不同。 |
| 分开 | `loop_none` / `line` | 播放一次不能只用一条斜线。 |
| 有入口再分开 | `profile_ui3` / `rect_select` | 布局缩略图不是选区工具。 |
| 复用符号 | `new_plus` / `new_item` | 加号可复用。相邻的图层、帧按钮需各自加主体。 |
| 复用 | `lock_grid` / `lock_closed` | 同为锁定，避免引入第二种锁。 |
| 复用 | `more_overflow` / `more_tools` | 同为更多入口；不应代替关键帧视图图标。 |

另外两处不是文件重复，而是按钮共用同一图标：时间轴的“移动帧”和“切换帧”，调色板的“新建调色板”和“添加颜色”。这两处需要修改按钮对应关系，不能只换图片。

## 分区清单

### A · 导航与画廊

| 编号与位置 | 需要检查或重绘的图形 | 复用与区分 | 核对入口 |
|---|---|---|---|
| A01 编辑器左上角 | 返回作品库、设置菜单、画布视图菜单 | 分别用文件夹、齿轮、画布网格；菜单入口不是三个相同的下拉箭头。 | [TopMenuContainer.gd](../src/UI/TopMenuContainer/TopMenuContainer.gd)、[TopbarCanvasViewHelper.gd](../src/UI/TopMenuContainer/TopbarCanvasViewHelper.gd) |
| A02 快捷操作 | 撤销、重做、撤销历史、效果、分享与导出、更多 | 历史加时钟；图像效果和图层效果可共享效果标记。检查窄屏溢出菜单。 | [TimelineHeaderControls.gd](../src/UI/Workspace/TimelineHeaderControls.gd)、[AnimationTimeline.tscn](../src/UI/Timeline/AnimationTimeline.tscn) |
| A03 作品库 | 新建作品、导入作品、多选、卡片未选、卡片选中 | 卡片两处勾号和多选命令分开；保留作品缩略图。 | [ProjectGallery.gd](../src/UI/ProjectGallery/ProjectGallery.gd)、[ProjectGalleryCard.tscn](../src/UI/ProjectGallery/ProjectGalleryCard.tscn) |
| A04 帮助与扩展 | 外部链接、支持爱心、添加扩展 | 按菜单和扩展窗口实际可见性验收；品牌徽标另列。 | [TopMenuContainer.gd](../src/UI/TopMenuContainer/TopMenuContainer.gd)、[ExtensionExplorer.tscn](../src/UI/ExtensionExplorer/ExtensionExplorer.tscn)、[ExtensionEntry.tscn](../src/UI/ExtensionExplorer/Entry/ExtensionEntry.tscn) |
| A05 启动对话框 | 上一幅作品、下一幅作品 | 只有启用该窗口时才显示。共用方向箭头，不重画插画。 | [SplashDialog.tscn](../src/UI/Dialogs/SplashDialog.tscn) |

### B · 更多设置与通用控件

| 编号与位置 | 需要检查或重绘的图形 | 复用与区分 | 核对入口 |
|---|---|---|---|
| B01 偏好设置 | 搜索、恢复默认值 | 恢复默认值和向左旋转目前可能都用回转箭头；重置加基准点。 | [PreferencesDialog.tscn](../src/Preferences/PreferencesDialog.tscn)、[RestoreDefaultButton.gd](../src/Preferences/RestoreDefaultButton.gd)、[GridPreferences.gd](../src/Preferences/GridPreferences.gd) |
| B02 快捷键管理 | 文件夹、快捷键、添加绑定、编辑绑定、移除绑定、搜索 | 共享搜索、文件夹。移除绑定与关闭窗口按语义区分。 | [ShortcutEdit.gd](../addons/keychain/ShortcutEdit.gd)、[ShortcutEdit.tscn](../addons/keychain/ShortcutEdit.tscn) |
| B03 输入设备 | 键盘、物理键位、鼠标、手柄按键、手柄轴 | 键帽和键位位置不同；轴用方向标识。 | [ShortcutEdit.gd](../addons/keychain/ShortcutEdit.gd) |
| B04 输入方向 | 上、右上、右、右下、下、左下、左、左上 | 同一箭头家族，直向与斜向分别按格绘制。 | [ShortcutEdit.tscn](../addons/keychain/ShortcutEdit.tscn) |
| B05 复选框 | 未勾选、已勾选、禁用未勾选、禁用已勾选 | 检查设置、菜单、工具选项和树列表。普通框和大菜单框都要真勾号，不只变底色。 | [PhospriteThemeBridge.gd](../src/UI/DesignSystem/PhospriteThemeBridge.gd)、[theme.tres](../assets/theme.tres) |
| B06 单选项 | 未选中、已选中、禁用未选中、禁用已选中 | 用圆点和外圈；布局切换 UI1、UI3、UI4 复用。 | [PhospriteThemeBridge.gd](../src/UI/DesignSystem/PhospriteThemeBridge.gd)、[TopMenuContainer.gd](../src/UI/TopMenuContainer/TopMenuContainer.gd) |
| B07 通用命令 | 确认、取消、关闭、下拉、子菜单、展开、折叠、更多 | 统一对勾、叉和箭头；取消与关闭可共用叉。菜单箭头含引擎绘制项。 | [PhospriteThemeBridge.gd](../src/UI/DesignSystem/PhospriteThemeBridge.gd)、[WorkspaceUIProfile3ChromeHelper.gd](../src/UI/Workspace/WorkspaceUIProfile3ChromeHelper.gd)、[theme.tres](../assets/theme.tres) |
| B08 数值控件 | 减小、增大、滑块抓手、最小值标记、最大值标记、比例锁定、比例解锁、比例连接线 | 普通、悬停、按下共用轮廓；保留拖动范围与连接线长度。 | [ValueSlider.gd](../src/UI/Nodes/Sliders/ValueSlider.gd)、[ValueSliderV2.tscn](../src/UI/Nodes/Sliders/ValueSliderV2.tscn)、[ValueSliderV3.tscn](../src/UI/Nodes/Sliders/ValueSliderV3.tscn)、[MaxMinEdit.gd](../src/UI/Nodes/MaxMinEdit.gd) |

### C · 工具栏与工具组

| 编号与位置 | 需要检查或重绘的图形 | 复用与区分 | 核对入口 |
|---|---|---|---|
| C01 选择类 | 矩形选区、椭圆选区、多边形选区、颜色选区、魔棒、套索、涂抹选区 | 选区统一断续边；魔棒用亮点，颜色选区用色块。 | [Tools.gd](../src/Autoload/Tools.gd)、[ToolButtons.gd](../src/UI/ToolsPanel/ToolButtons.gd) |
| C02 编辑与视图 | 裁剪、移动、缩放、平移、文字、吸管 | 四向箭头表示移动，手掌表示平移；吸管区别于按色选择。 | [Tools.gd](../src/Autoload/Tools.gd)、[WorkspaceUIProfile3.gd](../src/UI/Workspace/WorkspaceUIProfile3.gd) |
| C03 绘制类 | 铅笔、橡皮、油漆桶、渐变、明暗 | 渐变用阶梯密度，明暗用分面亮暗。 | [Tools.gd](../src/Autoload/Tools.gd)、[ToolButtons.gd](../src/UI/ToolsPanel/ToolButtons.gd) |
| C04 形状类 | 直线、曲线、矩形、椭圆、等距盒 | 连续实线表示绘制；曲线保留控制点，等距盒突出顶面。 | [Tools.gd](../src/Autoload/Tools.gd)、[ToolButtons.gd](../src/UI/ToolsPanel/ToolButtons.gd) |
| C05 特殊图层工具 | 3D 形状编辑、图块属性绘制 | 前者加编辑节点；后者用小网格和笔尖，补上 TilesPropertyPainter。 | [Tools.gd](../src/Autoload/Tools.gd)、[PhospriteQIcons.gd](../src/UI/DesignSystem/PhospriteQIcons.gd) |
| C06 工具组提示 | 工具组角标、向左还有工具、向右还有工具 | 长按弹出组、最近使用工具、快捷铅笔和橡皮复用同一工具图。 | [ToolButtons.gd](../src/UI/ToolsPanel/ToolButtons.gd)、[WorkspaceUIProfile3.gd](../src/UI/Workspace/WorkspaceUIProfile3.gd) |

### D · 工具配置与画布快捷操作

| 编号与位置 | 需要检查或重绘的图形 | 复用与区分 | 核对入口 |
|---|---|---|---|
| D01 全局绘图 | 水平对称、垂直对称、正斜线对称、反斜线对称、对称选项、像素完美、透明度锁定、笔刷动态 | 四轴、像素完美、透明锁都要开关态；轴线不能画成翻转箭头。 | [GlobalToolOptions.tscn](../src/UI/GlobalToolOptions/GlobalToolOptions.tscn)、[GlobalToolOptions.gd](../src/UI/GlobalToolOptions/GlobalToolOptions.gd) |
| D02 动态响应 | 压感控制透明度、速度控制透明度、压感控制大小、速度控制大小 | 四个位置共用复选框的两种状态，保留行列标签，不画四套复选框。 | [DynamicsPanel.gd](../src/UI/GlobalToolOptions/DynamicsPanel.gd)、[GlobalToolOptions.tscn](../src/UI/GlobalToolOptions/GlobalToolOptions.tscn) |
| D03 选区模式 | 替换、相加、相减、相交 | 统一断续选框，加减号或重叠区域表达运算。 | [BaseSelectionTool.tscn](../src/Tools/BaseSelectionTool.tscn)、[ToolOptionModePicker.gd](../src/UI/Nodes/ToolOptionModePicker.gd) |
| D04 选区操作 | 全选、取消选择、重新选择、反选、选择帧格内容 | 取消选择与取消变换不是同一命令。 | [BaseSelectionTool.gd](../src/Tools/BaseSelectionTool.gd) |
| D05 修改选区 | 修改入口、扩大、缩小、边框、居中 | 扩大与缩小用相反方向，边框用双层轮廓。 | [BaseSelectionTool.gd](../src/Tools/BaseSelectionTool.gd) |
| D06 变换与画布浮条 | 确认变换、取消变换、更多、逆时针旋转 90°、顺时针旋转 90°、水平翻转、垂直翻转 | 替换文字箭头；角度可保留文字。 | [BaseSelectionTool.tscn](../src/Tools/BaseSelectionTool.tscn)、[Selection.gd](../src/UI/Canvas/Selection.gd) |
| D07 笔刷 | 实心方、空心方、实心圆、空心圆、移除笔刷、左旋、右旋、水平翻转、垂直翻转 | 几何笔尖保留尺寸预览，统一小标记。自定义笔刷不改内容。 | [BaseDraw.tscn](../src/Tools/BaseDraw.tscn)、[BrushShapeGenerator.gd](../src/Tools/BrushShapeGenerator.gd)、[BrushButton.tscn](../src/UI/Buttons/BrushButton.tscn) |
| D08 油漆桶 | 相邻同色区域、全部相似颜色、整个选区、当前颜色填充、图案填充 | 前三个为范围，后两个为内容。当前颜色与相似颜色需要不同图形。 | [Bucket.tscn](../src/Tools/DesignTools/Bucket.tscn) |
| D09 渐变 | 线性、径向、关闭抖动、不重复、重复、镜像重复、截断、相邻同色区域、全部相似颜色、整个选区 | 范围与油漆桶共用。保留实际抖动矩阵缩略图。 | [Gradient.gd](../src/Tools/DesignTools/Gradient.gd) |
| D10 吸管与曲线 | 取合成顶色、取当前图层、连续曲线、单段曲线 | 层数和节点数分别表达取样范围和曲线模式。 | [ColorPicker.tscn](../src/Tools/UtilityTools/ColorPicker.tscn)、[CurveTool.tscn](../src/Tools/DesignTools/CurveTool.tscn) |
| D11 缩放与裁剪 | 适应画面、原始大小 100%、锁定裁剪尺寸、解锁裁剪尺寸、应用裁剪 | 1:1 与四角适配要有不同轮廓；应用复用确认。 | [Zoom.tscn](../src/Tools/UtilityTools/Zoom.tscn)、[CropTool.tscn](../src/Tools/UtilityTools/CropTool.tscn) |
| D12 文字 | 粗体、斜体、左对齐、居中、右对齐、两端对齐、关闭抗锯齿、灰度抗锯齿、LCD 抗锯齿、确认文字、取消文字 | 抗锯齿指文字边缘的平滑方式；三种模式用不同的像素排列。 | [Text.tscn](../src/Tools/UtilityTools/Text.tscn) |

### E · 拾色器与调色板

| 编号与位置 | 需要检查或重绘的图形 | 复用与区分 | 核对入口 |
|---|---|---|---|
| E01 拾色面板 | 颜色设置、主色激活角标、副色激活角标、拾色形状菜单 | 色块保留真实颜色，角标共用；工具栏吸管另列。 | [ColorPicker.gd](../src/UI/ColorPickers/ColorPicker.gd)、[ColorPicker.tscn](../src/UI/ColorPickers/ColorPicker.tscn) |
| E02 引擎拾色形状 | HSV 矩形、HSV 色轮、VHS 圆盘、OKHSL 圆盘、OK HS 矩形、OK HL 矩形 | 这些是颜色空间与形状选项。仅核对引擎实际显示的图标，不把每个选项强制图标化。 | [ColorPicker.gd](../src/UI/ColorPickers/ColorPicker.gd) |
| E03 调色板 | 新建调色板、编辑调色板、添加颜色、删除颜色、颜色排序、网格锁定、网格解锁、扩充色格 | 新建板用带加号的色格组，添加颜色用单个色格加号。插入、复制、交换和自动添加当前是文字。 | [PalettePanel.gd](../src/Palette/PalettePanel.gd)、[PalettePanel.tscn](../src/Palette/PalettePanel.tscn)、[PaletteSwatch.gd](../src/Palette/PaletteSwatch.gd) |
| E04 渐变编辑 | 渐变设置、保存、关闭、删除预设 | 复用齿轮、保存和叉号；预设内容仍显示真实渐变。 | [GradientEdit.tscn](../src/UI/Nodes/GradientEdit.tscn)、[GradientEdit.gd](../src/UI/Nodes/GradientEdit.gd) |

### F · 动画时间轴与图层

| 编号与位置 | 需要检查或重绘的图形 | 复用与区分 | 核对入口 |
|---|---|---|---|
| F01 图层命令 | 新建图层、选择图层类型、新建组、删除图层、复制图层、上移、下移、向下合并、图层效果 | 图层用叠片作主体；加、删、复制统一小角标。 | [AnimationTimeline.tscn](../src/UI/Timeline/AnimationTimeline.tscn)、[TimelinePanelTouchManager.gd](../src/UI/Timeline/TimelinePanelTouchManager.gd) |
| F02 帧命令 | 新建帧、删除帧、复制帧、左移帧、右移帧 | 帧用单格胶片作主体，移动用带帧格的箭头。 | [AnimationTimeline.tscn](../src/UI/Timeline/AnimationTimeline.tscn)、[PhospriteStage4Timeline.gd](../src/UI/DesignSystem/PhospriteStage4Timeline.gd) |
| F03 播放与定位 | 首帧、上一帧、倒放、暂停、正放、下一帧、末帧 | 播放用实心三角，步进和跳首尾用不同位置的竖线；正倒放都检查暂停。 | [AnimationTimeline.gd](../src/UI/Timeline/AnimationTimeline.gd)、[PhospriteStage4Timeline.gd](../src/UI/DesignSystem/PhospriteStage4Timeline.gd) |
| F04 循环与辅助 | 不循环、循环、往返循环、洋葱皮开、洋葱皮关、时间轴设置 | 往返用两条反向箭头。洋葱皮表示相邻帧叠影，用错位轮廓加中心实形。 | [PhospriteStage4Timeline.gd](../src/UI/DesignSystem/PhospriteStage4Timeline.gd)、[AnimationTimeline.tscn](../src/UI/Timeline/AnimationTimeline.tscn) |
| F05 时间轴切换 | 帧格视图、关键帧视图、关键帧普通、关键帧选中 | 帧格是某层某帧的内容。用格子与菱形区分两种视图；关键帧图按资源编号加载。 | [PhospriteStage4Timeline.gd](../src/UI/DesignSystem/PhospriteStage4Timeline.gd)、[KeyframeButton.gd](../src/UI/Timeline/KeyframeTimeline/KeyframeButton.gd) |
| F06 图层状态 | 可见、隐藏、锁定、解锁、帧格链接、帧格断开、组展开、组收起、剪贴蒙版、效果已启用 | 全局行与单层行复用同一规则。检查代码生成图及旧主题图片。 | [LayerButton.gd](../src/UI/Timeline/LayerButton.gd)、[PhospriteStage4Timeline.gd](../src/UI/DesignSystem/PhospriteStage4Timeline.gd) |
| F07 类型与标记 | 像素层、组、3D 层、图块层、音频层、帧格音符、堆叠顺序标记 | 音频层与音符可共享元素。3D 层仍要覆盖非 Q 资源路径。 | [LayerButton.gd](../src/UI/Timeline/LayerButton.gd)、[CelButton.tscn](../src/UI/Timeline/CelButton.tscn)、[CelButton.gd](../src/UI/Timeline/CelButton.gd) |
| F08 单帧图层条 | 添加图层、效果、可见、隐藏、图层组、展开、收起、更多 | 单帧条与动画视图复用，不另起风格。检查文字加号和三点。 | [SingleFrameLayerStrip.gd](../src/UI/Timeline/SingleFrameLayerStrip.gd)、[SingleFrameLayerGroupBracket.gd](../src/UI/Timeline/SingleFrameLayerGroupBracket.gd) |

### G · 预览、工作区与附属窗口

| 编号与位置 | 需要检查或重绘的图形 | 复用与区分 | 核对入口 |
|---|---|---|---|
| G01 预览窗口 | 画布居中、镜像预览、普通网格、像素网格、添加参考图、灰度预览、展开控制栏、收起控制栏 | 前六项为 Tabler 图，后两项为代码三角。两种网格用疏密加局部像素点区分。 | [CanvasPreviewContainer.tscn](../src/UI/CanvasPreviewContainer/CanvasPreviewContainer.tscn)、[CanvasPreviewContainer.gd](../src/UI/CanvasPreviewContainer/CanvasPreviewContainer.gd) |
| G02 参考图 | 选择、移动、旋转、缩放、参考图左移、参考图右移 | 与主工具复用对应图形，参考图缩略图不改。 | [ReferencesPanel.tscn](../src/UI/ReferenceImages/ReferencesPanel.tscn) |
| G03 工作区 | 浮动与停靠、面板展开、面板收起、拖动抓手、尺寸调整角标、时间轴高度抓手、恢复时间轴、浮窗关闭 | 检查代码绘线、字符和插件抓手；不改可点击区域。 | [WorkspaceModule.gd](../src/UI/Workspace/WorkspaceModule.gd)、[WorkspaceEditorMigration.gd](../src/UI/Workspace/WorkspaceEditorMigration.gd)、[WorkspaceUIProfile3.gd](../src/UI/Workspace/WorkspaceUIProfile3.gd)、[WorkspaceUIProfile3ChromeHelper.gd](../src/UI/Workspace/WorkspaceUIProfile3ChromeHelper.gd) |
| G04 图块面板 | 放置图块、手动、自动、堆叠、左旋、右旋、水平翻转、垂直翻转、更多操作、选项 | 复用笔刷变换；区分更多与设置。 | [TilesPanel.tscn](../src/UI/TilesPanel.tscn) |
| G05 新建与缩放 | 横向、纵向、锁定比例、解除比例、比例连线 | 只替换已有图标。另一个新建窗口的纯文字项不新增图标。 | [CreateNewImage.tscn](../src/UI/Dialogs/CreateNewImage.tscn)、[ScaleImage.tscn](../src/UI/Dialogs/ImageEffects/ScaleImage.tscn) |
| G06 项目属性与效果 | 搜索、导出、复制、移除、效果动画、移除图层效果 | 导出目前借用保存图，建议改用向外箭头。项目数据预览不替换。 | [ProjectProperties.gd](../src/UI/Dialogs/ProjectProperties.gd)、[ProjectProperties.tscn](../src/UI/Dialogs/ProjectProperties.tscn)、[ImageEffectParent.tscn](../src/UI/Dialogs/ImageEffects/ImageEffectParent.tscn)、[LayerEffectsSettings.gd](../src/UI/Timeline/LayerEffects/LayerEffectsSettings.gd) |
| G07 录制与透视 | 开始录制、停止录制、录制选项、打开目录、添加消失点、消失点展开 | 检查动态切换与字符加号；不改实际透视辅助线。 | [Recorder.gd](../src/UI/Recorder/Recorder.gd)、[Recorder.tscn](../src/UI/Recorder/Recorder.tscn)、[PerspectiveEditor.tscn](../src/UI/PerspectiveEditor/PerspectiveEditor.tscn)、[VanishingPoint.tscn](../src/UI/PerspectiveEditor/VanishingPoint.tscn) |

## 单列边界

| 分类 | 清单与处理 |
|---|---|
| 已隐藏或只有资源 | [拾色器](../src/UI/ColorPickers/ColorPicker.gd) 初始化时隐藏屏幕取样、交换颜色、默认黑白、平均色。工具栏吸管仍需绘制。UI1 / UI3 / UI4 布局缩略图、独立关闭图、更多工具图要先核实具体入口，不能据文件名增加按钮。 |
| 未确认使用 | 快捷栏剪切、复制、粘贴、删除、保存；上下移动箭头、向上数值箭头、调节滑杆图。保留清单，不据此删除旧文件。 |
| 引擎和插件 | 复查弹窗关闭、树形展开与勾选、标签页滚动与关闭、文本清除、数值步进、分隔条抓手、文件对话框的目录导航与视图按钮、拾色器形状及颜色选点。以应用实际显示为准。只统一应用可控制的图形，不改系统原生弹窗。 |
| 光标和画布辅助图形 | 25 张工具光标、通用光标及录制指针、3D 方向光 / 点光 / 聚光标记单列。建议本批先不改。光标有实际落笔位置，不能直接拿按钮图替换。 |
| 品牌与内容 | 保留应用标志、启动图、版本图、GitHub / Discord / Patreon 标志、插图、外部扩展自带标志。保留色样、透明棋盘、抖动矩阵、画笔、图块、帧格和项目预览。工具左右键底板、面板背景和滑轨不按图标重绘。 |

## 绘制决策

**方案 A，推荐：原生自绘。** 我直接定义每一格的颜色和透明度，输出无损 PNG。先定工具、时间轴和控件的共同规则，再绘制其余动作。这样能处理专用功能，也能对“看上去很像、点下去完全不同”的按钮做成对设计。

**方案 B：通用图标取自一套分享包，专用图标自绘。** 可优先评估 [Raster](https://github.com/halfmage/raster)，原作者标明使用 16×16 网格，项目已转向 Pixelarticons。仅考虑方向、播放、设置等匹配项。逐枚检查可用文件、来源与许可，保留所用包的许可声明。优势是通用项起步快；局限是专用图标仍要画，且需校正线宽与留白。本次未引入素材。

[现行设计文档第 4 节](../DESIGN.md) 要求全部使用 [Pixelarticons](https://github.com/halfmage/pixelarticons)。该库以 24×24 为默认尺寸，直接缩到 16×16 会让部分等宽线条占用不同数量的格子。**两种方案都需要先确认是否放宽单一来源约束。** 本次不修改该约定，也不移除原许可。

### 拟用规格

- **标准图**：16×16 有效画布。主体通常占 14×14，四边约留 1 格。主轮廓优先 2 格，断续选区、内部刻线和小角标可用 1 格。斜线按整数格排布，不使用半透明边缘。
- **紧凑图**：图层行、下拉箭头和小复选框允许原生 12×12 简化版；不把 16 格强行缩成 12 格。现有大菜单框为 22×22，保留外框尺寸，居中放置像素勾。预览抽屉箭头保留现有占位。
- **存储与显示**：现有加载器会裁掉四边各 2 格。62 个标准文件是 20×20，内部有效区 16×16；17 个紧凑文件是 16×16，内部有效区 12×12。沿用加载器时，导出须补透明边。不要把 16×16 原稿直接覆盖 20×20 文件。按原大或整数倍显示，不改按钮尺寸、间距和触控区域。
- **风格**：沿用现有暖纸浅色和深色卡带主题。通用图用单色轮廓，由主题动态着色。浅色主墨 #242220，深色主墨 #EDE9E0。选中沿用珊瑚色，锁定可用蓝色。禁用降低对比；勾选、锁定、隐藏、链接等状态必须同时有形状差别。
- **首批 16 枚样稿**：设置、勾选框未选、勾选框已选、铅笔、椭圆选区、画椭圆、渐变、明暗、吸管、添加颜色、新建帧、复制帧、洋葱皮、播放、往返循环、像素网格。先看浅深主题原大效果，再看整数倍放大图。样稿未确认前不批量制作。
- **后续顺序**：先通用控件与导航，再工具与配置、拾色与调色板、时间轴与图层、预览与附属窗口。共用项只制作一次。保留旧主题必要的资源路径，切换状态时不应跳回旧图。

## 验收建议

| 信号 | 当前结论 | 对应验证 |
|---|---|---|
| 绿 | 已核对资源尺寸、重复内容、工具注册和主要替换入口。 | 新图交付时核对 25 个工具、裁切边界和透明边。 |
| 黄 | 引擎、插件、平台及隐藏项不能只凭文件确认。 | 打开作品库及三个布局，依次打开设置、快捷键、取色形状、预览、工具弹层和时间轴，记录实际可见项。 |
| 黄 | 有些图标由脚本或字符生成，和图片走不同路径。 | 切换浅深主题、禁用状态、单帧与动画、正倒放与暂停、三种循环、洋葱皮和组展开。确认状态与功能一致。 |
| 红 | 不宜直接批量覆盖。原尺寸会被裁切，且来源约束未调整。 | 先确认来源方案，用首批样稿在实际按钮内验证。遮掉文字仍能分清选择与绘制、复制与叠影、移动与切帧。 |

## 原图目录索引

下列目录合计 292 个 PNG / SVG 文件，包含重复、旧主题、备用资源和两个工具按钮底板。此数不代表要画 292 枚图，也不包含程序绘图和字符。点击目录可核对文件。除插件目录外，路径相对 `assets/graphics/`。

| 目录 | 文件数 | 文件名（省略扩展名，重名保留） |
|---|---:|---|
| [addons/keychain/assets](../addons/keychain/assets/) | 11 | `add` `close.svg` `edit` `folder` `joy_axis` `joy_button` `keyboard_physical` `keyboard` `mouse` `search` `shortcut` |
| [addons/keychain/assets/arrows](../addons/keychain/assets/arrows/) | 8 | `bottom_left` `bottom_right` `down` `left` `right` `top_left` `top_right` `up` |
| [gradient-modes](../assets/graphics/gradient-modes/) | 10 | `crop` `gradient-horizontal` `grid-off` `mirror` `radius` `repeat-off` `repeat` `selection-multiple` `selection-search` `selection` |
| [layers](../assets/graphics/layers/) | 18 | `clipping_mask` `clone` `delete` `fx` `group_collapsed` `group_expanded` `group_new` `layer_active_effect` `layer_invisible` `layer_visible` `linked_layer` `lock` `merge_down` `move_down` `move_up` `new` `unlinked_layer` `unlock` |
| [layers/type_icons](../assets/graphics/layers/type_icons/) | 5 | `layer_3d` `layer_group` `layer_pixel` `layer_sound` `layer_tilemap` |
| [misc](../assets/graphics/misc/) | 48 | `alpha_lock_off` `alpha_lock_on` `animate` `check_plain` `check` `checkbox_unpressed` `close.png` `close.svg` `color_switch` `dynamics` `external_link` `heart` `horizontal_mirror_off` `horizontal_mirror_on` `icon_reload` `landscape` `lock_aspect_2` `lock_aspect_guides` `lock_aspect` `locked_size` `mirror_x` `mirror_y` `move_down_arrow` `move_up_arrow` `musical_note` `options` `pixel_perfect_off` `pixel_perfect_on` `portrait` `radio_unpressed` `save` `search` `settings` `uncheck` `unlocked_size` `value_arrow_hover` `value_arrow_press` `value_arrow_right` `value_arrow_up` `value_arrow` `value_slider` `vertical_mirror_off` `vertical_mirror_on` `x_minus_y_mirror_off` `x_minus_y_mirror_on` `xy_mirror_off` `xy_mirror_on` `z_index_indicator` |
| [mode_icons/mdi](../assets/graphics/mode_icons/mdi/) | 25 | `arrow-collapse-all` `arrow-expand-all` `backup-restore` `border-all` `border-color` `check` `checkerboard` `fit-to-screen-outline` `grid` `image-filter-center-focus` `image-size-select-actual` `layers-triple` `layers` `palette-swatch` `select-all` `select-inverse` `selection-off` `selection-remove` `selection-search` `selection` `tune-variant` `vector-bezier` `vector-intersection` `vector-polyline` `vector-union` |
| [palette](../assets/graphics/palette/) | 3 | `add` `edit` `sort` |
| [q_icons/chrome](../assets/graphics/q_icons/chrome/) | 2 | `chevron_down` `window_close` |
| [q_icons/gallery](../assets/graphics/q_icons/gallery/) | 3 | `import_folder` `multi_select` `new_plus` |
| [q_icons/layout](../assets/graphics/q_icons/layout/) | 3 | `profile_ui1` `profile_ui3` `profile_ui4` |
| [q_icons/options](../assets/graphics/q_icons/options/) | 4 | `alpha_lock` `mirror_h` `mirror_v` `pixel_perfect` |
| [q_icons/palette](../assets/graphics/q_icons/palette/) | 4 | `add_color` `lock_grid` `remove_color` `sort_colors` |
| [q_icons/timeline](../assets/graphics/q_icons/timeline/) | 28 | `cel_linked` `cel_unlinked` `copy_item` `eye_closed` `eye_open` `layer_audio` `layer_group` `layer_pixel` `layer_tilemap` `lock_closed` `lock_open` `loop_none` `loop_pingpong` `loop` `merge_down` `move_down` `move_up` `new_item` `next_frame` `onion_skin_off` `onion_skin` `pause` `play_backwards` `play` `prev_frame` `remove_item` `step_first` `step_last` |
| [q_icons/tools](../assets/graphics/q_icons/tools/) | 24 | `bucket` `color_picker` `color_select` `crop` `curve` `draw_select` `ellipse_select` `ellipse` `eraser` `gradient` `isometric_box` `lasso` `line` `magic_wand` `move` `pan` `pencil` `polygon_select` `rect_select` `rectangle` `shading` `shape_3d_edit` `text` `zoom` |
| [q_icons/top](../assets/graphics/q_icons/top/) | 8 | `back_gallery` `effects_fx` `export_share` `more_overflow` `redo` `settings_gear` `undo_history` `undo` |
| [q_icons/ui3](../assets/graphics/q_icons/ui3/) | 3 | `grid_toggle` `more_tools` `swap_colors` |
| [quick_access_panel](../assets/graphics/quick_access_panel/) | 9 | `copy` `cut` `paste` `redo` `remove` `save` `share_export` `undo_history` `undo` |
| [recorder](../assets/graphics/recorder/) | 2 | `start` `stop` |
| [reference_images](../assets/graphics/reference_images/) | 4 | `move` `rotate` `scale` `select` |
| [tiles_panel](../assets/graphics/tiles_panel/) | 4 | `tiles_auto` `tiles_draw` `tiles_manual` `tiles_stack` |
| [timeline](../assets/graphics/timeline/) | 21 | `cel_based_timeline_button` `copy_frame` `expandable` `go_to_first_frame` `go_to_last_frame` `keyframe_based_timeline_button` `keyframe_selected` `keyframe` `loop_none` `loop_pingpong` `loop` `move_arrow` `new_frame` `next_frame` `onion_skinning_off` `onion_skinning` `pause` `play_backwards` `play` `previous_frame` `remove_frame` |
| [tools](../assets/graphics/tools/) | 27 | `3dshapeedit` `bucket` `colorpicker` `colorselect` `crop` `curvetool` `ellipseselect` `ellipsetool` `eraser` `gradient` `isometricboxtool` `lasso` `linetool` `magicwand` `move` `paintselect` `pan` `pencil` `polygonselect` `rectangletool` `rectselect` `shading` `text` `tilespropertypainter` `tool_background_right` `tool_background` `zoom` |
| [tools/text_options](../assets/graphics/tools/text_options/) | 9 | `allign_center` `allign_fill` `allign_left` `allign_right` `antialiasing_grayscale` `antialiasing_lcd` `antialiasing_off` `bold` `italic` |
| [ui/tabler](../assets/graphics/ui/tabler/) | 9 | `flip-horizontal` `focus-centered` `folders` `grid-3x3` `grid-4x4` `palette-off` `photo-plus` `settings` `wand` |
