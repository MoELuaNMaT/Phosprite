extends "res://tests/test_base.gd"

const StoragePolicy := preload("res://src/PlatformServices/StoragePolicy.gd")
const RecoveryStore := preload("res://src/ProjectLibrary/ProjectRecoveryStore.gd")
const ProjectFactory := preload("res://src/ProjectLibrary/ProjectFactory.gd")

const TEST_ROOT := "user://return_home_reuse_runtime"
const CARD_COUNT := 6

var _main: Control


func teardown() -> void:
	if is_instance_valid(_main):
		_main.project_gallery_root.configure(StoragePolicy.PROJECTS_DIRECTORY)
		_main.app_shell_controller.configure(
			false,
			_main.editor_root,
			_main.project_gallery_root,
			_main.project_recovery_dialog,
			_main.project_save_coordinator,
			_main.new_project_dialog,
			_main.import_source_dialog,
			_main.image_import_mode_dialog
		)
	_remove_tree(TEST_ROOT)


func test_return_home_reuses_cards_and_gpu_textures_and_updates_dirty_card_from_warm_preview(
) -> void:
	_prepare_managed_main()
	if _main == null:
		return

	var shell: AppShellController = _main.app_shell_controller
	var gallery: ProjectGallery = _main.project_gallery_root

	var paths: Array[String] = []
	for i in CARD_COUNT:
		var p_path := TEST_ROOT.path_join("proj_%02d.pxo" % i)
		var base_color := Color8(20 + i * 30, 60, 120, 255)
		var temp_proj := _create_transient_project("proj_%02d" % i, Vector2i(32, 32), base_color)
		check_true(
			OpenSave.save_pxo_file(p_path, true, false, temp_proj, true),
			"fixture project %d must save cleanly" % i
		)
		OpenSave.invalidate_cached_preview(p_path)
		temp_proj.remove()
		paths.append(p_path)

	gallery.card_instantiation_count = 0
	shell.show_gallery(true, false)
	await tree.process_frame
	gallery._load_visible_thumbnails()

	check_eq(
		gallery.card_instantiation_count,
		CARD_COUNT,
		"initial Gallery load must instantiate exactly one card per project"
	)

	var card_nodes_by_path: Dictionary = {}
	var textures_by_path: Dictionary = {}
	for card: ProjectGalleryCard in gallery._cards:
		card_nodes_by_path[card.entry.path] = card
		textures_by_path[card.entry.path] = card.thumbnail_rect.texture
		check_true(
			card.thumbnail_loaded and card.thumbnail_rect.texture != null,
			"visible cards must hold valid GPU textures before entering Editor"
		)

	var target_path := paths[CARD_COUNT - 1]
	check_true(shell.open_project_path(target_path), "opening managed project must succeed")
	check_eq(shell.mode, AppShellController.Mode.EDITOR, "opening project must switch to Editor")
	check_true(
		not Global.current_project.has_changed,
		"opening a formal project with initialized palettes must remain clean"
	)

	# Clean return without edits: zero new cards, zero GPU texture rebuilds, visible on Frame 0.
	check_true(shell.return_home(), "clean Editor must return Home cleanly")
	check_eq(
		gallery.card_instantiation_count,
		CARD_COUNT,
		"clean return_home must reuse existing ProjectGalleryCard instances without re-instantiating"
	)
	check_true(
		gallery.modulate.a >= AppShellController.MODE_TRANSITION_START_ALPHA - 0.05,
		"Gallery entry transition must start visibly opaque rather than completely invisible"
	)
	for card: ProjectGalleryCard in gallery._cards:
		check_true(
			card == card_nodes_by_path[card.entry.path],
			"clean return_home must keep the exact same card node instance"
		)
		check_true(
			card.thumbnail_rect.texture == textures_by_path[card.entry.path],
			"clean return_home must preserve cached GPU ImageTexture references"
		)

	# Dirty return within the same second: reuses all card nodes, keeps 5 untouched textures,
	# and immediately updates the edited card's thumbnail from warm RAM preview on Frame 0.
	check_true(shell.open_project_path(target_path), "re-opening target project must succeed")
	var active_project: Project = Global.current_project
	check_true(active_project != null, "current_project must be active")
	if active_project == null:
		return
	var paint_color := Color8(250, 20, 180, 255)
	var cel := active_project.frames[0].cels[0] as PixelCel
	cel.get_image().fill(paint_color)
	active_project.has_changed = true

	check_true(shell.return_home(), "dirty Editor must flush and return Home cleanly")
	check_eq(
		gallery.card_instantiation_count,
		CARD_COUNT,
		"dirty return_home must reorder existing card node without instantiating new cards"
	)
	var updated_card := gallery._find_card(target_path)
	check_true(updated_card != null, "edited project card must remain in Gallery")
	if updated_card != null:
		check_true(
			updated_card == card_nodes_by_path[target_path],
			"edited project must reuse its existing ProjectGalleryCard node"
		)
		check_true(
			updated_card.thumbnail_loaded and updated_card.thumbnail_rect.texture != null,
			"edited project card must receive its updated GPU texture immediately on Frame 0"
		)
		check_true(
			updated_card.thumbnail_rect.texture != textures_by_path[target_path],
			"same-second dirty save must refresh the edited card's GPU texture"
		)
		var updated_img := updated_card.thumbnail_rect.texture.get_image()
		var center_px := updated_img.get_pixel(
			updated_img.get_width() / 2, updated_img.get_height() / 2
		)
		check_true(
			center_px.is_equal_approx(paint_color),
			"updated card thumbnail must reflect painted pixels immediately (got %s)" % center_px
		)

	for p_path: String in paths:
		if p_path == target_path:
			continue
		var untouched_card := gallery._find_card(p_path)
		check_true(
			(
				untouched_card != null
				and untouched_card.thumbnail_rect.texture == textures_by_path[p_path]
			),
			"untouched project cards must retain their original GPU textures across dirty return"
		)


