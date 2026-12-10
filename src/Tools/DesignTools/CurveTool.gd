extends BaseDrawTool

enum SingleState { START, END, MIDDLE_A, MIDDLE_B, READY }
enum Bezier { CHAINED, SINGLE }

const MODE_PICKER := preload("res://src/UI/Nodes/ToolOptionModePicker.gd")
const CANVAS_INPUT_ADAPTER := preload("res://src/InputAdapter/CanvasInputAdapter.gd")

var _bezier_mode_picker
var _curve := Curve2D.new()  ## The [Curve2D] responsible for the shape of the curve being drawn.
var _drawing := false  ## Set to true when a curve is being drawn.
var _fill_inside := false  ## When true, the inside area of the curve gets filled.
var _fill_inside_rect := Rect2i()  ## The bounding box that surrounds the area that gets filled.
var _editing_bezier := false  ## Needed to determine when to show the control points preview line.
var _editing_out_control_point := false  ## True when controlling the out control point only.
var _last_mouse_position := Vector2.INF  ## The last position of the mouse
## chained means Krita-like behavior, single means Aseprite-like.
var _bezier_mode: int = Bezier.CHAINED
var _current_state: int = SingleState.START  ## Current state of the bezier curve (in SINGLE mode)
var _action_bar: PanelContainer
var _finish_button: Button

@onready var bezier_mode_buttons: Array[Button] = [
	$BezierOptions/BezierMode/Chained,
	$BezierOptions/BezierMode/Single,
]


func get_ui3_quick_controls_spec() -> Array[Dictionary]:
	return [
		{&"kind": &"slider", &"path": ^"Brush/BrushSize", &"title": "Size", &"is_size": true},
		{&"kind": &"color_swatches"},
	]


func _init() -> void:
	# To prevent tool from remaining active when switching projects
	Global.project_about_to_switch.connect(_clear)
	_drawer.color_op = Drawer.ColorOp.new()
	update_indicator()


func _ready() -> void:
	super._ready()
	_bezier_mode_picker = MODE_PICKER.new(
		$BezierOptions/BezierMode,
		Callable(self, "_get_bezier_mode_index"),
		Callable(self, "_on_bezier_mode_item_selected")
	)


func _get_bezier_mode_index() -> int:
	return _bezier_mode


func _on_bezier_mode_item_selected(index: int) -> void:
	_bezier_mode = index
	update_config()
	save_config()


func _on_fill_checkbox_toggled(toggled_on: bool) -> void:
	_fill_inside = toggled_on
	update_config()
	save_config()


func update_indicator() -> void:
	var bitmap := BitMap.new()
	bitmap.create(Vector2i.ONE)
	bitmap.set_bit_rect(Rect2i(Vector2i.ZERO, Vector2i.ONE), true)
	_indicator = bitmap
	_polylines = _create_polylines(_indicator)


func get_config() -> Dictionary:
	var config := super.get_config()
	config["fill_inside"] = _fill_inside
	config["bezier_mode"] = _bezier_mode
	return config


func set_config(config: Dictionary) -> void:
	super.set_config(config)
	_fill_inside = bool(config.get("fill_inside", _fill_inside))
	_bezier_mode = clampi(
		int(config.get("bezier_mode", _bezier_mode)), Bezier.CHAINED, Bezier.SINGLE
	)


func update_config() -> void:
	super.update_config()
	$FillCheckbox.button_pressed = _fill_inside
	for index in bezier_mode_buttons.size():
		bezier_mode_buttons[index].set_pressed_no_signal(index == _bezier_mode)
	if _bezier_mode_picker != null:
		_bezier_mode_picker.sync()


