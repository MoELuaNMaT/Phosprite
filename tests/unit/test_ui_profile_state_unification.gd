extends "res://tests/test_base.gd"

const Builtins := preload("res://src/UI/Workspace/WorkspaceBuiltinModules.gd")
const FIXTURE := preload("res://tests/unit/test_p2_g_live_workspace_migration.gd")
const PENCIL_SCRIPT := preload("res://src/Tools/DesignTools/Pencil.gd")
const ERASER_SCRIPT := preload("res://src/Tools/DesignTools/Eraser.gd")
const CROP_SCRIPT := preload("res://src/Tools/UtilityTools/CropTool.gd")
const MOVE_SCRIPT := preload("res://src/Tools/UtilityTools/Move.gd")


func test_panels_menu_filters_profile_managed_modules() -> void:
	var harness := FIXTURE.new()
	var fixture := harness._make_live_fixture()
	var migration := fixture["migration"] as WorkspaceEditorMigration
	check_true(migration != null and migration.live, "Live workspace fixture starts cleanly")
	if migration == null or not migration.live:
		harness._free_fixture(fixture)
		harness.free()
		return

	check_true(migration.activate_ui_profile(1), "UI1 activates")
	var ui1_panels := migration.get_user_configurable_panel_ids()
	for expected in [
		Builtins.TIMELINE_ID,
		Builtins.TOOLS_ID,
		Builtins.PREVIEW_ID,
		Builtins.PALETTE_ID,
		Builtins.RIGHT_TOOL_OPTIONS_ID,
	]:
		check_true(ui1_panels.has(expected), "UI1 exposes %s in Panels menu" % expected)

	check_true(migration.activate_ui_profile(4), "UI4 activates")
	var ui4_panels := migration.get_user_configurable_panel_ids()
	check_true(
		not ui4_panels.has(Builtins.RIGHT_TOOL_OPTIONS_ID),
		"UI4 hides permanently parked Right Tool Options from Panels menu",
	)
	for expected in [
		Builtins.TIMELINE_ID, Builtins.TOOLS_ID, Builtins.PREVIEW_ID, Builtins.PALETTE_ID
	]:
		check_true(ui4_panels.has(expected), "UI4 keeps %s configurable" % expected)

	check_true(migration.activate_ui_profile(3), "UI3 activates")
	var ui3_panels := migration.get_user_configurable_panel_ids()
	for hidden in [Builtins.TOOLS_ID, Builtins.PALETTE_ID, Builtins.RIGHT_TOOL_OPTIONS_ID]:
		check_true(
			not ui3_panels.has(hidden),
			"UI3 hides profile-owned module %s from Panels menu" % hidden,
		)
	for expected in [Builtins.TIMELINE_ID, Builtins.PREVIEW_ID]:
		check_true(ui3_panels.has(expected), "UI3 keeps %s in Panels menu" % expected)

	var bridge := WorkspaceWindowMenuBridge.new()
	bridge.migration = migration
	bridge.panels_submenu = PopupMenu.new()
	bridge._rebuild_panels_menu()
	check_eq(
		bridge.panels_submenu.item_count,
		ui3_panels.size(),
		"WindowMenuBridge rebuilds Panels menu strictly from profile-filtered IDs",
	)
	bridge.panels_submenu.free()
	bridge.free()
	harness._free_fixture(fixture)
	harness.free()


