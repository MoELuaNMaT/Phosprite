class_name SingleFrameLayerGroupBracket
extends Control

signal select_requested(layer_index: int)
signal toggle_expand_requested(layer_index: int)
signal context_requested(layer_index: int, screen_position: Vector2)

const BRACKET_HEIGHT := 28.0
const LONG_PRESS_MSEC := 600

var group_layer: GroupLayer
var layer_index := -1
var _selected := false
var _expanded := true
var _header_pill: PanelContainer
var _expand_button: Button
var _name_button: Button
var _long_press_timer: Timer
var _press_screen_pos := Vector2.ZERO
var _long_press_fired := false

@onready var line := %BracketLine as Line2D
@onready var label := %FolderName as Label


func _ready() -> void:
	_ensure_interactive_header()


func setup(layer: GroupLayer) -> void:
	_disconnect_layer()
	_ensure_interactive_header()
	group_layer = layer
	layer_index = group_layer.index if is_instance_valid(group_layer) else -1
	_expanded = group_layer.expanded if is_instance_valid(group_layer) else true
	if not is_instance_valid(group_layer):
		return
	label.text = group_layer.name
	label.visible = false
	_sync_header_text()
	_sync_visibility_feedback()
	group_layer.name_changed.connect(_on_name_changed)
	group_layer.ui_color_changed.connect(_update_color)
	group_layer.visibility_changed.connect(_sync_visibility_feedback)
	_update_color()


func set_selected(selected: bool) -> void:
	_selected = selected
	_ensure_interactive_header()
	_update_pill_style()


func _exit_tree() -> void:
	_disconnect_layer()


func _disconnect_layer() -> void:
	if not is_instance_valid(group_layer):
		group_layer = null
		layer_index = -1
		return
	if group_layer.name_changed.is_connected(_on_name_changed):
		group_layer.name_changed.disconnect(_on_name_changed)
	if group_layer.ui_color_changed.is_connected(_update_color):
		group_layer.ui_color_changed.disconnect(_update_color)
	if group_layer.visibility_changed.is_connected(_sync_visibility_feedback):
		group_layer.visibility_changed.disconnect(_sync_visibility_feedback)
	group_layer = null
	layer_index = -1


func set_span(left: float, width: float, lane: int) -> void:
	_ensure_interactive_header()
	position = Vector2(left, lane * BRACKET_HEIGHT)
	size = Vector2(maxf(width, 1.0), BRACKET_HEIGHT)
	custom_minimum_size = size
	var right := size.x
	line.points = PackedVector2Array(
		[
			Vector2(0.0, BRACKET_HEIGHT - 1.0),
			Vector2(0.0, 4.0),
			Vector2(right, 4.0),
			Vector2(right, BRACKET_HEIGHT - 1.0),
		]
	)
	_layout_header_pill()


func _on_name_changed() -> void:
	if is_instance_valid(group_layer):
		label.text = group_layer.name
		_sync_header_text()
		_layout_header_pill()


func _sync_header_text() -> void:
	if is_instance_valid(_expand_button):
		_expand_button.text = "▾" if _expanded else "▸"
		_expand_button.tooltip_text = (tr("Collapse folder") if _expanded else tr("Expand folder"))
	if is_instance_valid(_name_button) and is_instance_valid(group_layer):
		_name_button.text = group_layer.name
		_name_button.tooltip_text = group_layer.name


func _sync_visibility_feedback() -> void:
	if is_instance_valid(group_layer):
		modulate.a = 1.0 if group_layer.visible else 0.55
	else:
		modulate.a = 1.0


func _update_color() -> void:
	if not is_instance_valid(line) or not is_instance_valid(label):
		return
	var color := get_theme_color(&"font_color", &"Label")
	if is_instance_valid(group_layer) and not is_zero_approx(group_layer.ui_color.a):
		color = group_layer.ui_color
	line.default_color = color
	label.modulate = color
	_update_pill_style()


