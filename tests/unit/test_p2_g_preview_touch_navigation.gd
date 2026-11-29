extends "res://tests/test_base.gd"


func test_preview_touch_navigation_reuses_canvas_math_without_zoom_slider() -> void:
	var scene_source := FileAccess.get_file_as_string(
		"res://src/UI/CanvasPreviewContainer/CanvasPreviewContainer.tscn"
	)
	var preview_source := FileAccess.get_file_as_string(
		"res://src/UI/CanvasPreviewContainer/CanvasPreviewContainer.gd"
	)
	var adapter_source := FileAccess.get_file_as_string(
		"res://src/InputAdapter/CanvasInputAdapter.gd"
	)
	check_true(
		not scene_source.contains("PreviewZoomSlider"),
		"Preview should no longer expose the legacy zoom slider"
	)
	check_true(
		scene_source.contains('groups=["CanvasTouchBlockers"]'),
		"Preview content should block touch-through into the full-background Main Canvas"
	)
	check_true(
		(
			preview_source.contains("InputEventScreenTouch")
			and preview_source.contains("InputEventScreenDrag")
		),
		"Preview should own raw two-finger touch navigation on iOS"
	)
	check_true(
		(
			preview_source.contains("NAVIGATION.navigation_pair_geometry")
			and preview_source.contains("NAVIGATION.navigation_zoom_from_ratio")
			and preview_source.contains("NAVIGATION.navigation_offset_for_anchor")
		),
		"Preview should reuse the Canvas navigation geometry, zoom and anchored-pan math"
	)
	check_true(
		(
			adapter_source.contains("CANVAS_TOUCH_BLOCKER_GROUP")
			and adapter_source.contains("get_nodes_in_group(CANVAS_TOUCH_BLOCKER_GROUP)")
		),
		"Main Canvas touch arbitration should reject touches that begin over Preview"
	)


func test_preview_double_click_blocks_touch_emulated_mouse_and_active_multitouch() -> void:
	var preview_script := load("res://src/UI/CanvasPreviewContainer/CanvasPreviewContainer.gd")
	# 1. Emulated touch mouse double-click (DEVICE_ID_EMULATION) must always be ignored.
	var emulated_dbl := InputEventMouseButton.new()
	emulated_dbl.button_index = MOUSE_BUTTON_LEFT
	emulated_dbl.pressed = true
	emulated_dbl.double_click = true
	emulated_dbl.device = InputEvent.DEVICE_ID_EMULATION
	check_true(
		preview_script.should_ignore_preview_mouse_button(emulated_dbl, false, 5000, -1),
		"touch-emulated double_click must never jump Global.camera.offset",
	)

	# 2. Device-0 mouse event during active touch or 500ms grace window is blocked.
	var device0_dbl := InputEventMouseButton.new()
	device0_dbl.button_index = MOUSE_BUTTON_LEFT
	device0_dbl.pressed = true
	device0_dbl.double_click = true
	device0_dbl.device = 0
	check_true(
		preview_script.should_ignore_preview_mouse_button(device0_dbl, true, 5000, 4000),
		"mouse double_click while preview touches are active must be ignored",
	)
	check_true(
		preview_script.should_ignore_preview_mouse_button(device0_dbl, false, 5300, 5000),
		"mouse double_click inside 500ms post-touch grace window must be ignored",
	)

	# 3. Non-left buttons are ignored; genuine desktop left double-click remains allowed.
	var right_dbl := InputEventMouseButton.new()
	right_dbl.button_index = MOUSE_BUTTON_RIGHT
	right_dbl.pressed = true
	right_dbl.double_click = true
	right_dbl.device = 0
	check_true(
		preview_script.should_ignore_preview_mouse_button(right_dbl, false, 6000, -1),
		"right-button double_click must be ignored",
	)
	check_true(
		not preview_script.should_ignore_preview_mouse_button(device0_dbl, false, 6000, 5000),
		"genuine external/desktop left double_click after touch grace window remains allowed",
	)
