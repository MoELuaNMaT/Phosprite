class_name SingleFrameLayerGroupBracket
extends Control

signal select_requested(layer_index: int)
signal toggle_expand_requested(layer_index: int)
signal context_requested(layer_index: int, screen_position: Vector2)

const GESTURE_RESOLVER := preload("res://src/UI/ProjectGallery/ProjectCardGestureResolver.gd")
const CARD_SCRIPT := preload("res://src/UI/Timeline/SingleFrameLayerCard.gd")
const BRACKET_HEIGHT := 28.0
const TAP_CANCEL_DISTANCE_PX := 16.0

var group_layer: GroupLayer
var layer_index := -1
var _selected := false
var _expanded := true
var _header_pill: PanelContainer
var _expand_button: Button
var _name_button: Button
var _gesture_resolver := GESTURE_RESOLVER.new()
var _pointer_active := false
var _pointer_origin := Vector2.ZERO
var _last_touch_msec := -1
var _last_touch_position := Vector2.ZERO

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
	_pointer_active = false
	_gesture_resolver.reset()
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
	var key := str(layer_index)
	if event is InputEventScreenTouch:
		var touch := event as InputEventScreenTouch
		_last_touch_msec = Time.get_ticks_msec()
		_last_touch_position = touch.position
		if touch.canceled:
			_pointer_active = false
			_gesture_resolver.pointer_cancel(key)
			return
		var global_pos := _name_global_pos(touch.position)
		if touch.pressed:
			_pointer_active = true
			_pointer_origin = touch.position
			_consume_bracket_actions(
				_gesture_resolver.pointer_down(key, global_pos, Time.get_ticks_msec(), false)
			)
		elif _pointer_active:
			_pointer_active = false
			_consume_bracket_actions(
				_gesture_resolver.pointer_up(key, global_pos, Time.get_ticks_msec())
			)
		return
	if event is InputEventScreenDrag:
		var drag := event as InputEventScreenDrag
		_last_touch_msec = Time.get_ticks_msec()
		_last_touch_position = drag.position
		if _pointer_active and drag.position.distance_to(_pointer_origin) > TAP_CANCEL_DISTANCE_PX:
			_pointer_active = false
			_gesture_resolver.pointer_cancel(key)
		return
	if event is InputEventMouseButton:
		var mb := event as InputEventMouseButton
		if mb.button_index == MOUSE_BUTTON_RIGHT and mb.pressed:
			_pointer_active = false
			_gesture_resolver.pointer_cancel(key)
			context_requested.emit(layer_index, get_global_mouse_position())
			get_viewport().set_input_as_handled()
		elif mb.button_index == MOUSE_BUTTON_LEFT:
			if CARD_SCRIPT._should_suppress_mouse_after_touch(
				Time.get_ticks_msec(), _last_touch_msec, mb.position, _last_touch_position
			):
				get_viewport().set_input_as_handled()
				return
			var global_pos := _name_global_pos(mb.position)
			if mb.pressed:
				_pointer_active = true
				_pointer_origin = mb.position
				_consume_bracket_actions(
					_gesture_resolver.pointer_down(key, global_pos, Time.get_ticks_msec(), false)
				)
			elif _pointer_active:
				_pointer_active = false
				_consume_bracket_actions(
					_gesture_resolver.pointer_up(key, global_pos, Time.get_ticks_msec())
				)
		return
	if event is InputEventMouseMotion:
		var mm := event as InputEventMouseMotion
		if (
			(mm.button_mask & MOUSE_BUTTON_MASK_LEFT) != 0
			and _pointer_active
			and mm.position.distance_to(_pointer_origin) > TAP_CANCEL_DISTANCE_PX
		):
			_pointer_active = false
			_gesture_resolver.pointer_cancel(key)


func _name_global_pos(local_position: Vector2) -> Vector2:
	if is_instance_valid(_name_button):
		return _name_button.get_global_transform_with_canvas() * local_position
	return get_global_transform_with_canvas() * local_position


func _consume_bracket_actions(actions: Array[Dictionary]) -> void:
	for action: Dictionary in actions:
		var kind := int(action.get("kind", -1))
		match kind:
			GESTURE_RESOLVER.ActionKind.SINGLE_TAP:
				select_requested.emit(layer_index)
			GESTURE_RESOLVER.ActionKind.DOUBLE_TAP:
				_gesture_resolver.reset()
				context_requested.emit(layer_index, action.get("position", Vector2.ZERO))
