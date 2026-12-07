extends "res://tests/test_base.gd"

const Factory := preload("res://src/ProjectLibrary/ProjectFactory.gd")
const StarterPalettes := preload("res://src/Palette/StarterPalettes.gd")

const TEST_ROOT := "user://p3_e_factory_tests"


func teardown() -> void:
	_remove_tree(TEST_ROOT)


func test_p3_e_exact_presets_and_default_size() -> void:
	check_eq(
		Factory.DEFAULT_SIZE,
		Vector2i(64, 64),
		"P3-E New Project must default to 64x64",
	)
	check_eq(
		Factory.SQUARE_PRESETS,
		[
			Vector2i(16, 16),
			Vector2i(32, 32),
			Vector2i(64, 64),
			Vector2i(128, 128),
			Vector2i(256, 256),
			Vector2i(512, 512),
		],
		"New Project must expose the six approved 1:1 tiers",
	)
	check_eq(
		Factory.FOUR_THREE_PRESETS,
		[
			Vector2i(21, 16),
			Vector2i(43, 32),
			Vector2i(85, 64),
			Vector2i(171, 128),
			Vector2i(341, 256),
			Vector2i(683, 512),
		],
		"New Project must expose the six approved 4:3 tiers",
	)
	check_eq(
		Factory.SIXTEEN_NINE_PRESETS,
		[
			Vector2i(28, 16),
			Vector2i(57, 32),
			Vector2i(114, 64),
			Vector2i(228, 128),
			Vector2i(455, 256),
			Vector2i(910, 512),
		],
		"New Project must expose the six approved 16:9 tiers",
	)
	check_eq(
		Factory.all_presets().size(), 18, "New Project must expose exactly 18 built-in presets"
	)


func test_new_project_default_palettes_are_embedded_and_parseable() -> void:
	check_eq(
		StarterPalettes.ENTRIES.size(),
		3,
		"runtime should compile exactly three starter palettes into the PCK",
	)
	var expected := {
		"endesga-32.gpl": ["Endesga 32", 32],
		"resurrect-64.gpl": ["Resurrect 64", 64],
		"lospec500.gpl": ["Lospec500", 42],
	}
	for entry in StarterPalettes.ENTRIES:
		var file_name := str(entry.get("file_name", ""))
		var palette := Palettes.load_palette_from_gpl_text(file_name, str(entry.get("text", "")))
		check_true(is_instance_valid(palette), "embedded starter GPL palette must parse")
		if not is_instance_valid(palette):
			continue
		check_eq(
			palette.name, expected[file_name][0], "starter palette should keep its source name"
		)
		check_eq(
			palette.colors.size(),
			expected[file_name][1],
			"starter palette should keep all source colors",
		)


func test_existing_projects_receive_missing_starter_palettes_idempotently() -> void:
	var project := Project.new([], "legacy", Vector2i(16, 16))
	check_eq(project.palettes.size(), 0, "legacy fixture should start without project palettes")
	check_true(
		Factory.ensure_default_project_palettes(project),
		"legacy projects should receive the starter palettes on first migration",
	)
	check_eq(project.palettes.size(), 3, "legacy project should receive all three starter palettes")
	check_eq(
		project.project_current_palette_name,
		"Endesga 32",
		"starter palette migration should select the first palette",
	)
	check_true(
		not Factory.ensure_default_project_palettes(project),
		"starter palette migration must be idempotent",
	)
	check_eq(project.palettes.size(), 3, "idempotent migration must not duplicate palettes")
	project.remove()


func test_ios_export_includes_gpl_starter_palette_assets() -> void:
	var presets := FileAccess.get_file_as_string("res://export_presets.cfg")
	var ios_start := presets.find("[preset.9]")
	var ios_end := presets.find("[preset.9.options]", ios_start)
	check_true(ios_start >= 0 and ios_end > ios_start, "iOS export preset must exist")
	var ios_preset := presets.substr(ios_start, ios_end - ios_start)
	check_has(
		ios_preset,
		'include_filter="pixelorama_data/ProjectPalettes/*.gpl"',
		"iOS export must explicitly package the built-in GPL palettes",
	)


