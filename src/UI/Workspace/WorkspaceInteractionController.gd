class_name WorkspaceInteractionController
extends Node

const Builtins := preload("res://src/UI/Workspace/WorkspaceBuiltinModules.gd")
const InputAdapter := preload("res://src/InputAdapter/CanvasInputAdapter.gd")

## Live P2-G interaction bridge for Workspace chrome.
##
## Mouse and touch users drag normal Workspace headers immediately. Touch capture
## starts on press at the Workspace level, before child controls can swallow motion.
## Collapse and resize targets live only inside Workspace chrome and never cover
## the central Canvas input surface.

const TOUCH_DIRECT_DRAG_DISTANCE := 4.0
const TIMELINE_HORIZONTAL_CANCEL_DISTANCE := 24.0
const TIMELINE_DIRECT_RESIZE_DISTANCE := 8.0
const TIMELINE_VERTICAL_INTENT_RATIO := 1.15
const TIMELINE_PENCIL_RESIZE_DISTANCE := 6.0
const TIMELINE_FINGER_RESIZE_DISTANCE := 10.0
const TIMELINE_FINGER_VERTICAL_INTENT_RATIO := 1.25
const TIMELINE_FINGER_PALM_REST_MAX_MSEC := 600
const TIMELINE_PENCIL_COOLDOWN_MSEC := 200
const TIMELINE_PALM_MAJOR_RADIUS_PT := 38.0

var manager: WorkspaceModuleManager
var surface: WorkspaceSurface
var dock_host: WorkspaceDockHost
var editor_migration: WorkspaceEditorMigration

var _bound_modules: Dictionary = {}

var _drag_module_id: StringName = &""
var _drag_touch_index := -1

var _resize_module_id: StringName = &""
var _resize_touch_index := -1
var _resize_start_pointer := Vector2.ZERO
var _resize_start_rect := Rect2()
var _resize_start_size := Vector2.ZERO
var _resize_edges := WorkspaceModule.ResizeEdge.NONE
var _resize_is_docked := false
var _resize_timeline_mode := -1
var _resize_timeline_project: Project
var _resize_transient_store: WorkspaceLayoutStore
var _drag_transient_store: WorkspaceLayoutStore

var _pending_touch_module_id: StringName = &""
var _pending_touch_index := -1
var _pending_touch_start_pointer := Vector2.ZERO
var _pending_touch_can_drag := false
var _pending_touch_is_pencil := false
var _pending_touch_started_msec := 0
var _active_touch_indices: Dictionary = {}
var _timeline_touch_blocked := false


func setup(
	module_manager: WorkspaceModuleManager,
	workspace_surface: WorkspaceSurface,
	workspace_migration: WorkspaceEditorMigration = null
) -> bool:
	if module_manager == null or workspace_surface == null or manager != null:
		return false
	if workspace_surface.manager != module_manager or workspace_surface.dock_host == null:
		return false
	manager = module_manager
	surface = workspace_surface
	dock_host = surface.dock_host
	editor_migration = workspace_migration
	manager.module_created.connect(_on_module_created)
	for module_id in manager.get_registered_ids():
		var module := manager.get_instance(module_id)
		if module != null:
			_bind_module(module_id, module)
	return true


static func is_touch_canceled(event: InputEventScreenTouch) -> bool:
	return event.canceled or (not event.pressed and event.position == Vector2(-1, -1))


