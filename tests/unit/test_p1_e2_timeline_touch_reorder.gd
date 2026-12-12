extends "res://tests/test_base.gd"

const MANAGER := preload("res://src/UI/Timeline/TimelineTouchSelectionManager.gd")
const MANAGER_SOURCE := "res://src/UI/Timeline/TimelineTouchSelectionManager.gd"
const CEL_SOURCE := "res://src/UI/Timeline/CelButton.gd"
const FRAME_SOURCE := "res://src/UI/Timeline/FrameButton.gd"


func test_e2_timeline_touch_manager_parses_cleanly() -> void:
	var script := GDScript.new()
	script.source_code = FileAccess.get_file_as_string(MANAGER_SOURCE)
	check_eq(
		script.reload(),
		OK,
		"Timeline touch manager must compile; otherwise E1 Select and E2 reorder disappear together"
	)


func test_e2_uses_d4b_long_press_and_slop_contract() -> void:
	check_eq(MANAGER.IOS_TOUCH_REORDER_HOLD_MSEC, 450, "E2 long press must match D4-B")
	check_eq(MANAGER.IOS_TOUCH_TAP_SLOP_PX, 12.0, "pre-ownership scroll slop must stay 12px")
	var src := FileAccess.get_file_as_string(MANAGER_SOURCE)
	var drag_handler_pos := src.find("func _handle_screen_drag")
	var hold_pos := src.find("held_msec >= IOS_TOUCH_REORDER_HOLD_MSEC", drag_handler_pos)
	var slop_pos := src.find("origin.distance_to(event.position) > IOS_TOUCH_TAP_SLOP_PX", hold_pos)
	check_true(
		drag_handler_pos >= 0 and hold_pos >= 0 and slop_pos > hold_pos,
		"a held touch must acquire reorder before slop cancels it"
	)


func test_selected_direct_touch_cannot_bypass_long_press() -> void:
	var manager_src := FileAccess.get_file_as_string(MANAGER_SOURCE)
	check_has(
		manager_src,
		'const IOS_TOUCH_MOUSE_FILTER_META := &"phosprite_timeline_touch_mouse_filter"',
		"Timeline touch adapter must own the direct-touch suppression marker"
	)
	check_has(
		manager_src,
		"control.set_meta(IOS_TOUCH_MOUSE_FILTER_META, control.mouse_filter)",
		"Finger press must mark the source before synthetic/native drag can start"
	)
	check_has(
		manager_src,
		"control.remove_meta(IOS_TOUCH_MOUSE_FILTER_META)",
		"a real pointer must be able to restore the native drag path"
	)
	for path in [CEL_SOURCE, FRAME_SOURCE]:
		var src := FileAccess.get_file_as_string(path)
		check_has(
			src,
			'const IOS_TOUCH_MOUSE_FILTER_META := &"phosprite_timeline_touch_mouse_filter"',
			"Cel and Frame native drag must read the same direct-touch marker"
		)
		var drag_pos := src.find("func _get_drag_data")
		var touch_guard_pos := src.find("if has_meta(IOS_TOUCH_MOUSE_FILTER_META):", drag_pos)
		var selected_guard_pos := src.find(
			"if DisplayServer.is_touchscreen_available() and not button_pressed:", touch_guard_pos
		)
		check_true(
			drag_pos >= 0 and touch_guard_pos > drag_pos and selected_guard_pos > touch_guard_pos,
			"direct touch must be rejected before selected state can permit native drag"
		)


func test_e2_reuses_native_cel_and_frame_drag_payloads() -> void:
	var manager_src := FileAccess.get_file_as_string(MANAGER_SOURCE)
	var cel_src := FileAccess.get_file_as_string(CEL_SOURCE)
	var frame_src := FileAccess.get_file_as_string(FRAME_SOURCE)
	check_has(
		cel_src, "func _build_cel_drag_data", "Cel drag payload must have one reusable builder"
	)
	check_has(
		frame_src,
		"func _build_frame_drag_data",
		"Frame drag payload must have one reusable builder"
	)
	check_has(
		manager_src,
		'source.call("_build_cel_drag_data", false)',
		"Finger Cel drag must reuse the native payload"
	)
	check_has(
		manager_src,
		'source.call("_build_frame_drag_data", false)',
		"Finger Frame drag must reuse the native payload"
	)
	check_true(
		not ("undo_redo" in manager_src),
		"the touch adapter must not create a second transaction path"
	)


