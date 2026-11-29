extends "res://tests/test_base.gd"

const MainScript := preload("res://src/Main.gd")
const PalettePanelScript := preload("res://src/Palette/PalettePanel.gd")
const PixelDraw := preload("res://src/UI/DesignSystem/PhospriteDraw.gd")
const Tokens := preload("res://src/UI/DesignSystem/PhospriteTokens.gd")
const Builtins := preload("res://src/UI/Workspace/WorkspaceBuiltinModules.gd")
const Definition := preload("res://src/UI/Workspace/WorkspaceModuleDefinition.gd")
const Manager := preload("res://src/UI/Workspace/WorkspaceModuleManager.gd")
const DockLayout := preload("res://src/UI/Workspace/WorkspaceDockLayout.gd")
const DockHost := preload("res://src/UI/Workspace/WorkspaceDockHost.gd")
const Surface := preload("res://src/UI/Workspace/WorkspaceSurface.gd")
const Store := preload("res://src/UI/Workspace/WorkspaceLayoutStore.gd")
const Profile4 := preload("res://src/UI/Workspace/WorkspaceUIProfile4.gd")
const WindowBridge := preload("res://src/UI/Workspace/WorkspaceWindowMenuBridge.gd")
const MigrationFixture := preload("res://tests/unit/test_p2_g_live_workspace_migration.gd")

const TEST_CONFIG_PATH := "user://p1_ws_safe_perf_test_config.ini"
const TEST_PRESET_DIR := "user://p1_ws_safe_perf_test_presets"


class DrawRecorder:
	extends RefCounted
	var rects: Array[Rect2i] = []
	var colors: Array[Color] = []

	func draw_rect(rect: Rect2, color: Color) -> void:
		rects.append(Rect2i(rect.position.round(), rect.size.round()))
		colors.append(color)


class FakeManagedAppShell:
	extends "res://src/AppShell/AppShellController.gd"
	var managed_storage_enabled := true
	var imported_paths: Array[String] = []
	var enter_flags: Array[bool] = []

	func _init() -> void:
		managed_mode = true

	func handoff_import_path(source_path: String, enter_editor := true) -> bool:
		imported_paths.append(source_path)
		enter_flags.append(enter_editor)
		return true


class FakeBatchAppShell:
	extends "res://src/AppShell/AppShellController.gd"
	var picked_batches: Array[PackedStringArray] = []

	func _init() -> void:
		managed_mode = true

	func _on_native_files_picked(paths: PackedStringArray) -> void:
		picked_batches.append(paths)


func _make_workspace(host_size := Vector2(1200.0, 800.0)) -> Dictionary:
	_cleanup_store_files()
	var manager := Manager.new()
	var host := DockHost.new()
	var surface := Surface.new()
	var store := Store.new()
	Builtins.register_defaults(manager)
	host.size = host_size
	check_true(host.setup(manager), "dock host initializes")
	check_true(surface.setup(manager, host), "workspace surface initializes")
	check_true(
		store.setup(surface, ConfigFile.new(), TEST_CONFIG_PATH, TEST_PRESET_DIR),
		"layout store initializes"
	)
	store.autosave_enabled = false
	return {"manager": manager, "host": host, "surface": surface, "store": store}


func _free_workspace(ws: Dictionary) -> void:
	var store: WorkspaceLayoutStore = ws["store"]
	var manager: WorkspaceModuleManager = ws["manager"]
	var host: WorkspaceDockHost = ws["host"]
	var surface: WorkspaceSurface = ws["surface"]
	store.free()
	manager.destroy_all_modules()
	surface.free()
	host.free()
	manager.free()
	_cleanup_store_files()


func _cleanup_store_files() -> void:
	if FileAccess.file_exists(TEST_CONFIG_PATH):
		DirAccess.remove_absolute(TEST_CONFIG_PATH)
	if not DirAccess.dir_exists_absolute(TEST_PRESET_DIR):
		return
	for file_name in DirAccess.get_files_at(TEST_PRESET_DIR):
		DirAccess.remove_absolute(TEST_PRESET_DIR.path_join(file_name))
	DirAccess.remove_absolute(TEST_PRESET_DIR)