func _input(event: InputEvent) -> void:
	# Workspace resize/drag is captured in _input before Control._gui_input.
	# Ignore pointers on the floating numeric color panel, so slider drags
	# cannot also resize, drag, or activate the Animation Timeline underneath.
	if _is_emulated_pointer_event(event):
		return
	if event is InputEventScreenTouch:
		if _track_touch_and_cancel_unsafe_timeline(event as InputEventScreenTouch):
			return
	if _event_over_color_options_popup(event) and not _has_captured_interaction():
		return
	if not _has_captured_interaction() and event is InputEventMouseButton:
		var pressed_button := event as InputEventMouseButton
		if pressed_button.button_index == MOUSE_BUTTON_LEFT and pressed_button.pressed:
			if pressed_button.double_click and _try_reset_timeline_grip_at(pressed_button.position):
				return
			if _try_capture_timeline_grip_mouse(pressed_button):
				return
			if _try_capture_workspace_resize_at(pressed_button.position, -1):
				return
	if not _has_captured_interaction() and event is InputEventScreenTouch:
		var touch := event as InputEventScreenTouch
		if touch.pressed and not is_touch_canceled(touch):
			if touch.double_tap and not _timeline_touch_blocked:
				if _try_reset_timeline_grip_at(touch.position):
					return
			if _try_capture_workspace_resize(touch):
				return
			if _try_capture_timeline_header_resize(touch):
				return
			if _try_capture_workspace_header_drag(touch):
				return
	if not _has_captured_interaction():
		return
	if event is InputEventMouseMotion:
		var motion := event as InputEventMouseMotion
		var pointer := _viewport_point_to_host(motion.position)
		if _resize_module_id != &"" and _resize_touch_index == -1:
			_update_resize(pointer)
			get_viewport().set_input_as_handled()
		elif _drag_module_id != &"" and _drag_touch_index == -1:
			surface.update_module_drag(pointer)
			get_viewport().set_input_as_handled()
		return
	if event is InputEventMouseButton:
		var button := event as InputEventMouseButton
		if button.button_index == MOUSE_BUTTON_LEFT and not button.pressed:
			var pointer := _viewport_point_to_host(button.position)
			if _resize_module_id != &"" and _resize_touch_index == -1:
				_update_resize(pointer)
				_finish_resize()
				get_viewport().set_input_as_handled()
			elif _drag_module_id != &"" and _drag_touch_index == -1:
				surface.update_module_drag(pointer)
				surface.commit_module_drag()
				_clear_drag()
				get_viewport().set_input_as_handled()
		return
	if event is InputEventScreenDrag:
		_handle_captured_screen_drag(event as InputEventScreenDrag)
		return
	if event is InputEventScreenTouch:
		var touch := event as InputEventScreenTouch
		if not touch.pressed or is_touch_canceled(touch):
			_handle_captured_screen_release(touch)


func _event_over_color_options_popup(event: InputEvent) -> bool:
	if not (
		event is InputEventScreenTouch
		or event is InputEventScreenDrag
		or event is InputEventMouseButton
		or event is InputEventMouseMotion
	):
		return false
	for group_name in [
		&"phosprite_color_options_popup",
		&"phosprite_ui3_palette_popup",
		&"phosprite_ui4_split_handles",
	]:
		for node in get_tree().get_nodes_in_group(group_name):
			var popup := node as Control
			if popup != null and popup.is_visible_in_tree():
				var event_pos: Vector2 = event.get("position")
				var local_pos: Vector2 = (
					popup.get_global_transform_with_canvas().affine_inverse() * event_pos
				)
				if Rect2(Vector2.ZERO, popup.size).has_point(local_pos):
					return true
	return false


func _is_emulated_pointer_event(event: InputEvent) -> bool:
	if event.device != InputEvent.DEVICE_ID_EMULATION:
		return false
	return (
		event is InputEventMouseButton
		or event is InputEventMouseMotion
		or event is InputEventScreenTouch
		or event is InputEventScreenDrag
	)


func _has_captured_interaction() -> bool:
	return _drag_module_id != &"" or _resize_module_id != &"" or _pending_touch_module_id != &""


