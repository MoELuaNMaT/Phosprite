extends "res://tests/test_base.gd"

const CROP_RECT_SCRIPT := preload("res://src/UI/Canvas/CropRect.gd")
const VALUE_SLIDER_SCRIPT := preload("res://src/UI/Nodes/Sliders/ValueSlider.gd")
const TRANSFORM_ROUTER_SCRIPT := preload("res://src/InputAdapter/TouchTransformHandleRouter.gd")


func test_crop_rect_handles_hit_test_and_drag_resize() -> void:
	var base := Rect2i(10, 10, 40, 30)

	check_eq(
		CROP_RECT_SCRIPT.hit_test_rect_handle(base, Vector2(10.0, 10.0), 1.0),
		CROP_RECT_SCRIPT.Handle.TOP_LEFT,
		"top-left corner should hit TOP_LEFT handle"
	)
	check_eq(
		CROP_RECT_SCRIPT.hit_test_rect_handle(base, Vector2(50.0, 25.0), 1.0),
		CROP_RECT_SCRIPT.Handle.RIGHT,
		"right edge midpoint should hit RIGHT handle"
	)
	check_eq(
		CROP_RECT_SCRIPT.hit_test_rect_handle(base, Vector2(30.0, 25.0), 0.5, true),
		CROP_RECT_SCRIPT.Handle.MOVE,
		"interior of pending crop rect at center should hit MOVE handle"
	)

	var dragged_tl: Rect2i = CROP_RECT_SCRIPT.apply_handle_drag(
		base, CROP_RECT_SCRIPT.Handle.TOP_LEFT, Vector2i(10, 10), Vector2i(18, 16)
	)
	check_eq(dragged_tl, Rect2i(18, 16, 32, 24), "TOP_LEFT drag updates position and size")

	# 边界钳制：左边界往右超过右边界时，宽度至少保底 1px
	var clamped_left: Rect2i = CROP_RECT_SCRIPT.apply_handle_drag(
		base, CROP_RECT_SCRIPT.Handle.LEFT, Vector2i(10, 20), Vector2i(100, 20)
	)
	check_eq(clamped_left.position.x, 49, "LEFT handle cannot cross past right - 1")
	check_eq(clamped_left.size.x, 1, "crop width must stay at least 1px")

	var moved: Rect2i = CROP_RECT_SCRIPT.apply_handle_drag(
		base, CROP_RECT_SCRIPT.Handle.MOVE, Vector2i(20, 20), Vector2i(26, 23)
	)
	check_eq(moved, Rect2i(16, 13, 40, 30), "MOVE handle translates rect while preserving size")


func test_value_slider_tap_popup_and_numeric_parser() -> void:
	var slider := VALUE_SLIDER_SCRIPT.new()
	slider.min_value = 1.0
	slider.max_value = 100.0
	slider.step = 1.0
	slider.configure_tool_vertical_drag()
	check_true(not slider.allow_text_input, "inline text editing remains disabled for touch drag")
	check_true(
		slider.tap_value_popup_enabled,
		"vertical tool slider enables tap-to-open floating numeric popup"
	)
	slider.free()

	var ok_int: Dictionary = VALUE_SLIDER_SCRIPT.parse_and_clamp_numeric_text(
		"42", 1.0, 100.0, false, false
	)
	check_true(bool(ok_int.get("ok", false)), "integer string should parse")
	check_eq(float(ok_int.get("value", 0.0)), 42.0, "parsed integer matches")

	var expr_val: Dictionary = VALUE_SLIDER_SCRIPT.parse_and_clamp_numeric_text(
		"16*2", 1.0, 100.0, false, false
	)
	check_true(bool(expr_val.get("ok", false)), "math expression should evaluate")
	check_eq(float(expr_val.get("value", 0.0)), 32.0, "16*2 evaluates to 32")

	var clamped_high: Dictionary = VALUE_SLIDER_SCRIPT.parse_and_clamp_numeric_text(
		"999", 1.0, 100.0, false, false
	)
	check_true(bool(clamped_high.get("ok", false)), "clamped number returns ok")
	check_eq(float(clamped_high.get("value", 0.0)), 100.0, "value clamps to max_value")

	var invalid: Dictionary = VALUE_SLIDER_SCRIPT.parse_and_clamp_numeric_text(
		"abc", 1.0, 100.0, false, false
	)
	check_true(not bool(invalid.get("ok", true)), "invalid numeric string fails cleanly")