func _snapshot_placement(snapshot: Dictionary, module_id: StringName) -> String:
	for entry_variant: Variant in snapshot.get("modules", []):
		if entry_variant is Dictionary:
			var entry := entry_variant as Dictionary
			if StringName(str(entry.get("id", ""))) == module_id:
				return str(entry.get("placement", ""))
	return ""


func _legacy_outline_image(size: Vector2i, unit: int, mode: StringName) -> Dictionary:
	var image := Image.create(size.x, size.y, false, Image.FORMAT_RGBA8)
	image.fill(Color.TRANSPARENT)
	var accent := Tokens.color(mode, &"accent_primary")
	var cutoffs := Tokens.corner_cutoffs(Tokens.TIER_M, unit)
	var call_count := 0
	if size.x >= 8 and size.y >= 8:
		for y in range(size.y):
			var cut := PixelDraw._cutoff(y, size.y, cutoffs)
			for x in range(cut, size.x - cut):
				if x < cut + unit or x >= size.x - cut - unit or y < unit or y >= size.y - unit:
					image.set_pixel(x, y, accent)
					call_count += 1
	return {"image": image, "calls": call_count}


func _legacy_silhouette_image(
	canvas_size: Vector2i, rect: Rect2i, fill: Color, unit: int
) -> Dictionary:
	var image := Image.create(canvas_size.x, canvas_size.y, false, Image.FORMAT_RGBA8)
	image.fill(Color.TRANSPARENT)
	var cutoffs := Tokens.corner_cutoffs(Tokens.TIER_S, unit)
	var call_count := 0
	for y in range(rect.size.y):
		var cut := PixelDraw._cutoff(y, rect.size.y, cutoffs)
		var width := rect.size.x - cut * 2
		if width > 0:
			call_count += 1
			for x in range(rect.position.x + cut, rect.position.x + cut + width):
				image.set_pixel(x, rect.position.y + y, fill)
	return {"image": image, "calls": call_count}


func _rasterize_recorder(size: Vector2i, recorder: DrawRecorder) -> Dictionary:
	var image := Image.create(size.x, size.y, false, Image.FORMAT_RGBA8)
	image.fill(Color.TRANSPARENT)
	var overlap_pixels := 0
	for idx in recorder.rects.size():
		var r := recorder.rects[idx]
		var col := recorder.colors[idx]
		for y in range(r.position.y, r.end.y):
			for x in range(r.position.x, r.end.x):
				if x >= 0 and x < size.x and y >= 0 and y < size.y:
					if image.get_pixel(x, y).a > 0.0:
						overlap_pixels += 1
					image.set_pixel(x, y, col)
	return {"image": image, "overlaps": overlap_pixels}


func test_workspace_surface_auto_expands_collapsed_module_on_dock_and_float() -> void:
	var ws := _make_workspace()
	var manager: WorkspaceModuleManager = ws["manager"]
	var host: WorkspaceDockHost = ws["host"]
	var surface: WorkspaceSurface = ws["surface"]

	check_true(
		surface.dock_module(Builtins.PREVIEW_ID, DockLayout.DockZone.LEFT, 0, Vector2(236, 184)),
		"Preview docks in UI4 left slot"
	)
	var preview := manager.get_instance(Builtins.PREVIEW_ID)
	check_true(surface.collapse_module(Builtins.PREVIEW_ID), "Preview collapses in UI4")
	check_true(preview.is_content_collapsed(), "Preview content is marked collapsed")
	check_true(not preview.get_content().visible, "collapsed Preview hides body")

	# Direct float_module (e.g. switching from UI4 collapsed -> UI1 floating) must unfold content.
	var float_target := Rect2(420.0, 160.0, 320.0, 220.0)
	check_true(
		surface.float_module(Builtins.PREVIEW_ID, float_target),
		"collapsed docked Preview transitions cleanly to floating"
	)
	check_true(not preview.is_content_collapsed(), "floating Preview unfolds collapsed flag")
	check_true(preview.get_content().visible, "floating Preview restores body visibility")
	check_eq(
		surface.get_floating_rect(Builtins.PREVIEW_ID),
		float_target,
		"floating Preview adopts full target size instead of 28px header height"
	)

	# Collapse while floating, then direct dock_module back to UI4 left slot.
	check_true(surface.collapse_module(Builtins.PREVIEW_ID), "floating Preview collapses")
	check_true(preview.is_content_collapsed(), "floating Preview enters collapsed state")
	check_true(
		surface.dock_module(Builtins.PREVIEW_ID, DockLayout.DockZone.LEFT, 0, Vector2(236, 184)),
		"collapsed floating Preview docks back into left column"
	)
	check_true(not preview.is_content_collapsed(), "re-docked Preview unfolds collapsed flag")
	check_true(preview.get_content().visible, "re-docked Preview restores body visibility")
	check_eq(
		host.layout.get_module_size(Builtins.PREVIEW_ID),
		Vector2(236.0, 184.0),
		"re-docked Preview restores full 184px height instead of wedging at 28px"
	)
	_free_workspace(ws)


