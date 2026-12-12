extends BaseDrawTool

const CANVAS_INPUT_ADAPTER := preload("res://src/InputAdapter/CanvasInputAdapter.gd")
const TOUCH_PERFECT_HOLD_SECONDS := 1.0
const TOUCH_PERFECT_UNLOCK_ASPECT_DIFF_PX := 28.0
const TOUCH_PERFECT_UNLOCK_RATIO := 1.35
const PERFECT_HUD_CANVAS_LAYER := 97

var _start := Vector2i.ZERO
var _offset := Vector2i.ZERO
var _dest := Vector2i.ZERO
var _fill_inside := false
var _draw_from_center := false
var _draw_from_center_checkbox: CheckBox
var _drawing := false
var _displace_origin := false
var _touch_hold_generation := 0
var _touch_hold_armed := false
var _touch_hold_anchor_screen := Vector2.ZERO
var _touch_perfect_locked := false
var _perfect_hud_layer: CanvasLayer
var _perfect_hud_panel: PanelContainer
var _perfect_hud_label: Label
var _perfect_hud_tween: Tween
var _perfect_hud_generation := 0


func get_ui3_quick_controls_spec() -> Array[Dictionary]:
	return [
		{&"kind": &"slider", &"path": ^"Brush/BrushSize", &"title": "Size", &"is_size": true},
		{&"kind": &"color_swatches"},
	]


func _init() -> void:
	_drawer.color_op = Drawer.ColorOp.new()
	update_indicator()


func _ready() -> void:
	super()
	_draw_from_center_checkbox = CheckBox.new()
	_draw_from_center_checkbox.name = &"DrawFromCenterCheckbox"
	_draw_from_center_checkbox.text = tr("Draw from center")
	_draw_from_center_checkbox.tooltip_text = tr("Draw shape symmetrically from the starting point")
	_draw_from_center_checkbox.focus_mode = Control.FOCUS_NONE
	_draw_from_center_checkbox.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_draw_from_center_checkbox.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_draw_from_center_checkbox.button_pressed = _draw_from_center
	_draw_from_center_checkbox.toggled.connect(_on_draw_from_center_toggled)
	add_child(_draw_from_center_checkbox)
	_stack_checkbox(_draw_from_center_checkbox)


func update_indicator() -> void:
	var indicator := BitMap.new()
	var rect := _get_result_rect(_start, _dest)
	var points := _get_points(Vector2i.ZERO, rect.size)
	var t_offset := _brush_size - 1
	var t_offsetv := Vector2i(t_offset, t_offset)
	indicator.create(rect.size + t_offsetv)
	for point in points:
		indicator.set_bitv(point, 1)

	_indicator = indicator
	_polylines = _create_polylines(_indicator)


func _on_FillCheckbox_toggled(button_pressed: bool) -> void:
	_fill_inside = button_pressed
	update_config()
	save_config()


func _on_draw_from_center_toggled(button_pressed: bool) -> void:
	_draw_from_center = button_pressed
	update_config()
	save_config()


func get_config() -> Dictionary:
	var config := super()
	config["fill_inside"] = _fill_inside
	config["draw_from_center"] = _draw_from_center
	return config


func set_config(config: Dictionary) -> void:
	super(config)
	_fill_inside = config.get("fill_inside", _fill_inside)
	_draw_from_center = bool(config.get("draw_from_center", _draw_from_center))


func update_config() -> void:
	super()
	$FillCheckbox.button_pressed = _fill_inside
	if is_instance_valid(_draw_from_center_checkbox):
		_draw_from_center_checkbox.set_pressed_no_signal(_draw_from_center)


func _get_shape_points(_pos: Vector2i, _size: Vector2i) -> Array[Vector2i]:
	return []


func _get_shape_points_filled(_pos: Vector2i, _size: Vector2i) -> Array[Vector2i]:
	return []


func _input(event: InputEvent) -> void:
	if _drawing:
		if event.is_action_pressed("shape_displace"):
			_displace_origin = true
			get_viewport().set_input_as_handled()
		elif event.is_action_released("shape_displace"):
			_displace_origin = false
			get_viewport().set_input_as_handled()
	else:
		super(event)


