extends "res://tests/test_base.gd"

const BOOTSTRAP := preload("res://src/UI/Timeline/LayerPanelTouchBootstrap.gd")
const MANAGER := preload("res://src/UI/Timeline/TimelineTouchSelectionManager.gd")
const BOOTSTRAP_SOURCE := "res://src/UI/Timeline/LayerPanelTouchBootstrap.gd"
const MANAGER_SOURCE := "res://src/UI/Timeline/TimelineTouchSelectionManager.gd"


func test_e1_installs_one_ios_timeline_selection_manager() -> void:
	var src := FileAccess.get_file_as_string(BOOTSTRAP_SOURCE)
	check_has(
		src,
		"TimelineTouchSelectionManager.gd",
		"the existing iOS bootstrap must install the E1 Timeline selection manager",
	)
	check_has(
		src,
		"timeline.has_node(TIMELINE_SELECTION_MANAGER_NAME)",
		"multiple Layer rows must not create duplicate Timeline selection managers",
	)


func test_e1_is_ios_only_and_e2_reuses_the_same_touch_manager() -> void:
	var src := FileAccess.get_file_as_string(MANAGER_SOURCE)
	check_has(src, 'OS.get_name() != "iOS"', "Timeline touch manager must remain iOS-only")
	check_has(
		src,
		"Before long-press ownership, movement belongs to the existing Timeline scroll views",
		"E1 scroll arbitration must remain intact before E2 long-press ownership",
	)
	check_true(
		not ("undo_redo" in src),
		"the shared E1/E2 touch manager must delegate business transactions to native controls",
	)


func test_timeline_toolbar_has_no_obsolete_select_mode_button() -> void:
	var src := FileAccess.get_file_as_string(MANAGER_SOURCE)
	check_true(
		not src.contains("TimelineMultiSelectButton"),
		"the iPad Timeline toolbar must not create the obsolete Select toggle",
	)
	check_true(
		not src.contains("IOS_MULTI_SELECT_WIDTH"),
		"remove unused selection button geometry",
	)
	check_true(
		not src.contains("_multi_select_enabled"),
		"normal taps must no longer depend on a separate selection mode",
	)


func test_normal_touch_collapses_to_one_cel_or_current_layer_frame_cel() -> void:
	var src := FileAccess.get_file_as_string(MANAGER_SOURCE)
	check_has(
		src,
		"project.selected_cels.append([frame, layer])",
		"normal Cel touch must select the tapped Cel through selected_cels",
	)
	check_has(src, "project.change_cel(frame, layer)", "Cel touch must use Project.change_cel")
	check_has(
		src,
		"project.selected_cels.append([frame, project.current_layer])",
		"normal Frame touch must select the current-layer Cel in that Frame",
	)
	check_has(
		src,
		"project.change_cel(frame, project.current_layer)",
		"Frame touch must keep Project as the selection authority",
	)


func test_direct_touch_selects_one_cel_or_frame_without_an_old_mode_state() -> void:
	var src := FileAccess.get_file_as_string(MANAGER_SOURCE)
	var cel_begin := src.find("func _select_cel_for_touch(")
	var frame_begin := src.find("func _select_frame_for_touch(")
	var context_begin := src.find("func _show_existing_context_menu(")
	check_true(
		cel_begin >= 0 and frame_begin > cel_begin and context_begin > frame_begin,
		"both direct-touch selection handlers must remain available",
	)
	if cel_begin < 0 or frame_begin <= cel_begin or context_begin <= frame_begin:
		return
	var cel_logic := src.substr(cel_begin, frame_begin - cel_begin)
	var frame_logic := src.substr(frame_begin, context_begin - frame_begin)
	check_has(cel_logic, "project.selected_cels.clear()", "Cel tap clears prior selection")
	check_has(frame_logic, "project.selected_cels.clear()", "Frame tap clears prior selection")
	check_has(
		cel_logic, "project.selected_cels.append([frame, layer])", "Cel tap sets only its own Cel"
	)
	check_has(
		frame_logic,
		"project.selected_cels.append([frame, project.current_layer])",
		"Frame tap sets only the current-layer Cel",
	)
	check_true(
		not cel_logic.contains("project.selected_cels.erase("),
		"old tap-to-toggle multi-selection must not reactivate",
	)


