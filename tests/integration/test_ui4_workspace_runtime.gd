extends "res://tests/test_base.gd"

const Builtins := preload("res://src/UI/Workspace/WorkspaceBuiltinModules.gd")
const Profile4 := preload("res://src/UI/Workspace/WorkspaceUIProfile4.gd")
const Migration := preload("res://src/UI/Workspace/WorkspaceEditorMigration.gd")


func test_ui4_has_independent_version_and_custom_layout_slot() -> void:
	var migration := Migration.new()
	check_eq(migration.get_ui_profile_implementation_version(4), 1, "UI4 versioned separately")
	check_true(migration.has_ui_profile_custom_composition(4), "UI4 must not inherit UI2/3 layouts")
	migration.free()


func test_ui4_fixed_u_frame_geometry_and_resize_rules() -> void:
	var root := Control.new()
	root.size = Vector2(1200.0, 800.0)
	tree.root.add_child(root)
	var manager := WorkspaceModuleManager.new()
	root.add_child(manager)
	check_true(Builtins.register_defaults(manager), "workspace modules register")
	for module_id in [
		Builtins.PALETTE_ID,
		Builtins.TOOLS_ID,
		Builtins.TIMELINE_ID,
		Builtins.RIGHT_TOOL_OPTIONS_ID,
	]:
		var content: Control
		if module_id == Builtins.PALETTE_ID:
			var palette_root := VBoxContainer.new()
			var swatches := Control.new()
			swatches.name = &"Palettes"
			swatches.size_flags_vertical = Control.SIZE_EXPAND_FILL
			palette_root.add_child(swatches)
			var picker := Control.new()
			picker.name = &"Color Picker"
			picker.size_flags_vertical = Control.SIZE_EXPAND_FILL
			palette_root.add_child(picker)
			content = palette_root
		else:
			content = Control.new()
		check_true(
			manager.adopt_module(module_id, content) != null,
			"runtime panel adopted: " + String(module_id)
		)
	var dock_host := WorkspaceDockHost.new()
	root.add_child(dock_host)
	dock_host.size = root.size
	dock_host.set_side_inset(Migration.WORKSPACE_SIDE_MARGIN)
	check_true(dock_host.setup(manager), "dock host setup")
	var surface := WorkspaceSurface.new()
	root.add_child(surface)
	check_true(surface.setup(manager, dock_host), "surface setup")
	# Reopen an older UI4 slot with a wider docked Tools module.
	check_true(
		surface.dock_module(
			Builtins.TOOLS_ID,
			WorkspaceDockLayout.DockZone.RIGHT,
			0,
			Vector2(220.0, 500.0),
			{},
			true
		),
		"simulate older saved wide UI4 Tools dock",
	)
	var ui4 := Profile4.new()
	root.add_child(ui4)
	check_true(ui4.setup(root, surface), "UI4 setup")
	check_true(ui4.activate(), "UI4 activates existing panels")
	await tree.process_frame

	check_true(dock_host.u_frame_layout_enabled, "UI4 geometry selected")
	var tools_definition := manager.get_definition(Builtins.TOOLS_ID)
	check_eq(
		tools_definition.get_constrained_size(Vector2(240.0, 360.0)).x,
		Migration.UI1_TOOLS_FIXED_WIDTH,
		"UI4 Tools width stays identical for every selected tool",
	)
	check_true(tools_definition.is_horizontal_resize_locked(), "UI4 width cannot expand by drag")
	check_eq(
		dock_host.layout.get_module_size(Builtins.TOOLS_ID).x,
		Migration.UI1_TOOLS_FIXED_WIDTH,
		"existing wide UI4 tool dock is reduced when activating the profile",
	)
	var left := dock_host._zone_hosts[WorkspaceDockLayout.DockZone.LEFT] as Control
	var right := dock_host._zone_hosts[WorkspaceDockLayout.DockZone.RIGHT] as Control
	var bottom := dock_host._zone_hosts[WorkspaceDockLayout.DockZone.BOTTOM] as Control
	var top_gap := WorkspaceDockHost.U_FRAME_TOP_GAP
	check_eq(dock_host.get_side_inset(), 0.0, "UI4 flushes side docks to screen edges")
	check_eq(left.position.x, 0.0, "left column sits flush against screen left edge")
	check_eq(left.position.y, top_gap, "left column preserves top gap below top bar")
	check_eq(
		left.size.y,
		dock_host.size.y - top_gap,
		"left column extends from top gap to bottom of screen",
	)
	check_eq(right.position.y, top_gap, "right tools align to the same top gap")
	check_eq(bottom.position.x, left.position.x + left.size.x, "timeline starts at palette edge")
	check_eq(bottom.position.y, right.position.y + right.size.y, "right tools end at timeline")
	check_eq(
		bottom.position.x + bottom.size.x,
		dock_host.size.x,
		"timeline fills flush to the right screen edge with no gap",
	)

	for module_id in [Builtins.PALETTE_ID, Builtins.TOOLS_ID, Builtins.TIMELINE_ID]:
		var module := manager.get_instance(module_id)
		check_eq(
			surface.get_module_placement(module_id),
			WorkspaceSurface.Placement.DOCKED,
			"UI4 pane is fixed dock: " + String(module_id)
		)
		check_true(not module.is_position_adjustment_enabled(), "fixed panel cannot move")

	var old_left_width := left.size.x
	var left_module := manager.get_instance(Builtins.PALETTE_ID)
	var left_hit := surface.get_docked_resize_edges(
		Builtins.PALETTE_ID, Vector2(left_module.size.x - 2.0, 68.0)
	)
	check_true(
		(left_hit & WorkspaceModule.ResizeEdge.RIGHT) != 0,
		"left palette right edge is resizable",
	)
	check_true(
		surface.resize_docked_module(
			Builtins.PALETTE_ID,
			dock_host.layout.get_module_size(Builtins.PALETTE_ID),
			Vector2(38.0, 0.0),
			WorkspaceModule.ResizeEdge.RIGHT
		),
		"right edge resize succeeds"
	)
	check_true(left.size.x > old_left_width, "left palette width changes")
	check_eq(bottom.position.x, left.position.x + left.size.x, "timeline follows left resize")

	var timeline_height := bottom.size.y
	check_true(
		surface.resize_docked_module(
			Builtins.TIMELINE_ID,
			dock_host.layout.get_module_size(Builtins.TIMELINE_ID),
			Vector2(0.0, -36.0),
			WorkspaceModule.ResizeEdge.TOP
		),
		"bottom bar top edge resize succeeds"
	)
	check_true(bottom.size.y > timeline_height, "timeline height changes independently")
	check_eq(
		left.size.y, dock_host.size.y - top_gap, "left height stays full after timeline resize"
	)

	# Simulate a portrait-size iPad: no U-frame panel should intrude into another.
	root.size = Vector2(768.0, 720.0)
	dock_host.size = root.size
	await tree.process_frame
	var timeline_module := manager.get_instance(Builtins.TIMELINE_ID)
	var tools_module := manager.get_instance(Builtins.TOOLS_ID)
	check_true(
		timeline_module.size.x <= bottom.size.x + 1.0,
		"portrait timeline must shrink to available width instead of overflowing",
	)
	check_true(
		tools_module.size.y <= right.size.y + 1.0,
		"portrait right tools must stop at timeline top edge",
	)
	check_eq(left.size.y, dock_host.size.y - top_gap, "portrait palette still spans full height")
	check_eq(right.size.x, Migration.UI1_TOOLS_FIXED_WIDTH, "portrait Tools retains fixed width")

	ui4.deactivate()
	check_true(not dock_host.u_frame_layout_enabled, "UI4 geometry disabled on exit")
	check_eq(
		dock_host.get_side_inset(), Migration.WORKSPACE_SIDE_MARGIN, "side inset restores on exit"
	)
	check_true(
		manager.get_instance(Builtins.PALETTE_ID).is_position_adjustment_enabled(),
		"legacy palette positioning restored"
	)
	manager.destroy_all_modules()
	root.free()