func _input(event: InputEvent) -> void:
	if (
		event is InputEventMouse
		and event.device == InputEvent.DEVICE_ID_EMULATION
		and not event.has_meta(&"canvas_adapter_synthetic")
		and Global.canvas != null
		and Global.canvas.is_touch_adapter_enabled()
	):
		return
	if _drawing:
		if event is InputEventMouseMotion:
			_last_mouse_position = Global.canvas.current_pixel.floor()
			if Global.mirror_view:
				_last_mouse_position.x = Global.current_project.size.x - 1 - _last_mouse_position.x
			if _bezier_mode == Bezier.SINGLE and _current_state >= SingleState.MIDDLE_A:
				# if bezier's curvature is being changed in SINGLE mode
				if _current_state == SingleState.MIDDLE_A:
					_curve.set_point_out(
						0,
						(
							Vector2(_last_mouse_position)
							+ Vector2(0.5, 0.5)
							- _curve.get_point_position(0)
						)
					)
				_curve.set_point_in(
					1,
					(
						Vector2(_last_mouse_position)
						+ Vector2(0.5, 0.5)
						- _curve.get_point_position(_curve.point_count - 1)
					)
				)
		elif event is InputEventMouseButton:
			if event.double_click and event.button_index == tool_slot.button:
				$DoubleClickTimer.start()
				_draw_shape()
		else:
			if _bezier_mode == Bezier.CHAINED:
				if event.is_action_pressed("shape_perfect"):
					_editing_out_control_point = true
				elif event.is_action_released("shape_perfect"):
					_editing_out_control_point = false
			if event.is_action_pressed("change_tool_mode"):  # Control removes the last added point
				undo_last_point()
	else:
		super(event)


func draw_start(pos: Vector2i) -> void:
	if !$DoubleClickTimer.is_stopped():
		return
	pos = snap_position(pos)
	if (
		_drawing
		and _bezier_mode == Bezier.CHAINED
		and _curve.point_count > 1
		and _is_hovering_first_position(pos)
	):
		pos = Vector2i(_curve.get_point_position(0).floor())
	super.draw_start(pos)
	Global.transform_content_confirmed.emit()
	update_mask()
	if !_drawing:
		for button in bezier_mode_buttons:
			if is_instance_valid(button):
				button.disabled = true
		_drawing = true
		_current_state = SingleState.START
		Tools.active_multi_state_tools += 1
	# NOTE: _current_state of CHAINED mode is always SingleState.START so it will always pass this.
	if _current_state == SingleState.START or _current_state == SingleState.END:
		_curve.add_point(Vector2(pos) + Vector2(0.5, 0.5))
	if _bezier_mode == Bezier.SINGLE:
		_current_state += 1
	_fill_inside_rect = Rect2i(pos, Vector2i.ZERO)
	_update_action_bar()


func draw_move(pos: Vector2i) -> void:
	pos = snap_position(pos)
	super.draw_move(pos)
	if _drawing and _bezier_mode == Bezier.CHAINED:
		_editing_bezier = true
		var current_position := (
			(_curve.get_point_position(_curve.point_count - 1) - Vector2(pos)) - Vector2(0.5, 0.5)
		)
		if not _editing_out_control_point:
			_curve.set_point_in(_curve.point_count - 1, current_position)
		_curve.set_point_out(_curve.point_count - 1, -current_position)
	elif _drawing and _bezier_mode == Bezier.SINGLE and _current_state >= SingleState.MIDDLE_A:
		_editing_bezier = true
		_last_mouse_position = Vector2(pos)
		var target := Vector2(pos) + Vector2(0.5, 0.5)
		if _current_state == SingleState.MIDDLE_A:
			_curve.set_point_out(0, target - _curve.get_point_position(0))
		_curve.set_point_in(
			_curve.point_count - 1, target - _curve.get_point_position(_curve.point_count - 1)
		)
		if is_instance_valid(Global.canvas) and is_instance_valid(Global.canvas.previews):
			Global.canvas.previews.queue_redraw()


func draw_end(pos: Vector2i) -> void:
	# we still need bezier preview when curve is in SINGLE mode.
	if _current_state == SingleState.MIDDLE_A or _current_state == SingleState.MIDDLE_B:
		_editing_bezier = true
	else:
		_editing_bezier = false
	if (
		(_is_hovering_first_position(pos) and _curve.point_count > 1)
		or _current_state == SingleState.READY
	):
		_draw_shape()
	_update_action_bar()
	super.draw_end(pos)


func finish_curve() -> void:
	if _drawing and _curve.point_count >= 2:
		_draw_shape()


