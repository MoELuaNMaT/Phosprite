class_name SingleFrameLayerCard
extends Button

signal pointer_down(layer_index: int, position: Vector2, timestamp_msec: int)
signal pointer_up(layer_index: int, position: Vector2, timestamp_msec: int)
signal pointer_cancel(layer_index: int)
signal context_requested(layer_index: int, position: Vector2)
signal swipe_selection(layer_index: int)
signal reorder_started(layer_index: int, position: Vector2)
signal reorder_updated(layer_index: int, position: Vector2)
signal reorder_finished(layer_index: int, position: Vector2)
signal reorder_cancelled(layer_index: int)

const Stage4 := preload("res://src/UI/DesignSystem/PhospriteStage4Chrome.gd")
const PixelDraw := preload("res://src/UI/DesignSystem/PhospriteDraw.gd")
const DRAG_CANCEL_DISTANCE := 24.0
const SWIPE_DOWN_DISTANCE := 28.0
const SWIPE_DOWN_DIRECTION_RATIO := 1.35
const REORDER_HOLD_MSEC := 350
const REORDER_SLOP_PX := 12.0
const SYNTHETIC_MOUSE_SUPPRESSION_MSEC := 500
const SELECTED_OUTLINE_COLOR := Color(0.36, 0.72, 1.0, 0.98)
const SYNTHETIC_MOUSE_SUPPRESSION_DISTANCE := 32.0

var layer_index := -1
var frame_index := -1
var _project: Project
var _layer: BaseLayer
var _cel: BaseCel
var _pointer_active := false
var _reordering := false
var _selection_outline_visible := false
var _pointer_origin := Vector2.ZERO
var _pointer_current_pos := Vector2.ZERO
var _pointer_pressed_msec := -1
var _last_touch_msec := -1
var _last_touch_position := Vector2.ZERO

@onready var preview_texture := %PreviewTexture as TextureRect
@onready var layer_name_label := %LayerName as Label


func _ready() -> void:
	if DisplayServer.is_touchscreen_available() or OS.get_name() == "iOS":
		mouse_filter = Control.MOUSE_FILTER_PASS
	# Selection is drawn from Project.selected_cels, never the transient Button
	# pressed state. Otherwise pressing a selected card briefly hides its frame.
	toggle_mode = false
	set_process(false)
	gui_input.connect(_on_gui_input)
	if not Global.cel_switched.is_connected(_sync_selected):
		Global.cel_switched.connect(_sync_selected)
	Themes.theme_switched.connect(_refresh_stage4_visuals)
	Global.pixel_ui_unit_changed.connect(_refresh_stage4_visuals)
	_refresh_stage4_visuals()


func _notification(what: int) -> void:
	if what == NOTIFICATION_VISIBILITY_CHANGED and not is_visible_in_tree():
		_cancel_active_gestures()


func _exit_tree() -> void:
	_cancel_active_gestures()
	_disconnect_bound_data()
	if Global.cel_switched.is_connected(_sync_selected):
		Global.cel_switched.disconnect(_sync_selected)


func apply_touch_scroll_filter(touch_enabled: bool) -> void:
	if touch_enabled:
		mouse_filter = Control.MOUSE_FILTER_PASS


static func should_pass_touch_scroll() -> bool:
	return DisplayServer.is_touchscreen_available() or OS.get_name() == "iOS"


func setup(project: Project, new_layer_index: int, new_frame_index: int) -> void:
	_disconnect_bound_data()
	_project = project
	layer_index = new_layer_index
	frame_index = new_frame_index
	if (
		_project == null
		or layer_index < 0
		or layer_index >= _project.layers.size()
		or frame_index < 0
		or frame_index >= _project.frames.size()
	):
		return
	_layer = _project.layers[layer_index]
	_cel = _project.frames[frame_index].cels[layer_index]
	layer_name_label.text = _layer.name
	tooltip_text = _layer.name
	preview_texture.texture = _cel.image_texture
	_layer.name_changed.connect(_on_layer_name_changed)
	_cel.texture_changed.connect(_on_cel_texture_changed)
	_sync_selected()