func draw_start(pos: Vector2i) -> void:
	_reset_touch_perfect_hold()
	pos = snap_position(pos)
	super.draw_start(pos)

	Global.transform_content_confirmed.emit()
	update_mask()

	if Global.mirror_view:
		# mirroring position is ONLY required by "Preview"
		pos.x = Global.current_project.size.x - pos.x - 1
	_start = pos
	_offset = pos
	_dest = pos
	_drawing = true


func draw_move(pos: Vector2i) -> void:
	pos = snap_position(pos)
	super.draw_move(pos)

	if _drawing:
		if Global.mirror_view:
			# mirroring position is ONLY required by "Preview"
			pos.x = Global.current_project.size.x - pos.x - 1
		if _displace_origin:
			_start += pos - _offset
		_dest = pos
		_offset = pos
		if _touch_perfect_locked and _is_adapter_touch_shape_drag():
			var raw_size := (_dest - _start).abs()
			var cam_zoom := Vector2.ONE
			if is_instance_valid(Global.camera):
				cam_zoom = Global.camera.zoom
			if should_unlock_touch_perfect_shape(raw_size, cam_zoom):
				_touch_perfect_locked = false
				_show_perfect_hud(tr("已解除 1:1 锁定"))
		_set_cursor_text(_get_result_rect(_start, pos))
		_update_touch_perfect_hold()


static func should_unlock_touch_perfect_shape(raw_pixel_size: Vector2i, zoom: Vector2) -> bool:
	var screen_w := absf(float(raw_pixel_size.x) * maxf(zoom.x, 0.01))
	var screen_h := absf(float(raw_pixel_size.y) * maxf(zoom.y, 0.01))
	var screen_diff := absf(screen_w - screen_h)
	var long_side := maxf(screen_w, screen_h)
	var short_side := maxf(minf(screen_w, screen_h), 1.0)
	return (
		screen_diff >= TOUCH_PERFECT_UNLOCK_ASPECT_DIFF_PX
		and (long_side / short_side) >= TOUCH_PERFECT_UNLOCK_RATIO
	)


func draw_end(pos: Vector2i) -> void:
	pos = snap_position(pos)

	if _drawing:
		if Global.mirror_view:
			# now we revert back the coordinates from their mirror form so that shape can be drawn
			_start.x = (Global.current_project.size.x - 1) - _start.x
			_offset.x = (Global.current_project.size.x - 1) - _offset.x
			_dest.x = (Global.current_project.size.x - 1) - _dest.x
		_draw_shape(_start, pos)
		_reset_tool()
	super.draw_end(pos)


func cancel_tool() -> void:
	super()
	_reset_tool()


func _reset_tool() -> void:
	_start = Vector2i.ZERO
	_dest = Vector2i.ZERO
	_drawing = false
	Global.canvas.previews_sprite.texture = null
	_displace_origin = false
	cursor_text = ""
	_reset_touch_perfect_hold()


func _reset_touch_perfect_hold() -> void:
	_touch_hold_generation += 1
	_touch_hold_armed = false
	_touch_hold_anchor_screen = Vector2.ZERO
	_touch_perfect_locked = false
	_hide_perfect_hud()


func _exit_tree() -> void:
	if is_instance_valid(_perfect_hud_tween):
		_perfect_hud_tween.kill()
	if is_instance_valid(_perfect_hud_layer):
		_perfect_hud_layer.queue_free()


func _update_touch_perfect_hold() -> void:
	if not _is_adapter_touch_shape_drag() or _touch_perfect_locked:
		return
	var current_screen := _current_touch_screen_position()
	if (
		_touch_hold_armed
		and not CANVAS_INPUT_ADAPTER.long_press_motion_exceeds_slop(
			_touch_hold_anchor_screen, current_screen
		)
	):
		return
	_touch_hold_generation += 1
	_touch_hold_armed = true
	_touch_hold_anchor_screen = current_screen
	var generation := _touch_hold_generation
	var timer := get_tree().create_timer(TOUCH_PERFECT_HOLD_SECONDS)
	timer.timeout.connect(_try_lock_touch_perfect_shape.bind(generation))


