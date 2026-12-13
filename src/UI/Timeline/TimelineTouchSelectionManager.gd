extends Node

enum TouchTargetKind { NONE, CEL, FRAME }
enum TouchSelectionMode { NONE, CEL, FRAME }

const TOUCH_MODAL_GUARD := preload("res://src/InputAdapter/TouchModalGuard.gd")
const TOUCH_UI_BEHAVIOR := preload("res://src/InputAdapter/TouchUIBehavior.gd")
const GESTURE_RESOLVER := preload("res://src/UI/ProjectGallery/ProjectCardGestureResolver.gd")
const IOS_TOUCH_TAP_SLOP_PX := 12.0
const IOS_TOUCH_DOUBLE_TAP_MSEC := 280
const IOS_FRAME_SWIPE_DISTANCE_PX := 28.0
const IOS_FRAME_SWIPE_DIRECTION_RATIO := 1.35
const FRAME_SWIPE_MULTI_META := &"phosprite_animation_frame_swipe_multiselect"
const LAYER_SWIPE_MULTI_META := &"phosprite_animation_layer_swipe_multiselect"
const IOS_TOUCH_REORDER_HOLD_MSEC := 350
const IOS_TOUCH_MOUSE_FILTER_META := &"phosprite_timeline_touch_mouse_filter"
const CANCEL_SELECTION_BUTTON_NAME := "TimelineCancelSelectionButton"
const ANIMATION_BUTTONS_PATH := (
	"TimelineContainer/TimelineButtons/VBoxContainer/AnimationToolsScrollContainer/"
	+ "AnimationTools/MarginContainer/AnimationButtons"
)
const IOS_CANCEL_BUTTON_HEIGHT := 44.0
const AUTO_SCROLL_MIN_SPEED := 90.0
const AUTO_SCROLL_MAX_SPEED := 520.0
const AUTO_SCROLL_RAMP_PX := 72.0
const PREVIEW_OPACITY := 0.88
const SOURCE_OUTLINE_INSET_PX := 4.0
const SOURCE_OUTLINE_DASH_PX := 3.0
const FRAME_MENU_REMOVE := 1
const FRAME_MENU_MOVE_LEFT := 3
const FRAME_MENU_MOVE_RIGHT := 4
const FRAME_MENU_REVERSE := 7
const FRAME_MENU_SELECT := 9
const CEL_MENU_SELECT := 7

var _timeline: Control
var _touch_candidates: Dictionary = {}
var _tap_resolver := GESTURE_RESOLVER.new()
var _pending_tap_targets: Dictionary = {}
var _suppressed_controls: Array[Control] = []
var _active_reorder_touch := -1
var _reorder_kind := TouchTargetKind.NONE
var _reorder_data: Array = []
var _reorder_source: Control
var _reorder_preview: Control
var _source_outline: Control
var _drop_target: Control
var _drop_local_position := Vector2.ZERO
var _managed_horizontal_scroll := 0.0
var _managed_vertical_scroll := 0.0
var _updating_frame_swipe := false
var _selection_mode := TouchSelectionMode.NONE
var _updating_selection_mode := false
var _cancel_selection_button: Button
var _last_touch_msec := -1


func _ready() -> void:
	_tap_resolver.double_tap_window_msec = IOS_TOUCH_DOUBLE_TAP_MSEC
	_tap_resolver.flush_pending_on_other_target = true
	if OS.get_name() != "iOS":
		set_process_input(false)
		set_process(false)
		queue_free()
		return
	set_process(false)
	call_deferred("_install_ios_timeline_selection")


func _exit_tree() -> void:
	_selection_mode = TouchSelectionMode.NONE
	_sync_cancel_button_visibility()
	_clear_swipe_frame_mode()
	_reset_tap_resolver()
	_force_restore_pointer_timeline_ui()


func _input(event: InputEvent) -> void:
	if not _is_ready_for_touch():
		return
	if event is InputEventScreenTouch:
		_last_touch_msec = Time.get_ticks_msec()
		_handle_screen_touch(event as InputEventScreenTouch)
	elif event is InputEventScreenDrag:
		_last_touch_msec = Time.get_ticks_msec()
		_handle_screen_drag(event as InputEventScreenDrag)
	elif (event is InputEventMouseMotion or event is InputEventMouseButton) and event.device != -1:
		if (
			TOUCH_UI_BEHAVIOR
			. should_restore_pointer_mode(
				event.device,
				not _touch_candidates.is_empty() or _active_reorder_touch >= 0,
				Time.get_ticks_msec(),
				_last_touch_msec,
			)
		):
			_restore_pointer_timeline_ui()


func _process(delta: float) -> void:
	var now := Time.get_ticks_msec()
	_consume_tap_actions(_tap_resolver.poll(now))
	if _active_reorder_touch >= 0:
		if not _touch_candidates.has(_active_reorder_touch):
			_finish_reorder()
			return
		var moving: Dictionary = _touch_candidates[_active_reorder_touch]
		_update_reorder_feedback(moving.get("position", Vector2.ZERO), delta)
		return
	for touch_index in _touch_candidates.keys():
		var candidate: Dictionary = _touch_candidates[touch_index]
		if (
			bool(candidate.get("cancelled", false))
			or bool(candidate.get("reordering", false))
			or bool(candidate.get("swipe_selected", false))
		):
			continue
		if now - int(candidate.get("pressed_msec", now)) < IOS_TOUCH_REORDER_HOLD_MSEC:
			continue
		var origin: Vector2 = candidate.get("origin", Vector2.ZERO)
		var position: Vector2 = candidate.get("position", origin)
		if origin.distance_to(position) > IOS_TOUCH_TAP_SLOP_PX:
			continue
		if _begin_reorder(touch_index, position):
			_reset_tap_resolver()
			break
	if (
		_touch_candidates.is_empty()
		and _active_reorder_touch < 0
		and not _tap_resolver.has_pending_single_tap()
	):
		set_process(false)


