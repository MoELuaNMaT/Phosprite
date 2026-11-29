class_name KeyframeAnimationTrack
extends Control

## An enum that contains the possible types of the track.
## Such as layer effect, and in the future, 3D and bones.
enum TrackTypes { LAYER_EFFECT }

const TOUCH_HOLD_MSEC := 450
const TOUCH_HOLD_SLOP_PX := 12.0

var timeline: KeyframeTimeline
var type := TrackTypes.LAYER_EFFECT
var animatable_object: AnimatableObject
var param_name: String
var is_property := false
var popup_menu := PopupMenu.new()
var keyframe_at := 0
var line_color := Color.WHITE
var _touch_hold_active := false
var _touch_hold_index := -1
var _touch_hold_local_origin := Vector2.ZERO
var _touch_hold_pressed_msec := -1


func _ready() -> void:
	mouse_filter = Control.MOUSE_FILTER_PASS
	set_process(false)
	popup_menu.add_item(tr("Insert keyframe"))
	popup_menu.id_pressed.connect(_on_popup_menu_id_pressed)
	add_child(popup_menu)


func _notification(what: int) -> void:
	if what == NOTIFICATION_THEME_CHANGED:
		var pressed_cel_button_stylebox := get_theme_stylebox(&"pressed", &"CelButton")
		if pressed_cel_button_stylebox is StyleBoxFlat:
			line_color = pressed_cel_button_stylebox.border_color
	elif what == NOTIFICATION_VISIBILITY_CHANGED and not is_visible_in_tree():
		_cancel_touch_hold()


func _process(_delta: float) -> void:
	if not _touch_hold_active:
		set_process(false)
		return
	if not is_property or not is_visible_in_tree():
		_cancel_touch_hold()
		return
	if Time.get_ticks_msec() - _touch_hold_pressed_msec >= TOUCH_HOLD_MSEC:
		var local_pos := _touch_hold_local_origin
		var global_pos := get_global_transform_with_canvas() * local_pos
		_cancel_touch_hold()
		_open_insert_menu(local_pos, global_pos)


func _cancel_touch_hold() -> void:
	_touch_hold_active = false
	_touch_hold_index = -1
	_touch_hold_pressed_msec = -1
	set_process(false)


func _is_point_on_keyframe_button(local_pos: Vector2) -> bool:
	for child in get_children():
		if child is KeyframeButton:
			var kf_btn := child as KeyframeButton
			if kf_btn.visible and kf_btn.get_rect().has_point(local_pos):
				return true
	return false


func _open_insert_menu(local_pos: Vector2, screen_pos: Vector2) -> void:
	# Snap local_pos.x to the nearest frame marking so keyframes land on the exact frame.
	var snapped_event := snappedf(local_pos.x, KeyframeTimeline.frame_ui_size)
	keyframe_at = maxi(0, floori(snapped_event / KeyframeTimeline.frame_ui_size))
	popup_menu.reset_size()
	var min_size := popup_menu.get_contents_minimum_size()
	var desired_size := Vector2i(maxi(120, ceili(min_size.x)), maxi(32, ceili(min_size.y)))
	var safe_bounds := TimelineHeaderControls.resolve_control_safe_bounds(self)
	var clamped_rect := TimelineHeaderControls.clamp_anchored_popup_rect(
		Rect2(screen_pos, Vector2.ONE), desired_size, safe_bounds, false
	)
	popup_menu.popup_on_parent(clamped_rect)


func _gui_input(event: InputEvent) -> void:
	if not is_property:
		return
	if event is InputEventScreenTouch:
		var touch := event as InputEventScreenTouch
		if touch.canceled:
			_cancel_touch_hold()
			return
		if touch.pressed:
			if _is_point_on_keyframe_button(touch.position):
				return
			_touch_hold_active = true
			_touch_hold_index = touch.index
			_touch_hold_local_origin = touch.position
			_touch_hold_pressed_msec = Time.get_ticks_msec()
			set_process(true)
			return
		if _touch_hold_active and touch.index == _touch_hold_index:
			var held_long := Time.get_ticks_msec() - _touch_hold_pressed_msec >= TOUCH_HOLD_MSEC
			var in_slop := touch.position.distance_to(_touch_hold_local_origin) < TOUCH_HOLD_SLOP_PX
			var local_pos := touch.position
			var global_pos := get_global_transform_with_canvas() * local_pos
			_cancel_touch_hold()
			if held_long and in_slop:
				_open_insert_menu(local_pos, global_pos)
				accept_event()
		return
	if event is InputEventScreenDrag:
		var drag := event as InputEventScreenDrag
		if _touch_hold_active and drag.index == _touch_hold_index:
			if drag.position.distance_to(_touch_hold_local_origin) >= TOUCH_HOLD_SLOP_PX:
				_cancel_touch_hold()
		return
	if event is InputEventMouseButton:
		if event.button_index == MOUSE_BUTTON_RIGHT and event.pressed:
			_open_insert_menu(event.position, event.global_position)


func _draw() -> void:
	if animatable_object != null:
		var dash_color := Color(line_color.r, line_color.g, line_color.b, line_color.a * 0.5)
		draw_dashed_line(Vector2(0, size.y / 2.0), Vector2(size.x, size.y / 2.0), dash_color)
	draw_line(Vector2(0, size.y), Vector2(size.x, size.y), line_color)


func _on_popup_menu_id_pressed(id: int) -> void:
	if id == 0:
		if (
			animatable_object.animated_params.has(param_name)
			and animatable_object.animated_params[param_name].has(keyframe_at)
		):
			return
		if type == TrackTypes.LAYER_EFFECT:
			timeline.add_effect_keyframe(animatable_object, keyframe_at, param_name)
