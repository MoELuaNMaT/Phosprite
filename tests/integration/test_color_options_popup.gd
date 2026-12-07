extends "res://tests/test_base.gd"

const COLOR_SCENE := preload("res://src/UI/ColorPickers/ColorPicker.tscn")


func test_color_options_use_live_foreground_background_and_toggle_button() -> void:
	var source := FileAccess.get_file_as_string("res://src/UI/ColorPickers/ColorPicker.gd")
	var scene := FileAccess.get_file_as_string("res://src/UI/ColorPickers/ColorPicker.tscn")
	check_has(source, "left_color_button.reparent(sampler_cont)", "left color reuses tool slot")
	check_has(source, "right_color_button.reparent(sampler_cont)", "right color reuses tool slot")
	check_has(source, "func _sync_active_color_buttons() -> void:", "selected slot is displayed")
	check_has(
		source, "Tools.assign_color(color, Tools.picking_color_for, false)", "popup edits live slot"
	)
	check_has(source, "func _sync_popup_to_active_slot() -> void:", "other picker syncs live")
	check_has(source, "func _close_color_options_popup() -> void:", "settings toggles off")
	check_has(source, "expand_button.icon = SETTINGS_ICON", "settings button uses bundled SVG")
	check_has(scene, "toggle_mode = true", "settings button toggles")
	check_true(
		not source.contains("_color_preview_staged"), "obsolete half-color staged preview removed"
	)
	check_true(
		not source.contains('close_button.text = "Close"'), "no explicit commit Close button"
	)
	check_true(
		not source.contains("_color_preview_original"), "old original color snapshot removed"
	)


func test_numeric_picker_excludes_wheel_but_includes_mode_sliders() -> void:
	var editor := COLOR_SCENE.instantiate()
	var picker := ColorPicker.new()
	picker.color_modes_visible = true
	picker.sliders_visible = true
	picker.hex_visible = true
	picker.sampler_visible = false
	picker.presets_visible = false
	tree.root.add_child(picker)
	await tree.process_frame
	editor._color_options_picker = picker
	check_true(editor._configure_staged_color_options_picker(), "native RGB HSV RAW modes isolated")
	var spinboxes := _find_numeric_spinners(picker)
	check_true(spinboxes.size() > 0, "native RGB/HSV mode includes numeric spin boxes")
	for spinner in spinboxes:
		var edit := spinner.get_line_edit()
		check_true(edit.editable, "numeric text input is editable on tap")
		check_eq(edit.focus_mode, Control.FOCUS_ALL, "numeric field accepts focus for keypad input")
		check_true(
			spinner.mouse_filter != Control.MOUSE_FILTER_IGNORE, "arrow control remains active"
		)
	var margin := picker.get_child(0, true) as MarginContainer
	check_true(margin != null, "native picker margin exists")
	if margin != null:
		var column := margin.get_child(0, true) as VBoxContainer
		if column != null:
			var shape := column.get_child(0, true) as Control
			var sampler := column.get_child(1, true) as Control
			var modes := column.get_child(2, true) as Control
			var sliders := column.get_child(3, true) as Control
			check_true(not shape.visible, "HSV wheel and rectangle hidden from numeric popup")
			check_true(not sampler.visible, "sampler row hidden from numeric popup")
			check_true(modes.visible, "RGB HSV RAW selector visible")
			check_true(sliders.visible, "numeric value sliders visible")
	picker.free()
	editor._color_options_picker = null
	editor.free()