func _install_ios_timeline_selection() -> void:
	_timeline = get_parent() as Control
	if not is_instance_valid(_timeline):
		return
	_ensure_cancel_selection_button()
	# Tap focuses one Cel or Frame; swipe selection has its own gesture handler.
	if not Global.project_about_to_switch.is_connected(_on_project_about_to_switch):
		Global.project_about_to_switch.connect(_on_project_about_to_switch)
	if not Global.cel_switched.is_connected(_on_cel_switched):
		Global.cel_switched.connect(_on_cel_switched)
	if (
		_timeline.has_signal("timeline_mode_changed")
		and not _timeline.is_connected("timeline_mode_changed", _on_timeline_mode_changed)
	):
		_timeline.connect("timeline_mode_changed", _on_timeline_mode_changed)


func _handle_screen_touch(event: InputEventScreenTouch) -> bool:
	if event.canceled:
		var was_owned_gesture := false
		var canceled_key := ""
		var all_cleared := (
			bool(event.get_meta(&"_phosprite_native_all_cleared", false))
			or (not event.pressed and event.position == Vector2(-1, -1))
		)
		if all_cleared:
			for candidate_variant in _touch_candidates.values():
				var cand := candidate_variant as Dictionary
				if bool(cand.get("reordering", false)) or bool(cand.get("swipe_selected", false)):
					was_owned_gesture = true
			_touch_candidates.clear()
			_reset_tap_resolver()
			if _active_reorder_touch >= 0:
				_finish_reorder()
				was_owned_gesture = true
		else:
			if _touch_candidates.has(event.index):
				var canceled_candidate: Dictionary = _touch_candidates[event.index]
				canceled_key = str(canceled_candidate.get("key", ""))
				was_owned_gesture = (
					bool(canceled_candidate.get("reordering", false))
					or bool(canceled_candidate.get("swipe_selected", false))
				)
				_touch_candidates.erase(event.index)
			if not canceled_key.is_empty():
				_tap_resolver.pointer_cancel(canceled_key)
			if event.index == _active_reorder_touch:
				_finish_reorder()
				was_owned_gesture = true
		if was_owned_gesture:
			get_viewport().set_input_as_handled()
		set_process(
			(
				not _touch_candidates.is_empty()
				or _active_reorder_touch >= 0
				or _tap_resolver.has_pending_single_tap()
			)
		)
		return was_owned_gesture

	if event.pressed:
		if TOUCH_MODAL_GUARD.is_occluded_for_control(_timeline, event.position):
			return false
		var target_data := _find_touch_target(event.position)
		if target_data.is_empty():
			return false
		var target := target_data.get("control") as Control
		if TOUCH_MODAL_GUARD.is_occluded_for_control(target, event.position):
			return false
		_suppress_synthetic_mouse(target)
		var kind := int(target_data.get("kind", TouchTargetKind.NONE))
		var key := _make_target_key(kind, target)
		var now := Time.get_ticks_msec()
		_touch_candidates[event.index] = {
			"origin": event.position,
			"position": event.position,
			"pressed_msec": now,
			"target": target,
			"kind": kind,
			"key": key,
			"cancelled": false,
			"reordering": false,
			"swipe_selected": false,
		}
		if not key.is_empty():
			_pending_tap_targets[key] = {"kind": kind, "target": target}
			var defer_single_tap := _should_defer_touch_single_tap(kind, target)
			_consume_tap_actions(
				_tap_resolver.pointer_down(key, event.position, now, defer_single_tap)
			)
		set_process(true)
		return true

	if not _touch_candidates.has(event.index):
		return false
	var candidate: Dictionary = _touch_candidates[event.index]
	var candidate_key := str(candidate.get("key", ""))
	if bool(candidate.get("reordering", false)):
		candidate["position"] = event.position
		_touch_candidates[event.index] = candidate
		_update_reorder_feedback(event.position, 0.0)
		_commit_reorder_if_valid()
		_touch_candidates.erase(event.index)
		if not candidate_key.is_empty():
			_tap_resolver.pointer_cancel(candidate_key)
		_finish_reorder()
		set_process(not _touch_candidates.is_empty() or _tap_resolver.has_pending_single_tap())
		get_viewport().set_input_as_handled()
		return true

	_touch_candidates.erase(event.index)
	if bool(candidate.get("swipe_selected", false)):
		if not candidate_key.is_empty():
			_tap_resolver.pointer_cancel(candidate_key)
		set_process(not _touch_candidates.is_empty() or _tap_resolver.has_pending_single_tap())
		get_viewport().set_input_as_handled()
		return true
	if bool(candidate.get("cancelled", false)):
		if not candidate_key.is_empty():
			_tap_resolver.pointer_cancel(candidate_key)
		set_process(not _touch_candidates.is_empty() or _tap_resolver.has_pending_single_tap())
		return false
	var origin: Vector2 = candidate.get("origin", event.position)
	if origin.distance_to(event.position) > IOS_TOUCH_TAP_SLOP_PX:
		if not candidate_key.is_empty():
			_tap_resolver.pointer_cancel(candidate_key)
		set_process(not _touch_candidates.is_empty() or _tap_resolver.has_pending_single_tap())
		return false
	var target := candidate.get("target") as Control
	if not is_instance_valid(target) or candidate_key.is_empty():
		set_process(not _touch_candidates.is_empty() or _tap_resolver.has_pending_single_tap())
		return false
	_consume_tap_actions(
		_tap_resolver.pointer_up(candidate_key, event.position, Time.get_ticks_msec())
	)
	set_process(
		(
			not _touch_candidates.is_empty()
			or _active_reorder_touch >= 0
			or _tap_resolver.has_pending_single_tap()
		)
	)
	get_viewport().set_input_as_handled()
	return true