func _track_touch_and_cancel_unsafe_timeline(event: InputEventScreenTouch) -> bool:
	var touch_canceled := is_touch_canceled(event)
	var native_all_cleared := bool(event.get_meta(InputAdapter.NATIVE_ALL_CLEARED_META, false))
	var all_touches_cleared := (
		native_all_cleared or (not event.pressed and event.position == Vector2(-1, -1))
	)
	if event.pressed and not touch_canceled:
		_active_touch_indices[event.index] = true
	elif all_touches_cleared:
		_active_touch_indices.clear()
	else:
		_active_touch_indices.erase(event.index)
	var timeline_touch_active := (
		(_resize_module_id == Builtins.TIMELINE_ID and _resize_touch_index >= 0)
		or _pending_touch_module_id == Builtins.TIMELINE_ID
	)
	var canceled_active_touch := (
		touch_canceled
		and (
			(all_touches_cleared and timeline_touch_active)
			or (_resize_module_id == Builtins.TIMELINE_ID and _resize_touch_index == event.index)
			or (
				_pending_touch_module_id == Builtins.TIMELINE_ID
				and _pending_touch_index == event.index
			)
		)
	)
	if canceled_active_touch or (_active_touch_indices.size() > 1 and timeline_touch_active):
		_cancel_timeline_touch_resize()
		_timeline_touch_blocked = not _active_touch_indices.is_empty()
		if get_viewport() != null:
			get_viewport().set_input_as_handled()
		return true
	if _active_touch_indices.is_empty():
		_timeline_touch_blocked = false
	return false


func _cancel_timeline_touch_resize() -> void:
	if _pending_touch_module_id == Builtins.TIMELINE_ID:
		_clear_pending_touch()
	if _resize_module_id == Builtins.TIMELINE_ID and _resize_touch_index >= 0:
		if _resize_is_docked and dock_host != null:
			dock_host.set_module_size(Builtins.TIMELINE_ID, _resize_start_size)
		_clear_resize_state()


func _cancel_captured_touch_interaction(event: InputEventScreenTouch) -> void:
	var all_touches_cleared := (
		bool(event.get_meta(InputAdapter.NATIVE_ALL_CLEARED_META, false))
		or (not event.pressed and event.position == Vector2(-1, -1))
	)
	if (
		_resize_module_id != &""
		and _resize_touch_index >= 0
		and (all_touches_cleared or _resize_touch_index == event.index)
	):
		if _resize_is_docked and dock_host != null:
			dock_host.set_module_size(_resize_module_id, _resize_start_size)
		elif surface != null and _resize_start_rect.has_area():
			surface.set_floating_rect(_resize_module_id, _resize_start_rect)
		_clear_resize_state()
		if get_viewport() != null:
			get_viewport().set_input_as_handled()
		return
	if (
		_drag_module_id != &""
		and _drag_touch_index >= 0
		and (all_touches_cleared or _drag_touch_index == event.index)
	):
		if surface != null:
			surface.cancel_module_drag()
		var store := _drag_transient_store
		_drag_transient_store = null
		_drag_module_id = &""
		_drag_touch_index = -1
		if is_instance_valid(store):
			store.end_transient_update()
		if get_viewport() != null:
			get_viewport().set_input_as_handled()
		return
	if (
		_pending_touch_module_id != &""
		and _pending_touch_index >= 0
		and (all_touches_cleared or _pending_touch_index == event.index)
	):
		var was_timeline_resize_candidate := _pending_touch_module_id == Builtins.TIMELINE_ID
		_clear_pending_touch()
		if not was_timeline_resize_candidate and get_viewport() != null:
			get_viewport().set_input_as_handled()


static func touch_direct_drag_intent(delta: Vector2) -> bool:
	return delta.length() >= TOUCH_DIRECT_DRAG_DISTANCE


static func timeline_header_resize_intent(delta: Vector2) -> bool:
	var vertical := absf(delta.y)
	var horizontal := absf(delta.x)
	return (
		vertical >= TIMELINE_DIRECT_RESIZE_DISTANCE
		and vertical >= horizontal * TIMELINE_VERTICAL_INTENT_RATIO
	)


static func timeline_touch_allowed_for_resize(
	pointer_kind: int, major_radius: float, pencil_active_or_cooldown: bool
) -> bool:
	if pointer_kind == InputAdapter.PointerKind.PENCIL:
		return true
	if pencil_active_or_cooldown:
		return false
	if major_radius > TIMELINE_PALM_MAJOR_RADIUS_PT:
		return false
	return true