func test_popup_preserves_palette_size_and_anchors_below_settings_button() -> void:
	# tests/runner.gd uses a 64x64 headless viewport by default; a 700px
	# palette must be tested in an actual iPad-sized viewport instead.
	var original_window_size := tree.root.size
	tree.root.size = Vector2i(1024, 768)
	var previous_slot := Tools.picking_color_for
	var inserted_slot := not Tools._slots.has(MOUSE_BUTTON_LEFT)
	var previous_color := Color.WHITE
	if inserted_slot:
		var slot := Tools.Slot.new("Left tool")
		slot.button = MOUSE_BUTTON_LEFT
		slot.color = Color.RED
		Tools._slots[MOUSE_BUTTON_LEFT] = slot
	else:
		previous_color = Tools._slots[MOUSE_BUTTON_LEFT].color
	Tools.picking_color_for = MOUSE_BUTTON_LEFT
	var panel := VBoxContainer.new()
	panel.size = Vector2(320.0, 700.0)
	tree.root.add_child(panel)
	var palette := Control.new()
	palette.custom_minimum_size = Vector2(80.0, 40.0)
	palette.size_flags_vertical = Control.SIZE_EXPAND_FILL
	palette.size_flags_stretch_ratio = 0.9
	panel.add_child(palette)
	panel.add_child(HSeparator.new())
	var editor := COLOR_SCENE.instantiate()
	editor.size_flags_vertical = Control.SIZE_EXPAND_FILL
	editor.size_flags_stretch_ratio = 1.1
	panel.add_child(editor)
	await tree.process_frame
	await tree.process_frame
	await tree.process_frame
	check_true(
		editor.left_color_button.get_parent() == editor.expand_button.get_parent(),
		"left color and settings are in the same stable control row",
	)
	check_true(
		editor.right_color_button.get_parent() == editor.expand_button.get_parent(),
		"right color and settings are in the same stable control row",
	)
	check_true(
		(
			editor.color_switch.visible
			and editor.color_switch.get_parent() == editor.expand_button.get_parent()
		),
		"color switch is visible in the main color control row",
	)
	check_true(
		(
			is_instance_valid(editor.color_defaults)
			and editor.color_defaults.visible
			and editor.color_defaults.get_parent() == editor.expand_button.get_parent()
		),
		"color defaults reset button is visible in the main color control row",
	)
	check_true(
		(
			is_instance_valid(editor.copy_average)
			and editor.copy_average.visible
			and editor.copy_average.get_parent() == editor.expand_button.get_parent()
		),
		"copy average color button is visible in the main color control row",
	)
	for button_and_swatch in [
		[editor.left_color_button, editor.left_color_rect],
		[editor.right_color_button, editor.right_color_rect],
	]:
		var swatch_button := button_and_swatch[0] as Button
		var swatch := button_and_swatch[1] as ColorRect
		var button_rect: Rect2 = swatch_button.get_global_rect()
		var swatch_rect: Rect2 = swatch.get_global_rect()
		check_true(
			button_rect.encloses(swatch_rect),
			"foreground/background color fill stays inside its real button bounds",
		)
		check_true(
			swatch_rect.size.x >= button_rect.size.x - 5.0,
			"swatch fills the full available button width minus its 2px border",
		)
		check_true(
			swatch_rect.size.y >= button_rect.size.y - 5.0,
			"swatch fills the full available button height minus its 2px border",
		)
	var left_hl := editor.left_color_button.get_node_or_null(^"ActiveColorHighlight") as Control
	var right_hl := editor.right_color_button.get_node_or_null(^"ActiveColorHighlight") as Control
	check_true(
		is_instance_valid(left_hl) and is_instance_valid(right_hl),
		"both tool color swatches must have active highlight overlays",
	)
	if is_instance_valid(left_hl) and is_instance_valid(right_hl):
		var left_selected := Tools.picking_color_for == MOUSE_BUTTON_LEFT
		check_eq(left_hl.visible, left_selected, "active swatch highlight tracks left slot")
		check_eq(right_hl.visible, not left_selected, "active swatch highlight tracks right slot")
	var gear_rect: Rect2 = editor.expand_button.get_global_rect()
	check_eq(
		editor._color_control_action_at(gear_rect.get_center()),
		&"settings",
		"iPad touch hit-test recognizes square settings button",
	)
	var palette_before: Vector2 = palette.size
	var picker_before: Vector2 = editor.color_picker.size
	var editor_before: Vector2 = editor.size
	editor._activate_touch_color_action(&"settings")
	await tree.process_frame
	await tree.process_frame
	await tree.process_frame
	check_true(editor.is_color_options_expanded(), "settings popup opens")
	check_true(
		editor._color_options_popup.get_child(0) is ColorPicker,
		"popup shows native numeric picker directly"
	)
	check_true(
		not editor._color_options_popup.get_child(0) is ScrollContainer,
		"numeric popup has no internal vertical scrolling container",
	)
	var content_height: float = editor._color_options_picker.get_combined_minimum_size().y
	check_true(
		editor._color_options_popup.size.y >= content_height,
		"popup is fully expanded to fit every color mode slider",
	)
	check_eq(palette.size, palette_before, "top palette dimensions unchanged")
	check_eq(editor.color_picker.size, picker_before, "native picker dimensions unchanged")
	check_eq(editor.size, editor_before, "Palette and Color section dimensions unchanged")
	if is_instance_valid(editor._color_options_popup):
		var popup_rect: Rect2 = editor._color_options_popup.get_global_rect()
		var button_rect: Rect2 = editor.expand_button.get_global_rect()
		check_true(editor._color_options_popup.visible, "settings popup is actually visible")
		check_true(popup_rect.size.y >= 48.0, "settings popup has usable on-screen height")
		check_true(
			popup_rect.position.y < editor.get_viewport_rect().size.y,
			"settings popup is located inside the viewport, not below the screen",
		)
		check_true(
			not popup_rect.intersects(button_rect),
			"popup never covers the settings toggle, even in narrow screen fallback",
		)
		var workspace_guard := WorkspaceInteractionController.new()
		tree.root.add_child(workspace_guard)
		var drag := InputEventScreenDrag.new()
		drag.position = popup_rect.get_center()
		check_true(
			workspace_guard._event_over_color_options_popup(drag),
			"workspace touch capture ignores color sliders over timeline",
		)
		drag.position = Vector2(-10.0, -10.0)
		check_true(
			not workspace_guard._event_over_color_options_popup(drag),
			"workspace gestures elsewhere are still allowed",
		)
		workspace_guard.free()
	editor._activate_touch_color_action(&"settings")
	check_true(not editor.is_color_options_expanded(), "same settings button closes popup")
	await tree.process_frame
	check_eq(editor.size, editor_before, "closing popup never resizes original picker")
	panel.free()
	if inserted_slot:
		Tools._slots.erase(MOUSE_BUTTON_LEFT)
	else:
		Tools._slots[MOUSE_BUTTON_LEFT].color = previous_color
	Tools.picking_color_for = previous_slot
	tree.root.size = original_window_size


