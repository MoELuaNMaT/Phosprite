extends "res://tests/test_base.gd"

const PreferencesScript := preload("res://src/Preferences/PreferencesDialog.gd")
const CanvasInputAdapterScript := preload("res://src/InputAdapter/CanvasInputAdapter.gd")
const PixelTokens := preload("res://src/UI/DesignSystem/PhospriteTokens.gd")
const ThemeControllerScript := preload("res://src/UI/Workspace/WorkspaceThemeController.gd")
const Builtins := preload("res://src/UI/Workspace/WorkspaceBuiltinModules.gd")


func test_ipad_preferences_hide_desktop_items_and_pin_touch_gestures_on_top() -> void:
	var pref_src := (
		FileAccess
		. get_file_as_string("res://src/Preferences/PreferencesDialog.gd")
		. replace("\r\n", "\n")
	)
	check_has(
		pref_src,
		'_ipad_add_category("Tools & Input", ["Tools", "Selection"])',
		"iPad 下 Tools & Input 分类应移除 Shortcuts 页面",
	)
	for hidden_path in [
		'"Tools/ToolOptions/SingleToolModeCheckBox"',
		'"Tools/ToolOptions/ResetSwapCheckBox"',
		'"Tools/ToolOptions/SwapColorWithToolCheckBox"',
		'"Tools/ToolOptions/LeftToolColorButton"',
		'"Tools/ToolOptions/RightToolColorButton"',
		'"Performance/PerformanceContainer/PauseAppFocus"',
		'"Performance/PerformanceContainer/SetFPSLimit"',
		'"Interface/InterfaceOptions/ToolButtonSizeOptionButton"',
	]:
		check_has(pref_src, hidden_path, "iPad 应隐藏鼠标与桌面专属设置项: %s" % hidden_path)
	check_true(
		not pref_src.contains("TwoFingerRotate"),
		"不得在偏好设置中暴露双指旋转开关（遵循默认关闭约定）",
	)

	var adapter := CanvasInputAdapterScript.new()
	var options := GridContainer.new()
	options.columns = 3
	var legacy_label := Label.new()
	legacy_label.name = "SingleToolModeLabel"
	var legacy_spacer := Control.new()
	var legacy_check := CheckBox.new()
	legacy_check.name = "SingleToolModeCheckBox"
	options.add_child(legacy_label)
	options.add_child(legacy_spacer)
	options.add_child(legacy_check)

	adapter._install_finger_policy_preference(options)
	adapter._install_gesture_toggle_preferences(options)
	adapter.reorder_ipad_touch_preferences_to_top(options)

	check_eq(
		options.get_child(0).name,
		"FingerPolicyLabel",
		"手指输入模式应置顶到 Tools & Input 第 1 项",
	)
	check_eq(
		options.get_child(3).name,
		"TwoFingerUndoRedoLabel",
		"双指撤销 / 三指重做开关应置顶到第 2 项",
	)
	check_eq(
		options.get_child(6).name,
		"FingerLongPressPickLabel",
		"单指长按吸色开关应置顶到第 3 项",
	)
	check_eq(
		options.get_child(9).name,
		"SingleToolModeLabel",
		"原有设置项应排在触控手势选项之后",
	)
	options.free()


func test_ipad_preferences_search_supports_chinese_synonyms_and_visible_controls() -> void:
	check_true(
		PreferencesScript._text_matches_search("Font Size / 字号", "字号"),
		"搜索匹配应支持中文子串匹配",
	)
	check_true(
		PreferencesScript._text_matches_search("Pixel Grid Show At Zoom", "pxgrid"),
		"搜索匹配应保留英文子序列能力",
	)

	var dialog := PreferencesScript.new()
	var list := ItemList.new()
	var right_side := VBoxContainer.new()
	var search_edit := LineEdit.new()
	dialog.list = list
	dialog.right_side = right_side
	dialog.search_line_edit = search_edit

	var tools_page := VBoxContainer.new()
	tools_page.name = "Tools"
	var hidden_mouse_row := Label.new()
	hidden_mouse_row.text = "鼠标右键颜色"
	hidden_mouse_row.visible = false
	tools_page.add_child(hidden_mouse_row)
	var visible_gesture_row := Label.new()
	visible_gesture_row.text = "双指撤销 / 三指重做"
	tools_page.add_child(visible_gesture_row)
	right_side.add_child(tools_page)

	var canvas_page := VBoxContainer.new()
	canvas_page.name = "Canvas"
	var grid_label := Label.new()
	grid_label.text = "像素网格透明度"
	canvas_page.add_child(grid_label)
	right_side.add_child(canvas_page)

	var interface_page := VBoxContainer.new()
	interface_page.name = "Interface"
	var font_label := Label.new()
	font_label.text = "全局字体大小"
	interface_page.add_child(font_label)
	right_side.add_child(interface_page)

	dialog._ipad_add_category("Canvas & Display", ["Canvas"])
	dialog._ipad_add_category("Tools & Input", ["Tools"])
	dialog._ipad_add_category("Interface & Appearance", ["Interface"])

	dialog._filter_ipad_navigation("网格")
	check_eq(dialog._ipad_filtered_categories.size(), 1, "搜索“网格”应精准筛选出画布分类")
	check_eq(dialog._ipad_filtered_categories[0], 0, "“网格”应命中 Canvas & Display")

	dialog._filter_ipad_navigation("字号")
	check_eq(dialog._ipad_filtered_categories.size(), 1, "搜索“字号”应通过同义词命中界面分类")
	check_eq(dialog._ipad_filtered_categories[0], 2, "“字号”应命中 Interface & Appearance")

	dialog._filter_ipad_navigation("语言")
	check_eq(dialog._ipad_filtered_categories.size(), 1, "搜索“语言”应命中界面分类")
	check_eq(dialog._ipad_filtered_categories[0], 2, "“语言”应命中 Interface & Appearance")

	dialog._filter_ipad_navigation("手势")
	check_eq(dialog._ipad_filtered_categories.size(), 1, "搜索“手势”应命中工具与输入分类")
	check_eq(dialog._ipad_filtered_categories[0], 1, "“手势”应命中 Tools & Input")

	check_true(
		not dialog._control_tree_matches_search(tools_page, "鼠标右键颜色"),
		"已隐藏的桌面控件不可被搜索误命中",
	)

	dialog._filter_ipad_navigation("")
	check_eq(dialog._ipad_filtered_categories.size(), 3, "清空搜索后应恢复全部已注册分类")

	search_edit.free()
	right_side.free()
	list.free()
	dialog.free()


