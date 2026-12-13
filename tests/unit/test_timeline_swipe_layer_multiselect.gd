extends "res://tests/test_base.gd"

const ANIMATION_GESTURES := preload("res://src/UI/Timeline/LayerTouchAdapter.gd")
const LAYER_MAIN_BUTTON := preload("res://src/UI/Timeline/LayerMainButton.gd")
const SINGLE_FRAME_CARD := preload("res://src/UI/Timeline/SingleFrameLayerCard.gd")
const SINGLE_FRAME_STRIP := preload("res://src/UI/Timeline/SingleFrameLayerStrip.gd")
const ANIMATION_SOURCE := "res://src/UI/Timeline/LayerTouchAdapter.gd"
const SINGLE_FRAME_CARD_SOURCE := "res://src/UI/Timeline/SingleFrameLayerCard.gd"
const SINGLE_FRAME_STRIP_SOURCE := "res://src/UI/Timeline/SingleFrameLayerStrip.gd"
const LAYER_SOURCE := "res://src/UI/Timeline/LayerButton.gd"


func test_animation_layer_swipes_require_horizontal_direction_and_no_hold() -> void:
	check_true(
		ANIMATION_GESTURES._is_layer_selection_swipe(Vector2(35, 4), 100),
		"right swipe selects a layer",
	)
	check_true(
		ANIMATION_GESTURES._is_layer_selection_swipe(Vector2(-35, 4), 100),
		"left swipe also selects a layer",
	)
	check_true(
		not ANIMATION_GESTURES._is_layer_selection_swipe(Vector2(8, 40), 100),
		"vertical scrolling cannot toggle animation layers",
	)
	check_true(
		not ANIMATION_GESTURES._is_layer_selection_swipe(Vector2(20, 2), 100),
		"short pointer jitter cannot toggle layers",
	)
	check_true(
		ANIMATION_GESTURES._is_layer_selection_swipe(Vector2(35, 10), 300),
		"horizontal swipe before 350ms reorder hold selects layer",
	)
	check_true(
		not ANIMATION_GESTURES._is_layer_selection_swipe(Vector2(35, 10), 350),
		"350ms hold belongs to reorder rather than swipe selection",
	)
	check_true(
		not ANIMATION_GESTURES._is_layer_selection_swipe(Vector2(10, 35), 300),
		"vertical movement belongs to scroll or reorder",
	)


func test_single_frame_swipe_requires_downward_movement() -> void:
	check_true(
		SINGLE_FRAME_CARD._is_downward_selection_swipe(Vector2(3, 34)),
		"downward swipe toggles a single-frame card",
	)
	check_true(
		not SINGLE_FRAME_CARD._is_downward_selection_swipe(Vector2(3, -34)),
		"upward movement cannot toggle a card",
	)
	check_true(
		not SINGLE_FRAME_CARD._is_downward_selection_swipe(Vector2(35, 5)),
		"horizontal scrolling remains available",
	)
	check_true(
		not SINGLE_FRAME_CARD._is_downward_selection_swipe(Vector2(2, 20)),
		"short jitter cannot enter multi-selection",
	)
	check_true(
		not SINGLE_FRAME_CARD._is_downward_selection_swipe(Vector2(30, 30)),
		"diagonal drags do not incorrectly toggle cards",
	)


func test_animation_swipe_selection_uses_shared_layer_model_and_resets_on_tap() -> void:
	var source := FileAccess.get_file_as_string(ANIMATION_SOURCE)
	check_has(
		source,
		"_main_button.get_global_rect().has_point",
		"swipes are limited to layer-name buttons"
	)
	check_has(source, '"swipe_selected": false', "gesture initially owns no selection change")
	check_has(source, 'candidate["swipe_selected"] = true', "a swipe is consumed only once")
	check_has(
		source, "project.set_meta(LAYER_SWIPE_MULTI_META, true)", "first swipe starts additive mode"
	)
	check_has(
		source, "project.selected_cels.clear()", "first swipe ignores unrelated focus selection"
	)
	check_has(
		source, "project.selected_cels.erase([frame, layer_index])", "reswipe deselects the layer"
	)
	check_has(
		source, "project.selected_cels.append(frame_layer)", "swipes add layers across frames"
	)
	check_has(
		source, "project.remove_meta(LAYER_SWIPE_MULTI_META)", "a normal tap exits swipe selection"
	)
	check_has(source, "Global.cel_switched.emit()", "empty selection updates the button visuals")
	check_has(
		source, "GESTURE_RESOLVER.ActionKind.DOUBLE_TAP:", "double-tap context popups remain active"
	)
	check_has(
		source, "_should_defer_layer_single_tap()", "multi-selected layers defer single tap"
	)
	check_has(source, "_build_layer_drag_data", "existing hold-and-drag behavior remains")