func _handle_screen_drag(event: InputEventScreenDrag) -> bool:
	if not _touch_candidates.has(event.index):
		return false
	var candidate: Dictionary = _touch_candidates[event.index]
	var candidate_key := str(candidate.get("key", ""))
	if bool(candidate.get("cancelled", false)):
		return false
	if bool(candidate.get("swipe_selected", false)):
		get_viewport().set_input_as_handled()
		return true
	candidate["position"] = event.position
	if bool(candidate.get("reordering", false)):
		_touch_candidates[event.index] = candidate
		_update_reorder_feedback(event.position, 0.0)
		get_viewport().set_input_as_handled()
		return true

	var pressed_msec := int(candidate.get("pressed_msec", Time.get_ticks_msec()))
	var held_msec := Time.get_ticks_msec() - pressed_msec
	var origin: Vector2 = candidate.get("origin", event.position)
	var delta := event.position - origin
	var is_frame := int(candidate.get("kind", TouchTargetKind.NONE)) == TouchTargetKind.FRAME
	if is_frame and _is_frame_selection_swipe(delta, held_msec):
		candidate["swipe_selected"] = true
		_touch_candidates[event.index] = candidate
		if not candidate_key.is_empty():
			_tap_resolver.pointer_cancel(candidate_key)
		_toggle_swipe_frame_selection(candidate.get("target") as Control)
		get_viewport().set_input_as_handled()
		return true
	# A downward Frame stroke gets the full 28 px to select before the 350 ms reorder hold.
	if (
		is_frame
		and held_msec < IOS_TOUCH_REORDER_HOLD_MSEC
		and delta.y > 0.0
		and delta.y >= absf(delta.x) * IOS_FRAME_SWIPE_DIRECTION_RATIO
	):
		_touch_candidates[event.index] = candidate
		return true
	if (
		held_msec >= IOS_TOUCH_REORDER_HOLD_MSEC
		and (origin.distance_to(event.position) > IOS_TOUCH_TAP_SLOP_PX)
	):
		_touch_candidates[event.index] = candidate
		if _begin_reorder(event.index, event.position):
			_reset_tap_resolver()
			get_viewport().set_input_as_handled()
			return true

	if origin.distance_to(event.position) > IOS_TOUCH_TAP_SLOP_PX:
		candidate["cancelled"] = true
		_touch_candidates[event.index] = candidate
		if not candidate_key.is_empty():
			_tap_resolver.pointer_cancel(candidate_key)
		# Before long-press ownership, movement belongs to the existing Timeline scroll views.
		return false
	_touch_candidates[event.index] = candidate
	return true


static func _is_frame_selection_swipe(delta: Vector2, held_msec: int) -> bool:
	return (
		held_msec < IOS_TOUCH_REORDER_HOLD_MSEC
		and delta.y >= IOS_FRAME_SWIPE_DISTANCE_PX
		and delta.y >= absf(delta.x) * IOS_FRAME_SWIPE_DIRECTION_RATIO
	)


static func _toggled_frame_cels(
	selected_cels: Array, frame: int, layer_count: int, first_swipe: bool
) -> Array:
	var result := [] if first_swipe else selected_cels.duplicate(true)
	var was_selected := false
	for item in result:
		if int(item[0]) == frame:
			was_selected = true
			break
	if was_selected:
		for index in range(result.size() - 1, -1, -1):
			if int(result[index][0]) == frame:
				result.remove_at(index)
	else:
		for layer in layer_count:
			result.append([frame, layer])
	return result


func _toggle_swipe_frame_selection(frame_button: Control) -> void:
	var project: Project = Global.current_project
	if not is_instance_valid(project) or not is_instance_valid(frame_button):
		return
	var frame := int(frame_button.get("frame"))
	if frame < 0 or frame >= project.frames.size():
		return
	Global.transform_content_confirmed.emit()
	var first_swipe := (
		not project.has_meta(FRAME_SWIPE_MULTI_META) and _selection_mode == TouchSelectionMode.NONE
	)
	var new_selection := _toggled_frame_cels(
		project.selected_cels, frame, project.layers.size(), first_swipe
	)
	project.selected_cels = new_selection
	project.set_meta(FRAME_SWIPE_MULTI_META, true)
	if project.has_meta(LAYER_SWIPE_MULTI_META):
		project.remove_meta(LAYER_SWIPE_MULTI_META)
	_selection_mode = TouchSelectionMode.FRAME
	_sync_cancel_button_visibility()
	_updating_frame_swipe = true
	if project.selected_cels.is_empty():
		# change_cel() would silently recreate a selection after deselecting
		# the last frame. Emit the visual refresh without changing that state.
		Global.cel_switched.emit()
	else:
		project.change_cel(frame, project.current_layer)
	_updating_frame_swipe = false


func is_multiselect_active() -> bool:
	return _selection_mode != TouchSelectionMode.NONE


func enter_cel_multiselect(frame: int, layer: int) -> void:
	var project: Project = Global.current_project
	if not is_instance_valid(project):
		return
	if frame < 0 or frame >= project.frames.size() or layer < 0 or layer >= project.layers.size():
		return
	Global.transform_content_confirmed.emit()
	_clear_swipe_frame_mode()
	_selection_mode = TouchSelectionMode.CEL
	var target_cel := [frame, layer]
	if not project.selected_cels.has(target_cel):
		project.selected_cels.append(target_cel)
	_updating_selection_mode = true
	project.change_cel(frame, layer)
	_updating_selection_mode = false
	_sync_cancel_button_visibility()