func test_ui4_preview_palette_split_handle_drags_from_live_height_without_dead_zone() -> void:
	var root := Control.new()
	root.size = Vector2(1200.0, 800.0)
	tree.root.add_child(root)
	var manager := WorkspaceModuleManager.new()
	root.add_child(manager)
	check_true(Builtins.register_defaults(manager), "workspace modules register")
	var preview_content := Control.new()
	preview_content.custom_minimum_size = Vector2(200.0, 220.0)
	check_true(
		manager.adopt_module(Builtins.PREVIEW_ID, preview_content) != null, "preview adopted"
	)
	var palette_root := VBoxContainer.new()
	var swatches := Control.new()
	swatches.name = &"Palettes"
	swatches.size_flags_vertical = Control.SIZE_EXPAND_FILL
	palette_root.add_child(swatches)
	var picker := Control.new()
	picker.name = &"Color Picker"
	picker.size_flags_vertical = Control.SIZE_EXPAND_FILL
	palette_root.add_child(picker)
	check_true(manager.adopt_module(Builtins.PALETTE_ID, palette_root) != null, "palette adopted")
	for module_id in [Builtins.TOOLS_ID, Builtins.TIMELINE_ID, Builtins.RIGHT_TOOL_OPTIONS_ID]:
		check_true(
			manager.adopt_module(module_id, Control.new()) != null, "adopted: " + String(module_id)
		)
	var dock_host := WorkspaceDockHost.new()
	root.add_child(dock_host)
	dock_host.size = root.size
	check_true(dock_host.setup(manager), "dock host setup")
	var surface := WorkspaceSurface.new()
	root.add_child(surface)
	check_true(surface.setup(manager, dock_host), "surface setup")
	var ui4 := Profile4.new()
	root.add_child(ui4)
	check_true(ui4.setup(root, surface), "UI4 setup")
	check_true(ui4.activate(), "UI4 activates with preview + palette")
	ui4._apply_live_palette_presentation()
	await tree.process_frame
	await tree.process_frame

	var preview_module := manager.get_instance(Builtins.PREVIEW_ID)
	var handle := ui4._preview_split_handle
	check_true(is_instance_valid(handle) and handle.visible, "preview split handle is visible")
	var initial_h := preview_module.size.y
	check_true(
		initial_h > Profile4.PREVIEW_HEIGHT,
		"expanded preview content naturally exceeds default PREVIEW_HEIGHT",
	)
	var start_pos := handle.get_global_transform_with_canvas() * (handle.size * 0.5)
	var press := InputEventScreenTouch.new()
	press.index = 0
	press.pressed = true
	press.position = start_pos
	ui4._input(press)
	check_eq(ui4._preview_split_drag_touch, 0, "touch press captures preview split handle")

	var drag_down := InputEventScreenDrag.new()
	drag_down.index = 0
	drag_down.position = start_pos + Vector2(0.0, 60.0)
	drag_down.relative = Vector2(0.0, 60.0)
	ui4._input(drag_down)
	await tree.process_frame
	var down_h := preview_module.size.y
	var down_layout := dock_host.layout.get_module_size(Builtins.PREVIEW_ID)
	check_true(
		down_h >= initial_h + 55.0,
		(
			(
				"dragging down 60px immediately grows preview "
				+ "(initial=%.1f down=%.1f layout=%.1f min=%.1f left=%.1f)"
			)
			% [
				initial_h,
				down_h,
				down_layout.y,
				preview_module.custom_minimum_size.y,
				dock_host.get_zone_host(WorkspaceDockLayout.DockZone.LEFT).size.y,
			]
		),
	)

	var drag_up := InputEventScreenDrag.new()
	drag_up.index = 0
	drag_up.position = start_pos + Vector2(0.0, 20.0)
	drag_up.relative = Vector2(0.0, -40.0)
	ui4._input(drag_up)
	await tree.process_frame
	var up_h := preview_module.size.y
	var up_layout := dock_host.layout.get_module_size(Builtins.PREVIEW_ID)
	check_true(
		up_h <= initial_h + 25.0 and up_h >= initial_h + 15.0,
		(
			"dragging back up immediately shrinks preview (initial=%.1f up=%.1f layout=%.1f min=%.1f)"
			% [initial_h, up_h, up_layout.y, preview_module.custom_minimum_size.y]
		),
	)

	var release := InputEventScreenTouch.new()
	release.index = 0
	release.pressed = false
	release.position = drag_up.position
	ui4._input(release)
	check_eq(ui4._preview_split_drag_touch, -1, "touch release ends preview split drag")

	ui4.deactivate()
	manager.destroy_all_modules()
	root.free()


