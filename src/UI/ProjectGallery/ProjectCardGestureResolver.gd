class_name ProjectCardGestureResolver
extends RefCounted

enum ActionKind { SINGLE_TAP, DOUBLE_TAP, LONG_PRESS }

const DOUBLE_TAP_WINDOW_MSEC := 280
const DOUBLE_TAP_SLOP_PX := 28.0
const LONG_PRESS_MSEC := 480

var double_tap_window_msec := DOUBLE_TAP_WINDOW_MSEC
var double_tap_slop_px := DOUBLE_TAP_SLOP_PX
var long_press_enabled := false
var long_press_msec := LONG_PRESS_MSEC
var flush_pending_on_other_target := true

var _pressed_path := ""
var _pressed_since_msec := -1
var _pressed_position := Vector2.ZERO
var _pressed_defer_single_tap := false
var _pressed_long_press_emitted := false

var _pending_single_path := ""
var _pending_single_msec := -1
var _pending_single_position := Vector2.ZERO

var _immediate_tap_path := ""
var _immediate_tap_msec := -1
var _immediate_tap_position := Vector2.ZERO


func pointer_down(
	path: String, position: Vector2, now_msec: int, defer_single_tap := false
) -> Array[Dictionary]:
	if path.is_empty():
		return []
	var actions := poll(now_msec)
	if not _pending_single_path.is_empty() and _pending_single_path != path:
		if flush_pending_on_other_target:
			actions.append(_action(ActionKind.SINGLE_TAP, _pending_single_path, _pending_single_position))
		_clear_pending_single()
	if _immediate_tap_path != path:
		_clear_immediate_tap()
	_clear_press()
	_pressed_path = path
	_pressed_since_msec = now_msec
	_pressed_position = position
	_pressed_defer_single_tap = defer_single_tap
	return actions


func pointer_up(path: String, position: Vector2, now_msec: int) -> Array[Dictionary]:
	var actions: Array[Dictionary] = []
	if (
		not _pending_single_path.is_empty()
		and now_msec - _pending_single_msec > double_tap_window_msec
	):
		actions.append(_action(ActionKind.SINGLE_TAP, _pending_single_path, _pending_single_position))
		_clear_pending_single()
	if (
		not _immediate_tap_path.is_empty()
		and now_msec - _immediate_tap_msec > double_tap_window_msec
	):
		_clear_immediate_tap()
	if path.is_empty() or path != _pressed_path:
		_clear_press()
		actions.append_array(poll(now_msec))
		return actions

	var should_defer := _pressed_defer_single_tap
	var long_press_emitted := _pressed_long_press_emitted
	var pressed_since := _pressed_since_msec
	_clear_press()

	if long_press_emitted:
		return actions
	if (
		long_press_enabled
		and pressed_since >= 0
		and now_msec - pressed_since >= long_press_msec
	):
		reset()
		actions.append(_action(ActionKind.LONG_PRESS, path, position))
		return actions

	if (
		not _pending_single_path.is_empty()
		and _pending_single_path == path
		and now_msec - _pending_single_msec <= double_tap_window_msec
		and position.distance_to(_pending_single_position) <= double_tap_slop_px
	):
		reset()
		actions.append(_action(ActionKind.DOUBLE_TAP, path, position))
		return actions

	if (
		not _immediate_tap_path.is_empty()
		and _immediate_tap_path == path
		and now_msec - _immediate_tap_msec <= double_tap_window_msec
		and position.distance_to(_immediate_tap_position) <= double_tap_slop_px
	):
		reset()
		actions.append(_action(ActionKind.DOUBLE_TAP, path, position))
		return actions

	if should_defer:
		_clear_immediate_tap()
		_pending_single_path = path
		_pending_single_msec = now_msec
		_pending_single_position = position
	else:
		_clear_pending_single()
		_immediate_tap_path = path
		_immediate_tap_msec = now_msec
		_immediate_tap_position = position
		actions.append(_action(ActionKind.SINGLE_TAP, path, position))
	return actions


func pointer_cancel(path := "") -> void:
	if path.is_empty():
		reset()
		return
	if path == _pressed_path:
		_clear_press()
	if path == _pending_single_path:
		_clear_pending_single()
	if path == _immediate_tap_path:
		_clear_immediate_tap()


func poll(now_msec: int) -> Array[Dictionary]:
	var actions: Array[Dictionary] = []
	if (
		long_press_enabled
		and not _pressed_path.is_empty()
		and not _pressed_long_press_emitted
		and _pressed_since_msec >= 0
		and now_msec - _pressed_since_msec >= long_press_msec
	):
		_pressed_long_press_emitted = true
		_clear_pending_single()
		_clear_immediate_tap()
		actions.append(_action(ActionKind.LONG_PRESS, _pressed_path, _pressed_position))
	if (
		not _pending_single_path.is_empty()
		and _pressed_path != _pending_single_path
		and now_msec - _pending_single_msec > double_tap_window_msec
	):
		actions.append(_action(ActionKind.SINGLE_TAP, _pending_single_path, _pending_single_position))
		_clear_pending_single()
	if (
		not _immediate_tap_path.is_empty()
		and now_msec - _immediate_tap_msec > double_tap_window_msec
	):
		_clear_immediate_tap()
	return actions


func has_pending_single_tap() -> bool:
	return not _pending_single_path.is_empty()


func reset() -> void:
	_clear_press()
	_clear_pending_single()
	_clear_immediate_tap()


func _action(kind: ActionKind, path: String, position: Vector2) -> Dictionary:
	return {"kind": kind, "path": path, "position": position}


func _clear_press() -> void:
	_pressed_path = ""
	_pressed_since_msec = -1
	_pressed_position = Vector2.ZERO
	_pressed_defer_single_tap = false
	_pressed_long_press_emitted = false


func _clear_pending_single() -> void:
	_pending_single_path = ""
	_pending_single_msec = -1
	_pending_single_position = Vector2.ZERO


func _clear_immediate_tap() -> void:
	_immediate_tap_path = ""
	_immediate_tap_msec = -1
	_immediate_tap_position = Vector2.ZERO
