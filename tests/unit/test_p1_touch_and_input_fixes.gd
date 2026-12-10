extends "res://tests/test_base.gd"

const NATIVE_HEADER := "res://ios/pointer_identity_src/phosprite_pointer_identity.h"
const NATIVE_SOURCE := "res://ios/pointer_identity_src/phosprite_pointer_identity.mm"


class TestableCanvasInputAdapter:
	extends CanvasInputAdapter

	func is_enabled() -> bool:
		return true


class FakeAdapterCanvas:
	extends Node2D

	var selection: Object = null
	var dispatched_events: Array[InputEvent] = []
	var dispatched_positions: Array[Vector2] = []
	var forward_to_tools := false
	var preview_active := false
	var textures_refreshed := 0

	func set_adapter_tool_preview_active(active: bool) -> void:
		preview_active = active

	func handle_adapter_tool_event(viewport_position: Vector2, event: InputEvent) -> void:
		dispatched_events.append(event)
		dispatched_positions.append(viewport_position)
		if TouchTransformHandleRouter.handle_event(self, viewport_position, event):
			return
		if forward_to_tools:
			var canvas_pos := (
				get_global_transform_with_canvas().affine_inverse() * viewport_position
			)
			Tools.handle_draw(Vector2i(canvas_pos.floor()), event)

	func update_selected_cels_textures(_project: Project = Global.current_project) -> void:
		textures_refreshed += 1


class SpyDrawTool:
	extends Node

	var cursor_text := ""
	var start_positions: Array[Vector2i] = []
	var move_positions: Array[Vector2i] = []
	var end_positions: Array[Vector2i] = []
	var cancel_count := 0

	func draw_start(pos: Vector2i) -> void:
		start_positions.append(pos)

	func draw_move(pos: Vector2i) -> void:
		move_positions.append(pos)

	func draw_end(pos: Vector2i) -> void:
		end_positions.append(pos)

	func cursor_move(_pos: Vector2i) -> void:
		pass

	func cancel_tool() -> void:
		cancel_count += 1


class RingFifoPointerBridge:
	extends RefCounted

	const CAPACITY := 8
	var queues: Dictionary = {}
	var canceled_ids: Dictionary = {}
	var all_cleared := false

	func enqueue_begin_info(touch_id: int, kind: int, contact_radius := 12.0) -> void:
		var q: Array = queues.get(touch_id, [])
		if q.size() >= CAPACITY:
			q.pop_front()
		q.append({"kind": kind, "major_radius": contact_radius})
		queues[touch_id] = q
		canceled_ids.erase(touch_id)

	func consume_begin_info(touch_id: int) -> Dictionary:
		var q: Array = queues.get(touch_id, [])
		if q.is_empty():
			return {}
		var info: Dictionary = q.pop_front()
		queues[touch_id] = q
		return info

	func peek_begin_info(touch_id: int) -> Dictionary:
		var q: Array = queues.get(touch_id, [])
		if q.is_empty():
			return {}
		return (q[0] as Dictionary).duplicate()

	func consume_canceled_touch(touch_id: int) -> bool:
		if not canceled_ids.has(touch_id):
			return false
		var flag := bool(canceled_ids[touch_id])
		canceled_ids.erase(touch_id)
		return flag

	func consume_all_touches_cleared() -> bool:
		var was_cleared := all_cleared
		all_cleared = false
		return was_cleared

	func clear_pending() -> void:
		queues.clear()
		canceled_ids.clear()
		all_cleared = false


class FakeCanvasCamera:
	extends CanvasCamera

	var checker_updates := 0

	func _ready() -> void:
		pass

	func _update_viewport_transform() -> void:
		pass

	func update_transparent_checker_offset() -> void:
		checker_updates += 1


class SpyProject:
	extends Project

	var undo_calls := 0
	var redo_calls := 0

	func commit_undo() -> void:
		if not can_undo:
			return
		undo_calls += 1
		undo_redo.undo()

	func commit_redo() -> void:
		if not can_undo:
			return
		redo_calls += 1
		undo_redo.redo()


class FakeSelectionHost:
	extends Node2D

	var transformation_handles: TransformationHandles = null
	var is_pasting := false

	func is_selection_menu_point(_pos: Vector2) -> bool:
		return false


class FakeTransformationHandles:
	extends TransformationHandles

	var begin_transform_calls := 0

	func _ready() -> void:
		pass

	func begin_transform(
		_image: Image = null,
		_project: Project = Global.current_project,
		_force_move_content := false,
		_force_move_selection_only := false
	) -> void:
		currently_transforming = true
		begin_transform_calls += 1


func _create_spy_project(canvas_size: Vector2i) -> SpyProject:
	var project := SpyProject.new([], "p1_touch_fixes", canvas_size, true)
	var frame := Frame.new()
	var layer := PixelLayer.new(project, "Layer 0")
	layer.index = 0
	project.layers.append(layer)
	var img := ImageExtended.create_custom(
		canvas_size.x, canvas_size.y, false, Image.FORMAT_RGBA8, false
	)
	frame.cels.append(PixelCel.new(img))
	project.frames.append(frame)
	project.current_frame = 0
	project.current_layer = 0
	project.selected_cels = [[0, 0]]
	project.order_layers()
	return project