func enter_frame_multiselect(frame: int) -> void:
	var project: Project = Global.current_project
	if not is_instance_valid(project):
		return
	if frame < 0 or frame >= project.frames.size():
		return
	Global.transform_content_confirmed.emit()
	_selection_mode = TouchSelectionMode.FRAME
	for layer_idx in project.layers.size():
		var frame_layer := [frame, layer_idx]
		if not project.selected_cels.has(frame_layer):
			project.selected_cels.append(frame_layer)
	project.set_meta(FRAME_SWIPE_MULTI_META, true)
	if project.has_meta(LAYER_SWIPE_MULTI_META):
		project.remove_meta(LAYER_SWIPE_MULTI_META)
	_updating_selection_mode = true
	project.change_cel(frame, project.current_layer)
	_updating_selection_mode = false
	_sync_cancel_button_visibility()


func exit_multiselect() -> void:
	_selection_mode = TouchSelectionMode.NONE
	_clear_swipe_frame_mode()
	_sync_cancel_button_visibility()
	var project: Project = Global.current_project
	if not is_instance_valid(project):
		return
	if project.frames.is_empty() or project.layers.is_empty():
		return
	var focus_frame := clampi(project.current_frame, 0, project.frames.size() - 1)
	var focus_layer := clampi(project.current_layer, 0, project.layers.size() - 1)
	project.selected_cels.clear()
	project.selected_cels.append([focus_frame, focus_layer])
	if is_instance_valid(Global.canvas):
		project.change_cel(focus_frame, focus_layer)
	else:
		Global.cel_switched.emit()


static func _toggled_cel_selection(selected_cels: Array, frame: int, layer: int) -> Array:
	var result := selected_cels.duplicate(true)
	var target := [frame, layer]
	var existing_idx := result.find(target)
	if existing_idx >= 0:
		result.remove_at(existing_idx)
	else:
		result.append(target)
	return result


func _toggle_cel_in_multiselect(cel_button: Control) -> void:
	var project: Project = Global.current_project
	if not is_instance_valid(project) or not is_instance_valid(cel_button):
		return
	var frame := int(cel_button.get("frame"))
	var layer := int(cel_button.get("layer"))
	if frame < 0 or frame >= project.frames.size() or layer < 0 or layer >= project.layers.size():
		return
	Global.transform_content_confirmed.emit()
	var next_selected := _toggled_cel_selection(project.selected_cels, frame, layer)
	project.selected_cels = next_selected
	_updating_selection_mode = true
	if project.selected_cels.is_empty():
		Global.cel_switched.emit()
	elif project.selected_cels.has([frame, layer]):
		project.change_cel(frame, layer)
	else:
		var first: Array = project.selected_cels[0]
		project.change_cel(int(first[0]), int(first[1]))
	_updating_selection_mode = false
	_sync_cancel_button_visibility()


func _ensure_cancel_selection_button() -> void:
	if not is_instance_valid(_timeline):
		return
	var animation_buttons := _timeline.get_node_or_null(ANIMATION_BUTTONS_PATH) as HBoxContainer
	if not is_instance_valid(animation_buttons):
		return
	var existing := animation_buttons.get_node_or_null(CANCEL_SELECTION_BUTTON_NAME) as Button
	if is_instance_valid(existing):
		_cancel_selection_button = existing
		_sync_cancel_button_visibility()
		return
	var btn := Button.new()
	btn.name = CANCEL_SELECTION_BUTTON_NAME
	btn.text = tr("Cancel Selection")
	btn.focus_mode = Control.FOCUS_NONE
	btn.custom_minimum_size = Vector2(0.0, IOS_CANCEL_BUTTON_HEIGHT)
	btn.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	btn.mouse_default_cursor_shape = Control.CURSOR_POINTING_HAND
	btn.visible = false
	btn.pressed.connect(exit_multiselect)
	animation_buttons.add_child(btn)
	animation_buttons.move_child(btn, 0)
	_cancel_selection_button = btn
	_sync_cancel_button_visibility()


func _sync_cancel_button_visibility() -> void:
	if is_instance_valid(_cancel_selection_button):
		_cancel_selection_button.text = tr("Cancel Selection")
		_cancel_selection_button.visible = _selection_mode != TouchSelectionMode.NONE


func _clear_swipe_frame_mode() -> void:
	var project: Project = Global.current_project
	if is_instance_valid(project) and project.has_meta(FRAME_SWIPE_MULTI_META):
		project.remove_meta(FRAME_SWIPE_MULTI_META)


func _on_cel_switched() -> void:
	if not _updating_frame_swipe:
		_clear_swipe_frame_mode()
	if not _updating_frame_swipe and not _updating_selection_mode:
		if _selection_mode != TouchSelectionMode.NONE:
			_selection_mode = TouchSelectionMode.NONE
			_sync_cancel_button_visibility()


func _on_timeline_mode_changed(_mode: int) -> void:
	_selection_mode = TouchSelectionMode.NONE
	_sync_cancel_button_visibility()
	_clear_swipe_frame_mode()
	_reset_tap_resolver()


func _begin_reorder(touch_index: int, screen_position: Vector2) -> bool:
	if _active_reorder_touch >= 0 or not _touch_candidates.has(touch_index):
		return false
	var candidate: Dictionary = _touch_candidates[touch_index]
	var source := candidate.get("target") as Control
	var kind := int(candidate.get("kind", TouchTargetKind.NONE))
	if not is_instance_valid(source) or kind == TouchTargetKind.NONE:
		return false
	_prepare_source_selection_for_reorder(kind, source)
	var data := _build_reorder_data(kind, source)
	if data.size() < 2:
		return false
	candidate["reordering"] = true
	candidate["position"] = screen_position
	_touch_candidates[touch_index] = candidate
	_active_reorder_touch = touch_index
	_reorder_kind = kind
	_reorder_data = data
	_reorder_source = source
	_capture_managed_scroll()
	_create_reorder_preview(source)
	_create_source_outline(source)
	set_process(true)
	_update_reorder_feedback(screen_position, 0.0)
	return true