func test_small_selection_touch_router_protects_move_core() -> void:
	var small_radius: float = TRANSFORM_ROUTER_SCRIPT.compute_interior_handle_radius_px(
		Vector2(24.0, 24.0)
	)
	check_true(
		small_radius < TRANSFORM_ROUTER_SCRIPT.TOUCH_HANDLE_RADIUS_PX,
		"small selection interior shrinks handle capture radius below 22px"
	)

	var large_radius: float = TRANSFORM_ROUTER_SCRIPT.compute_interior_handle_radius_px(
		Vector2(200.0, 200.0)
	)
	check_eq(
		large_radius,
		TRANSFORM_ROUTER_SCRIPT.TOUCH_HANDLE_RADIUS_PX,
		"large selection keeps full 22px interior handle capture radius"
	)

	check_true(
		TRANSFORM_ROUTER_SCRIPT.is_in_small_selection_move_core(
			Vector2(0.5, 0.5), Vector2(20.0, 20.0)
		),
		"center of selection belongs to move core instead of corner handles"
	)
	check_true(
		not TRANSFORM_ROUTER_SCRIPT.is_in_small_selection_move_core(
			Vector2(0.05, 0.05), Vector2(20.0, 20.0)
		),
		"corner area stays outside move core"
	)


func test_wave3a_crop_selection_and_canvas_source_contracts() -> void:
	var crop_tool_src := (
		FileAccess
		. get_file_as_string("res://src/Tools/UtilityTools/CropTool.gd")
		. replace("\r\n", "\n")
	)
	var draw_end_idx := crop_tool_src.find("func draw_end(")
	var hide_opts_idx := crop_tool_src.find("func _hide_crop_options(", draw_end_idx)
	var draw_end_body := crop_tool_src.substr(draw_end_idx, hide_opts_idx - draw_end_idx)
	check_true(
		draw_end_idx >= 0 and not draw_end_body.contains("_crop.apply()"),
		"CropTool draw_end must not auto-apply crop before confirmation"
	)

	var crop_rect_src := FileAccess.get_file_as_string("res://src/UI/Canvas/CropRect.gd").replace(
		"\r\n", "\n"
	)
	check_has(crop_rect_src, "CropConfirmBar", "CropRect should build floating confirm/cancel bar")
	check_has(crop_rect_src, "is_crop_menu_point", "CropRect should expose hit-test guard")

	var canvas_src := FileAccess.get_file_as_string("res://src/UI/Canvas/Canvas.gd").replace(
		"\r\n", "\n"
	)
	check_has(canvas_src, "is_crop_menu_point", "Canvas should exclude CropConfirmBar clicks")

	var adapter_src := (
		FileAccess
		. get_file_as_string("res://src/InputAdapter/CanvasInputAdapter.gd")
		. replace("\r\n", "\n")
	)
	check_has(adapter_src, "is_crop_menu_point", "CanvasInputAdapter should exclude CropConfirmBar")

	var handles_src := (
		FileAccess
		. get_file_as_string("res://src/UI/Canvas/TransformationHandles.gd")
		. replace("\r\n", "\n")
	)
	check_has(
		handles_src,
		"TransformHandle.Type.ROTATE",
		"TransformationHandles should draw visible Rotate handles"
	)
	check_has(
		handles_src,
		"TransformHandle.Type.SKEW",
		"TransformationHandles should draw visible Skew handles"
	)
	check_has(
		handles_src, "func flip_transform(", "TransformationHandles should expose flip_transform"
	)

	var selection_src := FileAccess.get_file_as_string("res://src/UI/Canvas/Selection.gd").replace(
		"\r\n", "\n"
	)
	for token in [
		'"Invert"',
		'"Deselect"',
		'"cleanEdge"',
		'"OmniScale"',
		"func _quick_rotate_selection(",
		"func _quick_flip_selection(",
	]:
		check_has(selection_src, token, "Selection.gd should contain %s" % token)
