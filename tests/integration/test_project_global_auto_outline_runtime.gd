extends "res://tests/test_base.gd"


func test_new_pixel_layer_inherits_project_outline_and_switching_layers_keeps_state() -> void:
	var project := Global.current_project
	check_true(is_instance_valid(project), "editor must have an active project")
	if not is_instance_valid(project) or project.frames.is_empty():
		return

	var old_enabled := project.auto_outline_enabled
	var old_color := project.auto_outline_color
	var old_width := project.auto_outline_width
	var old_diagonals := project.auto_outline_diagonals
	var old_changed := project.has_changed
	var old_layer := project.current_layer
	var new_layer := PixelLayer.new(project, "Auto Outline test layer")
	new_layer.index = project.layers.size()
	var new_index := new_layer.index

	# Set project-wide mode FIRST, then create the layer, matching the iPad bug.
	project.set_auto_outline_settings(Color.BLACK, 1, false)
	project.auto_outline_enabled = true
	project.layers.append(new_layer)
	for frame in project.frames:
		frame.cels.append(new_layer.new_empty_cel())
	project.order_layers()

	var cel := project.frames[project.current_frame].cels[new_index] as PixelCel
	check_true(cel != null, "new pixel layer has a drawable cel")
	if cel != null:
		var source := cel.get_image()
		source.set_pixel(3, 3, Color.RED)
		var outlined := new_layer.display_effects(cel)
		check_eq(outlined.get_pixel(3, 3), Color.RED, "new layer keeps its painted pixel")
		check_eq(outlined.get_pixel(2, 3), Color.BLACK, "new layer is automatically outlined")
		check_eq(source.get_pixel(2, 3).a, 0.0, "rendering does not change source pixels")

		new_layer.effects_enabled = false
		var disabled_local_effects := new_layer.display_effects(cel)
		check_eq(
			disabled_local_effects.get_pixel(2, 3),
			Color.BLACK,
			"project outline does not depend on local layer effect switch"
		)
		new_layer.effects_enabled = true

	# Keep the synthetic layer out of the live Timeline's visual child list.
	# Selecting it by index is enough to exercise the project-scoped property;
	# a real layer creation also inserts a corresponding Timeline card.
	project.current_layer = new_index
	check_true(project.auto_outline_enabled, "new selected layer retains project checkbox state")
	project.current_layer = old_layer
	check_true(project.auto_outline_enabled, "switching back retains project checkbox state")

	var metadata := project.serialize()
	check_true(bool(metadata.get("auto_outline_enabled", false)), "enabled state is saved")
	check_eq(metadata.get("auto_outline_color"), Color.BLACK.to_html(), "outline color is saved")
	check_eq(int(metadata.get("auto_outline_width", 0)), 1, "outline width is saved")

	project.auto_outline_enabled = false
	if cel != null:
		var without_outline := new_layer.display_effects(cel)
		check_eq(without_outline.get_pixel(2, 3).a, 0.0, "project toggle disables all outlines")

	project.current_layer = old_layer
	project.layers.remove_at(new_index)
	for frame in project.frames:
		frame.cels.remove_at(new_index)
	project.order_layers()
	project.set_auto_outline_settings(old_color, old_width, old_diagonals)
	project.auto_outline_enabled = old_enabled
	project.has_changed = old_changed


func test_effects_menu_auto_outline_dialog_and_timeline_button_end_to_end() -> void:
	var project := Global.current_project
	var top := Global.top_menu_container
	var timeline := Global.animation_timeline
	check_true(is_instance_valid(project), "active project exists")
	check_true(is_instance_valid(top), "TopMenuContainer exists")
	check_true(is_instance_valid(timeline), "AnimationTimeline exists")
	if not is_instance_valid(project) or not is_instance_valid(top):
		return

	var anim_fx := (
		timeline.get_node_or_null(
			(
				"TimelineContainer/TimelineButtons/LayerTools/MarginContainer/"
				+ "LayerSettingsContainer/LayerButtons/EffectsIconButton"
			)
		)
		as Button
	)
	check_true(anim_fx != null, "AnimationTimeline LayerButtons exposes EffectsIconButton")
	var strip := timeline.get_node_or_null("%SingleFrameLayerStrip") as Control
	var strip_fx := (
		strip.get_node_or_null("%EffectsIconButton") as Button if strip != null else null
	)
	check_true(strip_fx != null, "SingleFrameLayerStrip exposes EffectsIconButton next to Normal")

	var old_enabled := project.auto_outline_enabled
	var old_color := project.auto_outline_color
	var old_width := project.auto_outline_width
	var old_diag := project.auto_outline_diagonals
	var old_changed := project.has_changed
	project.auto_outline_enabled = false

	var effects_menu := top.effects_menu as PopupMenu
	var outline_id: int = top.EFFECTS_AUTO_OUTLINE_ID
	var item_idx := effects_menu.get_item_index(outline_id)
	check_true(item_idx >= 0, "Auto Outline item is registered in Effects menu")
	check_true(not effects_menu.is_item_checked(item_idx), "Effects checkmark starts unchecked")

	top.effects_menu_id_pressed(outline_id)
	await tree.process_frame
	var dlg := top.auto_outline_dialog.node as AcceptDialog
	check_true(dlg != null and dlg.visible, "selecting Auto Outline in Effects opens dialog")
	if dlg != null:
		var toggle := dlg.get_node("%AutoOutline") as CheckBox
		dlg.call("_on_auto_outline_toggled", true)
		check_true(project.auto_outline_enabled, "dialog enables project Auto Outline")
		check_true(
			effects_menu.is_item_checked(item_idx),
			"Effects menu checkmark tracks enabled project Auto Outline",
		)
		project.undo_redo.undo()
		check_true(not project.auto_outline_enabled, "undo disables project Auto Outline")
		check_true(not toggle.button_pressed, "dialog checkbox updates after undo")
		check_true(
			not effects_menu.is_item_checked(item_idx),
			"Effects menu checkmark updates after undo",
		)
		dlg.call("_on_auto_outline_color_changed", Color(0.2, 0.8, 0.4, 1.0))
		dlg.call("_on_auto_outline_width_changed", 3.0)
		dlg.call("_on_auto_outline_shape_selected", 1)
		check_eq(project.auto_outline_width, 3, "dialog updates project outline width")
		check_true(project.auto_outline_diagonals, "dialog updates 8-way neighbor mode")
		dlg.hide()
		await tree.process_frame

	project.set_auto_outline_settings(old_color, old_width, old_diag)
	project.auto_outline_enabled = old_enabled
	project.has_changed = old_changed