func undo_last_point() -> void:
	if not _drawing:
		return
	if _curve.point_count <= 1:
		cancel_tool()
		return
	match _current_state:
		SingleState.START:
			_curve.remove_point(_curve.point_count - 1)
		SingleState.MIDDLE_A:
			_curve.remove_point(_curve.point_count - 1)
			_curve.set_point_out(0, Vector2.ZERO)
			_editing_bezier = false
			_current_state -= 1
		SingleState.MIDDLE_B:
			_curve.set_point_out(0, _last_mouse_position - _curve.get_point_position(0))
			_current_state -= 1
		_:
			_curve.remove_point(_curve.point_count - 1)
	if is_instance_valid(Global.canvas) and is_instance_valid(Global.canvas.previews):
		Global.canvas.previews.queue_redraw()
	_update_action_bar()


func is_tool_overlay_point(screen_point: Vector2) -> bool:
	return (
		is_instance_valid(_action_bar)
		and _action_bar.visible
		and _action_bar.is_visible_in_tree()
		and is_instance_valid(Global.main_viewport)
		and _action_bar.get_global_rect().has_point(
			Global.main_viewport.get_global_transform_with_canvas() * screen_point
		)
	)


func cancel_tool() -> void:
	super()
	_clear()


func draw_preview() -> void:
	if not _drawing:
		return
	var previews := (Global.canvas as Canvas).previews_sprite
	var points := _bezier()
	var final_points := get_coords_to_draw(points, false)
	var image := Image.create(
		Global.current_project.size.x, Global.current_project.size.y, false, Image.FORMAT_LA8
	)
	for i in final_points.size():
		if Global.mirror_view:  # This fixes previewing in mirror mode
			final_points[i].x = image.get_width() - final_points[i].x - 1
		if Rect2i(Vector2i.ZERO, image.get_size()).has_point(final_points[i]):
			image.set_pixelv(final_points[i], Color.WHITE)

	# Handle mirroring
	for point in mirror_array(final_points):
		if Rect2i(Vector2i.ZERO, image.get_size()).has_point(point):
			image.set_pixelv(point, Color.WHITE)
	var texture := ImageTexture.create_from_image(image)
	previews.texture = texture

	var canvas := (Global.canvas as Canvas).previews
	var circle_radius := Vector2.ONE * (5.0 / (Global.camera as CanvasCamera).zoom.x)
	if _is_hovering_first_position(_last_mouse_position) and _curve.point_count > 1:
		var circle_center := _curve.get_point_position(0)
		if Global.mirror_view:  # This fixes previewing in mirror mode
			circle_center.x = Global.current_project.size.x - circle_center.x - 1
		circle_center += Vector2.ONE * 0.5
		draw_empty_circle(canvas, circle_center, circle_radius * 2.0, Color.BLACK)
	if _editing_bezier:
		# Array of points whose bezier previews are required.
		var preview_points: Array[int] = [_curve.point_count - 1]
		if _current_state == SingleState.MIDDLE_A:
			# We need this when we are modifying curve of "first" point in SINGLE mode.
			# because while in MIDDLE_A state we modify the in/out of both points simultaneously.
			preview_points.append(0)
		for point in preview_points:
			var current_position := _curve.get_point_position(point)
			var start := current_position
			if point > 0:
				start = current_position + _curve.get_point_in(point)
			var end := current_position + _curve.get_point_out(point)
			if Global.mirror_view:  # This fixes previewing in mirror mode
				current_position.x = Global.current_project.size.x - current_position.x - 1
				start.x = Global.current_project.size.x - start.x - 1
				end.x = Global.current_project.size.x - end.x - 1

			canvas.draw_line(start, current_position, Color.BLACK)
			canvas.draw_line(current_position, end, Color.BLACK)
			draw_empty_circle(canvas, start, circle_radius, Color.BLACK)
			draw_empty_circle(canvas, end, circle_radius, Color.BLACK)


func _draw_shape() -> void:
	for button in bezier_mode_buttons:
		if is_instance_valid(button):
			button.disabled = false
	var points := _bezier()
	prepare_undo()
	_prepare_tool()
	var final_points := get_coords_to_draw(points)
	for point in final_points:
		_fill_inside_rect = _fill_inside_rect.expand(point)
		_set_pixel(point)

	if _fill_inside:
		if is_image_brush():
			for point in points:
				_fill_inside_rect = _fill_inside_rect.expand(point)
		var v := Vector2i()
		for x in _fill_inside_rect.size.x:
			v.x = x + _fill_inside_rect.position.x
			for y in _fill_inside_rect.size.y:
				v.y = y + _fill_inside_rect.position.y
				if Geometry2D.is_point_in_polygon(v, points):
					var coords_to_draw := _draw_tool(v)
					for coord in coords_to_draw:
						_set_pixel(coord)
	_clear()
	commit_undo("Draw Shape")


