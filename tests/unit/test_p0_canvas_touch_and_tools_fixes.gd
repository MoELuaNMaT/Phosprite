extends "res://tests/test_base.gd"

const COLOR_SAMPLING := preload("res://src/Tools/UtilityTools/ColorSampling.gd")
const PREVIEW_CONTAINER := preload("res://src/UI/CanvasPreviewContainer/CanvasPreviewContainer.gd")
const NATIVE_HEADER := "res://ios/pointer_identity_src/phosprite_pointer_identity.h"
const NATIVE_SOURCE := "res://ios/pointer_identity_src/phosprite_pointer_identity.mm"
const IMAGE_EXTENDED_SOURCE := "res://src/Classes/ImageExtended.gd"
const CANVAS_SOURCE := "res://src/UI/Canvas/Canvas.gd"


class TestableCanvasInputAdapter:
	extends CanvasInputAdapter

	func is_enabled() -> bool:
		return true


class FakeAdapterCanvas:
	extends Node2D

	var selection: Object = null
	var dispatched_events: Array[InputEvent] = []
	var preview_active := false
	var textures_refreshed := 0
	var redraw_requests := 0

	func set_adapter_tool_preview_active(active: bool) -> void:
		preview_active = active

	func handle_adapter_tool_event(_viewport_position: Vector2, event: InputEvent) -> void:
		dispatched_events.append(event)

	func update_selected_cels_textures(_project: Project = Global.current_project) -> void:
		textures_refreshed += 1

	func _notification(what: int) -> void:
		if what == NOTIFICATION_DRAW:
			pass


class FakePrimaryTool:
	extends Node

	var cancel_count := 0

	func cancel_tool() -> void:
		cancel_count += 1


class FakePointerBridge:
	extends RefCounted

	var begin_infos: Dictionary = {}
	var canceled_ids: Dictionary = {}
	var all_cleared := false
	var clear_pending_calls := 0

	func consume_begin_info(touch_id: int) -> Dictionary:
		if not begin_infos.has(touch_id):
			return {}
		var info: Dictionary = begin_infos[touch_id]
		begin_infos.erase(touch_id)
		return info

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
		begin_infos.clear()
		canceled_ids.clear()
		all_cleared = false
		clear_pending_calls += 1


class RedrawSpyCanvas:
	extends Canvas

	var redraw_calls := 0

	func _ready() -> void:
		# Detached/minimal spy used in unit tests without Main.tscn children.
		pass

	@warning_ignore("native_method_override")
	func queue_redraw() -> void:
		redraw_calls += 1