func test_narrow_viewport_suspends_floating_module_without_persisting_none_and_restores() -> void:
	var ws := _make_workspace(Vector2(1100.0, 760.0))
	var manager: WorkspaceModuleManager = ws["manager"]
	var host: WorkspaceDockHost = ws["host"]
	var surface: WorkspaceSurface = ws["surface"]
	var store: WorkspaceLayoutStore = ws["store"]

	var remembered := Rect2(420.0, 180.0, 328.0, 220.0)
	check_true(
		surface.float_module(Builtins.PREVIEW_ID, remembered),
		"Preview floats in wide landscape viewport"
	)
	var preview := manager.get_instance(Builtins.PREVIEW_ID)
	check_true(preview.visible, "Preview starts visible")

	# Simulate narrow Split View that cannot fit Preview's minimum width.
	host.size = Vector2(140.0, 760.0)
	surface.refresh_floating_bounds()
	check_true(
		surface.is_module_suspended(Builtins.PREVIEW_ID),
		"narrow Split View temporarily suspends floating Preview"
	)
	check_true(not preview.visible, "suspended floating Preview is hidden visually")
	check_true(
		not surface.is_module_parked(Builtins.PREVIEW_ID),
		"suspended module is not permanently parked as user-closed"
	)
	check_eq(
		surface.get_module_placement(Builtins.PREVIEW_ID),
		Surface.Placement.FLOATING,
		"suspended module retains logical FLOATING placement"
	)
	check_eq(
		_snapshot_placement(store.capture_snapshot(), Builtins.PREVIEW_ID),
		"floating",
		"WorkspaceLayoutStore never persists 'none' during narrow Split View suspension"
	)

	# Widening Split View restores Preview automatically to its remembered floating rect.
	host.size = Vector2(1100.0, 760.0)
	surface.refresh_floating_bounds()
	check_true(
		not surface.is_module_suspended(Builtins.PREVIEW_ID),
		"widening viewport clears temporary suspension"
	)
	check_true(preview.visible, "widening viewport reveals Preview again")
	check_eq(
		surface.get_floating_rect(Builtins.PREVIEW_ID),
		remembered,
		"widening viewport restores the original floating rect"
	)

	# Also verify UI3 exclusion-rect narrow suspension and recovery.
	host.size = Vector2(260.0, 760.0)
	surface.set_floating_exclusion_rect(&"ui3.quick_controls", Rect2(0.0, 0.0, 140.0, 760.0))
	check_true(
		surface.is_module_suspended(Builtins.PREVIEW_ID),
		"exclusion + narrow Split View suspends conflicting floating Preview"
	)
	check_true(not preview.visible, "Preview hides instead of covering fixed UI3 quick strip")
	surface.set_floating_exclusion_rect(&"ui3.quick_controls", Rect2())
	host.size = Vector2(1100.0, 760.0)
	surface.refresh_floating_bounds()
	check_true(preview.visible, "releasing exclusion + restoring width brings Preview back")

	# Explicit user close (park_module) still clears placement to NONE.
	check_true(surface.park_module(Builtins.PREVIEW_ID), "explicit close parks Preview")
	check_eq(
		_snapshot_placement(store.capture_snapshot(), Builtins.PREVIEW_ID),
		"none",
		"explicit user close persists 'none'"
	)
	_free_workspace(ws)