func _prepare_source_selection_for_reorder(kind: int, source: Control) -> void:
	var project: Project = Global.current_project
	Global.transform_content_confirmed.emit()
	if kind == TouchTargetKind.CEL:
		var frame := int(source.get("frame"))
		var layer := int(source.get("layer"))
		var frame_layer := [frame, layer]
		if not project.selected_cels.has(frame_layer):
			project.selected_cels.clear()
			project.selected_cels.append(frame_layer)
			project.change_cel(frame, layer)
		return
	if kind == TouchTargetKind.FRAME:
		var frame := int(source.get("frame"))
		var frame_is_selected := false
		for frame_layer in project.selected_cels:
			if int(frame_layer[0]) == frame:
				frame_is_selected = true
				break
		if not frame_is_selected:
			project.selected_cels.clear()
			project.selected_cels.append([frame, project.current_layer])
			project.change_cel(frame, project.current_layer)


func _build_reorder_data(kind: int, source: Control) -> Array:
	var data = null
	var project: Project = Global.current_project
	var use_relative := is_instance_valid(project) and project.selected_cels.size() > 1
	if kind == TouchTargetKind.CEL and source.has_method("_build_cel_drag_data"):
		# The third payload field explicitly disables Ctrl/Cmd-forced Swap for Finger drag.
		if use_relative:
			var anchor := [int(source.get("frame")), int(source.get("layer"))]
			data = source.call("_build_cel_drag_data", false, anchor, true)
		else:
			data = source.call("_build_cel_drag_data", false)
	elif kind == TouchTargetKind.FRAME and source.has_method("_build_frame_drag_data"):
		if use_relative:
			data = source.call("_build_frame_drag_data", false, int(source.get("frame")), true)
		else:
			data = source.call("_build_frame_drag_data", false)
	return data if typeof(data) == TYPE_ARRAY else []


func _commit_reorder_if_valid() -> void:
	if not is_instance_valid(_drop_target) or _reorder_data.is_empty():
		return
	var target := _drop_target
	var local_position := _drop_local_position
	_updating_selection_mode = true
	target.call("_drop_data", local_position, _reorder_data)
	_updating_selection_mode = false


func _update_reorder_feedback(screen_position: Vector2, delta: float) -> void:
	_update_preview_position(screen_position)
	_update_managed_scroll(screen_position, delta)
	_update_drop_target(screen_position)
	_hold_managed_scroll_inside_visible_area(screen_position)


func _update_drop_target(screen_position: Vector2) -> void:
	_drop_target = null
	_drop_local_position = Vector2.ZERO
	if not is_instance_valid(_timeline):
		_clear_drop_highlight()
		return
	var horizontal_rect := _horizontal_visible_rect()
	if not horizontal_rect.has_point(screen_position):
		_clear_drop_highlight()
		return
	if _reorder_kind == TouchTargetKind.CEL:
		var vertical_rect := _vertical_visible_rect()
		if not vertical_rect.has_point(screen_position):
			_clear_drop_highlight()
			return
	var target := _find_drop_control(_reorder_kind, screen_position)
	if not is_instance_valid(target):
		_clear_drop_highlight()
		return
	var local_position := screen_position - target.get_global_rect().position
	if bool(target.call("_can_drop_data", local_position, _reorder_data)):
		_drop_target = target
		_drop_local_position = local_position
		return
	_clear_drop_highlight()


func _find_drop_control(kind: int, screen_position: Vector2) -> Control:
	if kind == TouchTargetKind.FRAME:
		var frame_hbox := _timeline.get("frame_hbox") as HBoxContainer
		if not is_instance_valid(frame_hbox):
			return null
		for child in frame_hbox.get_children():
			var frame_button := child as Control
			if (
				is_instance_valid(frame_button)
				and frame_button.is_visible_in_tree()
				and frame_button.get_global_rect().has_point(screen_position)
			):
				return frame_button
		return null
	if kind == TouchTargetKind.CEL:
		var cel_vbox := _timeline.get("cel_vbox") as VBoxContainer
		if not is_instance_valid(cel_vbox):
			return null
		for row in cel_vbox.get_children():
			var cel_row := row as Control
			if not is_instance_valid(cel_row) or not cel_row.is_visible_in_tree():
				continue
			for child in cel_row.get_children():
				var cel_button := child as Control
				if (
					is_instance_valid(cel_button)
					and cel_button.is_visible_in_tree()
					and cel_button.get_global_rect().has_point(screen_position)
				):
					return cel_button
	return null


func _capture_managed_scroll() -> void:
	var frame_scroll_bar := _frame_scroll_bar()
	if is_instance_valid(frame_scroll_bar):
		_managed_horizontal_scroll = float(frame_scroll_bar.value)
	var timeline_scroll := _timeline_scroll()
	if is_instance_valid(timeline_scroll):
		_managed_vertical_scroll = float(timeline_scroll.scroll_vertical)


func _update_managed_scroll(screen_position: Vector2, delta: float) -> void:
	_update_horizontal_scroll(screen_position, delta)
	if _reorder_kind == TouchTargetKind.CEL:
		_update_vertical_scroll(screen_position, delta)


func _update_horizontal_scroll(screen_position: Vector2, delta: float) -> void:
	var scroll_bar := _frame_scroll_bar()
	var visible_rect := _horizontal_visible_rect()
	if not is_instance_valid(scroll_bar) or visible_rect.size == Vector2.ZERO:
		return
	var overflow := 0.0
	if screen_position.x < visible_rect.position.x:
		overflow = screen_position.x - visible_rect.position.x
	elif screen_position.x > visible_rect.end.x:
		overflow = screen_position.x - visible_rect.end.x
	if is_zero_approx(overflow):
		scroll_bar.value = _managed_horizontal_scroll
		return
	var strength := clampf(absf(overflow) / AUTO_SCROLL_RAMP_PX, 0.0, 1.0)
	var speed := lerpf(AUTO_SCROLL_MIN_SPEED, AUTO_SCROLL_MAX_SPEED, strength)
	_managed_horizontal_scroll += signf(overflow) * speed * delta
	var max_scroll := maxf(scroll_bar.min_value, scroll_bar.max_value - scroll_bar.page)
	_managed_horizontal_scroll = clampf(
		_managed_horizontal_scroll, scroll_bar.min_value, max_scroll
	)
	scroll_bar.value = _managed_horizontal_scroll