func test_p3_e_canvas_budget_blocks_oom_sizes_before_project_allocation() -> void:
	check_true(
		Factory.is_canvas_size_supported(Vector2i(4096, 4096)),
		"4096x4096 must remain within the safe total-pixel budget",
	)
	check_true(
		Factory.is_canvas_size_supported(Vector2i(16384, 1024)),
		"a 16384px side is allowed when the total pixel count remains within budget",
	)
	check_true(
		not Factory.is_canvas_size_supported(Vector2i(16384, 16384)),
		"16384x16384 must be rejected before allocating multi-gigabyte project buffers",
	)
	check_true(
		Factory.create_blank_project("unsafe", Vector2i(16384, 16384)) == null,
		"ProjectFactory must not allocate an unsupported blank project",
	)
	check_has(
		Factory.canvas_size_limit_message(Vector2i(16384, 16384)),
		"16777216",
		"oversized-canvas message must expose the total-pixel budget",
	)


func test_p3_e_dialog_source_uses_two_column_single_selector_layout() -> void:
	var dialog_scene := FileAccess.get_file_as_string(
		"res://src/UI/ProjectGallery/NewProjectDialog.tscn"
	)
	var dialog_src := FileAccess.get_file_as_string(
		"res://src/UI/ProjectGallery/NewProjectDialog.gd"
	)
	check_has(
		dialog_scene,
		'[node name="Content" type="HBoxContainer" parent="Margin"]',
		"New Project content must use a left/right layout",
	)
	check_has(
		dialog_scene,
		'[node name="PresetSelector" type="OptionButton"',
		"left column must expose a single preset dropdown",
	)
	check_has(
		dialog_scene,
		'[node name="CustomRatio" type="Button"',
		"ratio tabs must reserve the fourth Custom preset entry",
	)
	check_has(
		dialog_scene,
		"disabled = true",
		"reserved Custom preset entry must not expose unfinished behavior",
	)
	check_true(
		not dialog_scene.contains('name="CurrentSize"'),
		"duplicate top size preview must be removed",
	)
	check_has(
		dialog_src,
		"preset_selector.select(-1)",
		"manual custom dimensions must clear a stale preset selection",
	)


func test_p3_e_timestamp_name_and_collision_suffixes_are_stable() -> void:
	_reset_root()
	var name := (
		Factory
		. make_untitled_name(
			{
				"year": 2026,
				"month": 9,
				"day": 21,
				"hour": 15,
				"minute": 6,
				"second": 7,
			}
		)
	)
	check_eq(
		name,
		"未命名_2026-09-21_15-06-07",
		"P3-E timestamped untitled name must use the approved format",
	)
	var first := Factory.make_unique_project_path(name, TEST_ROOT)
	check_eq(
		first,
		TEST_ROOT.path_join(name + ".pxo"),
		"first project should use the unsuffixed timestamp name",
	)
	_touch(first)
	var second := Factory.make_unique_project_path(name, TEST_ROOT)
	check_eq(
		second,
		TEST_ROOT.path_join("未命名_2026-09-21_15-06-08.pxo"),
		"same-second untitled collision must step timestamp instead of appending _1",
	)
	_touch(second)
	var third := Factory.make_unique_project_path(name, TEST_ROOT)
	check_eq(
		third,
		TEST_ROOT.path_join("未命名_2026-09-21_15-06-09.pxo"),
		"subsequent untitled collision must continue stepping timestamp instead of _2",
	)

	var fixed_dt := {
		"year": 2026,
		"month": 11,
		"day": 30,
		"hour": 9,
		"minute": 30,
		"second": 0,
	}
	var imported_unique := Factory.allocate_project_target("hero_knight", TEST_ROOT, fixed_dt)
	check_eq(
		str(imported_unique["name"]),
		"hero_knight",
		"import with unique source basename must preserve its own name",
	)
	_touch(str(imported_unique["path"]))
	var imported_colliding := Factory.allocate_project_target("Hero_Knight", TEST_ROOT, fixed_dt)
	check_eq(
		str(imported_colliding["name"]),
		"Hero_Knight_1",
		"colliding named import must preserve original name with _1 incrementing suffix",
	)
	_touch(str(imported_colliding["path"]))
	var imported_second_collision := Factory.allocate_project_target(
		"Hero_Knight", TEST_ROOT, fixed_dt
	)
	check_eq(
		str(imported_second_collision["name"]),
		"Hero_Knight_2",
		"subsequent named import collisions must increment to _2",
	)
	var placeholder_alloc := Factory.allocate_project_target("untitled", TEST_ROOT, fixed_dt)
	check_eq(
		str(placeholder_alloc["name"]),
		"未命名_2026-11-30_09-30-00",
		"untitled placeholder must always resolve to 未命名+日期时间 without numeric suffix",
	)


