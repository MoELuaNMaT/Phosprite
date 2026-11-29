extends BaseButton

const TOUCH_HOLD_MSEC := 450
const TOUCH_HOLD_SLOP_PX := 12.0

var brush := Brushes.Brush.new()
var _touch_press_active := false
var _touch_index := -1
var _touch_origin := Vector2.ZERO
var _touch_pressed_msec := -1
var _touch_delete_visible := false
var _suppress_next_press := false
var _saved_delete_offsets := Vector4(-12.0, 2.0, 8.0, 22.0)
var _saved_delete_scale := Vector2(0.5, 0.5)


func _ready() -> void:
	if DisplayServer.is_touchscreen_available() or OS.get_name() == "iOS":
		mouse_filter = Control.MOUSE_FILTER_PASS
	set_process(false)
	var delete_btn := get_node_or_null("DeleteButton") as Control
	if is_instance_valid(delete_btn):
		_saved_delete_offsets = Vector4(
			delete_btn.offset_left,
			delete_btn.offset_top,
			delete_btn.offset_right,
			delete_btn.offset_bottom
		)
		_saved_delete_scale = delete_btn.scale
	if not gui_input.is_connected(_on_gui_input):
		gui_input.connect(_on_gui_input)
	Tools.flip_rotated.connect(_flip_rotate_updated)


func _exit_tree() -> void:
	if Tools.flip_rotated.is_connected(_flip_rotate_updated):
		Tools.flip_rotated.disconnect(_flip_rotate_updated)


func _notification(what: int) -> void:
	if what == NOTIFICATION_VISIBILITY_CHANGED and not is_visible_in_tree():
		_cancel_touch_hold()
		_suppress_next_press = false
		_set_touch_delete_visible(false)


func _process(_delta: float) -> void:
	if not _touch_press_active:
		set_process(false)
		return
	if not is_visible_in_tree() or not _is_custom_brush():
		_cancel_touch_hold()
		return
	if Time.get_ticks_msec() - _touch_pressed_msec >= TOUCH_HOLD_MSEC:
		_trigger_touch_hold()


func _is_custom_brush() -> bool:
	return brush != null and brush.type == Brushes.CUSTOM


func _on_gui_input(event: InputEvent) -> void:
	if event is InputEventScreenTouch:
		var touch := event as InputEventScreenTouch
		if touch.canceled:
			_cancel_touch_hold()
			return
		if touch.pressed:
			if not _is_custom_brush():
				return
			_touch_press_active = true
			_touch_index = touch.index
			_touch_origin = touch.position
			_touch_pressed_msec = Time.get_ticks_msec()
			set_process(true)
			return
		if _touch_press_active and touch.index == _touch_index:
			if (
				Time.get_ticks_msec() - _touch_pressed_msec >= TOUCH_HOLD_MSEC
				and touch.position.distance_to(_touch_origin) < TOUCH_HOLD_SLOP_PX
			):
				_trigger_touch_hold()
				accept_event()
			else:
				_cancel_touch_hold()
		return
	if event is InputEventScreenDrag:
		var drag := event as InputEventScreenDrag
		if _touch_press_active and drag.index == _touch_index:
			if drag.position.distance_to(_touch_origin) >= TOUCH_HOLD_SLOP_PX:
				_cancel_touch_hold()


func _trigger_touch_hold() -> void:
	_cancel_touch_hold()
	if not _is_custom_brush():
		return
	_suppress_next_press = true
	_set_touch_delete_visible(true)


func _cancel_touch_hold() -> void:
	_touch_press_active = false
	_touch_index = -1
	_touch_pressed_msec = -1
	set_process(false)


func _set_touch_delete_visible(show_delete: bool) -> void:
	_touch_delete_visible = show_delete
	var delete_btn := get_node_or_null("DeleteButton") as Control
	if not is_instance_valid(delete_btn):
		return
	if show_delete:
		delete_btn.scale = Vector2.ONE
		delete_btn.offset_left = -22.0
		delete_btn.offset_top = 0.0
		delete_btn.offset_right = 0.0
		delete_btn.offset_bottom = 22.0
		delete_btn.visible = true
	else:
		delete_btn.scale = _saved_delete_scale
		delete_btn.offset_left = _saved_delete_offsets.x
		delete_btn.offset_top = _saved_delete_offsets.y
		delete_btn.offset_right = _saved_delete_offsets.z
		delete_btn.offset_bottom = _saved_delete_offsets.w
		delete_btn.visible = false


func _on_BrushButton_pressed() -> void:
	if _suppress_next_press:
		_suppress_next_press = false
		return
	# Delete the brush on middle mouse press
	if Input.is_action_just_released("middle_mouse"):
		_on_DeleteButton_pressed()
	else:
		if _touch_delete_visible:
			_set_touch_delete_visible(false)
		if is_instance_valid(Global.brushes_popup):
			Global.brushes_popup.select_brush(brush)


func _on_DeleteButton_pressed() -> void:
	if not _is_custom_brush():
		return
	_set_touch_delete_visible(false)
	if is_instance_valid(Global.brushes_popup):
		Global.brushes_popup.remove_brush(self)


func _on_BrushButton_mouse_entered() -> void:
	if _is_custom_brush():
		$DeleteButton.visible = true


func _on_BrushButton_mouse_exited() -> void:
	if _is_custom_brush() and not _touch_delete_visible:
		$DeleteButton.visible = false


func _flip_rotate_updated(flip_x: bool, flip_y: bool, transposed: bool) -> void:
	var brush_texture_rotation := 0
	if transposed == true:
		brush_texture_rotation -= 90
	$BrushTexture.rotation_degrees = brush_texture_rotation
	$BrushTexture.set_flip_h(flip_x)
	$BrushTexture.set_flip_v(flip_y)