func _update_vertical_scroll(screen_position: Vector2, delta: float) -> void:
	var scroll := _timeline_scroll()
	if not is_instance_valid(scroll):
		return
	var visible_rect := _vertical_visible_rect()
	var overflow := 0.0
	if screen_position.y < visible_rect.position.y:
		overflow = screen_position.y - visible_rect.position.y
	elif screen_position.y > visible_rect.end.y:
		overflow = screen_position.y - visible_rect.end.y
	if is_zero_approx(overflow):
		scroll.scroll_vertical = int(round(_managed_vertical_scroll))
		return
	var strength := clampf(absf(overflow) / AUTO_SCROLL_RAMP_PX, 0.0, 1.0)
	var speed := lerpf(AUTO_SCROLL_MIN_SPEED, AUTO_SCROLL_MAX_SPEED, strength)
	_managed_vertical_scroll += signf(overflow) * speed * delta
	var scroll_bar := scroll.get_v_scroll_bar()
	var max_scroll := maxf(0.0, scroll_bar.max_value - scroll_bar.page)
	_managed_vertical_scroll = clampf(_managed_vertical_scroll, 0.0, max_scroll)
	scroll.scroll_vertical = int(round(_managed_vertical_scroll))


func _hold_managed_scroll_inside_visible_area(screen_position: Vector2) -> void:
	var horizontal_rect := _horizontal_visible_rect()
	var frame_scroll_bar := _frame_scroll_bar()
	if is_instance_valid(frame_scroll_bar) and horizontal_rect.has_point(screen_position):
		# Native _can_drop_data() calls ensure_control_visible(); touch reorder owns scroll now.
		frame_scroll_bar.value = _managed_horizontal_scroll
	if _reorder_kind != TouchTargetKind.CEL:
		return
	var vertical_rect := _vertical_visible_rect()
	var timeline_scroll := _timeline_scroll()
	if is_instance_valid(timeline_scroll) and vertical_rect.has_point(screen_position):
		timeline_scroll.scroll_vertical = int(round(_managed_vertical_scroll))


func _horizontal_visible_rect() -> Rect2:
	if not is_instance_valid(_timeline):
		return Rect2()
	var body := _timeline.get("frame_scroll_container") as Control
	var frame_hbox := _timeline.get("frame_hbox") as HBoxContainer
	var body_rect := Rect2()
	var header_rect := Rect2()
	if is_instance_valid(body):
		body_rect = body.get_global_rect()
	if is_instance_valid(frame_hbox):
		var header_margin := frame_hbox.get_parent() as Control
		if is_instance_valid(header_margin):
			var header_container := header_margin.get_parent() as Control
			if is_instance_valid(header_container):
				header_rect = header_container.get_global_rect()
	if body_rect.size == Vector2.ZERO:
		return header_rect
	if header_rect.size == Vector2.ZERO:
		return body_rect
	return body_rect.merge(header_rect)


func _vertical_visible_rect() -> Rect2:
	var scroll := _timeline_scroll()
	if not is_instance_valid(scroll):
		return Rect2()
	return scroll.get_global_rect()


func _frame_scroll_bar() -> HScrollBar:
	if not is_instance_valid(_timeline):
		return null
	return _timeline.get("frame_scroll_bar") as HScrollBar


func _timeline_scroll() -> ScrollContainer:
	if not is_instance_valid(_timeline):
		return null
	return _timeline.get("timeline_scroll") as ScrollContainer


func _create_reorder_preview(source: Control) -> void:
	_clear_reorder_preview()
	var preview := Button.new()
	preview.mouse_filter = Control.MOUSE_FILTER_IGNORE
	preview.size = source.size
	preview.custom_minimum_size = source.size
	preview.theme = Global.control.theme
	preview.modulate = Color(1.0, 1.0, 1.0, PREVIEW_OPACITY)
	preview.z_index = 4096
	if _reorder_kind == TouchTargetKind.FRAME:
		preview.text = str(source.get("text"))
	elif _reorder_kind == TouchTargetKind.CEL:
		var source_texture := source.get_node_or_null("CelTexture") as TextureRect
		if is_instance_valid(source_texture):
			var texture_rect := TextureRect.new()
			texture_rect.mouse_filter = Control.MOUSE_FILTER_IGNORE
			texture_rect.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
			texture_rect.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
			texture_rect.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_CENTERED
			texture_rect.texture = source_texture.texture
			preview.add_child(texture_rect)
		var count: int = 1
		if _reorder_data.size() >= 2:
			count = int(_reorder_data[1].size())
		if count > 1:
			preview.text = "×%d" % count
	get_tree().root.add_child(preview)
	_reorder_preview = preview


func _update_preview_position(screen_position: Vector2) -> void:
	if not is_instance_valid(_reorder_preview) or not is_instance_valid(_reorder_source):
		return
	_reorder_preview.global_position = screen_position - _reorder_source.size * 0.5


func _create_source_outline(source: Control) -> void:
	_clear_source_outline()
	var outline := Control.new()
	outline.mouse_filter = Control.MOUSE_FILTER_IGNORE
	outline.z_index = 64
	source.add_child(outline)
	outline.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	outline.draw.connect(_draw_source_outline.bind(outline))
	outline.queue_redraw()
	_source_outline = outline