static func timeline_header_resize_intent_for_pointer(
	delta: Vector2, is_pencil: bool, elapsed_msec: int
) -> bool:
	var vertical := absf(delta.y)
	var horizontal := absf(delta.x)
	if is_pencil:
		return (
			vertical >= TIMELINE_PENCIL_RESIZE_DISTANCE
			and vertical >= horizontal * TIMELINE_VERTICAL_INTENT_RATIO
		)
	if elapsed_msec > TIMELINE_FINGER_PALM_REST_MAX_MSEC:
		return false
	return (
		vertical >= TIMELINE_FINGER_RESIZE_DISTANCE
		and vertical >= horizontal * TIMELINE_FINGER_VERTICAL_INTENT_RATIO
	)


func _try_capture_workspace_resize(event: InputEventScreenTouch) -> bool:
	return _try_capture_workspace_resize_at(event.position, event.index)


func _try_capture_workspace_resize_at(viewport_point: Vector2, touch_index: int) -> bool:
	var hit := _top_workspace_module_at(viewport_point, true)
	if hit.is_empty():
		return false
	var module_id := hit.get("module_id", &"") as StringName
	if module_id == Builtins.TIMELINE_ID:
		return false
	var module := hit.get("module") as WorkspaceModule
	var local_point := hit.get("local_point", Vector2.ZERO) as Vector2
	if module == null:
		return false
	var resize_edges := module.get_resize_edges(local_point)
	if resize_edges == WorkspaceModule.ResizeEdge.NONE:
		resize_edges = surface.get_docked_resize_edges(module_id, local_point)
	if resize_edges == WorkspaceModule.ResizeEdge.NONE:
		return false
	_raise_floating_module(module_id, module)
	if not _begin_resize(
		module_id,
		_viewport_point_to_host(viewport_point),
		touch_index,
		resize_edges,
	):
		return false
	get_viewport().set_input_as_handled()
	return true


func _try_capture_workspace_header_drag(event: InputEventScreenTouch) -> bool:
	var hit := _top_workspace_module_at(event.position)
	if hit.is_empty():
		return false
	var module_id := hit.get("module_id", &"") as StringName
	var module := hit.get("module") as WorkspaceModule
	var local_point := hit.get("local_point", Vector2.ZERO) as Vector2
	if module == null or not module.is_header_drag_point(local_point):
		return false
	_raise_floating_module(module_id, module)
	if not _begin_drag(module_id, _viewport_point_to_host(event.position), event.index):
		return false
	get_viewport().set_input_as_handled()
	return true


func _top_workspace_module_at(
	viewport_point: Vector2, include_resize_margin := false
) -> Dictionary:
	if manager == null or surface == null:
		return {}
	var best: Dictionary = {}
	var best_layer := -1
	var best_index := -1
	for module_id in manager.get_registered_ids():
		var module := manager.get_instance(module_id)
		if module == null or not module.is_visible_in_tree():
			continue
		var placement := surface.get_module_placement(module_id)
		if placement == WorkspaceSurface.Placement.NONE:
			continue
		var local_point := (
			module.get_global_transform_with_canvas().affine_inverse() * viewport_point
		)
		if not module.get_visual_rect().has_point(local_point):
			if (
				not include_resize_margin
				or module.get_resize_edges(local_point) == WorkspaceModule.ResizeEdge.NONE
			):
				continue
		var layer_priority := 1
		if (
			placement == WorkspaceSurface.Placement.FLOATING
			or (
				placement == WorkspaceSurface.Placement.COLLAPSED
				and module.get_parent() == surface.get_floating_layer()
			)
		):
			layer_priority = 2
		var tree_index := module.get_index()
		if layer_priority < best_layer:
			continue
		if layer_priority == best_layer and tree_index <= best_index:
			continue
		best_layer = layer_priority
		best_index = tree_index
		best = {
			"module_id": module_id,
			"module": module,
			"local_point": local_point,
		}
	return best