func test_numeric_adjustment_updates_selected_slot_without_closing_popup() -> void:
	var previous_slot := Tools.picking_color_for
	var previous_left: Variant = Tools._slots.get(MOUSE_BUTTON_LEFT)
	var previous_right: Variant = Tools._slots.get(MOUSE_BUTTON_RIGHT)
	for button in [MOUSE_BUTTON_LEFT, MOUSE_BUTTON_RIGHT]:
		if not Tools._slots.has(button):
			var slot := Tools.Slot.new("Color test")
			slot.button = button
			slot.color = Color.WHITE
			Tools._slots[button] = slot
	Tools.picking_color_for = MOUSE_BUTTON_LEFT
	var left_before: Color = Tools._slots[MOUSE_BUTTON_LEFT].color
	var right_before: Color = Tools._slots[MOUSE_BUTTON_RIGHT].color
	var editor := COLOR_SCENE.instantiate()
	editor._color_options_open = true
	editor._on_popup_color_changed(Color(0.2, 0.4, 0.8, 1.0))
	check_eq(
		Tools._slots[MOUSE_BUTTON_LEFT].color,
		Color(0.2, 0.4, 0.8, 1.0),
		"color mode sliders immediately update selected foreground color",
	)
	check_eq(
		Tools._slots[MOUSE_BUTTON_RIGHT].color, right_before, "background color stays independent"
	)
	check_true(editor.is_color_options_expanded(), "popup stays open during live editing")
	Tools.picking_color_for = MOUSE_BUTTON_RIGHT
	editor._on_popup_color_changed(Color(0.7, 0.2, 0.1, 1.0))
	check_eq(
		Tools._slots[MOUSE_BUTTON_RIGHT].color,
		Color(0.7, 0.2, 0.1, 1.0),
		"switching the active color also switches popup editing target",
	)
	Tools._slots[MOUSE_BUTTON_LEFT].color = left_before
	Tools._slots[MOUSE_BUTTON_RIGHT].color = right_before
	editor._color_options_open = false
	editor.free()
	if previous_left == null:
		Tools._slots.erase(MOUSE_BUTTON_LEFT)
	if previous_right == null:
		Tools._slots.erase(MOUSE_BUTTON_RIGHT)
	Tools.picking_color_for = previous_slot


func _find_numeric_spinners(root: Node) -> Array[SpinBox]:
	var result: Array[SpinBox] = []
	for child in root.get_children(true):
		if child is SpinBox:
			result.append(child as SpinBox)
		result.append_array(_find_numeric_spinners(child))
	return result