func _dispose_project(project: Project) -> void:
	if project != null and is_instance_valid(project.undo_redo):
		project.undo_redo.free()


func _make_touch(
	index: int, pressed: bool, pos: Vector2, canceled := false
) -> InputEventScreenTouch:
	var ev := InputEventScreenTouch.new()
	ev.index = index
	ev.pressed = pressed
	ev.position = pos
	ev.canceled = canceled
	return ev


func _make_drag(index: int, pos: Vector2, relative := Vector2.ZERO) -> InputEventScreenDrag:
	var ev := InputEventScreenDrag.new()
	ev.index = index
	ev.position = pos
	ev.relative = relative
	return ev


func test_p1_01_outside_ui_touch_release_clears_shared_pencil_and_peek_prefers_native() -> void:
	var prev_project: Project = Global.current_project
	var prev_viewport := Global.main_viewport
	var prev_canvas: Canvas = Global.canvas
	var prev_has_left := Tools._slots.has(MOUSE_BUTTON_LEFT)
	var prev_left_slot: Tools.Slot = Tools._slots.get(MOUSE_BUTTON_LEFT)
	var prev_shared_bridge := CanvasInputAdapter._shared_pointer_identity_bridge_override

	var project := _create_spy_project(Vector2i(32, 32))
	Global.current_project = project
	Global.canvas = null

	var viewport_host := SubViewportContainer.new()
	viewport_host.size = Vector2(320, 240)
	tree.root.add_child(viewport_host)
	Global.main_viewport = viewport_host

	var fake_canvas := FakeAdapterCanvas.new()
	viewport_host.add_child(fake_canvas)

	var pencil_tool := SpyDrawTool.new()
	pencil_tool.name = "Pencil"
	viewport_host.add_child(pencil_tool)
	var left_slot := Tools.Slot.new("Left tool")
	left_slot.tool_node = pencil_tool
	Tools._slots[MOUSE_BUTTON_LEFT] = left_slot

	var adapter := TestableCanvasInputAdapter.new()
	adapter._initialized = true
	var bridge := RingFifoPointerBridge.new()
	adapter._pointer_identity_bridge_override = bridge
	CanvasInputAdapter._shared_pointer_identity_bridge_override = bridge
	adapter._clock_override_ms = 1000

	# Pencil begins outside Main Viewport (e.g. Workspace UI panel at x = 380).
	bridge.enqueue_begin_info(0, CanvasInputAdapter.PointerKind.PENCIL, 4.0)
	adapter.handle_event(fake_canvas, _make_touch(0, true, Vector2(380, 120)))
	check_true(adapter._touches.is_empty(), "UI touch outside Main Viewport is not owned by Canvas")
	check_true(
		CanvasInputAdapter.is_pencil_active(),
		"_consume_pointer_info records shared Pencil state on touch begin"
	)

	# Releasing that outside UI touch must unconditionally release _shared_pencil_touch_id
	# and _shared_touch_meta even though _touches does not contain index 0.
	adapter._clock_override_ms = 1080
	adapter.handle_event(fake_canvas, _make_touch(0, false, Vector2(380, 120)))
	check_true(
		not CanvasInputAdapter.is_pencil_active(),
		"releasing an outside UI Pencil tap must immediately clear _shared_pencil_touch_id"
	)
	check_eq(
		CanvasInputAdapter._shared_pencil_touch_id,
		-1,
		"_shared_pencil_touch_id must reset to -1 on outside UI release"
	)
	check_true(
		not CanvasInputAdapter._shared_touch_meta.has(0),
		"_shared_touch_meta must erase touch_id on outside UI release"
	)
	check_true(
		CanvasInputAdapter.is_in_pencil_cooldown(1300),
		"release timestamp must update cooldown window"
	)
	check_true(
		not CanvasInputAdapter.is_in_pencil_cooldown(1650),
		"cooldown expires cleanly once PENCIL_COOLDOWN_MSEC elapses"
	)

	# Stale _shared_touch_meta must never shadow fresh native peek_begin_info(touch_id).
	CanvasInputAdapter._shared_touch_meta[2] = {
		"kind": CanvasInputAdapter.PointerKind.PENCIL,
		"major_radius": 4.0,
	}
	CanvasInputAdapter._shared_pencil_touch_id = 2
	bridge.enqueue_begin_info(2, CanvasInputAdapter.PointerKind.DIRECT, 18.0)
	var peeked := CanvasInputAdapter.peek_touch_pointer_info(2)
	check_eq(
		int(peeked.get("kind", -1)),
		CanvasInputAdapter.PointerKind.DIRECT,
		"peek_touch_pointer_info must query native peek_begin_info first instead of stale cache"
	)
	check_eq(
		CanvasInputAdapter._shared_pencil_touch_id,
		-1,
		"fresh non-Pencil peek on reused touch_id must clear stale _shared_pencil_touch_id"
	)

	# reset() must also clear shared metadata and Pencil lock unconditionally.
	CanvasInputAdapter._shared_pencil_touch_id = 5
	CanvasInputAdapter._shared_touch_meta[5] = {"kind": CanvasInputAdapter.PointerKind.PENCIL}
	adapter.reset(fake_canvas)
	check_eq(
		CanvasInputAdapter._shared_pencil_touch_id, -1, "reset() clears _shared_pencil_touch_id"
	)
	check_true(
		CanvasInputAdapter._shared_touch_meta.is_empty(), "reset() clears _shared_touch_meta"
	)

	CanvasInputAdapter._shared_pointer_identity_bridge_override = prev_shared_bridge
	if prev_has_left:
		Tools._slots[MOUSE_BUTTON_LEFT] = prev_left_slot
	else:
		Tools._slots.erase(MOUSE_BUTTON_LEFT)
	Global.canvas = prev_canvas
	Global.main_viewport = prev_viewport
	Global.current_project = prev_project
	viewport_host.free()
	_dispose_project(project)