func test_touch_payload_disables_modifier_swap_but_desktop_keeps_it() -> void:
	for path in [CEL_SOURCE, FRAME_SOURCE]:
		var src := FileAccess.get_file_as_string(path)
		check_has(
			src,
			"modifier_swap_override != null",
			"touch payload must support an explicit modifier override"
		)
		check_has(
			src,
			"if data.size() >= 3",
			"third payload field must override modifier Swap when present"
		)
		check_has(
			src,
			"return Global.is_ctrl_or_cmd_pressed()",
			"legacy two-field desktop drag must keep Ctrl/Cmd Swap"
		)


func test_native_drop_uses_passed_local_position_for_left_right() -> void:
	for path in [CEL_SOURCE, FRAME_SOURCE]:
		var src := FileAccess.get_file_as_string(path)
		check_has(
			src,
			"func _drop_data(pos: Vector2, data)",
			"native drop must consume the supplied local position"
		)
		check_has(
			src,
			"if pos.x < size.x / 2.0",
			"left/right placement must be based on the supplied drop position"
		)


func test_e2_preserves_selected_sources_and_collapses_unselected_sources() -> void:
	var src := FileAccess.get_file_as_string(MANAGER_SOURCE)
	check_has(
		src,
		"if not project.selected_cels.has(frame_layer)",
		"unselected Cel source must collapse to itself"
	)
	check_has(
		src,
		"var frame_is_selected := false",
		"Frame reorder must derive membership from selected_cels"
	)
	check_has(src, "if not frame_is_selected", "unselected Frame source must collapse to itself")
	check_has(
		src,
		"project.selected_cels.clear()",
		"source collapse must keep the existing selected_cels model"
	)


func test_e2_reuses_native_can_drop_and_drop_once() -> void:
	var src := FileAccess.get_file_as_string(MANAGER_SOURCE)
	check_has(
		src,
		'target.call("_can_drop_data", local_position, _reorder_data)',
		"E2 must reuse native drop validation"
	)
	check_has(
		src,
		'target.call("_drop_data", local_position, _reorder_data)',
		"valid release must delegate one native drop"
	)
	check_has(
		src,
		"if not is_instance_valid(_drop_target) or _reorder_data.is_empty()",
		"invalid release must stay transaction-free"
	)


func test_e2_has_stationary_edge_auto_scroll_for_frames_and_cels() -> void:
	var src := FileAccess.get_file_as_string(MANAGER_SOURCE)
	check_eq(MANAGER.AUTO_SCROLL_MIN_SPEED, 90.0, "auto-scroll minimum must match D4-B")
	check_eq(MANAGER.AUTO_SCROLL_MAX_SPEED, 520.0, "auto-scroll maximum must match D4-B")
	check_eq(MANAGER.AUTO_SCROLL_RAMP_PX, 72.0, "auto-scroll ramp must match D4-B")
	check_has(
		src,
		"func _process(delta: float)",
		"stationary finger auto-scroll needs per-frame processing"
	)
	check_has(
		src,
		"_update_horizontal_scroll",
		"Frame and Cel drag must support horizontal edge scrolling"
	)
	check_has(src, "_update_vertical_scroll", "Cel drag must support vertical edge scrolling")


func test_e2_visual_feedback_reuses_timeline_highlight_and_cleans_up() -> void:
	var src := FileAccess.get_file_as_string(MANAGER_SOURCE)
	check_has(src, "_create_reorder_preview", "owned reorder must show a floating preview")
	check_has(src, "_create_source_outline", "owned reorder must leave a source marker")
	check_has(
		src,
		'var drag_highlight := _timeline.get("drag_highlight")',
		"drop feedback must reuse the Timeline highlight"
	)
	check_has(src, "_clear_reorder_preview()", "cancel/release must clear the floating preview")
	check_has(src, "_clear_source_outline()", "cancel/release must clear the source marker")