func _timeline_grip_at(viewport_point: Vector2) -> bool:
	if manager == null or surface == null or dock_host == null:
		return false
	if surface.get_module_placement(Builtins.TIMELINE_ID) != WorkspaceSurface.Placement.DOCKED:
		return false
	var module := manager.get_instance(Builtins.TIMELINE_ID)
	if module == null or not module.is_visible_in_tree():
		return false
	var local := module.get_global_transform_with_canvas().affine_inverse() * viewport_point
	return module.is_timeline_header_resize_point(local)


func _reset_timeline_height_to_default() -> bool:
	if dock_host == null or dock_host.layout == null:
		return false
	var requested := dock_host.layout.get_module_size(Builtins.TIMELINE_ID)
	if requested == Vector2.ZERO:
		return false
	var mode := AnimationTimeline.TimelineMode.ANIMATION
	var timeline := Global.animation_timeline as AnimationTimeline
	if timeline != null:
		mode = timeline.get_timeline_mode()
	requested.y = (
		AnimationTimeline.DEFAULT_SINGLE_FRAME_WORKSPACE_HEIGHT
		if mode == AnimationTimeline.TimelineMode.SINGLE_FRAME
		else AnimationTimeline.DEFAULT_ANIMATION_WORKSPACE_HEIGHT
	)
	if not dock_host.set_module_size(Builtins.TIMELINE_ID, requested):
		return false
	if timeline != null:
		timeline.store_workspace_height(
			dock_host.layout.get_module_size(Builtins.TIMELINE_ID).y, mode
		)
	return true


func _try_reset_timeline_grip_at(viewport_point: Vector2) -> bool:
	if not _timeline_grip_at(viewport_point):
		return false
	if not _reset_timeline_height_to_default():
		return false
	get_viewport().set_input_as_handled()
	return true


func _try_capture_timeline_grip_mouse(event: InputEventMouseButton) -> bool:
	if not _timeline_grip_at(event.position):
		return false
	if not _begin_resize(
		Builtins.TIMELINE_ID,
		_viewport_point_to_host(event.position),
		-1,
		WorkspaceModule.ResizeEdge.TOP,
	):
		return false
	get_viewport().set_input_as_handled()
	return true


func _try_capture_timeline_header_resize(event: InputEventScreenTouch) -> bool:
	if OS.get_name() != "iOS" or _timeline_touch_blocked:
		return false
	if _active_touch_indices.size() != 1 or _has_captured_interaction():
		return false
	if not _timeline_grip_at(event.position):
		return false
	var now_msec := Time.get_ticks_msec()
	var pointer_info := InputAdapter.peek_touch_pointer_info(event.index)
	var pointer_kind := int(pointer_info.get("kind", InputAdapter.PointerKind.DIRECT))
	var major_radius := float(pointer_info.get("major_radius", 0.0))
	var pencil_busy := InputAdapter.is_in_pencil_cooldown(now_msec, TIMELINE_PENCIL_COOLDOWN_MSEC)
	if not timeline_touch_allowed_for_resize(pointer_kind, major_radius, pencil_busy):
		return false
	_pending_touch_module_id = Builtins.TIMELINE_ID
	_pending_touch_index = event.index
	_pending_touch_start_pointer = _viewport_point_to_host(event.position)
	_pending_touch_can_drag = false
	_pending_touch_is_pencil = pointer_kind == InputAdapter.PointerKind.PENCIL
	_pending_touch_started_msec = now_msec
	get_viewport().set_input_as_handled()
	return true