func test_p1_02_native_pointer_identity_uses_ring_fifo_queue_contract() -> void:
	var header := FileAccess.get_file_as_string(NATIVE_HEADER)
	var native := FileAccess.get_file_as_string(NATIVE_SOURCE)

	check_has(header, "QUEUE_CAPACITY = 8", "per-touch ring FIFO capacity must be 8")
	check_has(
		header,
		"BeginInfo queue[MAX_TOUCHES][QUEUE_CAPACITY]",
		"header must define 2D ring FIFO storage per touch_id"
	)
	check_has(header, "int head[MAX_TOUCHES]", "header must track FIFO head index per touch_id")
	check_has(header, "int tail[MAX_TOUCHES]", "header must track FIFO tail index per touch_id")
	check_has(header, "int count[MAX_TOUCHES]", "header must track FIFO count per touch_id")
	check_has(
		native,
		"count[p_touch_id] >= QUEUE_CAPACITY",
		"enqueue_begin_info must drop oldest entry and advance head on overflow"
	)
	check_has(
		native,
		"queue[p_touch_id][head[p_touch_id]]",
		"peek_begin_info/consume_begin_info must read the front unconsumed FIFO slot"
	)
	var ended_pos := native.find("void PhospritePointerIdentity::mark_touch_ended")
	var canceled_pos := native.find("void PhospritePointerIdentity::mark_touch_canceled", ended_pos)
	check_true(ended_pos >= 0 and canceled_pos > ended_pos, "mark_touch_ended must exist")
	var ended_body := native.substr(ended_pos, canceled_pos - ended_pos)
	check_true(
		not ended_body.contains("count[p_touch_id] = 0"),
		"mark_touch_ended must preserve unconsumed same-frame FIFO entries until consumed"
	)

	# Verify same-frame Finger tap+release followed by Pencil press reusing touch_id = 0.
	var prev_project: Project = Global.current_project
	var prev_viewport := Global.main_viewport
	var prev_canvas: Canvas = Global.canvas
	var prev_active_button := Tools.active_button
	var prev_has_left := Tools._slots.has(MOUSE_BUTTON_LEFT)
	var prev_left_slot: Tools.Slot = Tools._slots.get(MOUSE_BUTTON_LEFT)

	var project := _create_spy_project(Vector2i(32, 32))
	Global.current_project = project
	Global.canvas = null

	var viewport_host := SubViewportContainer.new()
	viewport_host.size = Vector2(320, 240)
	tree.root.add_child(viewport_host)
	Global.main_viewport = viewport_host

	var fake_canvas := FakeAdapterCanvas.new()
	viewport_host.add_child(fake_canvas)

	var pencil_tool := SpyDrawTool.new()
	pencil_tool.name = "Pencil"
	viewport_host.add_child(pencil_tool)
	var left_slot := Tools.Slot.new("Left tool")
	left_slot.tool_node = pencil_tool
	Tools._slots[MOUSE_BUTTON_LEFT] = left_slot
	Tools.active_button = -1

	var adapter := TestableCanvasInputAdapter.new()
	adapter._initialized = true
	var bridge := RingFifoPointerBridge.new()
	adapter._pointer_identity_bridge_override = bridge

	# Both touchesBegan events arrive before GDScript processes the queued ScreenTouch stream.
	bridge.enqueue_begin_info(0, CanvasInputAdapter.PointerKind.DIRECT, 16.0)
	bridge.enqueue_begin_info(0, CanvasInputAdapter.PointerKind.PENCIL, 4.0)

	adapter.handle_event(fake_canvas, _make_touch(0, true, Vector2(10, 10)))
	check_eq(
		int(adapter._touches[0]["kind"]),
		CanvasInputAdapter.PointerKind.DIRECT,
		"first queued press on touch_id 0 must consume DIRECT identity"
	)
	adapter.handle_event(fake_canvas, _make_touch(0, false, Vector2(10, 10)))
	adapter.handle_event(fake_canvas, _make_touch(0, true, Vector2(14, 14)))
	check_eq(
		int(adapter._touches[0]["kind"]),
		CanvasInputAdapter.PointerKind.PENCIL,
		"reused touch_id 0 press in the same frame must consume PENCIL identity without loss"
	)
	adapter.handle_event(fake_canvas, _make_touch(0, false, Vector2(14, 14)))

	if prev_has_left:
		Tools._slots[MOUSE_BUTTON_LEFT] = prev_left_slot
	else:
		Tools._slots.erase(MOUSE_BUTTON_LEFT)
	Tools.active_button = prev_active_button
	Global.canvas = prev_canvas
	Global.main_viewport = prev_viewport
	Global.current_project = prev_project
	viewport_host.free()
	_dispose_project(project)