func test_stationary_long_press_opens_existing_cel_and_frame_context_menus() -> void:
	var src := FileAccess.get_file_as_string(MANAGER_SOURCE).replace("\r\n", "\n")
	check_eq(MANAGER.IOS_TOUCH_DOUBLE_TAP_MSEC, 280, "double-tap menu window is 280 ms")
	check_true(not src.contains("IOS_TOUCH_CONTEXT_HOLD_MSEC"), "long press no longer opens menus")
	check_has(src, 'target.get_node_or_null("PopupMenu")', "reuse existing Cel/Frame menu")
	check_has(src, "popup.popup_on_parent", "double tap opens native context menu")
	check_has(src, "_prepare_frame_popup", "Frame menu refreshes disabled actions")
	check_has(src, "GESTURE_RESOLVER.ActionKind.DOUBLE_TAP:", "double tap opens menu exclusively")
	check_has(
		src,
		"_should_defer_touch_single_tap(kind, target)",
		"selected items in multiselect defer single tap to shield double tap",
	)
	check_has(
		src, 'if bool(candidate.get("swipe_selected", false)):', "swipe release cannot select"
	)
	check_has(src, "_apply_touch_selection(kind, target)", "single taps resolve through selection")

	# 验证多选态条件延迟策略：未选中项 0ms 立即选 + 双击不反选；已选中项 280ms 延迟 + 双击不取消。
	var mgr := MANAGER.new()
	var prev_project: Project = Global.current_project
	var project := Project.new([], "e1_defer_test", Vector2i(4, 4))
	var layer := PixelLayer.new(project, "L0")
	layer.index = 0
	project.layers = [layer]
	project.frames = [Frame.new([layer.new_empty_cel()]), Frame.new([layer.new_empty_cel()])]
	project.selected_cels = [[0, 0]]
	Global.current_project = project

	var cel_script := load("res://src/UI/Timeline/CelButton.gd") as GDScript
	var c0: Control = cel_script.new()
	c0.set("frame", 0)
	c0.set("layer", 0)
	var c1: Control = cel_script.new()
	c1.set("frame", 1)
	c1.set("layer", 0)

	mgr._selection_mode = MANAGER.TouchSelectionMode.CEL
	check_true(
		mgr._should_defer_touch_single_tap(MANAGER.TouchTargetKind.CEL, c0),
		"already-selected cel in multiselect must defer single tap",
	)
	check_true(
		not mgr._should_defer_touch_single_tap(MANAGER.TouchTargetKind.CEL, c1),
		"unselected cel in multiselect must select immediately without delay",
	)
	mgr._selection_mode = MANAGER.TouchSelectionMode.NONE
	check_true(
		not mgr._should_defer_touch_single_tap(MANAGER.TouchTargetKind.CEL, c0),
		"normal single-select cel must respond immediately without delay",
	)

	c0.free()
	c1.free()
	mgr.free()
	Global.current_project = prev_project


func test_touch_selection_suppresses_synthetic_mouse_but_preserves_physical_pointer() -> void:
	var src := FileAccess.get_file_as_string(MANAGER_SOURCE)
	check_has(
		src,
		"control.mouse_filter = Control.MOUSE_FILTER_IGNORE",
		"direct touch must suppress the synthetic mouse press on the same Cel/Frame",
	)
	check_has(
		src,
		"event.device != -1",
		"physical mouse/trackpad input must restore native desktop-style controls",
	)
	check_has(
		src,
		"control.mouse_filter = int(control.get_meta(IOS_TOUCH_MOUSE_FILTER_META))",
		"pointer restoration must restore each control's original mouse filter",
	)


func test_frame_header_down_swipe_selects_and_deselects_whole_frames() -> void:
	check_eq(
		MANAGER.IOS_FRAME_SWIPE_DISTANCE_PX, 28.0, "Frame header follows the 28px swipe distance"
	)
	check_true(MANAGER._is_frame_selection_swipe(Vector2(3, 34), 100), "downward swipe selects")
	check_true(
		not MANAGER._is_frame_selection_swipe(Vector2(3, -34), 100),
		"upward scrolling does not select",
	)
	check_true(
		not MANAGER._is_frame_selection_swipe(Vector2(34, 4), 100),
		"horizontal scrolling does not select",
	)
	check_true(
		not MANAGER._is_frame_selection_swipe(Vector2(3, 20), 100),
		"touch jitter under 28px does not select",
	)
	check_true(
		MANAGER._is_frame_selection_swipe(Vector2(2, 32), 300),
		"downward swipes before 350ms reorder threshold select",
	)
	check_true(
		not MANAGER._is_frame_selection_swipe(Vector2(2, 32), 350),
		"stationary 350ms hold transitions to reorder ownership",
	)

	var frame_one := MANAGER._toggled_frame_cels([[0, 2]], 1, 3, true)
	check_eq(frame_one, [[1, 0], [1, 1], [1, 2]], "first swipe ignores stale focus")
	var frames_one_two := MANAGER._toggled_frame_cels(frame_one, 2, 3, false)
	check_eq(
		frames_one_two,
		[[1, 0], [1, 1], [1, 2], [2, 0], [2, 1], [2, 2]],
		"second frame swipe preserves all previously selected frames",
	)
	var only_second := MANAGER._toggled_frame_cels(frames_one_two, 1, 3, false)
	check_eq(only_second, [[2, 0], [2, 1], [2, 2]], "repeat swipe deselects one frame")
	check_true(
		MANAGER._toggled_frame_cels(only_second, 2, 3, false).is_empty(),
		"the last selected Frame can be deselected",
	)