func _try_lock_touch_perfect_shape(generation: int) -> void:
	if (
		generation != _touch_hold_generation
		or not _touch_hold_armed
		or _touch_perfect_locked
		or not _is_adapter_touch_shape_drag()
	):
		return
	var current_screen := _current_touch_screen_position()
	if CANVAS_INPUT_ADAPTER.long_press_motion_exceeds_slop(
		_touch_hold_anchor_screen, current_screen
	):
		return
	_touch_hold_armed = false
	_touch_perfect_locked = true
	_show_perfect_hud(tr("已锁定 1:1 比例（拖离可解锁）"))
	# Refresh the preview immediately at the stationary touch point. The lock then remains
	# active until this shape finishes or user drags well away from 1:1.
	draw_move(Vector2i(Global.canvas.current_pixel.floor()))
	Global.canvas.previews.queue_redraw()


func _is_adapter_touch_shape_drag() -> bool:
	if OS.get_name() != "iOS" or not _drawing or not is_instance_valid(Global.canvas):
		return false
	var adapter = Global.canvas._input_adapter
	return adapter != null and int(adapter._content_touch_id) != -1


func _current_touch_screen_position() -> Vector2:
	return Global.canvas.get_global_transform_with_canvas() * Global.canvas.current_pixel


func draw_preview() -> void:
	if not _drawing:
		return
	var canvas := (Global.canvas as Canvas).previews_sprite
	var rect := _get_result_rect(_start, _dest)
	var points := _get_points(Vector2i.ZERO, rect.size)
	var final_points := get_coords_to_draw(points, false)

	var image := Image.create(
		Global.current_project.size.x, Global.current_project.size.y, false, Image.FORMAT_LA8
	)
	for i in final_points.size():
		final_points[i] += Vector2(rect.position)
		if Rect2i(Vector2i.ZERO, image.get_size()).has_point(final_points[i]):
			image.set_pixelv(final_points[i], Color.WHITE)
	# Handle mirroring
	for point in mirror_array(final_points):
		if Rect2i(Vector2i.ZERO, image.get_size()).has_point(point):
			image.set_pixelv(point, Color.WHITE)
	var texture := ImageTexture.create_from_image(image)
	canvas.texture = texture


func _draw_shape(origin: Vector2i, dest: Vector2i) -> void:
	var rect := _get_result_rect(origin, dest)
	var points := _get_points(rect.position, rect.size)
	prepare_undo()
	_prepare_tool()
	var final_points := get_coords_to_draw(points)
	for point in final_points:
		_set_pixel(point)

	commit_undo("Draw Shape")


## Given an origin point and destination point, returns a rect representing
## where the shape will be drawn and what is its size
func _get_result_rect(origin: Vector2i, dest: Vector2i) -> Rect2i:
	var rect := Rect2i()
	var perfect_shape := Input.is_action_pressed(&"shape_perfect") or _touch_perfect_locked

	# Center the rect on the mouse
	if _draw_from_center or Input.is_action_pressed(&"shape_center"):
		var new_size := dest - origin
		# Make rect 1:1 while centering it on the mouse
		if perfect_shape:
			var square_size := maxi(absi(new_size.x), absi(new_size.y))
			new_size = Vector2i(square_size, square_size)

		origin -= new_size
		dest = origin + 2 * new_size

	# Make rect 1:1 while not trying to center it
	if perfect_shape:
		var square_size := mini(absi(origin.x - dest.x), absi(origin.y - dest.y))
		rect.position.x = origin.x if origin.x < dest.x else origin.x - square_size
		rect.position.y = origin.y if origin.y < dest.y else origin.y - square_size
		rect.size = Vector2i(square_size, square_size)
	# Get the rect without any modifications
	else:
		rect.position = Vector2i(mini(origin.x, dest.x), mini(origin.y, dest.y))
		rect.size = (origin - dest).abs()

	rect.size += Vector2i.ONE

	return rect