func test_p1_04_started_stroke_or_long_press_promotion_blocks_accidental_undo() -> void:
	var prev_project: Project = Global.current_project
	var prev_viewport := Global.main_viewport
	var prev_canvas: Canvas = Global.canvas
	var prev_active_button := Tools.active_button
	var prev_has_left := Tools._slots.has(MOUSE_BUTTON_LEFT)
	var prev_left_slot: Tools.Slot = Tools._slots.get(MOUSE_BUTTON_LEFT)

	var project := _create_spy_project(Vector2i(64, 64))
	Global.current_project = project
	Global.canvas = null

	# Seed a committed history entry so commit_undo() would decrement history if mistakenly called.
	project.undo_redo.create_action("Seed Stroke")
	project.undo_redo.add_do_property(project, "has_changed", true)
	project.undo_redo.add_undo_property(project, "has_changed", false)
	project.undo_redo.commit_action()

	var viewport_host := SubViewportContainer.new()
	viewport_host.size = Vector2(320, 240)
	tree.root.add_child(viewport_host)
	Global.main_viewport = viewport_host

	var fake_canvas := FakeAdapterCanvas.new()
	viewport_host.add_child(fake_canvas)

	var spy_tool := SpyDrawTool.new()
	spy_tool.name = "Pencil"
	viewport_host.add_child(spy_tool)
	var left_slot := Tools.Slot.new("Left tool")
	left_slot.tool_node = spy_tool
	Tools._slots[MOUSE_BUTTON_LEFT] = left_slot
	Tools.active_button = -1

	var adapter := TestableCanvasInputAdapter.new()
	adapter._initialized = true
	adapter._finger_policy = CanvasInputAdapter.FingerPolicy.PENCIL_PRIORITY

	# 1. Single finger drags past slop to start stroke, then 2nd finger joins within 450ms ->
	# cancels active stroke ONLY, must NOT fire commit_undo() on lift!
	adapter._clock_override_ms = 100
	adapter.handle_event(fake_canvas, _make_touch(0, true, Vector2(10, 10)))
	adapter._clock_override_ms = 130
	adapter.handle_event(fake_canvas, _make_drag(0, Vector2(26, 10), Vector2(16, 0)))
	Tools.active_button = MOUSE_BUTTON_LEFT
	adapter._clock_override_ms = 160
	adapter.handle_event(fake_canvas, _make_touch(1, true, Vector2(90, 10)))
	check_eq(spy_tool.cancel_count, 1, "second finger cancels the in-progress stroke")
	check_true(
		not adapter._two_finger_tap_valid,
		"promoting an already-started stroke to navigation must invalidate two-finger tap undo"
	)
	adapter._clock_override_ms = 200
	adapter.handle_event(fake_canvas, _make_touch(0, false, Vector2(26, 10)))
	adapter.handle_event(fake_canvas, _make_touch(1, false, Vector2(90, 10)))
	check_eq(
		project.undo_calls, 0, "lifting after canceling active stroke must not undo prior work"
	)

	# 2. Single finger enters long_press_pick, then 2nd finger joins -> must NOT fire commit_undo().
	adapter._clock_override_ms = 300
	adapter.handle_event(fake_canvas, _make_touch(0, true, Vector2(16, 16)))
	var gen := int(adapter._touches[0]["generation"])
	adapter._try_begin_long_press(fake_canvas, 0, gen)
	check_true(bool(adapter._touches[0]["long_press_pick"]), "long-press color pick is active")
	adapter._clock_override_ms = 340
	adapter.handle_event(fake_canvas, _make_touch(1, true, Vector2(96, 16)))
	check_true(
		not adapter._two_finger_tap_valid,
		"promoting from active long-press color picking must invalidate two-finger tap undo"
	)
	adapter._clock_override_ms = 380
	adapter.handle_event(fake_canvas, _make_touch(0, false, Vector2(16, 16)))
	adapter.handle_event(fake_canvas, _make_touch(1, false, Vector2(96, 16)))
	check_eq(project.undo_calls, 0, "lifting after long-press promotion must not undo prior work")

	# 3. Genuine fast two-finger tap (1st finger still in content_pending) -> commits undo once.
	adapter._clock_override_ms = 500
	adapter.handle_event(fake_canvas, _make_touch(0, true, Vector2(20, 20)))
	adapter._clock_override_ms = 520
	adapter.handle_event(fake_canvas, _make_touch(1, true, Vector2(80, 20)))
	check_true(adapter._two_finger_tap_valid, "clean pending-to-pair chord stays eligible for undo")
	adapter._clock_override_ms = 580
	adapter.handle_event(fake_canvas, _make_touch(0, false, Vector2(20, 20)))
	adapter.handle_event(fake_canvas, _make_touch(1, false, Vector2(80, 20)))
	check_eq(project.undo_calls, 1, "clean two-finger tap triggers commit_undo() once")

	if prev_has_left:
		Tools._slots[MOUSE_BUTTON_LEFT] = prev_left_slot
	else:
		Tools._slots.erase(MOUSE_BUTTON_LEFT)
	Tools.active_button = prev_active_button
	Global.canvas = prev_canvas
	Global.main_viewport = prev_viewport
	Global.current_project = prev_project
	viewport_host.free()
	_dispose_project(project)