func _clear() -> void:
	_curve.clear_points()
	_fill_inside_rect = Rect2i()
	for button in bezier_mode_buttons:
		if is_instance_valid(button):
			button.disabled = false
	if _drawing:
		Tools.active_multi_state_tools -= 1
		_drawing = false
	_hide_action_bar()
	if is_instance_valid(Global.canvas) and is_instance_valid(Global.canvas.previews_sprite):
		Global.canvas.previews_sprite.texture = null
	_editing_out_control_point = false
	if is_instance_valid(Global.canvas) and is_instance_valid(Global.canvas.previews):
		Global.canvas.previews.queue_redraw()


## Get the [member _curve]'s baked points, and draw lines between them
## using [method Geometry2D.bresenham_line].
func _bezier() -> Array[Vector2i]:
	var last_pixel := (Global.canvas as Canvas).current_pixel.floor()
	if Global.mirror_view:
		# Mirror the last point of the curve
		last_pixel.x = (Global.current_project.size.x - 1) - last_pixel.x
	if _current_state <= SingleState.END:  # this is general for both modes
		_curve.add_point(last_pixel + Vector2(0.5, 0.5))
	var points := _curve.get_baked_points()
	if _current_state <= SingleState.END:  # this is general for both modes
		_curve.remove_point(_curve.point_count - 1)
	var final_points: Array[Vector2i] = []
	for i in points.size() - 1:
		var point1 := points[i]
		var point2 := points[i + 1]
		final_points.append_array(Geometry2D.bresenham_line(point1, point2))
	return final_points


func _fill_bitmap_with_points(points: Array[Vector2i], bitmap_size: Vector2i) -> BitMap:
	var bitmap := BitMap.new()
	bitmap.create(bitmap_size)

	for point in points:
		if point.x < 0 or point.y < 0 or point.x >= bitmap_size.x or point.y >= bitmap_size.y:
			continue
		bitmap.set_bitv(point, 1)

	return bitmap


func _is_hovering_first_position(pos: Vector2) -> bool:
	if _curve.point_count <= 0 or pos == Vector2.INF:
		return false
	if Vector2i(_curve.get_point_position(0).floor()) == Vector2i(pos.floor()):
		return true
	if _is_touch_curve_input() and is_instance_valid(Global.canvas):
		var canvas_transform := (Global.canvas as Canvas).get_global_transform_with_canvas()
		var first_screen := canvas_transform * _curve.get_point_position(0)
		var pos_screen := canvas_transform * (Vector2(pos.floor()) + Vector2(0.5, 0.5))
		return not CANVAS_INPUT_ADAPTER.long_press_motion_exceeds_slop(first_screen, pos_screen)
	return false


func _is_touch_curve_input() -> bool:
	if not is_instance_valid(Global.canvas) or not Global.canvas.is_touch_adapter_enabled():
		return false
	var adapter = Global.canvas._input_adapter
	return adapter != null and int(adapter._content_touch_id) != -1


# Thanks to
# https://www.reddit.com/r/godot/comments/3ktq39/drawing_empty_circles_and_curves/cv0f4eo/
func draw_empty_circle(
	canvas: CanvasItem, circle_center: Vector2, circle_radius: Vector2, color: Color
) -> void:
	var draw_counter := 1
	var line_origin := Vector2()
	var line_end := Vector2()
	line_origin = circle_radius + circle_center

	while draw_counter <= 360:
		line_end = circle_radius.rotated(deg_to_rad(draw_counter)) + circle_center
		canvas.draw_line(line_origin, line_end, color)
		draw_counter += 1
		line_origin = line_end

	line_end = circle_radius.rotated(TAU) + circle_center
	canvas.draw_line(line_origin, line_end, color)


func _exit_tree() -> void:
	# Curve is a multi-step tool: a partially constructed curve can stay active after
	# the pointer is released. Always clear that state before BaseDrawTool performs its
	# generic exit cleanup so switching tools cannot finalize a stale curve implicitly.
	cancel_tool()
	_destroy_action_bar()
	super()


