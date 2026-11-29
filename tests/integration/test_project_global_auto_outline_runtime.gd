extends "res://tests/test_base.gd"


func test_layer_scoped_auto_outline_isolation_cloning_and_legacy_migration() -> void:
	var project := Global.current_project
	var top := Global.top_menu_container
	check_true(is_instance_valid(project), "editor must have an active project")
	if not is_instance_valid(project) or project.frames.is_empty():
		return

	var base_layer := project.layers[0] as PixelLayer
	check_true(base_layer != null, "layer 0 is a PixelLayer")
	if base_layer == null:
		return

	var old_enabled := base_layer.auto_outline_enabled
	var old_color := base_layer.auto_outline_color
	var old_width := base_layer.auto_outline_width
	var old_diagonals := base_layer.auto_outline_diagonals
	var old_changed := project.has_changed
	var old_current_layer := project.current_layer

	var second_layer := PixelLayer.new(project, "Isolated Pixel Layer")
	second_layer.index = project.layers.size()
	var second_index := second_layer.index
	project.layers.append(second_layer)
	for frame in project.frames:
		frame.cels.append(second_layer.new_empty_cel())
	project.order_layers()

	base_layer.set_auto_outline_settings(Color.BLUE, 2, true)
	base_layer.auto_outline_enabled = true
	check_true(
		not second_layer.auto_outline_enabled,
		"new sibling PixelLayer starts with Auto Outline disabled (layer-bound isolation)",
	)

	var cel0 := project.frames[project.current_frame].cels[0] as PixelCel
	var cel1 := project.frames[project.current_frame].cels[second_index] as PixelCel
	var orig_px0 := cel0.get_image().get_pixel(3, 3)
	cel0.get_image().set_pixel(3, 3, Color.RED)
	cel1.get_image().set_pixel(3, 3, Color.GREEN)

	var out0 := base_layer.display_effects(cel0)
	var out1 := second_layer.display_effects(cel1)
	check_eq(out0.get_pixel(3, 3), Color.RED, "layer 0 keeps its painted pixel")
	check_eq(out0.get_pixel(1, 3), Color.BLUE, "layer 0 renders 2px blue outline")
	check_eq(cel0.get_image().get_pixel(1, 3).a, 0.0, "layer 0 source pixels remain untouched")
	check_eq(out1.get_pixel(2, 3).a, 0.0, "layer 1 without Auto Outline stays un-outlined")

	# Cloning / duplicating via serialize + deserialize copies the layer's Auto Outline state.
	var cloned_layer := PixelLayer.new(project, "Cloned")
	cloned_layer.index = second_index
	var serialized_layer := base_layer.serialize()
	cloned_layer.deserialize(serialized_layer)
	check_true(cloned_layer.auto_outline_enabled, "cloned layer inherits auto_outline_enabled")
	check_true(
		cloned_layer.auto_outline_color.is_equal_approx(Color.BLUE),
		"cloned layer inherits auto_outline_color",
	)
	check_eq(cloned_layer.auto_outline_width, 2, "cloned layer inherits auto_outline_width")
	check_true(cloned_layer.auto_outline_diagonals, "cloned layer inherits auto_outline_diagonals")

	# Switching active layer immediately updates Effects menu checkbox state.
	if is_instance_valid(top):
		var effects_menu := top.effects_menu as PopupMenu
		var idx := effects_menu.get_item_index(top.EFFECTS_AUTO_OUTLINE_ID)
		project.current_layer = 0
		top.call("_sync_effects_auto_outline_item")
		check_true(
			effects_menu.is_item_checked(idx),
			"Effects menu checkbox is checked when selecting outlined layer 0",
		)
		project.current_layer = second_index
		top.call("_sync_effects_auto_outline_item")
		check_true(
			not effects_menu.is_item_checked(idx),
			"Effects menu checkbox unchecks when switching to non-outlined layer 1",
		)

	cel0.get_image().set_pixel(3, 3, orig_px0)
	project.current_layer = old_current_layer
	project.layers.remove_at(second_index)
	for frame in project.frames:
		frame.cels.remove_at(second_index)
	project.order_layers()
	base_layer.set_auto_outline_settings(old_color, old_width, old_diagonals)
	base_layer.auto_outline_enabled = old_enabled
	project.has_changed = old_changed
	top.call("_sync_effects_auto_outline_item")


