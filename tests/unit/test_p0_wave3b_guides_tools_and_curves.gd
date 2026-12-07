extends "res://tests/test_base.gd"

const GUIDE_SCRIPT := preload("res://src/UI/Canvas/Rulers/Guide.gd")
const CURVE_POINT_SCRIPT := preload("res://src/UI/Nodes/CurveEditor/CurveControlPoint.gd")
const CURVE_EDIT_SCRIPT := preload("res://src/UI/Nodes/CurveEditor/CurveEdit.gd")


func test_guide_handle_positions_stay_outside_canvas_center() -> void:
	var project_size := Vector2i(64, 64)

	var h_handle: Vector2 = GUIDE_SCRIPT.compute_handle_position(
		GUIDE_SCRIPT.Types.HORIZONTAL, Vector2(0.0, 20.0), Vector2(64.0, 20.0), project_size, 1.0
	)
	check_true(h_handle.x < 0.0, "horizontal guide handle stays to the left of canvas")
	check_eq(h_handle.y, 20.0, "horizontal guide handle aligns with guide y")

	var v_handle: Vector2 = GUIDE_SCRIPT.compute_handle_position(
		GUIDE_SCRIPT.Types.VERTICAL, Vector2(32.0, 0.0), Vector2(32.0, 64.0), project_size, 1.0
	)
	check_eq(v_handle.x, 32.0, "vertical guide handle aligns with guide x")
	check_true(v_handle.y < 0.0, "vertical guide handle stays above canvas")

	var diag_handle: Vector2 = GUIDE_SCRIPT.compute_handle_position(
		GUIDE_SCRIPT.Types.XY, Vector2(0.0, 64.0), Vector2(64.0, 0.0), project_size, 1.0
	)
	check_true(diag_handle.y < 0.0, "diagonal symmetry guide handle stays outside top border")


func test_curve_control_point_bounds_and_safe_removal() -> void:
	var editor_size := Vector2(200.0, 150.0)
	check_true(
		not CURVE_POINT_SCRIPT.is_dragged_outside_delete_bounds(Vector2(100.0, 75.0), editor_size),
		"point inside curve editor must not mark for deletion"
	)
	check_true(
		CURVE_POINT_SCRIPT.is_dragged_outside_delete_bounds(Vector2(100.0, -35.0), editor_size),
		"dragging >28px above curve editor triggers delete state"
	)

	var editor := CURVE_EDIT_SCRIPT.new()
	editor.curve = Curve.new()
	editor.curve.add_point(Vector2(0.0, 0.0))
	editor.curve.add_point(Vector2(0.5, 0.5))
	editor.curve.add_point(Vector2(1.0, 1.0))

	# 端点（0 和 point_count-1）必须受保护不能删除
	editor._on_control_point_removed(0)
	check_eq(editor.curve.point_count, 3, "start endpoint must never be deleted")
	editor._on_control_point_removed(2)
	check_eq(editor.curve.point_count, 3, "end endpoint must never be deleted")

	# 中间点（1）可以安全删除
	editor._on_control_point_removed(1)
	check_eq(editor.curve.point_count, 2, "middle control point can be deleted safely")
	editor.free()


func test_wave3b_guides_multistate_tools_and_curves_source_contracts() -> void:
	var canvas_src := FileAccess.get_file_as_string("res://src/UI/Canvas/Canvas.gd").replace(
		"\r\n", "\n"
	)
	check_has(canvas_src, "TOUCH_GUIDE_ROUTER", "Canvas should route touch events to guides")
	check_has(
		canvas_src,
		"Tools.is_active_tool_overlay_point",
		"Canvas should exclude active tool floating bars from painting"
	)

	var adapter_src := (
		FileAccess
		. get_file_as_string("res://src/InputAdapter/CanvasInputAdapter.gd")
		. replace("\r\n", "\n")
	)
	check_has(
		adapter_src,
		"Tools.is_active_tool_overlay_point",
		"CanvasInputAdapter should exclude active tool floating bars"
	)

	var curve_tool_src := (
		FileAccess
		. get_file_as_string("res://src/Tools/DesignTools/CurveTool.gd")
		. replace("\r\n", "\n")
	)
	for token in [
		"CurveToolActionBar",
		"func finish_curve(",
		"func undo_last_point(",
		"elif _drawing and _bezier_mode == Bezier.SINGLE",
	]:
		check_has(curve_tool_src, token, "CurveTool.gd should contain %s" % token)

	var iso_src := (
		FileAccess
		. get_file_as_string("res://src/Tools/DesignTools/IsometricBoxTool.gd")
		. replace("\r\n", "\n")
	)
	for token in ["IsoBoxActionBar", "func step_back(", "cursor_move(pos)"]:
		check_has(iso_src, token, "IsometricBoxTool.gd should contain %s" % token)

	var line_src := (
		FileAccess
		. get_file_as_string("res://src/Tools/DesignTools/LineTool.gd")
		. replace("\r\n", "\n")
	)
	check_has(line_src, "AngleSnapCheckbox", "LineTool should provide touch angle snap checkbox")
	check_has(line_src, "_angle_snap_enabled", "LineTool should apply angle snap toggle")

	var move_src := FileAccess.get_file_as_string("res://src/Tools/UtilityTools/Move.gd").replace(
		"\r\n", "\n"
	)
	check_has(
		move_src, "MoveSnapBar", "Move should provide floating MoveSnapBar without sidebar bloat"
	)
	check_has(move_src, "_axis_snap_enabled", "Move should expose touch axis snap toggle")
	check_has(move_src, "_grid_snap_enabled", "Move should expose touch grid snap toggle")