func _draw_source_outline(outline: Control) -> void:
	var inset := SOURCE_OUTLINE_INSET_PX
	var top_left := Vector2(inset, inset)
	var top_right := Vector2(outline.size.x - inset, inset)
	var bottom_left := Vector2(inset, outline.size.y - inset)
	var bottom_right := Vector2(outline.size.x - inset, outline.size.y - inset)
	var edges := [
		[top_left, top_right],
		[top_right, bottom_right],
		[bottom_right, bottom_left],
		[bottom_left, top_left],
	]
	for edge in edges:
		outline.draw_dashed_line(
			edge[0], edge[1], Color(0.0, 0.0, 0.0, 0.85), 3.0, SOURCE_OUTLINE_DASH_PX
		)
		outline.draw_dashed_line(
			edge[0], edge[1], Color(1.0, 1.0, 1.0, 0.95), 1.0, SOURCE_OUTLINE_DASH_PX
		)


func _finish_reorder() -> void:
	_active_reorder_touch = -1
	_reorder_kind = TouchTargetKind.NONE
	_reorder_data.clear()
	_reorder_source = null
	_drop_target = null
	_drop_local_position = Vector2.ZERO
	set_process(not _touch_candidates.is_empty() or _tap_resolver.has_pending_single_tap())
	_clear_drop_highlight()
	_clear_reorder_preview()
	_clear_source_outline()


func _clear_drop_highlight() -> void:
	if is_instance_valid(_timeline):
		var drag_highlight := _timeline.get("drag_highlight") as Control
		if is_instance_valid(drag_highlight):
			drag_highlight.hide()


func _clear_reorder_preview() -> void:
	if is_instance_valid(_reorder_preview):
		_reorder_preview.queue_free()
	_reorder_preview = null


func _clear_source_outline() -> void:
	if is_instance_valid(_source_outline):
		_source_outline.queue_free()
	_source_outline = null


func _is_blocked_by_opacity_or_header(screen_position: Vector2) -> bool:
	if not is_instance_valid(_timeline):
		return false
	var slider := _timeline.get("opacity_slider") as ValueSlider
	if is_instance_valid(slider) and slider.is_visible_in_tree():
		if slider.state != ValueSlider.NORMAL:
			return true
		if slider.get_global_rect().grow(4.0).has_point(screen_position):
			return true
	var header := _timeline.get("layer_header_container") as Control
	if is_instance_valid(header) and header.is_visible_in_tree():
		if header.get_global_rect().has_point(screen_position):
			return true
	return false


func _find_touch_target(screen_position: Vector2) -> Dictionary:
	if not is_instance_valid(_timeline) or _is_blocked_by_opacity_or_header(screen_position):
		return {}
	var horizontal_clip := _horizontal_visible_rect()
	var frame_hbox := _timeline.get("frame_hbox") as HBoxContainer
	if is_instance_valid(frame_hbox):
		for child in frame_hbox.get_children():
			var frame_button := child as Control
			if not is_instance_valid(frame_button) or not frame_button.is_visible_in_tree():
				continue
			var frame_rect := frame_button.get_global_rect()
			if horizontal_clip.has_area():
				frame_rect = (
					frame_rect
					. intersection(
						Rect2(
							horizontal_clip.position.x,
							frame_rect.position.y,
							horizontal_clip.size.x,
							frame_rect.size.y,
						)
					)
				)
			if frame_rect.has_area() and frame_rect.has_point(screen_position):
				return {"kind": TouchTargetKind.FRAME, "control": frame_button}

	var cel_vbox := _timeline.get("cel_vbox") as VBoxContainer
	if is_instance_valid(cel_vbox):
		var vertical_clip := _vertical_visible_rect()
		for row in cel_vbox.get_children():
			var cel_row := row as Control
			if not is_instance_valid(cel_row) or not cel_row.is_visible_in_tree():
				continue
			for child in cel_row.get_children():
				var cel_button := child as Control
				if not is_instance_valid(cel_button) or not cel_button.is_visible_in_tree():
					continue
				var cel_rect := cel_button.get_global_rect()
				if vertical_clip.has_area():
					cel_rect = cel_rect.intersection(vertical_clip)
				if horizontal_clip.has_area():
					cel_rect = (
						cel_rect
						. intersection(
							Rect2(
								horizontal_clip.position.x,
								cel_rect.position.y,
								horizontal_clip.size.x,
								cel_rect.size.y,
							)
						)
					)
				if cel_rect.has_area() and cel_rect.has_point(screen_position):
					return {"kind": TouchTargetKind.CEL, "control": cel_button}
	return {}


func _apply_touch_selection(kind: int, target: Control) -> void:
	if _selection_mode == TouchSelectionMode.CEL:
		match kind:
			TouchTargetKind.CEL:
				_toggle_cel_in_multiselect(target)
			TouchTargetKind.FRAME:
				_toggle_swipe_frame_selection(target)
		return
	if _selection_mode == TouchSelectionMode.FRAME:
		match kind:
			TouchTargetKind.FRAME:
				_toggle_swipe_frame_selection(target)
			TouchTargetKind.CEL:
				_toggle_cel_in_multiselect(target)
		return
	match kind:
		TouchTargetKind.CEL:
			_select_cel_for_touch(target)
		TouchTargetKind.FRAME:
			_select_frame_for_touch(target)


func _select_cel_for_touch(cel_button: Control) -> void:
	var project: Project = Global.current_project
	var frame := int(cel_button.get("frame"))
	var layer := int(cel_button.get("layer"))
	_clear_swipe_frame_mode()
	project.selected_cels.clear()
	project.selected_cels.append([frame, layer])
	project.change_cel(frame, layer)


func _select_frame_for_touch(frame_button: Control) -> void:
	var project: Project = Global.current_project
	var frame := int(frame_button.get("frame"))
	_clear_swipe_frame_mode()
	project.selected_cels.clear()
	project.selected_cels.append([frame, project.current_layer])
	project.change_cel(frame, project.current_layer)


