extends "res://tests/test_base.gd"

const TopMenuScript := preload("res://src/UI/TopMenuContainer/TopMenuContainer.gd")
const ChromeHelper := preload("res://src/UI/Workspace/WorkspaceUIProfile3ChromeHelper.gd")
const Profile3Script := preload("res://src/UI/Workspace/WorkspaceUIProfile3.gd")
const TouchUIBehaviorScript := preload("res://src/InputAdapter/TouchUIBehavior.gd")
const BucketScript := preload("res://src/Tools/DesignTools/Bucket.gd")
const LineToolScript := preload("res://src/Tools/DesignTools/LineTool.gd")
const RectToolScript := preload("res://src/Tools/DesignTools/RectangleTool.gd")
const EllipseToolScript := preload("res://src/Tools/DesignTools/EllipseTool.gd")
const CurveToolScript := preload("res://src/Tools/DesignTools/CurveTool.gd")
const IsoBoxToolScript := preload("res://src/Tools/DesignTools/IsometricBoxTool.gd")
const GradientToolScript := preload("res://src/Tools/DesignTools/Gradient.gd")
const BaseToolScript := preload("res://src/Tools/BaseTool.gd")
const TimelineHeaderScene := preload("res://src/UI/Workspace/TimelineHeaderControls.tscn")


func test_ipad_ui_layout_menu_dedup_and_unified_naming() -> void:
	var top_src := (
		FileAccess
		. get_file_as_string("res://src/UI/TopMenuContainer/TopMenuContainer.gd")
		. replace("\r\n", "\n")
	)
	check_has(
		top_src,
		"_ipad_ui_actions.set_item_text(idx, _stage2_profile_title(item_id))",
		"Workspace -> UI Layout 子菜单应统一使用语义名而非裸数字 1/3/4",
	)
	check_has(
		top_src,
		"_ipad_workspace_actions.set_item_hidden(idx, pixel_active)",
		"Settings 根菜单已展示布局选项时，Workspace 子菜单下隐藏重复的 UI Layout",
	)


func test_ui3_chrome_helper_close_bar_pin_hint_and_state_preservation() -> void:
	var content := VBoxContainer.new()
	var existing_child := Control.new()
	content.add_child(existing_child)
	var closed := [false]
	var close_bar := ChromeHelper.ensure_options_close_bar(
		content, func() -> void: closed[0] = true
	)
	check_true(close_bar != null, "UI3 Tool Options 应装配显式关闭栏")
	check_eq(content.get_child(0), close_bar, "关闭栏应位于内容顶部")
	var close_btn := close_bar.get_node(^"UI3OptionsCloseButton") as Button
	check_true(close_btn != null and close_btn.text == "×", "应包含显式 × 关闭按钮")
	close_btn.pressed.emit()
	check_true(closed[0], "点击 × 按钮应关闭浮动配置栏")

	var header := PanelContainer.new()
	var hdr_label := Label.new()
	var hdr_close := Button.new()
	ChromeHelper.update_palette_header_hint(header, hdr_label, hdr_close, true, false)
	check_true(header.visible, "UI3 色盘弹窗即使未钉住也应显示拖出提示标题栏")
	check_has(hdr_label.text, "拖出钉住", "未钉住时应提示拖动标题栏可钉住")
	ChromeHelper.update_palette_header_hint(header, hdr_label, hdr_close, true, true)
	check_has(hdr_label.text, "已钉住", "钉住后应显示明确的已钉住状态")
	check_true(hdr_close.visible, "已钉住时应显示关闭按钮")

	var palette_root := Control.new()
	var scroller := ScrollContainer.new()
	scroller.name = &"ScrollContainer"
	var filler := Control.new()
	filler.custom_minimum_size = Vector2(200.0, 600.0)
	scroller.add_child(filler)
	scroller.size = Vector2(200.0, 100.0)
	palette_root.add_child(scroller)
	tree.root.add_child(palette_root)
	await tree.process_frame
	scroller.scroll_vertical = 84
	var saved_state := ChromeHelper.capture_palette_view_state(palette_root)
	scroller.scroll_vertical = 0
	ChromeHelper.restore_palette_view_state(palette_root, saved_state)
	check_eq(scroller.scroll_vertical, 84, "切换 Profile 后应恢复 UI3 色盘弹窗滚动位置")

	content.free()
	header.free()
	hdr_label.free()
	hdr_close.free()
	palette_root.queue_free()