func test_frame_down_swipe_has_exclusive_ownership_and_normal_tap_exits_mode() -> void:
	var src := FileAccess.get_file_as_string(MANAGER_SOURCE)
	check_has(src, 'candidate["swipe_selected"] = true', "swipe is consumed only once per finger")
	check_has(
		src,
		'_toggle_swipe_frame_selection(candidate.get("target") as Control)',
		"gesture toggles the touched Frame, not whichever Cel was active",
	)
	check_has(
		src,
		'or bool(candidate.get("swipe_selected", false))',
		"release and subsequent drags do not trigger a tap or group reorder",
	)
	check_has(
		src, "Global.cel_switched.emit()", "last deselection updates Frame UI without refocus"
	)
	check_has(src, "_clear_swipe_frame_mode()", "ordinary Frame/Cel taps exit frame multi-mode")
	check_has(src, "if not _updating_frame_swipe:", "other UI selection changes reset swipe mode")
	check_has(
		src,
		"held_msec >= IOS_TOUCH_REORDER_HOLD_MSEC",
		"the original long-hold Frame reorder is still available",
	)


func test_ios_cel_and_frame_menus_expose_select_and_top_cancel_button() -> void:
	var cel_src := FileAccess.get_file_as_string("res://src/UI/Timeline/CelButton.gd")
	var frame_src := FileAccess.get_file_as_string("res://src/UI/Timeline/FrameButton.gd")
	var manager_src := FileAccess.get_file_as_string(MANAGER_SOURCE)
	check_has(cel_src, "MenuOptions.SELECT", "Cel 长按菜单必须包含 Select 选项")
	check_has(cel_src, "enter_cel_multiselect", "点击 Cel Select 必须进入单格多选模式")
	check_has(frame_src, 'popup_menu.add_item(tr("Select"), SELECT)', "Frame 长按菜单必须包含 Select")
	check_has(frame_src, "enter_frame_multiselect", "点击 Frame Select 必须进入整帧多选模式")
	check_has(manager_src, "CANCEL_SELECTION_BUTTON_NAME", "时间轴上方操作栏必须可挂载取消选择按钮")

	# 测试 _toggled_cel_selection 累加与再次点击反选
	var sel := MANAGER._toggled_cel_selection([], 1, 0)
	check_eq(sel, [[1, 0]], "首次点击将单格加入多选集合")
	sel = MANAGER._toggled_cel_selection(sel, 3, 2)
	check_eq(sel, [[1, 0], [3, 2]], "继续点击其他单格应累加选区")
	sel = MANAGER._toggled_cel_selection(sel, 1, 0)
	check_eq(sel, [[3, 2]], "再次点击已选单格应取消该格选中")

	# 构建简化时间轴结构测试进入/退出多选及取消按钮显隐
	var timeline := Control.new()
	var container := Node.new()
	container.name = "TimelineContainer"
	timeline.add_child(container)
	var tb := Node.new()
	tb.name = "TimelineButtons"
	container.add_child(tb)
	var vb := Node.new()
	vb.name = "VBoxContainer"
	tb.add_child(vb)
	var sc := Node.new()
	sc.name = "AnimationToolsScrollContainer"
	vb.add_child(sc)
	var at := Node.new()
	at.name = "AnimationTools"
	sc.add_child(at)
	var mc := Node.new()
	mc.name = "MarginContainer"
	at.add_child(mc)
	var ab := HBoxContainer.new()
	ab.name = "AnimationButtons"
	mc.add_child(ab)
	var fb := HBoxContainer.new()
	fb.name = "FrameButtons"
	ab.add_child(fb)
	tree.root.add_child(timeline)

	var mgr := MANAGER.new()
	mgr._timeline = timeline
	mgr._ensure_cancel_selection_button()
	var cancel_btn := ab.get_node_or_null(MANAGER.CANCEL_SELECTION_BUTTON_NAME) as Button
	check_true(is_instance_valid(cancel_btn), "应创建 TimelineCancelSelectionButton 按钮")
	check_eq(cancel_btn.get_index(), 0, "取消选择按钮应位于上方操作栏最左侧")
	check_true(not cancel_btn.visible, "单选态下取消选择按钮应隐藏")

	mgr._selection_mode = MANAGER.TouchSelectionMode.CEL
	mgr._sync_cancel_button_visibility()
	check_true(cancel_btn.visible, "进入单格多选模式后取消选择按钮必须显示")
	mgr.exit_multiselect()
	check_true(not mgr.is_multiselect_active(), "点击取消选择应退出多选模式")
	check_true(not cancel_btn.visible, "退出多选后取消选择按钮应再次隐藏")

	mgr.free()
	timeline.queue_free()
	await tree.process_frame