func _handle_captured_screen_drag(event: InputEventScreenDrag) -> void:
	if _timeline_touch_blocked:
		return
	var pointer := _viewport_point_to_host(event.position)
	if _resize_module_id != &"" and _resize_touch_index == event.index:
		_update_resize(pointer)
		get_viewport().set_input_as_handled()
		return
	if _drag_module_id != &"" and _drag_touch_index == event.index:
		surface.update_module_drag(pointer)
		get_viewport().set_input_as_handled()
		return
	if _pending_touch_module_id == &"" or _pending_touch_index != event.index:
		return

	var delta := pointer - _pending_touch_start_pointer
	if _pending_touch_module_id == Builtins.TIMELINE_ID:
		var elapsed_msec := maxi(0, Time.get_ticks_msec() - _pending_touch_started_msec)
		if (
			not _pending_touch_is_pencil
			and InputAdapter.is_in_pencil_cooldown(
				Time.get_ticks_msec(), TIMELINE_PENCIL_COOLDOWN_MSEC
			)
		):
			_clear_pending_touch()
			return
		if not _pending_touch_is_pencil and elapsed_msec > TIMELINE_FINGER_PALM_REST_MAX_MSEC:
			_clear_pending_touch()
			return
		if timeline_header_resize_intent_for_pointer(delta, _pending_touch_is_pencil, elapsed_msec):
			var module_id := _pending_touch_module_id
			var touch_index := _pending_touch_index
			_clear_pending_touch()
			_begin_resize(module_id, pointer, touch_index, WorkspaceModule.ResizeEdge.TOP)
			get_viewport().set_input_as_handled()
			return
		if absf(delta.x) > TIMELINE_HORIZONTAL_CANCEL_DISTANCE and absf(delta.x) > absf(delta.y):
			_clear_pending_touch()
		else:
			get_viewport().set_input_as_handled()
		return
	if not touch_direct_drag_intent(delta):
		get_viewport().set_input_as_handled()
		return

	var module_id := _pending_touch_module_id
	var start_pointer := _pending_touch_start_pointer
	var touch_index := _pending_touch_index
	var can_drag := _pending_touch_can_drag
	_clear_pending_touch()
	if can_drag and _begin_drag(module_id, start_pointer, touch_index):
		surface.update_module_drag(pointer)
	get_viewport().set_input_as_handled()


func _handle_captured_screen_release(event: InputEventScreenTouch) -> void:
	if is_touch_canceled(event):
		_cancel_captured_touch_interaction(event)
		return
	var pointer := _viewport_point_to_host(event.position)
	if _resize_module_id != &"" and _resize_touch_index == event.index:
		_update_resize(pointer)
		_finish_resize()
		get_viewport().set_input_as_handled()
		return
	if _drag_module_id != &"" and _drag_touch_index == event.index:
		surface.update_module_drag(pointer)
		surface.commit_module_drag()
		_clear_drag()
		get_viewport().set_input_as_handled()
		return
	if _pending_touch_module_id != &"" and _pending_touch_index == event.index:
		var was_timeline_resize_candidate := _pending_touch_module_id == Builtins.TIMELINE_ID
		_clear_pending_touch()
		if not was_timeline_resize_candidate:
			get_viewport().set_input_as_handled()


func _on_module_created(module_id: StringName, module: WorkspaceModule) -> void:
	_bind_module(module_id, module)


func _bind_module(module_id: StringName, module: WorkspaceModule) -> void:
	if module == null or _bound_modules.has(module_id):
		return
	module.mouse_filter = Control.MOUSE_FILTER_STOP
	var callable := _on_module_gui_input.bind(module_id, module)
	if not module.gui_input.is_connected(callable):
		module.gui_input.connect(callable)
	_bound_modules[module_id] = true


func _on_module_gui_input(
	event: InputEvent, module_id: StringName, module: WorkspaceModule
) -> void:
	if _is_emulated_pointer_event(event):
		return
	if event is InputEventMouseButton:
		_handle_mouse_button(event as InputEventMouseButton, module_id, module)
	elif event is InputEventScreenTouch:
		_handle_screen_touch(event as InputEventScreenTouch, module_id, module)