func test_p1_04_micro_pan_breaks_freeze_and_three_finger_tap_triggers_redo() -> void:
	var prev_project: Project = Global.current_project
	var prev_viewport := Global.main_viewport
	var prev_canvas: Canvas = Global.canvas
	var prev_camera: CanvasCamera = Global.camera
	var prev_integer_zoom := Global.integer_zoom
	var prev_has_left := Tools._slots.has(MOUSE_BUTTON_LEFT)
	var prev_left_slot: Tools.Slot = Tools._slots.get(MOUSE_BUTTON_LEFT)

	Global.integer_zoom = false
	var project := _create_spy_project(Vector2i(128, 128))
	Global.current_project = project
	Global.canvas = null

	project.undo_redo.create_action("Action 1")
	project.undo_redo.add_do_property(project, "has_changed", true)
	project.undo_redo.add_undo_property(project, "has_changed", false)
	project.undo_redo.commit_action()
	project.commit_undo()
	project.undo_calls = 0

	var viewport_host := SubViewportContainer.new()
	viewport_host.size = Vector2(400, 300)
	tree.root.add_child(viewport_host)
	Global.main_viewport = viewport_host

	var fake_canvas := FakeAdapterCanvas.new()
	viewport_host.add_child(fake_canvas)

	var fake_camera := FakeCanvasCamera.new()
	fake_camera.viewport_container = viewport_host
	fake_camera.zoom = Vector2(2.0, 2.0)
	fake_camera.offset = Vector2(32.0, 32.0)
	viewport_host.add_child(fake_camera)
	Global.camera = fake_camera

	var spy_tool := SpyDrawTool.new()
	spy_tool.name = "Pencil"
	viewport_host.add_child(spy_tool)
	var left_slot := Tools.Slot.new("Left tool")
	left_slot.tool_node = spy_tool
	Tools._slots[MOUSE_BUTTON_LEFT] = left_slot

	var adapter := TestableCanvasInputAdapter.new()
	adapter._initialized = true
	adapter._finger_policy = CanvasInputAdapter.FingerPolicy.PENCIL_PRIORITY

	# 1. Micro two-finger pan (~12px > 8px breakout, well within 450ms and 24px tap slop)
	# must immediately pan the camera smoothly and cancel two-finger undo!
	adapter._clock_override_ms = 100
	adapter.handle_event(fake_canvas, _make_touch(0, true, Vector2(50, 50)))
	adapter._clock_override_ms = 110
	adapter.handle_event(fake_canvas, _make_touch(1, true, Vector2(110, 50)))

	# Tiny 3px pad roll (< 8px breakout) keeps camera rock-steady for tap.
	adapter._clock_override_ms = 125
	adapter.handle_event(fake_canvas, _make_drag(0, Vector2(53, 50), Vector2(3, 0)))
	adapter.handle_event(fake_canvas, _make_drag(1, Vector2(113, 50), Vector2(3, 0)))
	check_almost_eq(
		fake_camera.offset.x, 32.0, 0.001, "sub-breakout pad roll must not jitter camera"
	)
	check_true(adapter._two_finger_tap_valid, "sub-breakout pad roll preserves tap undo")

	# Deliberate 12px two-finger pan (> 8px breakout, < 24px tap slop) breaks freeze immediately!
	adapter._clock_override_ms = 140
	adapter.handle_event(fake_canvas, _make_drag(0, Vector2(62, 50), Vector2(9, 0)))
	adapter.handle_event(fake_canvas, _make_drag(1, Vector2(122, 50), Vector2(9, 0)))
	check_true(
		not adapter._two_finger_tap_valid,
		"12px micro-pan must immediately clear _two_finger_tap_valid instead of waiting 24px/450ms"
	)
	# Baseline was (80, 50), breakout stepped 8px to (88, 50), current centroid is (92, 50):
	# 4px screen excess at zoom 2.0 shifts offset.x by -2.0 without an 8px jump!
	check_almost_eq(
		fake_camera.offset.x,
		30.0,
		0.05,
		"camera must pan smoothly from the 8px breakout boundary with zero jump"
	)
	adapter._clock_override_ms = 180
	adapter.handle_event(fake_canvas, _make_touch(0, false, Vector2(62, 50)))
	adapter.handle_event(fake_canvas, _make_touch(1, false, Vector2(122, 50)))
	check_eq(project.undo_calls, 0, "micro-pan release must never misfire commit_undo()")

	# 2. Three-finger tap Redo (releasing finger 0 first to also exercise _rebase_navigation).
	adapter._clock_override_ms = 400
	adapter.handle_event(fake_canvas, _make_touch(0, true, Vector2(40, 60)))
	adapter._clock_override_ms = 415
	adapter.handle_event(fake_canvas, _make_touch(1, true, Vector2(80, 60)))
	adapter._clock_override_ms = 430
	adapter.handle_event(fake_canvas, _make_touch(2, true, Vector2(120, 60)))
	check_true(adapter._three_finger_tap_valid, "three direct fingers within window arm redo")
	check_true(not adapter._two_finger_tap_valid, "third finger cancels two-finger undo")

	adapter._clock_override_ms = 490
	adapter.handle_event(fake_canvas, _make_touch(0, false, Vector2(42, 60)))
	adapter._clock_override_ms = 500
	adapter.handle_event(fake_canvas, _make_touch(1, false, Vector2(82, 60)))
	adapter._clock_override_ms = 510
	adapter.handle_event(fake_canvas, _make_touch(2, false, Vector2(122, 60)))
	check_eq(project.redo_calls, 1, "three-finger tap must call commit_redo() once")
	check_eq(project.undo_calls, 0, "three-finger tap release must never trigger two-finger undo")

	# 3. Four-finger tap (> 3 fingers) must NOT trigger redo or undo.
	adapter._clock_override_ms = 700
	adapter.handle_event(fake_canvas, _make_touch(0, true, Vector2(30, 60)))
	adapter.handle_event(fake_canvas, _make_touch(1, true, Vector2(60, 60)))
	adapter.handle_event(fake_canvas, _make_touch(2, true, Vector2(90, 60)))
	adapter.handle_event(fake_canvas, _make_touch(3, true, Vector2(120, 60)))
	check_true(not adapter._three_finger_tap_valid, "fourth finger disqualifies three-finger redo")
	adapter._clock_override_ms = 760
	for id in [0, 1, 2, 3]:
		adapter.handle_event(fake_canvas, _make_touch(id, false, Vector2(30 + id * 30, 60)))
	check_eq(project.redo_calls, 1, "four-finger tap must not trigger another redo")

	if prev_has_left:
		Tools._slots[MOUSE_BUTTON_LEFT] = prev_left_slot
	else:
		Tools._slots.erase(MOUSE_BUTTON_LEFT)
	Global.integer_zoom = prev_integer_zoom
	Global.camera = prev_camera
	Global.canvas = prev_canvas
	Global.main_viewport = prev_viewport
	Global.current_project = prev_project
	viewport_host.free()
	_dispose_project(project)