func _create_transient_project(
	canvas_size: Vector2i, layer_count := 1, indexed := false
) -> Project:
	var project := Project.new([], "p0_test", canvas_size, true)
	var frame := Frame.new()
	for i in layer_count:
		var layer := PixelLayer.new(project, "Layer %d" % i)
		layer.index = i
		project.layers.append(layer)
		var img := ImageExtended.create_custom(
			canvas_size.x, canvas_size.y, false, Image.FORMAT_RGBA8, indexed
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


func _make_touch_event(
	index: int, pressed: bool, pos: Vector2, canceled := false
) -> InputEventScreenTouch:
	var ev := InputEventScreenTouch.new()
	ev.index = index
	ev.pressed = pressed
	ev.position = pos
	ev.canceled = canceled
	return ev


func _make_drag_event(index: int, pos: Vector2, relative := Vector2.ZERO) -> InputEventScreenDrag:
	var ev := InputEventScreenDrag.new()
	ev.index = index
	ev.position = pos
	ev.relative = relative
	return ev


func test_p0_06_touches_cancelled_discards_pending_touch_and_rolls_back_active_stroke() -> void:
	var prev_project: Project = Global.current_project
	var prev_viewport := Global.main_viewport
	var prev_canvas: Canvas = Global.canvas
	var prev_active_button := Tools.active_button
	var prev_has_left_slot := Tools._slots.has(MOUSE_BUTTON_LEFT)
	var prev_left_slot: Variant = Tools._slots.get(MOUSE_BUTTON_LEFT)

	var project := _create_transient_project(Vector2i(32, 32))
	Global.current_project = project

	var viewport_host := SubViewportContainer.new()
	viewport_host.size = Vector2(320, 240)
	tree.root.add_child(viewport_host)
	Global.main_viewport = viewport_host

	var fake_canvas := FakeAdapterCanvas.new()
	viewport_host.add_child(fake_canvas)
	Global.canvas = null

	var fake_tool := FakePrimaryTool.new()
	fake_tool.name = "Pencil"
	viewport_host.add_child(fake_tool)
	var fake_slot := Tools.Slot.new("Left tool")
	fake_slot.tool_node = fake_tool
	Tools._slots[MOUSE_BUTTON_LEFT] = fake_slot
	Tools.active_button = -1

	var adapter := TestableCanvasInputAdapter.new()
	adapter._initialized = true
	adapter._finger_policy = CanvasInputAdapter.FingerPolicy.PENCIL_PRIORITY
	var bridge := FakePointerBridge.new()
	adapter._pointer_identity_bridge_override = bridge

	# 1. Pending finger touch canceled via event.canceled = true must NOT synthesize tap drawing.
	adapter.handle_event(fake_canvas, _make_touch_event(0, true, Vector2(8, 8)))
	check_eq(adapter._content_touch_id, 0, "finger begin enters content_pending")
	check_true(
		bool(adapter._touches[0]["content_pending"]),
		"initial finger contact should defer drawing in content_pending",
	)
	adapter.handle_event(fake_canvas, _make_touch_event(0, false, Vector2(8, 8), true))
	check_eq(
		fake_canvas.dispatched_events.size(),
		0,
		"event.canceled = true during content_pending must silently discard without painting",
	)
	check_eq(adapter._content_touch_id, -1, "canceled pending touch must release content ownership")
	check_true(adapter._touches.is_empty(), "canceled pending touch must be removed from _touches")

	# 2. Pending palm touch canceled via Godot GDTView (-1, -1) release must NOT paint a dirty pixel.
	adapter.handle_event(fake_canvas, _make_touch_event(1, true, Vector2(12, 12)))
	check_true(
		bool(adapter._touches[1]["content_pending"]),
		"palm contact starts in content_pending before UIKit palm rejection",
	)
	adapter.handle_event(fake_canvas, _make_touch_event(1, false, Vector2(-1, -1), false))
	check_eq(
		fake_canvas.dispatched_events.size(),
		0,
		"(-1, -1) touchesCancelled release during content_pending must never synthesize press+release",
	)
	check_eq(adapter._content_touch_id, -1, "(-1, -1) cancel must clear _content_touch_id")
	check_true(adapter._touches.is_empty(), "(-1, -1) cancel must clear _touches")

	# 3. Active stroke canceled via (-1, -1) must call cancel_tool() + refresh textures, NOT draw_end.
	adapter.handle_event(fake_canvas, _make_touch_event(2, true, Vector2(4, 4)))
	adapter.handle_event(fake_canvas, _make_drag_event(2, Vector2(20, 4), Vector2(16, 0)))
	check_eq(
		fake_canvas.dispatched_events.size(),
		2,
		"dragging past slop starts the stroke (press + motion)",
	)
	Tools.active_button = MOUSE_BUTTON_LEFT
	adapter.handle_event(fake_canvas, _make_touch_event(2, false, Vector2(-1, -1), false))
	check_eq(
		fake_canvas.dispatched_events.size(),
		2,
		"canceling an active stroke must NOT dispatch mouse release / draw_end to (-1, -1)",
	)
	check_eq(fake_tool.cancel_count, 1, "canceling an active stroke must roll back via cancel_tool")
	check_eq(Tools.active_button, -1, "active_button must be reset after tool rollback")
	check_true(
		fake_canvas.textures_refreshed >= 1,
		"canceling an active stroke must refresh selected cel textures",
	)

	# 4. Native bridge clearTouches resets zombie slots and shared Pencil ownership cleanly.
	fake_canvas.dispatched_events.clear()
	bridge.begin_infos[0] = {
		"kind": CanvasInputAdapter.PointerKind.PENCIL,
		"major_radius": 4.0,
	}
	bridge.begin_infos[1] = {
		"kind": CanvasInputAdapter.PointerKind.DIRECT,
		"major_radius": 42.0,
	}
	adapter.handle_event(fake_canvas, _make_touch_event(0, true, Vector2(6, 6)))
	Tools.active_button = MOUSE_BUTTON_LEFT
	check_true(CanvasInputAdapter.is_pencil_active(), "Pencil begin marks shared Pencil active")
	adapter.handle_event(fake_canvas, _make_touch_event(1, true, Vector2(10, 10)))
	check_eq(adapter._touches.size(), 2, "both Pencil and suppressed palm are tracked")
	# Simulate GDTView touchesCancelled on palm (id=1) + [self clearTouches]
	# without emitting a release event for id=0.
	bridge.canceled_ids[1] = true
	bridge.all_cleared = true
	adapter.handle_event(fake_canvas, _make_touch_event(1, false, Vector2(-1, -1), false))
	check_true(
		adapter._touches.is_empty(),
		"consume_all_touches_cleared must purge zombie touch slots left by [GDTView clearTouches]",
	)
	check_eq(adapter._pencil_touch_id, -1, "zombie Pencil ownership must be cleared")
	check_true(
		not CanvasInputAdapter.is_pencil_active(),
		"_shared_pencil_touch_id must be cleared when all touches are cleared",
	)
	check_true(
		CanvasInputAdapter._shared_touch_meta.is_empty(),
		"_shared_touch_meta must be cleared unconditionally on touchesCancelled",
	)
	check_eq(fake_tool.cancel_count, 2, "interrupted Pencil stroke must also roll back")

	# 5. Positive control: normal positive release still resolves a stationary finger tap.
	fake_canvas.dispatched_events.clear()
	adapter.handle_event(fake_canvas, _make_touch_event(3, true, Vector2(10, 10)))
	adapter.handle_event(fake_canvas, _make_touch_event(3, false, Vector2(10, 10), false))
	check_eq(
		fake_canvas.dispatched_events.size(),
		2,
		"normal non-canceled release at a valid coordinate must still commit a tap",
	)

	if prev_has_left_slot:
		Tools._slots[MOUSE_BUTTON_LEFT] = prev_left_slot
	else:
		Tools._slots.erase(MOUSE_BUTTON_LEFT)
	Tools.active_button = prev_active_button
	Global.canvas = prev_canvas
	Global.main_viewport = prev_viewport
	Global.current_project = prev_project
	viewport_host.free()
	_dispose_project(project)


func test_p0_06_native_bridge_and_ui_controllers_handle_touches_cancelled() -> void:
	var header := FileAccess.get_file_as_string(NATIVE_HEADER)
	var native := FileAccess.get_file_as_string(NATIVE_SOURCE)
	check_has(header, "consume_canceled_touch", "native header exposes consume_canceled_touch")
	check_has(
		header, "consume_all_touches_cleared", "native header exposes consume_all_touches_cleared"
	)
	check_has(
		native,
		"touchesCancelled:withEvent:",
		"native Objective-C bridge hooks GDTView touchesCancelled:withEvent:",
	)
	check_has(
		native,
		"touchesEnded:withEvent:",
		"native Objective-C bridge hooks GDTView touchesEnded:withEvent:",
	)

	var minus_one_release := _make_touch_event(1, false, Vector2(-1, -1), false)
	var normal_release := _make_touch_event(1, false, Vector2(24, 24), false)
	check_true(
		TouchUIBehavior.is_touch_canceled(minus_one_release),
		"TouchUIBehavior must classify (-1, -1) release as canceled",
	)
	check_true(
		not TouchUIBehavior.is_touch_canceled(normal_release),
		"TouchUIBehavior must keep valid release as non-canceled",
	)
	check_true(
		WorkspaceInteractionController.is_touch_canceled(minus_one_release),
		"WorkspaceInteractionController must classify (-1, -1) release as canceled",
	)
	check_true(
		PREVIEW_CONTAINER.is_touch_canceled(minus_one_release),
		"CanvasPreviewContainer must classify (-1, -1) release as canceled",
	)

	var host := Control.new()
	tree.root.add_child(host)
	var touch_ui := TouchUIBehavior.new()
	host.add_child(touch_ui)
	touch_ui.setup(tree, host, true)
	touch_ui._input(_make_touch_event(0, true, Vector2(30, 30)))
	touch_ui._input(_make_touch_event(1, true, Vector2(60, 60)))
	check_eq(touch_ui._active_touches.size(), 2, "two active touches recorded")
	touch_ui._input(minus_one_release)
	check_true(
		touch_ui._active_touches.is_empty(),
		"(-1, -1) touchesCancelled must clear all active touch slots in TouchUIBehavior",
	)
	host.free()


func test_p0_07_non_paste_selection_transform_shows_confirm_and_cancel_buttons() -> void:
	var prev_project: Project = Global.current_project
	var prev_control := Global.control
	var prev_viewport := Global.main_viewport
	var prev_canvas: Canvas = Global.canvas
	var prev_display_fx := Global.display_layer_effects
	var prev_has_left_slot := Tools._slots.has(MOUSE_BUTTON_LEFT)
	var prev_left_slot: Variant = Tools._slots.get(MOUSE_BUTTON_LEFT)

	Global.display_layer_effects = false
	var project := _create_transient_project(Vector2i(16, 16))
	var cel_img := project.get_current_cel().get_image()
	cel_img.fill_rect(Rect2i(2, 2, 4, 4), Color.RED)
	project.selection_map.select_rect(Rect2i(2, 2, 4, 4), true)
	project.has_selection = true
	Global.current_project = project

	var control_root := Control.new()
	control_root.size = Vector2(800, 600)
	tree.root.add_child(control_root)
	Global.control = control_root

	var main_vp := SubViewportContainer.new()
	main_vp.size = Vector2(640, 480)
	control_root.add_child(main_vp)
	Global.main_viewport = main_vp

	var selection_tool := BaseSelectionTool.new()
	var slot := Tools.Slot.new("Left tool")
	slot.tool_node = selection_tool
	Tools._slots[MOUSE_BUTTON_LEFT] = slot

	var spy_canvas := RedrawSpyCanvas.new()
	var selection_node := SelectionNode.new()
	var handles := TransformationHandles.new()
	spy_canvas.selection = selection_node
	selection_node.canvas = spy_canvas
	selection_node.transformation_handles = handles
	handles.selection_node = selection_node
	handles.canvas = spy_canvas
	Global.canvas = spy_canvas

	var used_map := SelectionMap.new()
	used_map.copy_from(project.selection_map.get_region(project.selection_map.get_used_rect()))
	handles.set_selection(used_map, project.selection_map.get_selection_rect(project))

	selection_node._create_selection_context_menu()
	await tree.process_frame

	selection_node._update_selection_context_menu()
	check_true(
		selection_node._selection_context_menu.visible,
		"context menu is shown for an active selection",
	)
	check_true(
		(
			not selection_node._selection_confirm_button.visible
			and not selection_node._selection_cancel_button.visible
		),
		"idle non-paste selection hides Confirm/Cancel before begin_transform",
	)

	# Begin transforming a regular (non-paste) selection.
	handles.begin_transform(null, project)
	check_true(not selection_node.is_pasting, "regular selection transform has is_pasting == false")
	check_true(handles.is_transforming(), "begin_transform sets is_transforming() == true")
	check_true(
		selection_node._selection_confirm_button.visible,
		"non-paste begin_transform must immediately show Confirm in floating selection menu",
	)
	check_true(
		selection_node._selection_cancel_button.visible,
		"non-paste begin_transform must immediately show Cancel in floating selection menu",
	)
	for action_btn in selection_node._selection_action_buttons:
		check_true(
			not action_btn.visible,
			"regular action buttons hide while pending transform Confirm/Cancel are shown",
		)

	# Cancel the transform and verify Confirm/Cancel hide while normal selection actions return.
	selection_node.transform_content_cancel(project)
	check_true(not handles.is_transforming(), "transform_content_cancel exits transforming state")
	check_true(
		(
			not selection_node._selection_confirm_button.visible
			and not selection_node._selection_cancel_button.visible
		),
		"canceling transform hides Confirm/Cancel buttons immediately",
	)
	check_true(
		selection_node._selection_action_buttons[0].visible,
		"canceling transform restores standard selection action buttons",
	)

	# Clear selection and verify the floating menu hides immediately.
	selection_node.clear_selection()
	check_true(
		not selection_node._selection_context_menu.visible,
		"clear_selection immediately hides the floating selection context menu",
	)

	if prev_has_left_slot:
		Tools._slots[MOUSE_BUTTON_LEFT] = prev_left_slot
	else:
		Tools._slots.erase(MOUSE_BUTTON_LEFT)
	Global.display_layer_effects = prev_display_fx
	Global.canvas = prev_canvas
	Global.main_viewport = prev_viewport
	Global.control = prev_control
	Global.current_project = prev_project
	selection_tool.free()
	handles.free()
	selection_node.free()
	spy_canvas.free()
	control_root.free()
	_dispose_project(project)


func test_p0_08_indexed_color_sampling_current_layer_and_bounds() -> void:
	var prev_project: Project = Global.current_project
	var prev_palette := Palettes.current_palette

	var palette := Palette.new("p0_indexed_palette", 4, 2)
	var target_swatch := Color.html("#ff3366")
	var top_swatch := Color.html("#22cc88")
	palette.colors[2] = Palette.PaletteColor.new(target_swatch, 2)
	palette.colors[3] = Palette.PaletteColor.new(top_swatch, 3)
	Palettes.current_palette = palette

	var project := _create_transient_project(Vector2i(8, 8), 2, true)
	Global.current_project = project
	project.current_layer = 0

	var bottom_cel := project.frames[0].cels[0] as PixelCel
	var top_cel := project.frames[0].cels[1] as PixelCel
	bottom_cel.image.select_palette("", false)
	top_cel.image.select_palette("", false)

	bottom_cel.image.set_pixelv_custom(Vector2i(3, 4), target_swatch)
	top_cel.image.set_pixelv_custom(Vector2i(3, 4), top_swatch)

	# CURRENT_LAYER on layer 0 must read indices_image without crashing on missing index_image.
	var current_sample: Dictionary = COLOR_SAMPLING.sample_color(
		Vector2i(3, 4), COLOR_SAMPLING.CURRENT_LAYER
	)
	check_true(
		not current_sample.is_empty(),
		"CURRENT_LAYER sampling on indexed cel must succeed without crashing",
	)
	check_true(
		(current_sample.get("color", Color()) as Color).is_equal_approx(target_swatch),
		"CURRENT_LAYER must sample the current layer color rather than top layer",
	)
	check_eq(
		int(current_sample.get("palette_index", -1)),
		2,
		"CURRENT_LAYER must return palette_index from indices_image",
	)

	# Transparent pixel (r8 == 0 -> raw_index == -1) must yield palette_index == -1.
	var empty_pixel_sample: Dictionary = COLOR_SAMPLING.sample_color(
		Vector2i(0, 0), COLOR_SAMPLING.CURRENT_LAYER
	)
	check_eq(
		int(empty_pixel_sample.get("palette_index", -99)),
		-1,
		"transparent indexed pixel must report palette_index == -1",
	)

	# Empty slot in palette (slot 5 has no PaletteColor) and out-of-range slot (>= colors_max).
	bottom_cel.image.indices_image.set_pixel(1, 1, Color(6.0 / 255.0, 0.0, 0.0, 0.0))
	var unpopulated_slot_sample: Dictionary = COLOR_SAMPLING.sample_color(
		Vector2i(1, 1), COLOR_SAMPLING.CURRENT_LAYER
	)
	check_eq(
		int(unpopulated_slot_sample.get("palette_index", -99)),
		-1,
		"empty palette slot must be clamped to palette_index == -1",
	)

	bottom_cel.image.indices_image.set_pixel(2, 1, Color(99.0 / 255.0, 0.0, 0.0, 0.0))
	var oob_slot_sample: Dictionary = COLOR_SAMPLING.sample_color(
		Vector2i(2, 1), COLOR_SAMPLING.CURRENT_LAYER
	)
	check_eq(
		int(oob_slot_sample.get("palette_index", -99)),
		-1,
		"palette slot index >= colors_max must return palette_index == -1",
	)

	# Out-of-bounds canvas coordinates must return empty dict cleanly.
	check_true(
		COLOR_SAMPLING.sample_color(Vector2i(-1, 2), COLOR_SAMPLING.CURRENT_LAYER).is_empty(),
		"negative coordinate must be rejected cleanly",
	)
	check_true(
		COLOR_SAMPLING.sample_color(Vector2i(8, 8), COLOR_SAMPLING.CURRENT_LAYER).is_empty(),
		"coordinate outside cel dimensions must be rejected cleanly",
	)

	Palettes.current_palette = prev_palette
	Global.current_project = prev_project
	_dispose_project(project)


func test_p0_09_flood_fill_in_offset_selection_fills_u_shape_accurately() -> void:
	var project := _create_transient_project(Vector2i(16, 16))
	var selection_rect := Rect2i(3, 6, 8, 6)  # x: 3..10, y: 6..11 (position.y == 6 > 0)
	project.selection_map.select_rect(selection_rect, true)
	project.has_selection = true

	var src_img := Image.create(16, 16, false, Image.FORMAT_RGBA8)
	src_img.fill(Color.WHITE)
	# Vertical wall at x = 6, y = 6..9 splits rows 6..9 into two disjoint segments per row,
	# connected only via rows 10..11 at the bottom of the selection.
	var wall_color := Color.BLACK
	for y in range(6, 10):
		src_img.set_pixel(6, y, wall_color)

	var dst_img := Image.new()
	dst_img.copy_from(src_img)
	var fill_color := Color.CORNFLOWER_BLUE

	var flood := FloodFillObject.new()
	flood.tolerance = 0.0
	flood.selection_matters = true
	flood.flood_fill(
		Vector2i(4, 6),
		src_img,
		dst_img,
		project,
		func(target: Image, segments: Array[FloodFillObject.Segment]) -> void:
			for seg in segments:
				var width := seg.right_position - seg.left_position + 1
				target.fill_rect(Rect2i(seg.left_position, seg.y, width, 1), fill_color)
	)

	var filled_expected_ok := true
	var untouched_outside_ok := true
	for y in 16:
		for x in 16:
			var px := dst_img.get_pixel(x, y)
			var in_sel := selection_rect.has_point(Vector2i(x, y))
			var is_wall := x == 6 and y >= 6 and y <= 9
			if in_sel and not is_wall:
				if not px.is_equal_approx(fill_color):
					filled_expected_ok = false
			elif is_wall:
				if not px.is_equal_approx(wall_color):
					untouched_outside_ok = false
			else:
				if not px.is_equal_approx(Color.WHITE):
					untouched_outside_ok = false

	check_true(
		filled_expected_ok,
		"all connected U-shape pixels inside selection_rect (position.y > 0) must be filled",
	)
	check_true(
		untouched_outside_ok,
		"barrier pixels and all pixels outside selection_rect must remain untouched",
	)

	_dispose_project(project)


func test_p0_10_display_effects_on_indexed_layer_avoids_recursive_queue_redraw() -> void:
	var prev_project: Project = Global.current_project
	var prev_palette := Palettes.current_palette
	var prev_canvas: Canvas = Global.canvas

	var palette := Palette.new("p0_fx_palette", 4, 1)
	var swatch := Color.html("#ffaa00")
	palette.colors[0] = Palette.PaletteColor.new(swatch, 0)
	Palettes.current_palette = palette

	var project := _create_transient_project(Vector2i(8, 8), 1, true)
	Global.current_project = project
	var layer := project.layers[0] as PixelLayer
	var cel := project.frames[0].cels[0] as PixelCel
	cel.image.select_palette("", false)
	cel.image.set_pixelv_custom(Vector2i(2, 2), swatch)

	var spy_canvas := RedrawSpyCanvas.new()
	Global.canvas = spy_canvas

	var rendered := layer.display_effects(cel)
	check_true(rendered != null, "display_effects must return a valid composited Image")
	check_true(
		not (rendered is ImageExtended),
		"display_effects(cel) must return a plain Image instead of a temporary indexed ImageExtended",
	)
	check_true(
		rendered.get_pixel(2, 2).is_equal_approx(swatch),
		"display_effects must preserve the cel's current RGBA buffer",
	)
	check_eq(
		spy_canvas.redraw_calls,
		0,
		"display_effects on an indexed layer must never trigger Global.canvas.queue_redraw()",
	)

	var override_img := ImageExtended.create_custom(8, 8, false, Image.FORMAT_RGBA8, true)
	override_img.set_pixel(1, 1, swatch)
	var override_rendered := layer.display_effects(cel, override_img)
	check_true(
		override_rendered is ImageExtended and not (override_rendered as ImageExtended).is_indexed,
		"GroupLayer ImageExtended override path must keep is_indexed = false",
	)
	check_eq(
		spy_canvas.redraw_calls,
		0,
		"display_effects with ImageExtended override must also avoid queue_redraw()",
	)

	var img_ext_src := FileAccess.get_file_as_string(IMAGE_EXTENDED_SOURCE)
	var canvas_src := FileAccess.get_file_as_string(CANVAS_SOURCE)
	check_has(
		canvas_src,
		"_is_drawing = true",
		"Canvas._draw() must set _is_drawing reentrancy guard",
	)
	check_has(
		img_ext_src,
		'not bool(Global.canvas.get("_is_drawing"))',
		"ImageExtended.convert_indexed_to_rgb() must suppress queue_redraw during Canvas._draw()",
	)

	Global.canvas = prev_canvas
	Palettes.current_palette = prev_palette
	Global.current_project = prev_project
	spy_canvas.free()
	_dispose_project(project)