func _handle_mouse_button(
	event: InputEventMouseButton, module_id: StringName, module: WorkspaceModule
) -> void:
	if event.button_index != MOUSE_BUTTON_LEFT or not event.pressed:
		return
	var pointer := _module_point_to_host(module, event.position)
	_raise_floating_module(module_id, module)
	if module.is_collapse_point(event.position):
		_toggle_module_collapse(module_id)
		module.accept_event()
		return
	if module.is_float_point(event.position):
		if surface.float_from_dock(module_id):
			module.accept_event()
		return
	var resize_edges := WorkspaceModule.ResizeEdge.NONE
	if module_id != Builtins.TIMELINE_ID:
		resize_edges = module.get_resize_edges(event.position)
		if resize_edges == WorkspaceModule.ResizeEdge.NONE:
			resize_edges = surface.get_docked_resize_edges(module_id, event.position)
	if resize_edges != WorkspaceModule.ResizeEdge.NONE:
		if _begin_resize(module_id, pointer, -1, resize_edges):
			module.accept_event()
		return
	if module.is_header_drag_point(event.position):
		if _begin_drag(module_id, pointer, -1):
			module.accept_event()


func _handle_screen_touch(
	event: InputEventScreenTouch, module_id: StringName, module: WorkspaceModule
) -> void:
	if not event.pressed or is_touch_canceled(event):
		return
	var pointer := _module_point_to_host(module, event.position)
	_raise_floating_module(module_id, module)
	if module.is_collapse_point(event.position):
		_toggle_module_collapse(module_id)
		module.accept_event()
		return
	if module.is_float_point(event.position):
		if surface.float_from_dock(module_id):
			module.accept_event()
		return
	var resize_edges := WorkspaceModule.ResizeEdge.NONE
	if module_id != Builtins.TIMELINE_ID:
		resize_edges = module.get_resize_edges(event.position)
		if resize_edges == WorkspaceModule.ResizeEdge.NONE:
			resize_edges = surface.get_docked_resize_edges(module_id, event.position)
	if resize_edges != WorkspaceModule.ResizeEdge.NONE:
		if _begin_resize(module_id, pointer, event.index, resize_edges):
			module.accept_event()
		return
	if module.is_header_drag_point(event.position):
		if _begin_drag(module_id, pointer, event.index):
			module.accept_event()


func _resolve_layout_store() -> WorkspaceLayoutStore:
	if is_instance_valid(editor_migration) and is_instance_valid(editor_migration.layout_store):
		return editor_migration.layout_store
	return null


func _begin_drag(module_id: StringName, pointer: Vector2, touch_index: int) -> bool:
	if _drag_module_id != &"" or _resize_module_id != &"":
		return false
	var module := manager.get_instance(module_id) if manager != null else null
	if module != null and not module.is_position_adjustment_enabled():
		return false
	if not surface.begin_module_drag(module_id, pointer):
		return false
	_drag_module_id = module_id
	_drag_touch_index = touch_index
	_drag_transient_store = _resolve_layout_store()
	if _drag_transient_store != null:
		_drag_transient_store.begin_transient_update()
	return true


func _clear_drag() -> void:
	var store := _drag_transient_store
	_drag_transient_store = null
	_drag_module_id = &""
	_drag_touch_index = -1
	if is_instance_valid(store):
		store.end_transient_update()
		store.save_current_layout()


func _begin_resize(
	module_id: StringName, pointer: Vector2, touch_index: int, resize_edges: int
) -> bool:
	if _resize_module_id != &"" or _drag_module_id != &"":
		return false
	if resize_edges == WorkspaceModule.ResizeEdge.NONE:
		return false
	var placement := surface.get_module_placement(module_id)
	if (
		placement != WorkspaceSurface.Placement.FLOATING
		and placement != WorkspaceSurface.Placement.DOCKED
	):
		return false
	_resize_module_id = module_id
	_resize_touch_index = touch_index
	_resize_start_pointer = pointer
	_resize_edges = resize_edges
	_resize_is_docked = placement == WorkspaceSurface.Placement.DOCKED
	_resize_timeline_mode = -1
	_resize_timeline_project = null
	_resize_transient_store = _resolve_layout_store()
	if _resize_transient_store != null:
		_resize_transient_store.begin_transient_update()
	if module_id == Builtins.TIMELINE_ID and is_instance_valid(Global.animation_timeline):
		_resize_timeline_mode = Global.animation_timeline.get_timeline_mode()
		_resize_timeline_project = Global.current_project
	if _resize_is_docked:
		_resize_start_size = dock_host.layout.get_module_size(module_id)
		return _resize_start_size != Vector2.ZERO
	var module := manager.get_instance(module_id) if manager != null else null
	var rect := surface.get_floating_rect(module_id)
	if module != null and module.size.x > 0.0 and module.size.y > 0.0:
		rect = Rect2(module.position, module.size)
	if not rect.has_area():
		_finish_resize()
		return false
	_resize_start_rect = rect
	return true