func test_ui3_quick_bar_specs_for_all_core_drawing_tools_and_swatch_size() -> void:
	for entry in [
		{"name": "Bucket", "script": BucketScript, "min_specs": 2},
		{"name": "LineTool", "script": LineToolScript, "min_specs": 2},
		{"name": "RectangleTool", "script": RectToolScript, "min_specs": 2},
		{"name": "EllipseTool", "script": EllipseToolScript, "min_specs": 2},
		{"name": "CurveTool", "script": CurveToolScript, "min_specs": 2},
		{"name": "IsometricBoxTool", "script": IsoBoxToolScript, "min_specs": 2},
		{"name": "GradientTool", "script": GradientToolScript, "min_specs": 1},
	]:
		var tool := (entry["script"] as Script).new() as BaseTool
		var specs := tool.get_ui3_quick_controls_spec()
		check_true(
			specs.size() >= int(entry["min_specs"]),
			"%s 必须声明 UI3 左侧快捷栏控件规格" % entry["name"],
		)
		tool.free()

	var ui3_src := (
		FileAccess
		. get_file_as_string("res://src/UI/Workspace/WorkspaceUIProfile3.gd")
		. replace("\r\n", "\n")
	)
	check_has(ui3_src, "_pinned_primary_bar", "Pencil/Eraser/Color 应固定在滚区右侧不参与横向滚动")
	check_has(ui3_src, "custom_minimum_size = Vector2(30, 30)", "UI3 胶囊色块应放大至 ≥30pt")


func test_touch_targets_palette_chrome_and_readable_labels() -> void:
	check_true(
		WorkspaceModule.INTERACTION_TARGET_SIZE >= 36.0,
		"面板标题栏交互热区不得小于 36pt",
	)
	var pal_src := FileAccess.get_file_as_string("res://src/Palette/PalettePanel.gd").replace(
		"\r\n", "\n"
	)
	check_true(
		not pal_src.contains("Vector2(26.0, 26.0)"),
		"PalettePanel._refresh_stage4_palette_chrome 不得继续把按钮写死缩回 26×26",
	)

	var header := TimelineHeaderScene.instantiate() as TimelineHeaderControls
	tree.root.add_child(header)
	await tree.process_frame
	check_true(
		header.effects_button.custom_minimum_size.y >= 36.0,
		"TimelineHeaderControls 高频按钮高度不得小于 36pt",
	)
	header.queue_free()

	var opt := OptionButton.new()
	opt.add_item("正交比例混合长文案测试")
	var base_tool := BaseToolScript.new()
	base_tool._configure_sidebar_option_button(opt)
	check_true(
		opt.get_popup().min_size.x >= 160,
		"窄侧栏 OptionButton 展开弹层应设置足够最小宽度避免中文选项被截成 1 个字",
	)
	opt.free()
	base_tool.free()

	var grad_src := (
		FileAccess
		. get_file_as_string("res://src/Tools/DesignTools/Gradient.gd")
		. replace("\r\n", "\n")
	)
	check_has(grad_src, "choice.text = display_text", "渐变模式弹层按钮必须带可读文字标签")

	var demo_btn := Button.new()
	demo_btn.tooltip_text = "画笔大小调节"
	var touch_ui := TouchUIBehaviorScript.new()
	touch_ui._suppress_control_tooltip(demo_btn)
	check_eq(demo_btn.tooltip_text, "", "触控态应抑制原生悬浮 tooltip")
	check_eq(
		TouchUIBehaviorScript.get_touch_hint_for_control(demo_btn),
		"画笔大小调节",
		"触控长按轻提示应能读取保留在 meta 中的原始提示文本",
	)
	demo_btn.free()
	touch_ui.free()