func _get_points(pos: Vector2i, shape_size: Vector2i) -> Array[Vector2i]:
	if _fill_inside:
		return _get_shape_points_filled(pos, shape_size)
	return _get_shape_points(pos, shape_size)


func _set_cursor_text(rect: Rect2i) -> void:
	cursor_text = "%s, %s" % [rect.position.x, rect.position.y]
	cursor_text += " -> %s, %s" % [rect.end.x - 1, rect.end.y - 1]
	cursor_text += " (%s, %s)" % [rect.size.x, rect.size.y]
	if _touch_perfect_locked:
		cursor_text += "  [1:1]"


func _show_perfect_hud(text: String, duration := 1.2) -> void:
	if not is_instance_valid(Global.canvas) or not Global.canvas.is_inside_tree():
		return
	var viewport := (Global.canvas as Canvas).get_viewport()
	if not is_instance_valid(viewport):
		return
	if not is_instance_valid(_perfect_hud_layer):
		_perfect_hud_layer = CanvasLayer.new()
		_perfect_hud_layer.name = &"ShapePerfectLockHudLayer"
		_perfect_hud_layer.layer = PERFECT_HUD_CANVAS_LAYER
		_perfect_hud_layer.visible = false
		viewport.add_child(_perfect_hud_layer)
		var anchor := Control.new()
		anchor.set_anchors_preset(Control.PRESET_TOP_WIDE)
		anchor.offset_top = 88.0
		anchor.offset_bottom = 122.0
		anchor.mouse_filter = Control.MOUSE_FILTER_IGNORE
		_perfect_hud_layer.add_child(anchor)
		var center := CenterContainer.new()
		center.set_anchors_preset(Control.PRESET_FULL_RECT)
		center.mouse_filter = Control.MOUSE_FILTER_IGNORE
		anchor.add_child(center)
		_perfect_hud_panel = PanelContainer.new()
		_perfect_hud_panel.mouse_filter = Control.MOUSE_FILTER_IGNORE
		var style := StyleBoxFlat.new()
		style.bg_color = Color(0.11, 0.13, 0.18, 0.90)
		style.border_color = Color(0.95, 0.72, 0.28, 0.85)
		style.set_border_width_all(1)
		style.set_corner_radius_all(12)
		style.content_margin_left = 12.0
		style.content_margin_right = 12.0
		style.content_margin_top = 4.0
		style.content_margin_bottom = 4.0
		_perfect_hud_panel.add_theme_stylebox_override(&"panel", style)
		center.add_child(_perfect_hud_panel)
		_perfect_hud_label = Label.new()
		_perfect_hud_label.mouse_filter = Control.MOUSE_FILTER_IGNORE
		_perfect_hud_label.add_theme_font_size_override(&"font_size", 12)
		_perfect_hud_label.add_theme_color_override(&"font_color", Color.WHITE)
		_perfect_hud_panel.add_child(_perfect_hud_label)
	_perfect_hud_generation += 1
	var generation := _perfect_hud_generation
	_perfect_hud_label.text = text
	_perfect_hud_layer.visible = true
	_perfect_hud_panel.modulate = Color(1.0, 1.0, 1.0, 0.0)
	if is_instance_valid(_perfect_hud_tween):
		_perfect_hud_tween.kill()
	_perfect_hud_tween = viewport.create_tween()
	_perfect_hud_tween.tween_property(_perfect_hud_panel, "modulate:a", 1.0, 0.08)
	_perfect_hud_tween.tween_interval(maxf(duration, 0.2))
	_perfect_hud_tween.tween_property(_perfect_hud_panel, "modulate:a", 0.0, 0.2)
	_perfect_hud_tween.tween_callback(_hide_perfect_hud_if_current.bind(generation))


func _hide_perfect_hud_if_current(generation: int) -> void:
	if generation == _perfect_hud_generation:
		_hide_perfect_hud()


func _hide_perfect_hud() -> void:
	if is_instance_valid(_perfect_hud_layer):
		_perfect_hud_layer.visible = false