func test_p1_05_long_press_tool_whitelist_and_transform_handle_bypass() -> void:
	for immediate_tool: StringName in [
		&"ColorPicker",
		&"Pan",
		&"Zoom",
		&"Move",
		&"Crop",
		&"Eraser",
		&"RectSelect",
		&"EllipseSelect",
		&"PolygonSelect",
		&"Lasso",
		&"MagicWand",
		&"ColorSelect",
		&"PaintSelect",
	]:
		check_true(
			not CanvasInputAdapter.should_defer_finger_content_for_long_press(immediate_tool),
			"%s must start immediately without long-press color-pick deferral" % immediate_tool
		)

	for deferred_tool: StringName in [
		&"Pencil",
		&"Bucket",
		&"Gradient",
		&"Shading",
		&"LineTool",
		&"RectangleTool",
		&"EllipseTool",
		&"CurveTool",
		&"IsometricBoxTool",
		&"Text",
	]:
		check_true(
			CanvasInputAdapter.should_defer_finger_content_for_long_press(deferred_tool),
			"%s must defer initial finger touch for long-press color picking" % deferred_tool
		)

	# Active selection 44px transform handle hit must bypass long-press wait even when Pencil
	# is in the Left slot (dual-slot with Selection in Right slot).
	var prev_project: Project = Global.current_project
	var prev_viewport := Global.main_viewport
	var prev_canvas: Canvas = Global.canvas
	var prev_camera: CanvasCamera = Global.camera
	var prev_can_draw := Global.can_draw
	var prev_has_left := Tools._slots.has(MOUSE_BUTTON_LEFT)
	var prev_left_slot: Tools.Slot = Tools._slots.get(MOUSE_BUTTON_LEFT)
	var prev_has_right := Tools._slots.has(MOUSE_BUTTON_RIGHT)
	var prev_right_slot: Tools.Slot = Tools._slots.get(MOUSE_BUTTON_RIGHT)

	var project := _create_spy_project(Vector2i(64, 64))
	project.selection_map.select_rect(Rect2i(16, 16, 20, 20), true)
	project.has_selection = true
	Global.current_project = project
	Global.canvas = null

	var viewport_host := SubViewportContainer.new()
	viewport_host.size = Vector2(320, 240)
	tree.root.add_child(viewport_host)
	Global.main_viewport = viewport_host

	var fake_camera := FakeCanvasCamera.new()
	fake_camera.viewport_container = viewport_host
	fake_camera.zoom = Vector2(1.0, 1.0)
	viewport_host.add_child(fake_camera)
	Global.camera = fake_camera

	var fake_canvas := FakeAdapterCanvas.new()
	viewport_host.add_child(fake_canvas)
	var selection_host := FakeSelectionHost.new()
	fake_canvas.add_child(selection_host)
	fake_canvas.selection = selection_host
	var handles := FakeTransformationHandles.new()
	selection_host.add_child(handles)
	selection_host.transformation_handles = handles
	var sel_map := SelectionMap.new()
	sel_map.copy_from(project.selection_map.get_region(Rect2i(16, 16, 20, 20)))
	handles.transformed_selection_map = sel_map
	handles.original_selection_transform = Transform2D(0.0, Vector2(16, 16))
	handles.preview_transform = handles.original_selection_transform

	var pencil_tool := SpyDrawTool.new()
	pencil_tool.name = "Pencil"
	viewport_host.add_child(pencil_tool)
	var left_slot := Tools.Slot.new("Left tool")
	left_slot.tool_node = pencil_tool
	Tools._slots[MOUSE_BUTTON_LEFT] = left_slot

	var select_tool := BaseSelectionTool.new()
	select_tool.name = "RectSelect"
	var right_slot := Tools.Slot.new("Right tool")
	right_slot.tool_node = select_tool
	Tools._slots[MOUSE_BUTTON_RIGHT] = right_slot

	check_true(
		TouchTransformHandleRouter.hits_transform_handle(fake_canvas, Vector2(16, 16)),
		"top-left selection handle must be detected within 44px touch target"
	)
	check_true(
		not TouchTransformHandleRouter.hits_transform_handle(fake_canvas, Vector2(160, 160)),
		"point far away from selection handles must not match handle router"
	)

	var adapter := TestableCanvasInputAdapter.new()
	adapter._initialized = true
	adapter._finger_policy = CanvasInputAdapter.FingerPolicy.PENCIL_PRIORITY

	adapter.handle_event(fake_canvas, _make_touch(0, true, Vector2(16, 16)))
	check_true(
		not bool(adapter._touches[0]["content_pending"]),
		"touching a 44px transform handle must bypass content_pending long-press wait"
	)
	check_eq(
		fake_canvas.dispatched_events.size(),
		1,
		"touching a 44px transform handle must dispatch press immediately"
	)
	check_true(
		is_instance_valid(handles.active_handle),
		"TouchTransformHandleRouter must immediately acquire active_handle on touch press"
	)
	check_eq(handles.begin_transform_calls, 1, "handle press enters begin_transform once")
	adapter.handle_event(fake_canvas, _make_touch(0, false, Vector2(16, 16)))
	check_true(
		not is_instance_valid(handles.active_handle),
		"releasing the touch must release active_handle cleanly"
	)

	if prev_has_left:
		Tools._slots[MOUSE_BUTTON_LEFT] = prev_left_slot
	else:
		Tools._slots.erase(MOUSE_BUTTON_LEFT)
	if prev_has_right:
		Tools._slots[MOUSE_BUTTON_RIGHT] = prev_right_slot
	else:
		Tools._slots.erase(MOUSE_BUTTON_RIGHT)
	Global.can_draw = prev_can_draw
	Global.camera = prev_camera
	Global.canvas = prev_canvas
	Global.main_viewport = prev_viewport
	Global.current_project = prev_project
	select_tool.free()
	viewport_host.free()
	_dispose_project(project)