func test_single_frame_swipe_selection_preserves_long_press_batch_context() -> void:
	var card := FileAccess.get_file_as_string(SINGLE_FRAME_CARD_SOURCE)
	var strip := FileAccess.get_file_as_string(SINGLE_FRAME_STRIP_SOURCE)
	check_has(card, "signal swipe_selection(layer_index: int)", "cards expose down-swipe selection")
	check_has(card, "pointer_cancel.emit(layer_index)", "swipe consumes long-press recognition")
	check_has(
		strip, "card.swipe_selection.connect(_on_card_swipe_selection)", "strip receives swipes"
	)
	check_has(strip, "set_multiselect_mode(true)", "first down swipe starts multi-selection")
	check_has(strip, "_toggle_layer_in_multiselect(layer_index)", "repeat down swipe toggles")
	check_has(strip, "set_multiselect_mode(false)", "single tap exits multi-selection")
	check_has(strip, "_select_only_layer(layer_index)", "single tap selects only its target")
	check_has(strip, "layer_context_menu.popup_on_parent", "hold opens batch context menu")
	check_has(strip, "_selected_layer_indices()", "context actions use the selected layer batch")


func test_clipping_mask_context_action_updates_every_selected_layer() -> void:
	var source := FileAccess.get_file_as_string(LAYER_SOURCE)
	check_has(
		source,
		"for selected_index in _get_layer_indices():",
		"clipping mask applies to all swipe-selected layers",
	)
	check_has(source, "update_global_layer_buttons()", "all selected layer icons refresh")


func test_single_frame_actual_batch_selection_counts_unique_layers() -> void:
	var selected := [[3, 2], [3, 4], [3, 0], [3, 2], [2, 1]]
	var layer_indices: PackedInt32Array = SINGLE_FRAME_STRIP._selected_layers_for_frame(
		selected, 3, 5
	)
	check_eq(layer_indices.size(), 3, "three distinct selected layers exist in project data")
	check_eq(layer_indices, PackedInt32Array([0, 2, 4]), "selected indices match layer cards")
	check_eq(
		SINGLE_FRAME_STRIP._selected_layers_for_frame([[3, 2]], 3, 5).size(),
		1,
		"one selected card counts as one layer",
	)
	check_true(
		SINGLE_FRAME_STRIP._selected_layers_for_frame([], 3, 5).is_empty(),
		"swiping the final selected card again leaves zero selected",
	)


func test_single_frame_selection_border_is_stable_while_pressing_and_holding() -> void:
	var card := FileAccess.get_file_as_string(SINGLE_FRAME_CARD_SOURCE)
	check_true(not card.contains("pressed.connect(_on_native_pressed)"), "remove native toggle")
	check_true(not card.contains("button_pressed = ("), "selection no longer uses press state")
	check_has(card, "_selection_outline_visible", "store committed selection separately")
	check_has(card, "func _draw()", "render stable overlay independently of input feedback")
	check_has(card, "in _project.selected_cels", "selection visual derives from Project data")
	check_has(card, "queue_redraw()", "refresh outline only when selected state changes")
	var scene := FileAccess.get_file_as_string("res://src/UI/Timeline/SingleFrameLayerCard.tscn")
	check_has(scene, "toggle_mode = false", "card cannot toggle its highlight at pointer down")


func test_animation_swipe_visual_bounces_without_reordering_layers() -> void:
	var adapter := FileAccess.get_file_as_string(ANIMATION_SOURCE)
	check_has(
		adapter,
		'call_deferred("_animate_swipe_feedback", signf(delta.x))',
		"swipe feedback follows direction"
	)
	check_has(adapter, '"position:x"', "slide visual horizontally without changing hierarchy")
	check_has(adapter, "direction * 14.0", "swipe nudge is short, not a drag-away")
	check_has(adapter, "Tween.TRANS_BACK", "button springs back to exact home")
	check_has(adapter, "_stop_swipe_feedback()", "old animation gets cancelled safely")


func test_selected_layer_swipe_cannot_start_native_group_drag() -> void:
	# Reproduce the reported failure: the tapped layer is already selected,
	# and would normally qualify for the native multi-layer drag preview.
	var button := LAYER_MAIN_BUTTON.new() as Button
	button.toggle_mode = true
	button.button_pressed = true
	button.set_meta(LAYER_MAIN_BUTTON.IOS_TOUCH_MOUSE_FILTER_META, Control.MOUSE_FILTER_PASS)
	check_eq(
		button.call("_get_drag_data", Vector2(35.0, 0.0)),
		null,
		"direct-touch swipe over an already-selected layer cannot start native group drag",
	)
	button.free()
	var native_source := FileAccess.get_file_as_string("res://src/UI/Timeline/LayerMainButton.gd")
	var gesture_guard := native_source.find("if has_meta(IOS_TOUCH_MOUSE_FILTER_META):")
	var pressed_guard := native_source.find(
		"if DisplayServer.is_touchscreen_available() and not button_pressed:"
	)
	check_true(
		gesture_guard >= 0 and pressed_guard > gesture_guard,
		"direct-touch guard must run before the selected-layer native drag path",
	)
	var gesture_source := FileAccess.get_file_as_string(ANIMATION_SOURCE)
	check_has(
		gesture_source,
		"if not _ios_touch_candidates.is_empty():",
		"synthetic pointer events must not release touch ownership during a swipe",
	)