func test_global_font_size_change_refreshes_workspace_theme_and_scaled_tokens() -> void:
	check_eq(PixelTokens.scaled_font_size(14, 16), 14, "默认 16px 下字号应严格等于基准值")
	check_eq(PixelTokens.scaled_font_size(14, 24), 21, "全局字号增大至 24px 时应按 1.5x 等比放大")
	check_eq(PixelTokens.scaled_font_size(12, 12), 9, "全局字号缩小至 12px 时应按 0.75x 缩放")

	check_true(Global.has_signal(&"font_size_changed"), "Global 应提供 font_size_changed 信号")
	var orig_font_size := Global.font_size
	var orig_had_cached := Global.config_cache.has_section_key("preferences", "font_size")
	var orig_cached_font_size: Variant = Global.config_cache.get_value(
		"preferences", "font_size", orig_font_size
	)
	var orig_control := Global.control
	var temp_control: Control = null
	if not is_instance_valid(Global.control):
		temp_control = Control.new()
		temp_control.theme = Theme.new()
		Global.control = temp_control
	var orig_theme_font_size := Global.control.theme.default_font_size

	var observed: Array[int] = []
	var listener := func(new_size: int) -> void: observed.append(new_size)
	Global.font_size_changed.connect(listener)

	var dialog := PreferencesScript.new()
	Global.font_size = 22
	dialog._on_font_size_apply_button_pressed()
	check_eq(observed.size(), 1, "应用字号应立即发射 font_size_changed 信号")
	check_eq(observed[0], 22, "信号参数应携带最新字号")
	check_eq(Global.control.theme.default_font_size, 22, "主主题默认字号应同步更新")
	Global.font_size_changed.disconnect(listener)
	Global.font_size = orig_font_size
	if orig_had_cached:
		Global.config_cache.set_value("preferences", "font_size", orig_cached_font_size)
	else:
		Global.config_cache.erase_section_key("preferences", "font_size")
	if is_instance_valid(Global.control) and Global.control.theme != null:
		Global.control.theme.default_font_size = orig_theme_font_size
		Global.control.theme.set_font_size("font_size", "HeaderSmall", orig_theme_font_size + 2)
	if is_instance_valid(temp_control):
		Global.control = orig_control
		temp_control.free()
	dialog.free()

	var manager := WorkspaceModuleManager.new()
	var dock_host := WorkspaceDockHost.new()
	var surface := WorkspaceSurface.new()
	var controller := ThemeControllerScript.new()
	dock_host.size = Vector2(1200.0, 800.0)
	check_true(Builtins.register_defaults(manager), "Workspace 模块定义应成功注册")
	check_true(dock_host.setup(manager), "DockHost 应成功初始化")
	check_true(surface.setup(manager, dock_host), "WorkspaceSurface 应成功初始化")
	check_true(controller.setup(manager, surface), "ThemeController 应成功初始化")
	check_true(
		surface.dock_module(Builtins.PREVIEW_ID, WorkspaceDockLayout.DockZone.LEFT),
		"预览模块应成功停靠",
	)
	var module := manager.get_instance(Builtins.PREVIEW_ID)
	check_true(module != null, "应能获取已停靠的测试模块")

	var src_theme := Theme.new()
	src_theme.default_font_size = 16
	controller.refresh(src_theme, Color("F2EFE9"), Color("E85D3F"), 0.3, 2)
	check_eq(module.get_header_height(), 28.0, "默认 16px 字号下模块标题栏保持 28px")

	src_theme.default_font_size = 22
	controller.refresh(src_theme, Color("F2EFE9"), Color("E85D3F"), 0.3, 2)
	check_eq(controller.visual_theme.default_font_size, 22, "ThemeController 应同步更新主题字号")
	check_true(
		module.get_header_height() >= 34.0,
		"增大全局字号后模块标题栏应同步增高以防止标题裁切",
	)

	controller.free()
	manager.destroy_all_modules()
	surface.free()
	dock_host.free()
	manager.free()