func _show_existing_context_menu(kind: int, target: Control, screen_position: Vector2) -> void:
	var popup := target.get_node_or_null("PopupMenu") as PopupMenu
	if not is_instance_valid(popup):
		return
	# A held, unselected item becomes the action target. Holding any already
	# selected item preserves the group, allowing multi-item context actions.
	var project: Project = Global.current_project
	var has_target := false
	if kind == TouchTargetKind.CEL:
		has_target = [int(target.get("frame")), int(target.get("layer"))] in project.selected_cels
	elif kind == TouchTargetKind.FRAME:
		for cel in project.selected_cels:
			if int(cel[0]) == int(target.get("frame")):
				has_target = true
				break
	if not has_target:
		_apply_touch_selection(kind, target)
	if kind == TouchTargetKind.FRAME:
		_prepare_frame_popup(popup, int(target.get("frame")))
	var select_id := CEL_MENU_SELECT if kind == TouchTargetKind.CEL else FRAME_MENU_SELECT
	var select_idx := popup.get_item_index(select_id)
	if select_idx >= 0:
		popup.set_item_hidden(select_idx, _selection_mode != TouchSelectionMode.NONE)
	popup.popup_on_parent(Rect2(screen_position, Vector2.ONE))


func _prepare_frame_popup(popup: PopupMenu, frame: int) -> void:
	var project: Project = Global.current_project
	var single_frame := project.frames.size() == 1
	popup.set_item_disabled(FRAME_MENU_REMOVE, single_frame)
	popup.set_item_disabled(FRAME_MENU_MOVE_LEFT, single_frame or frame <= 0)
	popup.set_item_disabled(
		FRAME_MENU_MOVE_RIGHT, single_frame or frame >= project.frames.size() - 1
	)
	var frame_count := {}
	for selected_cel in project.selected_cels:
		frame_count[int(selected_cel[0])] = true
	popup.set_item_disabled(FRAME_MENU_REVERSE, single_frame or frame_count.size() <= 1)


func _suppress_synthetic_mouse(control: Control) -> void:
	if not is_instance_valid(control):
		return
	if not control.has_meta(IOS_TOUCH_MOUSE_FILTER_META):
		control.set_meta(IOS_TOUCH_MOUSE_FILTER_META, control.mouse_filter)
		_suppressed_controls.append(control)
	control.mouse_filter = Control.MOUSE_FILTER_IGNORE
	control.release_focus()


func _reset_tap_resolver() -> void:
	_tap_resolver.reset()
	_pending_tap_targets.clear()


func _make_target_key(kind: int, target: Control) -> String:
	if not is_instance_valid(target):
		return ""
	if kind == TouchTargetKind.FRAME:
		return "frame:%d" % int(target.get("frame"))
	if kind == TouchTargetKind.CEL:
		return "cel:%d:%d" % [int(target.get("frame")), int(target.get("layer"))]
	return ""


func _is_target_selected(kind: int, target: Control) -> bool:
	var project: Project = Global.current_project
	if not is_instance_valid(project) or not is_instance_valid(target):
		return false
	if kind == TouchTargetKind.CEL:
		return [int(target.get("frame")), int(target.get("layer"))] in project.selected_cels
	if kind == TouchTargetKind.FRAME:
		var target_frame := int(target.get("frame"))
		for cel in project.selected_cels:
			if int(cel[0]) == target_frame:
				return true
	return false


func _should_defer_touch_single_tap(kind: int, target: Control) -> bool:
	if not _is_target_selected(kind, target):
		return false
	if _selection_mode != TouchSelectionMode.NONE:
		return true
	var project: Project = Global.current_project
	if not is_instance_valid(project):
		return false
	return project.selected_cels.size() > 1


func _consume_tap_actions(actions: Array[Dictionary]) -> void:
	for action: Dictionary in actions:
		var key := str(action.get("path", ""))
		var info: Dictionary = _pending_tap_targets.get(key, {})
		var target := info.get("target") as Control
		var kind := int(info.get("kind", TouchTargetKind.NONE))
		var pos: Vector2 = action.get("position", Vector2.ZERO)
		if not is_instance_valid(target) or kind == TouchTargetKind.NONE:
			_pending_tap_targets.erase(key)
			continue
		match int(action.get("kind", -1)):
			GESTURE_RESOLVER.ActionKind.SINGLE_TAP:
				_pending_tap_targets.erase(key)
				_apply_touch_selection(kind, target)
			GESTURE_RESOLVER.ActionKind.DOUBLE_TAP:
				_reset_tap_resolver()
				_show_existing_context_menu(kind, target, pos)


func _restore_pointer_timeline_ui() -> void:
	if not _touch_candidates.is_empty() or _active_reorder_touch >= 0:
		return
	_force_restore_pointer_timeline_ui()


func _force_restore_pointer_timeline_ui() -> void:
	_touch_candidates.clear()
	_reset_tap_resolver()
	_finish_reorder()
	for control in _suppressed_controls:
		if not is_instance_valid(control):
			continue
		if control.has_meta(IOS_TOUCH_MOUSE_FILTER_META):
			control.mouse_filter = int(control.get_meta(IOS_TOUCH_MOUSE_FILTER_META))
			control.remove_meta(IOS_TOUCH_MOUSE_FILTER_META)
	_suppressed_controls.clear()


func _on_project_about_to_switch() -> void:
	_selection_mode = TouchSelectionMode.NONE
	_sync_cancel_button_visibility()
	_clear_swipe_frame_mode()
	_reset_tap_resolver()
	_force_restore_pointer_timeline_ui()


func _is_ready_for_touch() -> bool:
	return OS.get_name() == "iOS" and is_instance_valid(_timeline)