func test_p3_e_source_contract_is_ipad_specific_and_save_before_editor() -> void:
	var shell_src := FileAccess.get_file_as_string("res://src/AppShell/AppShellController.gd")
	var gallery_src := FileAccess.get_file_as_string(
		"res://src/UI/ProjectGallery/ProjectGallery.gd"
	)
	var main_scene := FileAccess.get_file_as_string("res://src/Main.tscn")
	var ipad_dialog := FileAccess.get_file_as_string(
		"res://src/UI/ProjectGallery/NewProjectDialog.gd"
	)
	var desktop_dialog := FileAccess.get_file_as_string("res://src/UI/Dialogs/CreateNewImage.gd")

	check_has(
		gallery_src,
		"signal new_project_requested",
		"P3-E must enter from the existing Gallery New button contract",
	)
	check_has(
		shell_src,
		"if not managed_mode or not is_instance_valid(new_project_dialog):",
		"desktop/non-managed shells must not open the iPad New Project panel",
	)
	check_has(
		main_scene,
		'path="res://src/UI/ProjectGallery/NewProjectDialog.tscn"',
		"P3-E must use a dedicated Gallery New Project scene",
	)
	check_has(
		ipad_dialog,
		"ProjectFactoryScript.DEFAULT_SIZE",
		"iPad New Project UI must own the P3-E 64x64 default",
	)
	check_has(
		desktop_dialog,
		"var current_content := Content.BLANK",
		"desktop CreateNewImage must retain its existing content workflow",
	)
	check_has(
		desktop_dialog,
		"fill_color_node.color = Global.default_fill_color",
		"desktop CreateNewImage must retain its existing fill-color workflow",
	)

	check_true(
		not gallery_src.contains('"%s %d" % [tr("Untitled")'),
		"ProjectGallery must display real 未命名+日期时间 filenames instead of rewriting to 未命名 N",
	)
	var save_call := shell_src.find(
		'save_coordinator.flush_project(project, "new_project", target_path)'
	)
	var editor_call := shell_src.find("show_editor()", save_call)
	check_true(save_call >= 0, "P3-E must force the initial managed PXO save")
	check_true(
		editor_call > save_call,
		"P3-E must enter Editor only after the initial PXO save succeeds",
	)
	check_has(
		shell_src,
		"_rollback_uncommitted_project(project, target_path)",
		"failed first save must roll back the transient project",
	)


func _touch(path: String) -> void:
	var file := FileAccess.open(path, FileAccess.WRITE)
	if file != null:
		file.store_8(1)
		file.close()


func _reset_root() -> void:
	_remove_tree(TEST_ROOT)
	DirAccess.make_dir_recursive_absolute(TEST_ROOT)


func _remove_tree(path: String) -> void:
	if not DirAccess.dir_exists_absolute(path):
		return
	for directory in DirAccess.get_directories_at(path):
		_remove_tree(path.path_join(directory))
	for file_name in DirAccess.get_files_at(path):
		DirAccess.remove_absolute(path.path_join(file_name))
	DirAccess.remove_absolute(path)