func _ensure_interactive_header() -> void:
	if is_instance_valid(_header_pill):
		return
	_header_pill = PanelContainer.new()
	_header_pill.name = &"FolderHeaderPill"
	_header_pill.mouse_filter = Control.MOUSE_FILTER_STOP
	_header_pill.z_index = 2
	var row := HBoxContainer.new()
	row.add_theme_constant_override(&"separation", 2)
	_header_pill.add_child(row)

	_expand_button = Button.new()
	_expand_button.name = &"FolderExpandButton"
	_expand_button.flat = true
	_expand_button.focus_mode = Control.FOCUS_NONE
	_expand_button.custom_minimum_size = Vector2(22.0, 20.0)
	_expand_button.mouse_default_cursor_shape = Control.CURSOR_POINTING_HAND
	_expand_button.pressed.connect(_on_expand_pressed)
	row.add_child(_expand_button)

	_name_button = Button.new()
	_name_button.name = &"FolderSelectButton"
	_name_button.flat = true
	_name_button.focus_mode = Control.FOCUS_NONE
	_name_button.clip_text = true
	_name_button.custom_minimum_size = Vector2(36.0, 20.0)
	_name_button.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_name_button.mouse_default_cursor_shape = Control.CURSOR_POINTING_HAND
	_name_button.gui_input.connect(_on_name_gui_input)
	row.add_child(_name_button)

	_long_press_timer = Timer.new()
	_long_press_timer.one_shot = true
	_long_press_timer.wait_time = float(LONG_PRESS_MSEC) / 1000.0
	_long_press_timer.timeout.connect(_on_long_press_timeout)
	_header_pill.add_child(_long_press_timer)

	add_child(_header_pill)
	_update_pill_style()


func _update_pill_style() -> void:
	if not is_instance_valid(_header_pill):
		return
	var style := StyleBoxFlat.new()
	style.set_corner_radius_all(4)
	style.set_border_width_all(1)
	if _selected:
		style.bg_color = Color(0.18, 0.34, 0.56, 0.96)
		style.border_color = Color(0.55, 0.80, 1.0, 1.0)
	else:
		style.bg_color = Color(0.13, 0.14, 0.19, 0.92)
		style.border_color = Color(1.0, 1.0, 1.0, 0.25)
	_header_pill.add_theme_stylebox_override(&"panel", style)


func _layout_header_pill() -> void:
	if not is_instance_valid(_header_pill):
		return
	var min_w := maxf(68.0, _header_pill.get_combined_minimum_size().x + 6.0)
	var max_w := maxf(68.0, size.x - 8.0)
	var pill_w := clampf(min_w, 68.0, max_w)
	var pill_h := 22.0
	var pill_x := clampf((size.x - pill_w) * 0.5, 4.0, maxf(4.0, size.x - pill_w - 4.0))
	_header_pill.position = Vector2(pill_x, -2.0)
	_header_pill.size = Vector2(pill_w, pill_h)


func _on_expand_pressed() -> void:
	if layer_index >= 0:
		toggle_expand_requested.emit(layer_index)


func _on_name_gui_input(event: InputEvent) -> void:
	if layer_index < 0:
		return
	if event is InputEventMouseButton:
		var mb := event as InputEventMouseButton
		if mb.button_index == MOUSE_BUTTON_RIGHT and mb.pressed:
			if is_instance_valid(_long_press_timer):
				_long_press_timer.stop()
			context_requested.emit(layer_index, get_global_mouse_position())
			get_viewport().set_input_as_handled()
		elif mb.button_index == MOUSE_BUTTON_LEFT:
			if mb.pressed:
				_long_press_fired = false
				_press_screen_pos = mb.global_position
				if is_instance_valid(_long_press_timer):
					_long_press_timer.start()
			else:
				if is_instance_valid(_long_press_timer):
					_long_press_timer.stop()
				if not _long_press_fired:
					select_requested.emit(layer_index)
	elif event is InputEventScreenTouch:
		var touch := event as InputEventScreenTouch
		if touch.pressed:
			_long_press_fired = false
			_press_screen_pos = touch.position
			if is_instance_valid(_long_press_timer):
				_long_press_timer.start()
		else:
			if is_instance_valid(_long_press_timer):
				_long_press_timer.stop()
			if not _long_press_fired and _press_screen_pos.distance_to(touch.position) <= 16.0:
				select_requested.emit(layer_index)


func _on_long_press_timeout() -> void:
	if layer_index < 0:
		return
	_long_press_fired = true
	context_requested.emit(layer_index, _press_screen_pos)