func test_effects_large_checkbox_live_preview_confirm_cancel_and_wheel_dimming() -> void:
	var project := Global.current_project
	var top := Global.top_menu_container
	var timeline := Global.animation_timeline
	check_true(is_instance_valid(project), "active project exists")
	check_true(is_instance_valid(top), "TopMenuContainer exists")
	check_true(is_instance_valid(timeline), "AnimationTimeline exists")
	if not is_instance_valid(project) or not is_instance_valid(top):
		return

	var layer := project.get_active_pixel_layer()
	check_true(layer != null, "active layer is a PixelLayer")
	if layer == null:
		return

	var old_enabled := layer.auto_outline_enabled
	var old_color := layer.auto_outline_color
	var old_width := layer.auto_outline_width
	var old_diag := layer.auto_outline_diagonals
	var old_changed := project.has_changed

	layer.set_auto_outline_settings(Color.BLACK, 1, false)
	layer.auto_outline_enabled = false
	top.call("_sync_effects_auto_outline_item")

	var effects_menu := top.effects_menu as PopupMenu
	var outline_id: int = top.EFFECTS_AUTO_OUTLINE_ID
	var item_idx := effects_menu.get_item_index(outline_id)
	check_true(item_idx >= 0, "Auto Outline item is registered in Effects menu")
	var chk_icon := effects_menu.get_theme_icon(&"checked")
	check_true(
		chk_icon != null and chk_icon.get_size().x >= 20.0,
		"Effects menu uses enlarged touch-friendly checkbox icon (>= 20px)",
	)

	# 1. Tapping left enlarged checkbox toggles layer Auto Outline directly WITHOUT opening dialog.
	var click_chk := InputEventMouseButton.new()
	click_chk.button_index = MOUSE_BUTTON_LEFT
	click_chk.pressed = true
	click_chk.position = Vector2(14.0, 44.0)
	top.call("_on_effects_items_gui_input", click_chk)
	top.effects_menu_id_pressed(outline_id)
	await tree.process_frame
	check_true(layer.auto_outline_enabled, "tapping enlarged checkbox turns layer Auto Outline ON")
	check_true(
		effects_menu.is_item_checked(item_idx),
		"Effects menu checkbox updates immediately on standalone toggle",
	)
	check_true(
		top.auto_outline_dialog.node == null or not top.auto_outline_dialog.node.visible,
		"tapping enlarged checkbox does NOT open AutoOutlineDialog",
	)
	project.undo_redo.undo()
	check_true(not layer.auto_outline_enabled, "undo reverts standalone checkbox toggle to OFF")

	# 2. Tapping Auto Outline label when OFF opens dialog WITHOUT dimming, defaults ON for preview,
	#    and Canceling turns it back OFF and restores original parameters.
	Global.control.modulate = Color.WHITE
	var click_label := InputEventMouseButton.new()
	click_label.button_index = MOUSE_BUTTON_LEFT
	click_label.pressed = true
	click_label.position = Vector2(96.0, 44.0)
	top.call("_on_effects_items_gui_input", click_label)
	top.effects_menu_id_pressed(outline_id)
	await tree.process_frame

	var dlg := top.auto_outline_dialog.node as ConfirmationDialog
	check_true(dlg != null and dlg.visible, "tapping label opens ConfirmationDialog")
	check_true(
		Global.control.modulate.is_equal_approx(Color.WHITE),
		"opening AutoOutlineDialog keeps workspace un-dimmed for accurate color preview",
	)
	check_true(
		layer.auto_outline_enabled,
		"opening AutoOutlineDialog from OFF defaults layer Auto Outline ON for live preview",
	)
	if dlg != null:
		dlg.call("_on_auto_outline_color_changed", Color(0.9, 0.2, 0.2, 1.0))
		dlg.call("_on_auto_outline_width_changed", 4.0)
		dlg.call("_on_auto_outline_shape_selected", 1)
		check_eq(layer.auto_outline_width, 4, "live preview updates layer width immediately")
		dlg.canceled.emit()
		dlg.hide()
		await tree.process_frame
		check_true(
			not layer.auto_outline_enabled,
			"canceling AutoOutlineDialog turns layer Auto Outline back OFF",
		)
		check_eq(layer.auto_outline_width, 1, "canceling restores prior outline width")
		check_true(not layer.auto_outline_diagonals, "canceling restores prior neighbor mode")

		# 3. Re-open and Confirm: saves ON + chosen settings via UndoRedo!
		top.effects_menu_id_pressed(outline_id)
		await tree.process_frame
		check_true(layer.auto_outline_enabled, "re-opening again previews ON immediately")
		var chosen_color := Color(0.2, 0.8, 0.4, 1.0)
		dlg.call("_on_auto_outline_color_changed", chosen_color)
		dlg.call("_on_auto_outline_width_changed", 3.0)
		dlg.call("_on_auto_outline_shape_selected", 1)
		dlg.hide()
		dlg.confirmed.emit()
		await tree.process_frame
		check_true(layer.auto_outline_enabled, "confirming keeps layer Auto Outline ON")
		check_eq(layer.auto_outline_width, 3, "confirming commits chosen outline width")
		check_true(layer.auto_outline_diagonals, "confirming commits 8-way neighbor mode")
		check_true(
			layer.auto_outline_color.is_equal_approx(chosen_color),
			"confirming commits chosen outline color",
		)
		project.undo_redo.undo()
		check_true(not layer.auto_outline_enabled, "undo after confirm restores prior OFF state")
		check_eq(layer.auto_outline_width, 1, "undo after confirm restores prior width")
		project.undo_redo.redo()
		check_true(layer.auto_outline_enabled, "redo re-applies confirmed ON state")
		check_eq(layer.auto_outline_width, 3, "redo re-applies confirmed width")

	# 4. Verify ColorPicker HSV wheel shader inherits modulate when Global.dialog_open(true) runs.
	var color_panel := Global.control.find_child("Color Picker", true, false)
	if color_panel != null and "color_picker" in color_panel:
		var cp: ColorPicker = color_panel.color_picker
		var prev_shape := cp.picker_shape
		cp.picker_shape = ColorPicker.SHAPE_HSV_WHEEL
		color_panel.call("_on_shape_popup_menu_id_pressed", ColorPicker.SHAPE_HSV_WHEEL)
		await tree.process_frame
		var wheel_ctrl: Control = color_panel.hsv_wheel
		check_true(wheel_ctrl != null, "HSV wheel control is instantiated")
		if wheel_ctrl != null and wheel_ctrl.material is ShaderMaterial:
			var sm := wheel_ctrl.material as ShaderMaterial
			check_true(
				sm.shader != null and sm.shader.code.contains("phosprite_vertex_modulate"),
				"live HSV color wheel shader multiplies fragment COLOR by parent dim modulate",
			)
		cp.picker_shape = prev_shape
		color_panel.call("_on_shape_popup_menu_id_pressed", prev_shape)

	layer.set_auto_outline_settings(old_color, old_width, old_diag)
	layer.auto_outline_enabled = old_enabled
	project.has_changed = old_changed
	Global.control.modulate = Color.WHITE
	top.call("_sync_effects_auto_outline_item")