func test_save_pxo_skips_indices_layer_in_rgba8_and_preserves_in_indexed_mode() -> void:
	_remove_tree(TEST_ROOT)
	DirAccess.make_dir_recursive_absolute(TEST_ROOT)

	var rgba_path := TEST_ROOT.path_join("rgba_slim.pxo")
	var rgba_proj := _create_transient_project(
		"rgba_slim", Vector2i(24, 24), Color8(40, 180, 90, 255)
	)
	check_true(
		OpenSave.save_pxo_file(rgba_path, true, false, rgba_proj, true),
		"RGBA8 project save must succeed"
	)
	check_true(
		RecoveryStore.validate_snapshot(rgba_path, rgba_proj.project_uuid),
		"RGBA8 project without indices_layer must pass RecoveryStore validation"
	)
	var reader := ZIPReader.new()
	check_eq(reader.open(rgba_path), OK, "RGBA8 PXO must open in ZIPReader")
	check_true(
		reader.file_exists("image_data/frames/1/layer_1"), "RGBA8 PXO must contain pixel layer data"
	)
	check_true(
		not reader.file_exists("image_data/frames/1/indices_layer_1"),
		"RGBA8 PXO must omit redundant indices_layer_1 payload"
	)
	reader.close()
	rgba_proj.remove()

	var idx_path := TEST_ROOT.path_join("indexed_full.pxo")
	var idx_proj := _create_transient_project(
		"indexed_full", Vector2i(24, 24), Color8(200, 120, 30, 255)
	)
	idx_proj.color_mode = Project.INDEXED_MODE
	check_true(
		OpenSave.save_pxo_file(idx_path, true, false, idx_proj, true),
		"Indexed project save must succeed"
	)
	check_true(
		RecoveryStore.validate_snapshot(idx_path, idx_proj.project_uuid),
		"Indexed project must pass RecoveryStore validation"
	)
	var idx_reader := ZIPReader.new()
	check_eq(idx_reader.open(idx_path), OK, "Indexed PXO must open in ZIPReader")
	check_true(
		idx_reader.file_exists("image_data/frames/1/indices_layer_1"),
		"Indexed PXO must preserve indices_layer_1 payload"
	)
	idx_reader.close()
	idx_proj.remove()


func _prepare_managed_main() -> void:
	_main = tree.current_scene
	check_true(_main != null, "runner must load Main before integration tests")
	if _main == null:
		return
	_remove_tree(TEST_ROOT)
	DirAccess.make_dir_recursive_absolute(TEST_ROOT)
	_main.project_save_coordinator.configure(true, TEST_ROOT, false)
	_main.project_gallery_root.configure(TEST_ROOT)
	_main.app_shell_controller.configure(
		true,
		_main.editor_root,
		_main.project_gallery_root,
		_main.project_recovery_dialog,
		_main.project_save_coordinator,
		_main.new_project_dialog,
		_main.import_source_dialog,
		_main.image_import_mode_dialog
	)


func _create_transient_project(
	project_name: String, canvas_size: Vector2i, fill_color: Color
) -> Project:
	var project := Project.new([], project_name, canvas_size, true)
	var layer := PixelLayer.new(project)
	project.layers.append(layer)
	var frame := Frame.new()
	var img := Image.create(canvas_size.x, canvas_size.y, false, Image.FORMAT_RGBA8)
	img.fill(fill_color)
	frame.cels.append(layer.new_cel_from_image(img))
	project.frames.append(frame)
	project.order_layers()
	ProjectFactory.ensure_default_project_palettes(project)
	return project


func _remove_tree(path: String) -> void:
	if not DirAccess.dir_exists_absolute(path):
		return
	for directory in DirAccess.get_directories_at(path):
		_remove_tree(path.path_join(directory))
	for file_name in DirAccess.get_files_at(path):
		DirAccess.remove_absolute(path.path_join(file_name))
	DirAccess.remove_absolute(path)