func test_ui4_preview_upward_shrink_saves_clamped_target_height_without_rebound() -> void:
	var prev_saved: Variant = Global.config_cache.get_value("ui4", "preview_height", null)
	var root := Control.new()
	root.size = Vector2(1200.0, 800.0)
	tree.root.add_child(root)

	var manager := Manager.new()
	root.add_child(manager)
	check_true(Builtins.register_defaults(manager), "register workspace builtins")
	var preview_content := Control.new()
	preview_content.custom_minimum_size = Vector2(150.0, 80.0)
	check_true(
		manager.adopt_module(Builtins.PREVIEW_ID, preview_content) != null, "adopt preview content"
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
	check_true(manager.adopt_module(Builtins.PALETTE_ID, palette_root) != null, "adopt palette")
	for module_id in [Builtins.TOOLS_ID, Builtins.TIMELINE_ID, Builtins.RIGHT_TOOL_OPTIONS_ID]:
		check_true(
			manager.adopt_module(module_id, Control.new()) != null,
			"adopt module: " + String(module_id)
		)

	var dock_host := DockHost.new()
	root.add_child(dock_host)
	dock_host.size = root.size
	check_true(dock_host.setup(manager), "dock host setup")
	var surface := Surface.new()
	root.add_child(surface)
	check_true(surface.setup(manager, dock_host), "surface setup")

	Global.config_cache.set_value("ui4", "preview_height", 220.0)
	var ui4 := Profile4.new()
	root.add_child(ui4)
	check_true(ui4.setup(root, surface), "UI4 setup")
	check_true(ui4.activate(), "UI4 activate")
	ui4._apply_live_palette_presentation()
	await tree.process_frame

	var preview_module := manager.get_instance(Builtins.PREVIEW_ID)
	check_true(preview_module.size.y >= 210.0, "Preview starts at 220px height")

	# Shrink Preview upward to 132px and end drag immediately before deferred container relayout;
	# _end_preview_split_drag must save cur.y (132px) rather than rebounding to preview_module.size.y.
	ui4._set_preview_split_height(132.0, false)
	ui4._end_preview_split_drag()
	var persisted_h := float(Global.config_cache.get_value("ui4", "preview_height", 0.0))
	check_almost_eq(
		persisted_h,
		132.0,
		0.5,
		"shrinking UI4 Preview upward saves clamped target cur.y without maxf rebound"
	)

	var disk_cfg := ConfigFile.new()
	if disk_cfg.load(Global.CONFIG_PATH) == OK:
		check_almost_eq(
			float(disk_cfg.get_value("ui4", "preview_height", 0.0)),
			132.0,
			0.5,
			"UI4 preview_height flushes to Global.CONFIG_PATH"
		)

	ui4.deactivate()
	manager.destroy_all_modules()
	root.free()
	if prev_saved == null:
		if Global.config_cache.has_section_key("ui4", "preview_height"):
			Global.config_cache.erase_section_key("ui4", "preview_height")
	else:
		Global.config_cache.set_value("ui4", "preview_height", prev_saved)


func test_window_menu_bridge_enforces_active_profile_and_preserves_collapsed_visibility() -> void:
	var harness := MigrationFixture.new()
	var fixture := harness._make_live_fixture()
	var root := fixture["root"] as Control
	var migration := fixture["migration"] as WorkspaceEditorMigration
	var surface := fixture["surface"] as WorkspaceSurface
	var manager := fixture["manager"] as WorkspaceModuleManager
	var store := fixture["store"] as WorkspaceLayoutStore
	_cleanup_store_files()
	DirAccess.make_dir_recursive_absolute(TEST_PRESET_DIR)
	store.preset_directory = TEST_PRESET_DIR

	var top_stub := Control.new()
	top_stub.set_script(GDScript.new())
	var bridge := WindowBridge.new()
	root.add_child(bridge)
	bridge.migration = migration
	bridge.store = store
	bridge.manager = manager
	bridge.surface = surface
	bridge.window_menu = PopupMenu.new()
	bridge.panels_submenu = PopupMenu.new()
	bridge.layouts_submenu = PopupMenu.new()
	root.add_child(bridge.window_menu)
	root.add_child(bridge.panels_submenu)
	root.add_child(bridge.layouts_submenu)

	# Collapse Preview in UI1 and save a named preset.
	check_true(surface.collapse_module(Builtins.PREVIEW_ID), "collapse Preview in UI1")
	var preview_module := manager.get_instance(Builtins.PREVIEW_ID)
	check_true(not preview_module.get_content().visible, "collapsed Preview body is hidden")
	check_true(store.save_preset("FoldedPreview"), "save FoldedPreview preset")

	# Expand Preview, then reload the preset through bridge reconciliation: body must remain hidden!
	check_true(surface.restore_module(Builtins.PREVIEW_ID), "expand Preview before preset load")
	check_true(preview_module.get_content().visible, "expanded Preview body is visible")
	bridge._rebuild_layouts_menu()
	bridge._on_layouts_submenu_id_pressed(1)
	check_eq(
		surface.get_module_placement(Builtins.PREVIEW_ID),
		Surface.Placement.COLLAPSED,
		"preset restores COLLAPSED placement"
	)
	check_true(
		not preview_module.get_content().visible,
		"bridge must not clobber collapsed panel content.visible to true"
	)

	# Activate UI4 and load a UI1 floating preset: UI4 fixed-dock constraints must remain enforced.
	check_true(migration.activate_ui_profile(4), "activate UI4 profile")
	bridge._on_layouts_submenu_id_pressed(1)
	check_eq(
		surface.get_module_placement(Builtins.PALETTE_ID),
		Surface.Placement.DOCKED,
		"loading a UI1 preset inside UI4 re-enforces UI4 docked Palette"
	)
	check_eq(
		surface.get_module_placement(Builtins.TOOLS_ID),
		Surface.Placement.DOCKED,
		"loading a UI1 preset inside UI4 re-enforces UI4 docked Tools"
	)
	check_true(
		surface.is_module_parked(Builtins.RIGHT_TOOL_OPTIONS_ID),
		"loading a preset inside UI4 keeps right tool options parked"
	)

	top_stub.free()
	harness._free_fixture(fixture)
	harness.free()
	_cleanup_store_files()


func test_managed_files_dropped_and_ios_file_dialog_guards() -> void:
	var main_node := MainScript.new()
	var fake_shell := FakeManagedAppShell.new()
	main_node.add_child(fake_shell)
	main_node.set(&"app_shell_controller", fake_shell)

	check_true(main_node.uses_managed_storage(), "Main detects managed storage from AppShell")
	main_node._on_files_dropped(PackedStringArray(["user://a.pxo", "user://b.png"]))
	check_eq(
		fake_shell.imported_paths,
		["user://a.pxo", "user://b.png"],
		"managed _on_files_dropped forwards external paths to AppShell instead of unmanaged OpenSave"
	)
	check_eq(
		fake_shell.enter_flags,
		[false, true],
		"multi-file managed drop enters editor only on the final item"
	)

	var batch_shell := FakeBatchAppShell.new()
	main_node.add_child(batch_shell)
	main_node.set(&"app_shell_controller", batch_shell)
	main_node._on_files_dropped(PackedStringArray(["user://batch.aseprite"]))
	check_eq(
		batch_shell.picked_batches.size(),
		1,
		"managed _on_files_dropped prefers batch native import hook when available"
	)
	main_node.free()

	var top_src := FileAccess.get_file_as_string(
		"res://src/UI/TopMenuContainer/TopMenuContainer.gd"
	)
	check_has(
		top_src,
		"request_managed_project_open",
		"TopMenuContainer routes managed Cmd+O away from desktop open_sprite_dialog"
	)
	check_has(
		top_src,
		"request_managed_save",
		"TopMenuContainer routes managed Cmd+S / Cmd+Shift+S away from desktop save_sprite_dialog"
	)

	var palette_src := FileAccess.get_file_as_string("res://src/Palette/PalettePanel.gd")
	check_has(
		palette_src,
		"_apply_ios_edit_palette_policy",
		"PalettePanel intercepts desktop ExportFileDialog and sandbox paths on iOS"
	)
	check_has(
		palette_src,
		"_share_current_palette_ios",
		"PalettePanel replaces desktop palette FileDialog export with native ShareService on iOS"
	)
	var panel_probe := PalettePanelScript.new()
	panel_probe._force_ios_palette_mode = true
	check_true(panel_probe._is_ios_palette_mode(), "PalettePanel iOS policy flag activates cleanly")
	panel_probe.free()


func test_mobile_safe_area_all_window_modes_and_ios_auto_display_scale() -> void:
	# Fullscreen iPad Pro (2388x1668 @ 2x -> 1194x834 logical; top 48px=24pt, bottom 40px=20pt)
	var full_safe := MainScript.compute_mobile_safe_shell_rect(
		Vector2(1194.0, 834.0), Rect2i(0, 0, 2388, 1668), Rect2i(0, 48, 2388, 1580), 2.0
	)
	check_eq(
		full_safe.position,
		Vector2(0.0, 24.0),
		"fullscreen safe rect insets 24pt from top status bar and multitasking dots"
	)
	check_eq(
		full_safe.size,
		Vector2(1194.0, 790.0),
		"fullscreen safe rect preserves 20pt bottom Home Indicator clearance instead of maxf swallow"
	)

	# Split View 1/3 width (MODE_WINDOWED: 640x1668 physical @ 2x -> 320x834 logical)
	var split_safe := MainScript.compute_mobile_safe_shell_rect(
		Vector2(320.0, 834.0), Rect2i(0, 0, 640, 1668), Rect2i(0, 48, 640, 1580), 2.0
	)
	check_eq(
		split_safe,
		Rect2(0.0, 24.0, 320.0, 790.0),
		"Split View windowed mode also protects top multitasking pill and bottom Home Indicator"
	)

	# Stage Manager offset window intersecting screen-space safe area
	var stage_safe := MainScript.compute_mobile_safe_shell_rect(
		Vector2(800.0, 600.0), Rect2i(200, 20, 1600, 1200), Rect2i(0, 48, 2388, 1580), 2.0
	)
	check_eq(
		stage_safe.position,
		Vector2(0.0, 14.0),
		"Stage Manager window clips top overlap against screen safe area"
	)
	check_eq(
		stage_safe.size,
		Vector2(800.0, 586.0),
		"Stage Manager window preserves full safe interior height"
	)

	# Auto display scale must include iOS so narrow Split View does not drop to 1.0x.
	check_almost_eq(
		Global._get_auto_display_scale("iOS", 2.0, 264, Vector2i(640, 2048)),
		2.0,
		0.01,
		"iOS narrow Split View retains 2.0x Retina scale instead of falling back to 1.0x"
	)
	check_almost_eq(
		Global._get_auto_display_scale("iOS", 1.0, 264, Vector2i(640, 2048)),
		2.0,
		0.01,
		"iOS fallback with DPI >= 192 still enforces 2.0x scale"
	)
	check_almost_eq(
		Global._get_auto_display_scale("Linux", 1.0, 96, Vector2i(1280, 720)),
		1.0,
		0.01,
		"standard 96 DPI desktop keeps 1.0x scale"
	)

	var main_src := FileAccess.get_file_as_string("res://src/Main.gd")
	check_has(
		main_src,
		"func _handle_window_config(",
		"Main isolates mobile window config guard so desktop size/pos are skipped on mobile"
	)


func test_project_godot_ios_gestures_refresh_rate_and_global_low_power_defaults() -> void:
	var project_text := FileAccess.get_file_as_string("res://project.godot")
	check_has(
		project_text,
		"window/ios/suppress_ui_gesture=true",
		"project.godot enables system edge gesture deferral on iPadOS"
	)
	check_has(
		project_text,
		"window/ios/allow_high_refresh_rate=true",
		"project.godot enables ProMotion 120Hz refresh rate on iPadOS"
	)
	check_has(
		project_text,
		"run/low_processor_mode=true",
		"project.godot enables low processor usage mode when idle"
	)
	check_true(
		not project_text.contains("run/low_processor_mode.mobile=false"),
		"project.godot must not disable low processor mode on mobile"
	)

	var global_src := FileAccess.get_file_as_string("res://src/Autoload/Global.gd")
	check_has(
		global_src,
		"var update_continuously := false:",
		"Global defaults update_continuously to false on all platforms including iPad"
	)
	check_has(
		global_src,
		"OS.low_processor_usage_mode = !value",
		"Global applies low_processor_usage_mode = !value on mobile and desktop alike"
	)
	check_true(
		not global_src.contains('OS.low_processor_usage_mode = false if OS.has_feature("mobile")'),
		"mobile must not force OS.low_processor_usage_mode = false"
	)


func test_phosprite_draw_merged_rects_match_per_pixel_reference_and_cut_draw_calls() -> void:
	var prev_unit := Global.pixel_ui_unit
	for unit in [1, 2, 3]:
		Global.pixel_ui_unit = unit
		for dims in [
			Vector2i(8, 8),
			Vector2i(9, 9),
			Vector2i(17, 13),
			Vector2i(32, 32),
			Vector2i(96, 64),
			Vector2i(180, 120),
		]:
			var recorder := DrawRecorder.new()
			PixelDraw.draw_pixel_selection_outline(recorder, Vector2(dims), Tokens.SUNNY)
			var merged := _rasterize_recorder(dims, recorder)
			var legacy := _legacy_outline_image(dims, unit, Tokens.SUNNY)
			var merged_img := merged["image"] as Image
			var legacy_img := legacy["image"] as Image
			check_eq(
				merged["overlaps"],
				0,
				"merged selection outline has zero overlapping pixels (%s u=%d)" % [dims, unit]
			)
			check_eq(
				merged_img.get_data(),
				legacy_img.get_data(),
				"merged selection outline is 100%% pixel-identical (%s u=%d)" % [dims, unit]
			)
			check_true(
				recorder.rects.size() <= 14,
				"selection outline uses <= 14 draw_rect calls (got %d)" % recorder.rects.size()
			)
			if dims == Vector2i(180, 120) and unit == 2:
				check_true(
					int(legacy["calls"]) > 900 and recorder.rects.size() <= 6,
					"180x120 u=2 outline drops from 900+ per-pixel calls to <= 6 merged rects"
				)

		# Verify _draw_silhouette pixel equivalence and merged middle rect call reduction.
		for sil_rect: Rect2i in [
			Rect2i(0, 0, 6, 3),
			Rect2i(2, 2, 28, 28),
			Rect2i(4, 4, 64, 44),
		]:
			var canvas_dims: Vector2i = sil_rect.end + Vector2i(4, 4)
			var fill := Tokens.color(Tokens.TWILIGHT, &"accent_primary")
			var sil_rec := DrawRecorder.new()
			PixelDraw._draw_silhouette(sil_rec, sil_rect, fill, unit)
			var sil_merged := _rasterize_recorder(canvas_dims, sil_rec)
			var sil_legacy := _legacy_silhouette_image(canvas_dims, sil_rect, fill, unit)
			check_eq(
				sil_merged["overlaps"],
				0,
				"merged silhouette has zero overlapping pixels (%s u=%d)" % [sil_rect, unit]
			)
			check_eq(
				(sil_merged["image"] as Image).get_data(),
				(sil_legacy["image"] as Image).get_data(),
				"merged silhouette is 100%% pixel-identical (%s u=%d)" % [sil_rect, unit]
			)
			var max_expected_calls := Tokens.corner_cutoffs(Tokens.TIER_S, unit).size() * 2 + 1
			check_true(
				sil_rec.rects.size() <= max_expected_calls,
				(
					"silhouette merges middle rows into 1 draw_rect (got %d, max %d)"
					% [sil_rec.rects.size(), max_expected_calls]
				)
			)
	Global.pixel_ui_unit = prev_unit