func test_module_definition_readonly_baselines_and_policy_isolation() -> void:
	var manager := WorkspaceModuleManager.new()
	check_true(Builtins.register_defaults(manager), "Default module definitions register")
	var tools_def := manager.get_definition(Builtins.TOOLS_ID)
	var palette_def := manager.get_definition(Builtins.PALETTE_ID)
	var preview_def := manager.get_definition(Builtins.PREVIEW_ID)
	var base_tools_min := tools_def.minimum_size
	var base_tools_pref := tools_def.preferred_size
	var base_tools_max := tools_def.maximum_size
	var base_palette_min := palette_def.minimum_size
	var base_preview_max := preview_def.maximum_size

	var ui4 := WorkspaceUIProfile4.new()
	var migration := WorkspaceEditorMigration.new()
	migration.manager = manager

	migration._configure_ui1_tools_fixed_width(true)
	check_eq(
		tools_def.minimum_size.x,
		WorkspaceEditorMigration.UI1_TOOLS_FIXED_WIDTH,
		"UI1 policy applies fixed Tools width",
	)
	check_eq(
		tools_def.get_base_minimum_size(),
		base_tools_min,
		"Original Tools minimum baseline remains immutable under UI1 policy",
	)

	(
		manager
		. apply_size_policy(
			WorkspaceUIProfile4.SIZE_POLICY_ID,
			{
				Builtins.PALETTE_ID:
				{
					&"minimum_x": 156.0,
					&"preferred_x": WorkspaceUIProfile4.LEFT_WIDTH,
					&"maximum_x": 440.0,
				},
				Builtins.PREVIEW_ID:
				{
					&"minimum_x": 156.0,
					&"preferred_x": WorkspaceUIProfile4.LEFT_WIDTH,
					&"maximum_x": 440.0,
				},
				Builtins.TOOLS_ID:
				{
					&"minimum_x": WorkspaceUIProfile4.RIGHT_WIDTH,
					&"preferred_x": WorkspaceUIProfile4.RIGHT_WIDTH,
					&"maximum_x": WorkspaceUIProfile4.RIGHT_WIDTH,
				},
			},
		)
	)
	check_eq(palette_def.minimum_size.x, 156.0, "UI4 policy overrides Palette min width")
	check_eq(
		palette_def.get_base_minimum_size(),
		base_palette_min,
		"Palette baseline remains immutable under UI4 policy",
	)

	migration._configure_ui1_tools_fixed_width(false)
	manager.clear_size_policy(WorkspaceUIProfile4.SIZE_POLICY_ID)

	check_eq(tools_def.minimum_size, base_tools_min, "Tools min cleanly restored")
	check_eq(tools_def.preferred_size, base_tools_pref, "Tools preferred cleanly restored")
	check_eq(tools_def.maximum_size, base_tools_max, "Tools max cleanly restored")
	check_eq(palette_def.minimum_size, base_palette_min, "Palette min cleanly restored")
	check_eq(preview_def.maximum_size, base_preview_max, "Preview max cleanly restored")

	migration.free()
	ui4.free()
	manager.free()


func test_basetool_formal_options_and_ui3_quick_specs() -> void:
	var pencil := PENCIL_SCRIPT.new() as BaseTool
	var eraser := ERASER_SCRIPT.new() as BaseTool
	var crop := CROP_SCRIPT.new() as BaseTool
	var move := MOVE_SCRIPT.new() as BaseTool

	check_true(not crop.has_tool_options(), "CropTool explicitly declares no tool options")
	check_true(not move.has_tool_options(), "Move explicitly declares no tool options")
	check_true(crop.get_ui3_quick_controls_spec().is_empty(), "CropTool needs no UI3 quick bar")

	var pencil_specs := pencil.get_ui3_quick_controls_spec()
	check_eq(pencil_specs.size(), 3, "Pencil declares 3 quick control specs")
	check_eq(pencil_specs[0].get(&"path"), ^"Brush/BrushSize", "Pencil declares BrushSize path")
	check_eq(pencil_specs[2].get(&"path"), ^"Opacity", "Pencil declares Opacity path")

	var eraser_specs := eraser.get_ui3_quick_controls_spec()
	check_eq(eraser_specs.size(), 3, "Eraser declares 3 quick control specs")
	check_eq(eraser_specs[2].get(&"path"), ^"OpacitySlider", "Eraser declares OpacitySlider path")

	var ui3_src := (
		FileAccess
		. get_file_as_string("res://src/UI/Workspace/WorkspaceUIProfile3.gd")
		. replace("\r\n", "\n")
	)
	check_true(
		not ui3_src.contains('"OpacitySlider"'),
		"WorkspaceUIProfile3 no longer hardcodes tool-specific OpacitySlider paths",
	)
	check_has(
		ui3_src,
		"tool.get_ui3_quick_controls_spec()",
		"WorkspaceUIProfile3 consumes formal tool quick control specs",
	)

	pencil.free()
	eraser.free()
	crop.free()
	move.free()