func _ensure_action_bar() -> void:
	if is_instance_valid(_action_bar) and not _action_bar.is_queued_for_deletion():
		return
	if not is_inside_tree() or not is_instance_valid(Global.control):
		return
	if not is_instance_valid(Global.main_viewport):
		return
	_action_bar = PanelContainer.new()
	_action_bar.name = &"CurveToolActionBar"
	_action_bar.mouse_filter = Control.MOUSE_FILTER_STOP
	_action_bar.visible = false
	var style := StyleBoxFlat.new()
	style.bg_color = Color(0.11, 0.12, 0.15, 0.96)
	style.border_color = Color(1.0, 1.0, 1.0, 0.18)
	style.set_border_width_all(1)
	style.set_corner_radius_all(8)
	style.set_content_margin_all(6)
	_action_bar.add_theme_stylebox_override(&"panel", style)
	_action_bar.tree_entered.connect(_position_action_bar)
	Global.control.add_child.call_deferred(_action_bar)

	var row := HBoxContainer.new()
	row.add_theme_constant_override(&"separation", 6)
	_action_bar.add_child(row)

	_finish_button = Button.new()
	_finish_button.text = tr("Finish")
	_finish_button.custom_minimum_size = Vector2(68.0, 44.0)
	_finish_button.focus_mode = Control.FOCUS_NONE
	_finish_button.mouse_filter = Control.MOUSE_FILTER_STOP
	var finish_style := StyleBoxFlat.new()
	finish_style.bg_color = Color(0.16, 0.52, 0.86, 1.0)
	finish_style.set_corner_radius_all(6)
	_finish_button.add_theme_stylebox_override(&"normal", finish_style)
	_finish_button.pressed.connect(finish_curve)
	row.add_child(_finish_button)

	var undo_btn := Button.new()
	undo_btn.text = tr("Undo Pt")
	undo_btn.custom_minimum_size = Vector2(68.0, 44.0)
	undo_btn.focus_mode = Control.FOCUS_NONE
	undo_btn.mouse_filter = Control.MOUSE_FILTER_STOP
	undo_btn.pressed.connect(undo_last_point)
	row.add_child(undo_btn)

	var cancel_btn := Button.new()
	cancel_btn.text = tr("Cancel")
	cancel_btn.custom_minimum_size = Vector2(64.0, 44.0)
	cancel_btn.focus_mode = Control.FOCUS_NONE
	cancel_btn.mouse_filter = Control.MOUSE_FILTER_STOP
	cancel_btn.pressed.connect(cancel_tool)
	row.add_child(cancel_btn)


func _update_action_bar() -> void:
	if not _drawing:
		_hide_action_bar()
		return
	_ensure_action_bar()
	if not is_instance_valid(_action_bar):
		return
	if is_instance_valid(_finish_button):
		_finish_button.disabled = _curve.point_count < 2
	if _action_bar.is_inside_tree():
		_position_action_bar()
	_action_bar.show()


func _hide_action_bar() -> void:
	if is_instance_valid(_action_bar):
		_action_bar.hide()


func _destroy_action_bar() -> void:
	_finish_button = null
	if is_instance_valid(_action_bar):
		_action_bar.queue_free()
	_action_bar = null


func _position_action_bar() -> void:
	if (
		not is_instance_valid(_action_bar)
		or not is_instance_valid(Global.control)
		or not is_instance_valid(Global.main_viewport)
	):
		return
	var viewport_to_screen := Global.main_viewport.get_global_transform_with_canvas()
	var screen_to_root := Global.control.get_global_transform_with_canvas().affine_inverse()
	var viewport_to_root := screen_to_root * viewport_to_screen
	var top_left := viewport_to_root * Vector2.ZERO
	var bottom_right := viewport_to_root * Global.main_viewport.size
	var area := Rect2(top_left, bottom_right - top_left).abs()
	var bar_size := _action_bar.get_combined_minimum_size()
	var pos := Vector2(
		area.position.x + (area.size.x - bar_size.x) * 0.5, area.end.y - bar_size.y - 16.0
	)
	pos.x = clampf(
		pos.x, area.position.x + 8.0, maxf(area.position.x + 8.0, area.end.x - bar_size.x - 8.0)
	)
	pos.y = clampf(
		pos.y, area.position.y + 8.0, maxf(area.position.y + 8.0, area.end.y - bar_size.y - 8.0)
	)
	_action_bar.position = pos