func _process(_delta: float) -> void:
	if not _pointer_active or _reordering or _pointer_pressed_msec < 0:
		set_process(false)
		return
	if not is_visible_in_tree():
		_cancel_active_gestures()
		return
	if (
		Time.get_ticks_msec() - _pointer_pressed_msec >= REORDER_HOLD_MSEC
		and _pointer_current_pos.distance_to(_pointer_origin) <= REORDER_SLOP_PX
	):
		_pointer_active = false
		_reordering = true
		_pointer_pressed_msec = -1
		set_process(false)
		pointer_cancel.emit(layer_index)
		reorder_started.emit(layer_index, _to_global_position(_pointer_current_pos))


func _disconnect_bound_data() -> void:
	if is_instance_valid(_layer) and _layer.name_changed.is_connected(_on_layer_name_changed):
		_layer.name_changed.disconnect(_on_layer_name_changed)
	if is_instance_valid(_cel) and _cel.texture_changed.is_connected(_on_cel_texture_changed):
		_cel.texture_changed.disconnect(_on_cel_texture_changed)
	_project = null
	_layer = null
	_cel = null
	_pointer_active = false
	_reordering = false
	_pointer_pressed_msec = -1
	set_process(false)


func _cancel_active_gestures() -> void:
	set_process(false)
	if _pointer_active:
		_pointer_active = false
		_pointer_pressed_msec = -1
		pointer_cancel.emit(layer_index)
	if _reordering:
		_reordering = false
		_pointer_pressed_msec = -1
		reorder_cancelled.emit(layer_index)


func _draw() -> void:
	if not _selection_outline_visible:
		return
	# Independent from Button's momentary pressed/hover state.
	var pixel_mode := Stage4.active_mode()
	if pixel_mode != PhospriteTokens.LEGACY:
		PixelDraw.draw_pixel_selection_outline(self, size, pixel_mode)
		return
	draw_rect(
		Rect2(Vector2(1.5, 1.5), size - Vector2(3.0, 3.0)),
		SELECTED_OUTLINE_COLOR,
		false,
		3.0,
	)


func _refresh_stage4_visuals() -> void:
	Stage4.style_button(self, Stage4.active_mode())
	queue_redraw()


func _on_gui_input(event: InputEvent) -> void:
	if event is InputEventScreenTouch:
		var touch := event as InputEventScreenTouch
		_remember_touch(touch.position)
		if touch.canceled:
			_cancel_active_gestures()
			return
		if touch.pressed:
			_begin_pointer(touch.position)
		else:
			if _finish_pointer(touch.position):
				accept_event()
		return
	if event is InputEventScreenDrag:
		var drag := event as InputEventScreenDrag
		_remember_touch(drag.position)
		if _maybe_cancel_pointer(drag.position):
			accept_event()
		return
	if event is InputEventMouseButton:
		var mouse_button := event as InputEventMouseButton
		if mouse_button.button_index == MOUSE_BUTTON_RIGHT and mouse_button.pressed:
			context_requested.emit(layer_index, get_global_mouse_position())
			accept_event()
			return
		if mouse_button.button_index != MOUSE_BUTTON_LEFT:
			return
		if _should_suppress_mouse_after_touch(
			Time.get_ticks_msec(), _last_touch_msec, mouse_button.position, _last_touch_position
		):
			accept_event()
			return
		if mouse_button.pressed:
			_begin_pointer(mouse_button.position)
		else:
			if _finish_pointer(mouse_button.position):
				accept_event()
		return
	if event is InputEventMouseMotion:
		var mouse_motion := event as InputEventMouseMotion
		if (mouse_motion.button_mask & MOUSE_BUTTON_MASK_LEFT) != 0:
			if _maybe_cancel_pointer(mouse_motion.position):
				accept_event()


func _remember_touch(local_position: Vector2) -> void:
	_last_touch_msec = Time.get_ticks_msec()
	_last_touch_position = local_position


