extends "res://tests/test_base.gd"

const AdapterScript := preload("res://src/InputAdapter/CanvasInputAdapter.gd")
const ToolButtonsScript := preload("res://src/UI/ToolsPanel/ToolButtons.gd")
const BaseShapeDrawerScript := preload("res://src/Tools/BaseShapeDrawer.gd")
const Builtins := preload("res://src/UI/Workspace/WorkspaceBuiltinModules.gd")
const TIMELINE_TOUCH_MANAGER_SOURCE := "res://src/UI/Timeline/TimelinePanelTouchManager.gd"
const TIMELINE_HEADER_SOURCE := "res://src/UI/Workspace/TimelineHeaderControls.gd"
const TOP_MENU_SOURCE := "res://src/UI/TopMenuContainer/TopMenuContainer.gd"
const ADAPTER_SOURCE := "res://src/InputAdapter/CanvasInputAdapter.gd"


func teardown() -> void:
	if Global.config_cache != null:
		Global.config_cache.set_value(
			AdapterScript.PREFERENCE_SECTION, AdapterScript.TWO_FINGER_UNDO_REDO_KEY, true
		)
		Global.config_cache.set_value(
			AdapterScript.PREFERENCE_SECTION, AdapterScript.FINGER_LONG_PRESS_PICK_KEY, true
		)


func test_canvas_input_adapter_toggles_color_pick_palm_guard_and_no_rotation() -> void:
	var adapter := AdapterScript.new()
	adapter.set_two_finger_undo_redo_enabled(false, false)
	check_true(
		not adapter.is_two_finger_undo_redo_enabled(),
		"应支持关闭双指撤销/三指重做手势开关",
	)
	adapter.set_two_finger_undo_redo_enabled(true, false)
	check_true(adapter.is_two_finger_undo_redo_enabled(), "开启后应允许双指撤销/三指重做")

	adapter.set_finger_long_press_pick_enabled(false, false)
	check_true(
		not adapter.is_finger_long_press_pick_enabled(),
		"关闭单指长按吸色开关后应取消按住延迟",
	)
	adapter.set_finger_long_press_pick_enabled(true, false)

	check_true(
		AdapterScript.direct_color_pick_allowed(
			AdapterScript.FingerPolicy.FINGER_NAVIGATION_ONLY, false, &"ColorPicker", false
		),
		"仅手指导航模式下显式切换 ColorPicker 工具仍必须允许手指吸色",
	)
	check_true(
		AdapterScript.direct_color_pick_allowed(
			AdapterScript.FingerPolicy.FINGER_NAVIGATION_ONLY, false, &"Pencil", true
		),
		"仅手指导航模式下单次吸色请求仍必须允许手指吸色",
	)
	check_true(
		not AdapterScript.direct_color_pick_allowed(
			AdapterScript.FingerPolicy.FINGER_NAVIGATION_ONLY, true, &"ColorPicker", true
		),
		"Apple Pencil 激活期间手指吸色仍保持抑制",
	)

	check_true(
		AdapterScript.should_reject_palm_edit_in_pencil_cooldown(
			AdapterScript.FingerPolicy.PENCIL_PRIORITY, true, false, false
		),
		"PENCIL_PRIORITY 冷却期内的普通单指接触应被拦截防手掌误触",
	)
	check_true(
		not AdapterScript.should_reject_palm_edit_in_pencil_cooldown(
			AdapterScript.FingerPolicy.PENCIL_PRIORITY, true, true, false
		),
		"冷却期内直接命中选区变换手柄的触控仍应放行",
	)

	# 严禁接入双指画布旋转（用户已明确拍板保持默认关闭）
	var adapter_src := FileAccess.get_file_as_string(ADAPTER_SOURCE).replace("\r\n", "\n")
	check_has(adapter_src, "show_gesture_hud(", "撤销与重做应触发顶部 HUD 轻量胶囊")
	check_true(
		not adapter_src.contains("camera.camera_angle ="),
		"应保持双指画布旋转关闭，不得改写 camera.camera_angle",
	)


func test_tool_family_disclosure_and_long_press_expand_and_shape_perfect_unlock() -> void:
	check_eq(
		ToolButtonsScript.FAMILY_DISCLOSURE_INDICATOR_SIZE,
		12.0,
		"工具族角标应放大至 12px",
	)
	check_eq(
		ToolButtonsScript.FAMILY_LONG_PRESS_SECONDS,
		0.35,
		"工具族按钮应支持长按 350ms 直接展开子菜单",
	)
	var tb_src := FileAccess.get_file_as_string("res://src/UI/ToolsPanel/ToolButtons.gd").replace(
		"\r\n", "\n"
	)
	check_has(tb_src, "_on_family_touch_long_press(", "工具族触摸应绑定长按直接展开逻辑")

	check_true(
		not BaseShapeDrawerScript.should_unlock_touch_perfect_shape(Vector2i(20, 20), Vector2.ONE),
		"1:1 比例本身不应解除锁定",
	)
	check_true(
		BaseShapeDrawerScript.should_unlock_touch_perfect_shape(Vector2i(80, 30), Vector2.ONE),
		"明显拖离正方形比例时应自动解除 1:1 锁定",
	)
	var shape_src := FileAccess.get_file_as_string("res://src/Tools/BaseShapeDrawer.gd").replace(
		"\r\n", "\n"
	)
	check_has(shape_src, "[1:1]", "锁定 1:1 时游标提示应明确标注 [1:1]")


func test_auto_outline_menu_split_and_timeline_priority_and_height() -> void:
	var top_src := FileAccess.get_file_as_string(TOP_MENU_SOURCE).replace("\r\n", "\n")
	check_has(top_src, "EFFECTS_AUTO_OUTLINE_SETTINGS_ID", "Auto Outline 应拆分独立配置菜单项")
	check_true(
		not top_src.contains("EFFECTS_CHECKBOX_HIT_WIDTH"),
		"不应继续依赖不可见的左右坐标分区点击",
	)

	var tm_src := FileAccess.get_file_as_string(TIMELINE_TOUCH_MANAGER_SOURCE).replace("\r\n", "\n")
	check_has(tm_src, "_copy_frame.show()", "CopyFrame 应放回 44pt 高频工具栏")
	check_has(tm_src, "_play_backwards.hide()", "低频 PlayBackwards 应让出主工具栏位置")

	var header_src := FileAccess.get_file_as_string(TIMELINE_HEADER_SOURCE).replace("\r\n", "\n")
	var pos_global := header_src.find("global_tool_options,")
	var pos_history := header_src.find("undo_history_button,")
	check_true(
		pos_global >= 0 and pos_history >= 0 and pos_global < pos_history,
		"窄屏溢出应优先保留含对称开关的 global_tool_options，而非 undo_history_button",
	)

	var manager := WorkspaceModuleManager.new()
	Builtins.register_defaults(manager)
	var timeline_def := manager.get_definition(Builtins.TIMELINE_ID)
	check_eq(
		timeline_def.preferred_size.y,
		280.0,
		"时间轴默认首选高度应上调至 280px 以默认显示更多图层行",
	)
	manager.free()