func test_relative_multi_cel_and_frame_shift_preserves_distances_and_undo_chains() -> void:
	var cel_script: Script = load(CEL_SOURCE)
	var frame_script: Script = load(FRAME_SOURCE)

	# 1. 多格同距平移（包含不连续与跨层）
	var same_script: Script = RefCounted.new().get_script()
	var layer_scripts := [same_script, same_script, same_script]
	var selected := [[0, 0], [2, 1]]
	var valid_shift: Dictionary = cel_script.compute_relative_cel_shift(
		selected, [0, 0], [2, 1], 6, 3, layer_scripts
	)
	check_true(bool(valid_shift.get("valid", false)), "合法范围内跨层同距移动必须通过")
	check_eq(valid_shift["offset"], Vector2i(2, 1), "位移应以按住的锚点为准")
	check_eq(valid_shift["targets"], [[2, 1], [4, 2]], "各格子之间的相对帧差与层差必须完全保持不变")

	# 越界拦截
	var oob_shift: Dictionary = cel_script.compute_relative_cel_shift(
		selected, [0, 0], [4, 2], 6, 3, layer_scripts
	)
	check_true(not bool(oob_shift.get("valid", false)), "组内任一格超出边界时整组必须禁止落位")

	# 不同图层类型拦截
	var other_script := GDScript.new()
	var mixed_scripts := [same_script, same_script, other_script]
	var type_mismatch: Dictionary = cel_script.compute_relative_cel_shift(
		selected, [0, 0], [1, 1], 6, 3, mixed_scripts
	)
	check_true(not bool(type_mismatch.get("valid", false)), "组内任一格目标图层类型不匹配时必须禁止落位")

	# 2. 跨层重叠链式置换（如 [0,0], [0,1] 集体上移 1 层 (0,+1)）与 Undo FIFO 逆序可逆性验证
	var chain_selected := [[0, 0], [0, 1]]
	var ops: Array = cel_script.build_relative_swap_chain_ops(chain_selected, Vector2i(0, 1))
	check_eq(ops.size(), 2, "长度为 2 的重叠链应生成 2 次 swap 操作")
	var grid := {
		Vector2i(0, 0): "A",
		Vector2i(0, 1): "B",
		Vector2i(0, 2): "C",
	}
	# DO 正序执行
	for op in ops:
		var a := Vector2i(op[0][0], op[0][1])
		var b := Vector2i(op[1][0], op[1][1])
		var tmp: String = grid[a]
		grid[a] = grid[b]
		grid[b] = tmp
	check_eq(grid[Vector2i(0, 1)], "A", "A 应精准平移至 [0,1]")
	check_eq(grid[Vector2i(0, 2)], "B", "B 应精准平移至 [0,2]")
	check_eq(grid[Vector2i(0, 0)], "C", "原 [0,2] 的 C 应安全置换至空出的 [0,0]")

	# UNDO 按逆序加入（FIFO 回放）
	for idx in range(ops.size() - 1, -1, -1):
		var op: Array = ops[idx]
		var a := Vector2i(op[0][0], op[0][1])
		var b := Vector2i(op[1][0], op[1][1])
		var tmp: String = grid[a]
		grid[a] = grid[b]
		grid[b] = tmp
	check_eq(grid[Vector2i(0, 0)], "A", "Undo 后 [0,0] 必须完整还原为 A")
	check_eq(grid[Vector2i(0, 1)], "B", "Undo 后 [0,1] 必须完整还原为 B")
	check_eq(grid[Vector2i(0, 2)], "C", "Undo 后 [0,2] 必须完整还原为 C")

	# 3. 整帧等距平移校验
	var frame_shift: Dictionary = frame_script.compute_relative_frame_shift(
		PackedInt32Array([0, 3]), 0, 2, 6
	)
	check_true(bool(frame_shift.get("valid", false)), "不连续多帧等距平移必须合法")
	check_eq(frame_shift["offset"], 2, "帧偏移量应为 target - anchor")
	check_eq(frame_shift["to_frames"], PackedInt32Array([2, 5]), "移动后应保持间隔 3 不变")
	var frame_oob: Dictionary = frame_script.compute_relative_frame_shift(
		PackedInt32Array([0, 3]), 0, 3, 6
	)
	check_true(not bool(frame_oob.get("valid", false)), "任一帧越界时应禁止落位")