func _begin_pointer(local_position: Vector2) -> void:
	_pointer_active = true
	_reordering = false
	_pointer_origin = local_position
	_pointer_current_pos = local_position
	_pointer_pressed_msec = Time.get_ticks_msec()
	set_process(true)
	pointer_down.emit(layer_index, _to_global_position(local_position), _pointer_pressed_msec)


func _finish_pointer(local_position: Vector2) -> bool:
	set_process(false)
	if _reordering:
		_reordering = false
		_pointer_pressed_msec = -1
		reorder_finished.emit(layer_index, _to_global_position(local_position))
		return true
	if not _pointer_active:
		return false
	_pointer_active = false
	_pointer_pressed_msec = -1
	pointer_up.emit(layer_index, _to_global_position(local_position), Time.get_ticks_msec())
	return false


func _maybe_cancel_pointer(local_position: Vector2) -> bool:
	_pointer_current_pos = local_position
	if _reordering:
		reorder_updated.emit(layer_index, _to_global_position(local_position))
		return true
	if not _pointer_active:
		return false
	var delta := local_position - _pointer_origin
	var held_msec := (
		Time.get_ticks_msec() - _pointer_pressed_msec if _pointer_pressed_msec >= 0 else 0
	)
	if _is_downward_selection_swipe(delta) and held_msec < REORDER_HOLD_MSEC:
		_pointer_active = false
		_pointer_pressed_msec = -1
		set_process(false)
		pointer_cancel.emit(layer_index)
		swipe_selection.emit(layer_index)
		return true
	if (
		held_msec >= REORDER_HOLD_MSEC
		and local_position.distance_to(_pointer_origin) > REORDER_SLOP_PX
		and absf(delta.x) >= absf(delta.y)
	):
		_pointer_active = false
		_reordering = true
		set_process(false)
		pointer_cancel.emit(layer_index)
		reorder_started.emit(layer_index, _to_global_position(local_position))
		return true
	if local_position.distance_to(_pointer_origin) <= DRAG_CANCEL_DISTANCE:
		return false
	# Keep a downward stroke eligible for multi-select until it reaches 28pt.
	if delta.y > 0.0 and delta.y >= absf(delta.x) * SWIPE_DOWN_DIRECTION_RATIO:
		return false
	_pointer_active = false
	_pointer_pressed_msec = -1
	set_process(false)
	pointer_cancel.emit(layer_index)
	return false


static func _is_downward_selection_swipe(delta: Vector2) -> bool:
	return delta.y >= SWIPE_DOWN_DISTANCE and delta.y >= absf(delta.x) * SWIPE_DOWN_DIRECTION_RATIO


func _to_global_position(local_position: Vector2) -> Vector2:
	return get_global_transform_with_canvas() * local_position


static func _should_suppress_mouse_after_touch(
	now_msec: int, last_touch_msec: int, mouse_position: Vector2, last_touch_position: Vector2
) -> bool:
	if last_touch_msec < 0:
		return false
	var elapsed := now_msec - last_touch_msec
	if elapsed < 0 or elapsed > SYNTHETIC_MOUSE_SUPPRESSION_MSEC:
		return false
	return mouse_position.distance_to(last_touch_position) <= SYNTHETIC_MOUSE_SUPPRESSION_DISTANCE


func _on_layer_name_changed() -> void:
	if not is_instance_valid(_layer):
		return
	layer_name_label.text = _layer.name
	tooltip_text = _layer.name


func _on_cel_texture_changed() -> void:
	if is_instance_valid(_cel):
		preview_texture.texture = _cel.image_texture


func _sync_selected() -> void:
	var selected: bool = (
		_project != null
		and _project == Global.current_project
		and layer_index >= 0
		and layer_index < _project.layers.size()
		and [_project.current_frame, layer_index] in _project.selected_cels
	)
	if _selection_outline_visible != selected:
		_selection_outline_visible = selected
		queue_redraw()