func test_ui4_palette_color_split_handle_tracks_finger_position_one_to_one() -> void:
	if Global.config_cache.has_section("ui4"):
		Global.config_cache.erase_section("ui4")
		Global.config_cache.save(Global.CONFIG_PATH)
	var root := Control.new()
	root.size = Vector2(1200.0, 800.0)
	tree.root.add_child(root)
	var manager := WorkspaceModuleManager.new()
	root.add_child(manager)
	check_true(Builtins.register_defaults(manager), "workspace modules register")
	var preview_content := Control.new()
	preview_content.custom_minimum_size = Vector2(200.0, 180.0)
	check_true(
		manager.adopt_module(Builtins.PREVIEW_ID, preview_content) != null, "preview adopted"
	)
	var palette_root := VBoxContainer.new()
	var swatches := Control.new()
	swatches.name = &"Palettes"
	swatches.size_flags_vertical = Control.SIZE_EXPAND_FILL
	palette_root.add_child(swatches)
	var sep := HSeparator.new()
	palette_root.add_child(sep)
	var picker := Control.new()
	picker.name = &"Color Picker"
	picker.size_flags_vertical = Control.SIZE_EXPAND_FILL
	palette_root.add_child(picker)
	check_true(manager.adopt_module(Builtins.PALETTE_ID, palette_root) != null, "palette adopted")
	for module_id in [Builtins.TOOLS_ID, Builtins.TIMELINE_ID, Builtins.RIGHT_TOOL_OPTIONS_ID]:
		check_true(
			manager.adopt_module(module_id, Control.new()) != null, "adopted: " + String(module_id)
		)
	var dock_host := WorkspaceDockHost.new()
	root.add_child(dock_host)
	dock_host.size = root.size
	check_true(dock_host.setup(manager), "dock host setup")
	var surface := WorkspaceSurface.new()
	root.add_child(surface)
	check_true(surface.setup(manager, dock_host), "surface setup")
	var ui4 := Profile4.new()
	root.add_child(ui4)
	check_true(ui4.setup(root, surface), "UI4 setup")
	check_true(ui4.activate(), "UI4 activates")
	ui4._apply_live_palette_presentation()
	await tree.process_frame
	await tree.process_frame

	var split_handle := ui4._split_handle
	check_true(is_instance_valid(split_handle), "palette-color split handle exists")
	var initial_seam_y: float = swatches.global_position.y + swatches.size.y
	var start_pos := split_handle.get_global_transform_with_canvas() * (split_handle.size * 0.5)
	var press := InputEventScreenTouch.new()
	press.index = 0
	press.pressed = true
	press.position = start_pos
	ui4._input(press)
	check_eq(ui4._split_drag_touch, 0, "touch press captures palette-color split handle")

	# Emulated mouse motion during an active touch drag must NOT double-move the split.
	var emu_motion := InputEventMouseMotion.new()
	emu_motion.device = InputEvent.DEVICE_ID_EMULATION
	emu_motion.position = start_pos + Vector2(0.0, 50.0)
	emu_motion.relative = Vector2(0.0, 50.0)
	ui4._on_split_handle_input(emu_motion)

	var drag := InputEventScreenDrag.new()
	drag.index = 0
	drag.position = start_pos + Vector2(0.0, 50.0)
	drag.relative = Vector2(0.0, 50.0)
	ui4._input(drag)
	await tree.process_frame
	await tree.process_frame
	var moved_seam_y: float = swatches.global_position.y + swatches.size.y
	check_almost_eq(
		moved_seam_y,
		initial_seam_y + 50.0,
		4.0,
		"palette-color seam tracks finger 1:1 without double-scaling or drift",
	)

	var release := InputEventScreenTouch.new()
	release.index = 0
	release.pressed = false
	release.position = drag.position
	ui4._input(release)
	check_eq(ui4._split_drag_touch, -1, "touch release ends palette-color split drag")

	ui4.deactivate()
	manager.destroy_all_modules()
	root.queue_free()
	if Global.config_cache.has_section("ui4"):
		Global.config_cache.erase_section("ui4")
		Global.config_cache.save(Global.CONFIG_PATH)