func _update_resize(pointer: Vector2) -> void:
	if _resize_module_id == &"":
		return
	var delta := pointer - _resize_start_pointer
	if _resize_is_docked:
		surface.resize_docked_module(_resize_module_id, _resize_start_size, delta, _resize_edges)
	else:
		surface.resize_floating_rect(_resize_module_id, _resize_start_rect, delta, _resize_edges)


func _finish_resize() -> void:
	if _resize_module_id == Builtins.TIMELINE_ID and is_instance_valid(Global.animation_timeline):
		var final_height := 0.0
		if _resize_is_docked:
			final_height = dock_host.layout.get_module_size(_resize_module_id).y
		else:
			final_height = surface.get_floating_rect(_resize_module_id).size.y
		if final_height > 0.0:
			var mode: int = (
				_resize_timeline_mode
				if _resize_timeline_mode >= 0
				else Global.animation_timeline.get_timeline_mode()
			)
			var project: Project = (
				_resize_timeline_project
				if is_instance_valid(_resize_timeline_project)
				else Global.current_project
			)
			Global.animation_timeline.store_workspace_height(final_height, mode, project)
	var store := _resize_transient_store
	_resize_transient_store = null
	_clear_resize_state()
	if is_instance_valid(store):
		store.end_transient_update()
		store.save_current_layout()


func _clear_resize_state() -> void:
	if is_instance_valid(_resize_transient_store):
		_resize_transient_store.end_transient_update()
	_resize_transient_store = null
	_resize_module_id = &""
	_resize_touch_index = -1
	_resize_start_pointer = Vector2.ZERO
	_resize_start_rect = Rect2()
	_resize_start_size = Vector2.ZERO
	_resize_edges = WorkspaceModule.ResizeEdge.NONE
	_resize_is_docked = false
	_resize_timeline_mode = -1
	_resize_timeline_project = null


func _clear_pending_touch() -> void:
	_pending_touch_module_id = &""
	_pending_touch_index = -1
	_pending_touch_start_pointer = Vector2.ZERO
	_pending_touch_can_drag = false
	_pending_touch_is_pencil = false
	_pending_touch_started_msec = 0


func _module_point_to_host(module: WorkspaceModule, local_point: Vector2) -> Vector2:
	var viewport_point := module.get_global_transform_with_canvas() * local_point
	return _viewport_point_to_host(viewport_point)


func _viewport_point_to_host(viewport_point: Vector2) -> Vector2:
	return dock_host.get_global_transform_with_canvas().affine_inverse() * viewport_point


func _raise_floating_module(module_id: StringName, module: WorkspaceModule) -> void:
	if (
		surface.get_module_placement(module_id) != WorkspaceSurface.Placement.FLOATING
		and not surface.is_floating_collapsed(module_id)
	):
		return
	if module.get_parent() == surface.get_floating_layer():
		module.move_to_front()


func _toggle_module_collapse(module_id: StringName) -> bool:
	if surface.get_module_placement(module_id) == WorkspaceSurface.Placement.COLLAPSED:
		return surface.restore_module(module_id)
	if module_id == Builtins.REFERENCE_IMAGES_ID and is_instance_valid(editor_migration):
		return editor_migration.set_panel_visible(module_id, false)
	return surface.collapse_module(module_id)
