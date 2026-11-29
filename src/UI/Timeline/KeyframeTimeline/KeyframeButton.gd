class_name KeyframeButton
extends TextureButton

signal updated_position
signal deleted(id: int)

const KEYFRAME_ICON := preload("uid://yhha3l44svgs")
const KEYFRAME_SELECTED_ICON := preload("uid://dtx6hygsgoifb")
const TOUCH_HOLD_MSEC := 450
const TOUCH_HOLD_SLOP_PX := 12.0

var keyframe_id := 0
var dict: Dictionary
var param_name: String
var frame_index: int
var is_dragged := false
var drag_mouse_start_pos := 0.0
var drag_pos := 0.0
var _touch_hold_active := false
var _touch_hold_index := -1
var _touch_hold_origin := Vector2.ZERO
var _touch_hold_pressed_msec := -1
var _active_popup_menu: PopupMenu = null


func _init() -> void:
	add_to_group(&"KeyframeButtons")
	toggle_mode = true
	texture_normal = KEYFRAME_ICON
	texture_pressed = KEYFRAME_SELECTED_ICON
	set_process(false)
	gui_input.connect(_on_gui_input)


func _notification(what: int) -> void:
	if what == NOTIFICATION_VISIBILITY_CHANGED and not is_visible_in_tree():
		_cancel_touch_hold()


func _process(_delta: float) -> void:
	if not _touch_hold_active:
		set_process(false)
		return
	if not is_visible_in_tree():
		_cancel_touch_hold()
		return
	if Time.get_ticks_msec() - _touch_hold_pressed_msec >= TOUCH_HOLD_MSEC:
		var global_pos := get_global_transform_with_canvas() * _touch_hold_origin
		_cancel_touch_hold()
		_cancel_active_drag()
		_open_context_menu(global_pos)


func _cancel_touch_hold() -> void:
	_touch_hold_active = false
	_touch_hold_index = -1
	_touch_hold_pressed_msec = -1
	set_process(false)


func _cancel_active_drag() -> void:
	if not is_dragged:
		return
	is_dragged = false
	for keyframe_button in KeyframeTimeline.get_selected_keyframe_buttons():
		if is_instance_valid(keyframe_button):
			keyframe_button.position.x = keyframe_button.drag_pos
	position.x = drag_pos


func _open_context_menu(screen_position: Vector2) -> PopupMenu:
	if is_instance_valid(_active_popup_menu):
		_active_popup_menu.queue_free()
	var popup_menu := PopupMenu.new()
	popup_menu.add_item(tr("Delete keyframe"))
	popup_menu.id_pressed.connect(_on_popup_menu_id_pressed)
	add_child(popup_menu)
	popup_menu.reset_size()
	var min_size := popup_menu.get_contents_minimum_size()
	var desired_size := Vector2i(maxi(120, ceili(min_size.x)), maxi(32, ceili(min_size.y)))
	var safe_bounds := TimelineHeaderControls.resolve_control_safe_bounds(self)
	var clamped_rect := TimelineHeaderControls.clamp_anchored_popup_rect(
		Rect2(screen_position, Vector2.ONE), desired_size, safe_bounds, false
	)
	popup_menu.popup_on_parent(clamped_rect)
	popup_menu.visibility_changed.connect(_on_popup_menu_visibility_changed.bind(popup_menu))
	_active_popup_menu = popup_menu
	return popup_menu


func _on_popup_menu_visibility_changed(popup_menu: PopupMenu) -> void:
	if is_instance_valid(popup_menu) and not popup_menu.visible:
		if _active_popup_menu == popup_menu:
			_active_popup_menu = null
		popup_menu.queue_free()


func _on_gui_input(event: InputEvent) -> void:
	if event is InputEventScreenTouch:
		var touch := event as InputEventScreenTouch
		if touch.canceled:
			_cancel_touch_hold()
			return
		if touch.pressed:
			_touch_hold_active = true
			_touch_hold_index = touch.index
			_touch_hold_origin = touch.position
			_touch_hold_pressed_msec = Time.get_ticks_msec()
			set_process(true)
			return
		if _touch_hold_active and touch.index == _touch_hold_index:
			var held_long := Time.get_ticks_msec() - _touch_hold_pressed_msec >= TOUCH_HOLD_MSEC
			var in_slop := touch.position.distance_to(_touch_hold_origin) < TOUCH_HOLD_SLOP_PX
			var global_pos := get_global_transform_with_canvas() * touch.position
			_cancel_touch_hold()
			if held_long and in_slop:
				_cancel_active_drag()
				_open_context_menu(global_pos)
				accept_event()
		return
	if event is InputEventScreenDrag:
		var drag := event as InputEventScreenDrag
		if _touch_hold_active and drag.index == _touch_hold_index:
			if drag.position.distance_to(_touch_hold_origin) >= TOUCH_HOLD_SLOP_PX:
				_cancel_touch_hold()
		return

	var selected_keyframe_buttons := KeyframeTimeline.get_selected_keyframe_buttons()
	var parent := get_parent() as Control
	if event is InputEventMouseButton and event.button_index == MOUSE_BUTTON_RIGHT:
		if event.pressed:
			_open_context_menu(event.global_position)
			accept_event()
		return
	if parent == null:
		return

	if not self in selected_keyframe_buttons:
		# Check if it was pressed just recently, if it is then we have to reset
		# selected_keyframe_buttons
		if (
			(
				event is InputEventMouseButton
				and event.button_index == MOUSE_BUTTON_LEFT
				and event.pressed
				and get_rect().has_point(parent.get_local_mouse_position())
			)
			or is_dragged
		):
			selected_keyframe_buttons = [self]
		else:
			return

	if event is InputEventMouseButton and event.button_index == MOUSE_BUTTON_LEFT:
		if event.pressed:
			is_dragged = true
			drag_mouse_start_pos = parent.get_local_mouse_position().x
			for keyframe_button in selected_keyframe_buttons:
				keyframe_button.drag_pos = keyframe_button.position.x
		else:
			if is_dragged:
				is_dragged = false
				# if the button was clicked to drag, while it wasn't selected then the
				# pressed signal isn't emitted yet (it emits on release), so we have to manually
				# emit it first
				if not button_pressed and self in selected_keyframe_buttons:
					button_pressed = true
					pressed.emit()
				if drag_pos != position.x:
					updated_position.emit()

	if event is InputEventMouseMotion and is_dragged:
		var mouse_pos: float = parent.get_local_mouse_position().x
		var delta := mouse_pos - drag_mouse_start_pos
		for keyframe_button in selected_keyframe_buttons:
			var new_pos := keyframe_button.drag_pos + delta
			keyframe_button.position.x = snappedi(new_pos, KeyframeTimeline.frame_ui_size)
			if keyframe_button.position.x < 0:
				keyframe_button.position.x = 0


func _on_popup_menu_id_pressed(id: int) -> void:
	if id == 0:
		deleted.emit(keyframe_id)