func test_p1_07_outside_document_whitelist_and_drag_out_back_in_preserves_stroke() -> void:
	var prev_project: Project = Global.current_project
	var prev_viewport := Global.main_viewport
	var prev_canvas: Canvas = Global.canvas
	var prev_can_draw := Global.can_draw
	var prev_active_button := Tools.active_button
	var prev_last_pos := Tools._last_position
	var prev_doc_pos := Tools._active_last_document_position
	var prev_has_left := Tools._slots.has(MOUSE_BUTTON_LEFT)
	var prev_left_slot: Tools.Slot = Tools._slots.get(MOUSE_BUTTON_LEFT)
	var prev_has_right := Tools._slots.has(MOUSE_BUTTON_RIGHT)
	var prev_right_slot: Tools.Slot = Tools._slots.get(MOUSE_BUTTON_RIGHT)

	Global.can_draw = true
	var project := _create_spy_project(Vector2i(32, 32))
	Global.current_project = project
	Global.canvas = null

	var viewport_host := SubViewportContainer.new()
	viewport_host.size = Vector2(320, 240)
	tree.root.add_child(viewport_host)
	Global.main_viewport = viewport_host

	var fake_canvas := FakeAdapterCanvas.new()
	fake_canvas.forward_to_tools = true
	viewport_host.add_child(fake_canvas)

	var left_spy := SpyDrawTool.new()
	viewport_host.add_child(left_spy)
	var left_slot := Tools.Slot.new("Left tool")
	left_slot.tool_node = left_spy
	Tools._slots[MOUSE_BUTTON_LEFT] = left_slot

	var right_spy := SpyDrawTool.new()
	right_spy.name = "Eraser"
	viewport_host.add_child(right_spy)
	var right_slot := Tools.Slot.new("Right tool")
	right_slot.tool_node = right_spy
	Tools._slots[MOUSE_BUTTON_RIGHT] = right_slot

	for allowed_name in [
		"Crop",
		"CropTool",
		"Move",
		"Pan",
		"Zoom",
		"Gradient",
		"ShapeDrawer",
		"RectangleTool",
		"EllipseTool",
		"LineTool",
		"CurveTool",
		"IsometricBoxTool",
	]:
		left_spy.name = allowed_name
		check_true(
			Tools.tool_allows_outside_document(MOUSE_BUTTON_LEFT),
			"%s must allow outside-document drag/operation" % allowed_name
		)

	for restricted_name in ["Pencil", "Eraser", "Bucket", "Shading"]:
		left_spy.name = restricted_name
		check_true(
			not Tools.tool_allows_outside_document(MOUSE_BUTTON_LEFT),
			"%s must stay bounded to document coordinates" % restricted_name
		)

	# 1. Pencil stroke crosses outside 32x32 document by >= 1px, then slides back inside:
	# must NEVER prematurely call draw_end while held!
	left_spy.name = "Pencil"
	Tools.active_button = -1
	var adapter := TestableCanvasInputAdapter.new()
	adapter._initialized = true
	var bridge := RingFifoPointerBridge.new()
	adapter._pointer_identity_bridge_override = bridge

	bridge.enqueue_begin_info(0, CanvasInputAdapter.PointerKind.PENCIL, 4.0)
	adapter.handle_event(fake_canvas, _make_touch(0, true, Vector2(28, 10)))
	check_eq(left_spy.start_positions, [Vector2i(28, 10)], "Pencil starts inside document")
	check_eq(Tools.active_button, MOUSE_BUTTON_LEFT, "Tools.active_button is held")

	adapter.handle_event(fake_canvas, _make_drag(0, Vector2(31, 10), Vector2(3, 0)))
	check_eq(left_spy.move_positions, [Vector2i(31, 10)], "edge pixel (31,10) is drawn")

	# Slide out of bounds to x = 32 (1px outside) and x = 45:
	adapter.handle_event(fake_canvas, _make_drag(0, Vector2(32, 10), Vector2(1, 0)))
	adapter.handle_event(fake_canvas, _make_drag(0, Vector2(45, 10), Vector2(13, 0)))
	check_eq(
		left_spy.end_positions.size(),
		0,
		"sliding 1px+ outside canvas must NEVER prematurely trigger draw_end while held"
	)
	check_eq(adapter._content_touch_id, 0, "adapter retains _content_touch_id while outside")
	check_eq(
		Tools.active_button,
		MOUSE_BUTTON_LEFT,
		"Tools.active_button remains active while pointer is temporarily outside"
	)
	check_eq(
		left_spy.move_positions.size(),
		1,
		"out-of-document Pencil coordinates are paused instead of smearing or ending"
	)

	# Slide back inside to (22, 14): continues the SAME stroke!
	adapter.handle_event(fake_canvas, _make_drag(0, Vector2(22, 14), Vector2(-23, 4)))
	check_eq(
		left_spy.move_positions,
		[Vector2i(31, 10), Vector2i(22, 14)],
		"sliding back inside canvas resumes draw_move on the same active stroke"
	)
	check_eq(left_spy.start_positions.size(), 1, "must not start a second stroke")
	check_eq(left_spy.end_positions.size(), 0, "still held, draw_end not yet called")

	# Slide outside again to (40, 14) and finally lift: commits draw_end ONCE at (22, 14).
	adapter.handle_event(fake_canvas, _make_drag(0, Vector2(40, 14), Vector2(18, 0)))
	adapter.handle_event(fake_canvas, _make_touch(0, false, Vector2(40, 14)))
	check_eq(
		left_spy.end_positions,
		[Vector2i(22, 14)],
		"physical lift outside canvas commits draw_end once at last valid document pixel"
	)
	check_eq(adapter._content_touch_id, -1, "physical lift releases _content_touch_id")
	check_eq(Tools.active_button, -1, "physical lift resets Tools.active_button")

	# 2. Crop tool starts inside (8, 8) and drags outside to (48, 44) to expand canvas:
	left_spy.start_positions.clear()
	left_spy.move_positions.clear()
	left_spy.end_positions.clear()
	left_spy.name = "Crop"
	adapter.handle_event(fake_canvas, _make_touch(1, true, Vector2(8, 8)))
	adapter.handle_event(fake_canvas, _make_drag(1, Vector2(48, 44), Vector2(40, 36)))
	adapter.handle_event(fake_canvas, _make_touch(1, false, Vector2(48, 44)))
	check_eq(left_spy.start_positions, [Vector2i(8, 8)], "Crop begins immediately on finger down")
	check_eq(
		left_spy.move_positions,
		[Vector2i(48, 44)],
		"Crop receives outside-document coordinates so outward canvas expansion works"
	)
	check_eq(left_spy.end_positions, [Vector2i(48, 44)], "Crop commits expanded outside endpoint")

	if prev_has_left:
		Tools._slots[MOUSE_BUTTON_LEFT] = prev_left_slot
	else:
		Tools._slots.erase(MOUSE_BUTTON_LEFT)
	if prev_has_right:
		Tools._slots[MOUSE_BUTTON_RIGHT] = prev_right_slot
	else:
		Tools._slots.erase(MOUSE_BUTTON_RIGHT)
	Tools.active_button = prev_active_button
	Tools._last_position = prev_last_pos
	Tools._active_last_document_position = prev_doc_pos
	Global.can_draw = prev_can_draw
	Global.canvas = prev_canvas
	Global.main_viewport = prev_viewport
	Global.current_project = prev_project
	viewport_host.free()
	_dispose_project(project)
