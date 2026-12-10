extends "res://tests/test_base.gd"

const ShareService := preload("res://src/PlatformServices/ShareService.gd")
const BridgeScript := preload("res://src/PlatformServices/IOSDocumentBridge.gd")
const AppShellScript := preload("res://src/AppShell/AppShellController.gd")
const SaveCoordinatorScript := preload("res://src/ProjectLibrary/ProjectSaveCoordinator.gd")
const ImportServiceScript := preload("res://src/ProjectLibrary/ProjectImportService.gd")
const LibraryScript := preload("res://src/ProjectLibrary/ProjectLibrary.gd")
const EntryScript := preload("res://src/ProjectLibrary/ProjectLibraryEntry.gd")
const IdentityScript := preload("res://src/ProjectLibrary/ProjectIdentity.gd")
const FactoryScript := preload("res://src/ProjectLibrary/ProjectFactory.gd")
const RecoveryStore := preload("res://src/ProjectLibrary/ProjectRecoveryStore.gd")
const GalleryScript := preload("res://src/UI/ProjectGallery/ProjectGallery.gd")
const NewProjectDialogScript := preload("res://src/UI/ProjectGallery/NewProjectDialog.gd")
const GalleryScene := preload("res://src/UI/ProjectGallery/ProjectGallery.tscn")
const CardScene := preload("res://src/UI/ProjectGallery/ProjectGalleryCard.tscn")
const NewProjectDialogScene := preload("res://src/UI/ProjectGallery/NewProjectDialog.tscn")
const ImageModeDialogScene := preload("res://src/UI/ProjectGallery/ImageImportModeDialog.tscn")

const NATIVE_DOCS_SOURCE := "res://ios/native_documents_src/phosprite_native_documents.mm"
const TEST_ROOT := "user://p1_storage_gallery_aseprite_tests"
const PROJECTS_DIR := "user://p1_storage_gallery_aseprite_tests/projects"
const SOURCES_DIR := "user://p1_storage_gallery_aseprite_tests/sources"
const EXPORTS_DIR := "user://p1_storage_gallery_aseprite_tests/exports"


class MockRefContainer:
	extends Node2D

	var last_updated_index := -999

	func update_index(idx: int) -> void:
		last_updated_index = idx


class MockCanvas:
	extends Canvas

	var mock_ref_container := MockRefContainer.new()
	var crop_rect_reset_count := 0

	func _init() -> void:
		var sv := SubViewport.new()
		sv.name = "CurrentlyVisibleFrame"
		var drawer := Node2D.new()
		drawer.name = "CurrentFrameDrawer"
		sv.add_child(drawer)
		add_child(sv)
		for child_name: String in [
			"TileMode",
			"ColorIndex",
			"Selection",
			"OnionPast",
			"OnionFuture",
			"CropRect",
			"Indicators",
			"Previews",
			"MouseGuideContainer",
			"Gizmos3D",
			"Measurements",
			"TilemapPropertyDrawing",
		]:
			var n := Node2D.new()
			n.name = child_name
			add_child(n)
		var sp := Sprite2D.new()
		sp.name = "PreviewsSprite"
		add_child(sp)
		mock_ref_container.name = "ReferenceImages"
		add_child(mock_ref_container)
		reference_image_container = mock_ref_container

	func _ready() -> void:
		reference_image_container = mock_ref_container

	func _input(_event: InputEvent) -> void:
		pass

	func _draw() -> void:
		pass


class MockAsyncSharePlugin:
	extends RefCounted

	signal share_completed(activity_type: String)
	signal share_canceled
	signal share_failed(message: String)

	var shared_paths: Array[String] = []
	var call_count := 0

	func share_file(path: String, _title: String = "") -> bool:
		call_count += 1
		shared_paths.append(path)
		return true

	func settle_completed() -> void:
		share_completed.emit("com.apple.UIKit.activity.AirDrop")


class MockNativePickerBridge:
	extends RefCounted

	var events: Array[Dictionary] = []
	var cleaned_paths: Array[String] = []
	var should_start := true

	func present_photo_picker() -> bool:
		return should_start

	func present_document_picker() -> bool:
		return should_start

	func get_pending_event_count() -> int:
		return events.size()

	func pop_event() -> Dictionary:
		if events.is_empty():
			return {}
		return events.pop_front()

	func cleanup_temp_file(path: String) -> bool:
		cleaned_paths.append(path)
		return true


func teardown() -> void:
	Export.processed_images.clear()
	Export.blended_frames.clear()
	ShareService.reset_all_share_directories()
	_remove_tree(TEST_ROOT)


func test_p1_09b_project_reference_image_index_clamp() -> void:
	var project := Project.new([], "ref_clamp", Vector2i(16, 16), true)
	project.set_reference_image_index(0)
	check_eq(project.reference_index, -1, "empty reference_images must clamp index 0 to -1")
	project.set_reference_image_index(5)
	check_eq(project.reference_index, -1, "empty reference_images must clamp positive index to -1")
	project.set_reference_image_index(-8)
	check_eq(project.reference_index, -1, "negative index below -1 must clamp to -1")

	for _idx in 3:
		var ref_img := ReferenceImage.new()
		ref_img.project = project
		project.reference_images.append(ref_img)

	project.set_reference_image_index(-4)
	check_eq(project.reference_index, -1, "out-of-range negative index must clamp to -1")
	project.set_reference_image_index(0)
	check_eq(project.reference_index, 0, "index 0 must select first ReferenceImage")
	project.set_reference_image_index(1)
	check_eq(project.reference_index, 1, "middle index must remain exact instead of clamping to -1")
	project.set_reference_image_index(2)
	check_eq(project.reference_index, 2, "upper bound size - 1 must remain selectable")
	project.set_reference_image_index(99)
	check_eq(project.reference_index, 2, "index above size - 1 must clamp to last ReferenceImage")
	project.remove()


func test_p1_11_native_picker_dismiss_and_share_staging_isolation() -> void:
	var native_src := FileAccess.get_file_as_string(NATIVE_DOCS_SOURCE)
	check_has(
		native_src,
		"UIAdaptivePresentationControllerDelegate",
		"native picker delegates must adopt UIAdaptivePresentationControllerDelegate"
	)
	check_has(
		native_src,
		"presentationControllerDidDismiss:(UIPresentationController *)presentationController",
		"interactive sheet swipe-down must trigger presentationControllerDidDismiss"
	)
	check_has(
		native_src,
		"picker.presentationController.delegate = delegate",
		"both UIDocumentPicker and PHPicker must bind presentationController.delegate"
	)
	check_has(
		native_src,
		"tryClaimPickerSession",
		"boolean session lock must prevent duplicate picker_finished emissions"
	)
	for ext_token: String in ['@"gif"', '@"apng"', '@"psd"', '@"kra"', '@"ora"']:
		check_has(
			native_src,
			ext_token,
			"UIDocumentPicker content types must allow importing %s" % ext_token
		)

	# Verify IOSDocumentBridge unlocks reference import when swipe-down emits picker_finished.
	var prev_projects := Global.projects.duplicate()
	var prev_idx := Global.current_project_index
	var dummy_project := Project.new([], "ref_host", Vector2i(16, 16), true)
	Global.projects.append(dummy_project)
	Global.current_project_index = Global.projects.size() - 1

	var bridge := BridgeScript.new()
	var mock_native := MockNativePickerBridge.new()
	bridge.native_bridge = mock_native
	bridge.active = true
	check_true(
		bridge.request_reference_image_import(true),
		"first reference photo picker request should start cleanly"
	)
	check_true(
		bridge.is_reference_import_pending(),
		"reference import lock should be active while PHPicker is presented"
	)
	check_true(
		not bridge.request_reference_image_import(true),
		"concurrent reference import request must be blocked while picker is open"
	)
	mock_native.events.append({"type": "picker_finished", "source": "photos"})
	bridge._process(0.016)
	check_true(
		not bridge.is_reference_import_pending(),
		"picker_finished from swipe-to-dismiss must unlock reference image import"
	)
	check_true(
		bridge.request_reference_image_import(false),
		"subsequent Files reference import must succeed after swipe-to-dismiss unlock"
	)
	mock_native.events.append({"type": "picker_finished", "source": "files"})
	bridge._process(0.016)
	bridge.free()

	Global.projects.erase(dummy_project)
	dummy_project.remove()
	Global.projects = prev_projects
	if not Global.projects.is_empty():
		Global.current_project_index = clampi(prev_idx, 0, Global.projects.size() - 1)

	# Verify ShareService preserves an in-flight shared file when a second export resets staging.
	ShareService.reset_all_share_directories()
	check_eq(ShareService.reset_staging_directory(), OK, "initial staging reset must succeed")
	var first_staged := ShareService.STAGING_DIRECTORY.path_join("first_anim.gif")
	var first_file := FileAccess.open(first_staged, FileAccess.WRITE)
	first_file.store_string("GIF89a-FIRST-PAYLOAD")
	first_file.close()

	var async_plugin := MockAsyncSharePlugin.new()
	var first_done := [false]
	var run_first_share := func() -> void:
		await ShareService.share_file_with_plugin_and_wait(async_plugin, first_staged, "First")
		first_done[0] = true
	run_first_share.call()

	check_eq(async_plugin.call_count, 1, "first share must invoke native share_file immediately")
	var in_flight_path := async_plugin.shared_paths[0]
	check_true(
		in_flight_path.ends_with("first_anim.gif"),
		"isolated active share copy must preserve the exact exported filename"
	)
	check_file_exists(in_flight_path, "active share copy must exist on disk while sheet is open")

	# Simulate user starting a second export before the first share extension finishes reading.
	check_eq(ShareService.reset_staging_directory(), OK, "second export staging reset must succeed")
	var second_staged := ShareService.STAGING_DIRECTORY.path_join("second_sprite.png")
	var second_file := FileAccess.open(second_staged, FileAccess.WRITE)
	second_file.store_string("PNG-SECOND-PAYLOAD")
	second_file.close()

	var staged_pngs := ShareService.find_staged_files("png")
	check_eq(staged_pngs.size(), 1, "staging lookup must find only the second export artifact")
	check_file_exists(
		in_flight_path,
		"reset_staging_directory for second export must NOT delete the in-flight first share file"
	)
	check_eq(
		FileAccess.get_file_as_string(in_flight_path),
		"GIF89a-FIRST-PAYLOAD",
		"in-flight first share file bytes must remain intact"
	)

	async_plugin.settle_completed()
	await tree.process_frame
	check_true(first_done[0], "first share await must resolve once completion signal fires")
	ShareService.prune_settled_share_artifacts(Time.get_ticks_msec() + 120000, true)
	check_true(
		not FileAccess.file_exists(in_flight_path),
		"settled share slots must be pruned once past retention"
	)


func test_p1_12_app_shell_mode_switches_isolate_process_mode() -> void:
	_reset_test_dirs()
	var host := Control.new()
	var editor_root := Control.new()
	var gallery := GalleryScene.instantiate() as ProjectGallery
	var recovery_dialog := ConfirmationDialog.new()
	var coordinator := SaveCoordinatorScript.new()
	var shell := AppShellScript.new()

	host.add_child(editor_root)
	host.add_child(gallery)
	host.add_child(recovery_dialog)
	host.add_child(coordinator)
	host.add_child(shell)
	tree.root.add_child(host)

	coordinator.configure(true, PROJECTS_DIR, false)
	gallery.configure(PROJECTS_DIR)
	shell.configure(true, editor_root, gallery, recovery_dialog, coordinator)

	check_eq(shell.mode, AppShellScript.Mode.GALLERY, "managed configure must start in GALLERY")
	check_eq(
		editor_root.process_mode,
		Node.PROCESS_MODE_DISABLED,
		"GALLERY mode must disable editor_root process_mode to block background input bleed"
	)
	check_eq(
		gallery.process_mode,
		Node.PROCESS_MODE_INHERIT,
		"GALLERY mode must keep gallery_root process_mode enabled"
	)

	shell.show_editor(false)
	check_eq(shell.mode, AppShellScript.Mode.EDITOR, "show_editor must switch mode to EDITOR")
	check_eq(
		editor_root.process_mode,
		Node.PROCESS_MODE_INHERIT,
		"EDITOR mode must restore editor_root process_mode to INHERIT"
	)
	check_eq(
		gallery.process_mode,
		Node.PROCESS_MODE_DISABLED,
		"EDITOR mode must disable gallery_root process_mode"
	)

	check_true(shell.return_home(), "return_home must flush and switch back to GALLERY")
	check_eq(
		editor_root.process_mode,
		Node.PROCESS_MODE_DISABLED,
		"returning Home must disable editor_root process_mode again"
	)
	check_eq(
		gallery.process_mode,
		Node.PROCESS_MODE_INHERIT,
		"returning Home must re-enable gallery_root process_mode"
	)

	tree.root.remove_child(host)
	host.free()


func test_p1_13_open_save_quiet_extreme_aspect_wav_and_save_backoff() -> void:
	_reset_test_dirs()
	var prev_error_dialog := Global.error_dialog
	var prev_control := Global.control
	var mock_control := Control.new()
	var mock_error := AcceptDialog.new()
	mock_control.add_child(mock_error)
	tree.root.add_child(mock_control)
	Global.control = mock_control
	Global.error_dialog = mock_error

	var wide_project := _make_pixel_project("wide_banner", Vector2i(512, 1), Color.CORAL, true)
	var bad_target := TEST_ROOT.path_join("missing_parent_dir/fail.pxo")
	mock_error.hide()
	check_true(
		not OpenSave.save_pxo_file(bad_target, true, false, wide_project, true),
		"saving into non-existent parent directory must return false"
	)
	check_true(
		not mock_error.visible, "save_pxo_file with quiet=true must NOT trigger Global.popup_error"
	)
	check_true(
		not OpenSave.save_pxo_file("", true, false, wide_project, true),
		"saving to an empty path must fail cleanly without closing an unopened ZIPPacker"
	)
	check_true(
		not OpenSave.save_pxo_file(bad_target, true, false, wide_project, false),
		"non-quiet failed save must also return false"
	)
	check_true(mock_error.visible, "save_pxo_file with quiet=false must surface Global.popup_error")
	mock_error.hide()

	# Extreme aspect ratio thumbnails: 512x1 -> 256x1 and 1x512 -> 1x256 (never 0px!).
	var wide_pxo := PROJECTS_DIR.path_join("wide_512x1.pxo")
	check_true(
		OpenSave.save_pxo_file(wide_pxo, true, false, wide_project, true),
		"512x1 project must save cleanly with valid preview.png"
	)
	var wide_thumb := _read_preview_from_pxo(wide_pxo)
	check_true(wide_thumb != null, "512x1 PXO preview.png must decode")
	if wide_thumb != null:
		check_eq(wide_thumb.get_size(), Vector2i(256, 1), "512x1 preview must clamp height to 1px")

	var tall_project := _make_pixel_project("tall_strip", Vector2i(1, 512), Color.AQUA, true)
	var tall_pxo := PROJECTS_DIR.path_join("tall_1x512.pxo")
	check_true(
		OpenSave.save_pxo_file(tall_pxo, true, false, tall_project, true),
		"1x512 project must save cleanly with valid preview.png"
	)
	var tall_thumb := _read_preview_from_pxo(tall_pxo)
	check_true(tall_thumb != null, "1x512 PXO preview.png must decode")
	if tall_thumb != null:
		check_eq(tall_thumb.get_size(), Vector2i(1, 256), "1x512 preview must clamp width to 1px")

	# WAV audio layer serialization without open-handle conflict.
	var wav_stream := AudioStreamWAV.new()
	wav_stream.format = AudioStreamWAV.FORMAT_16_BITS
	wav_stream.mix_rate = 22050
	var pcm := PackedByteArray()
	pcm.resize(64)
	for i in pcm.size():
		pcm[i] = (i * 7) & 0xFF
	wav_stream.data = pcm
	var audio_layer := AudioLayer.new(wide_project, "SFX")
	audio_layer.audio = wav_stream
	wide_project.layers.append(audio_layer)
	wide_project.frames[0].cels.append(audio_layer.new_empty_cel())
	var wav_pxo := PROJECTS_DIR.path_join("with_wav.pxo")
	check_true(
		OpenSave.save_pxo_file(wav_pxo, true, false, wide_project, true),
		"project with AudioStreamWAV layer must save cleanly"
	)
	var zip_reader := ZIPReader.new()
	check_eq(zip_reader.open(wav_pxo), OK, "WAV PXO archive must open")
	check_true(zip_reader.file_exists("audio/0"), "WAV stream must be written to audio/0")
	var saved_wav := zip_reader.read_file("audio/0")
	zip_reader.close()
	check_true(
		saved_wav.size() > 44, "saved WAV entry must contain header + PCM bytes, not 0 bytes"
	)
	check_eq(
		saved_wav.slice(0, 4).get_string_from_ascii(),
		"RIFF",
		"saved WAV entry must start with RIFF header"
	)

	# Exponential failure backoff in ProjectSaveCoordinator.
	var blocker_file_path := TEST_ROOT.path_join("not_a_directory")
	var blocker := FileAccess.open(blocker_file_path, FileAccess.WRITE)
	blocker.store_8(1)
	blocker.close()

	var retry_project := _make_pixel_project("backoff_proj", Vector2i(8, 8), Color.GOLD, false)
	retry_project.save_path = blocker_file_path.path_join("cannot_write.pxo")
	retry_project.has_changed = true
	var coordinator := SaveCoordinatorScript.new()
	coordinator.configure(true, blocker_file_path, false)
	coordinator.mark_project_dirty(retry_project, 1000)

	check_true(
		not coordinator.flush_project(retry_project, "autosave", "", 1000),
		"first save against blocked directory must fail"
	)
	check_eq(
		coordinator.get_retry_not_before_msec(retry_project),
		5000,
		"first failure must schedule 4000ms backoff cooldown (t=1000 -> 5000)"
	)
	check_true(
		not coordinator.is_save_due(retry_project, 3100),
		"autosave must NOT retry after 2s while inside failure backoff window"
	)
	check_true(
		coordinator.is_save_due(retry_project, 5000),
		"autosave must become eligible again once the 4000ms backoff window elapses"
	)
	check_true(
		not coordinator.flush_project(retry_project, "autosave", "", 5000),
		"second consecutive failure must increase backoff exponentially"
	)
	check_eq(
		coordinator.get_retry_not_before_msec(retry_project),
		13000,
		"second failure must schedule 8000ms backoff cooldown (t=5000 -> 13000)"
	)

	var valid_save_path := PROJECTS_DIR.path_join("recovered_backoff.pxo")
	retry_project.save_path = valid_save_path
	coordinator.configure(true, PROJECTS_DIR, false)
	check_true(
		coordinator.flush_project(retry_project, "forced", valid_save_path, 14000),
		"subsequent save to valid directory must succeed and clear backoff"
	)
	check_eq(
		coordinator.get_retry_not_before_msec(retry_project),
		-1,
		"successful save must reset retry_not_before_msec to -1"
	)

	coordinator.forget_project(retry_project, true)
	coordinator.free()
	wide_project.remove()
	tall_project.remove()
	retry_project.remove()
	Global.error_dialog = prev_error_dialog
	Global.control = prev_control
	tree.root.remove_child(mock_control)
	mock_control.free()


func test_p1_14_aseprite_tilemap_linked_cel_orphan_cleanup_and_export_fixes() -> void:
	_reset_test_dirs()
	var prev_canvas: Canvas = Global.canvas
	var prev_tabs := Global.tabs
	var prev_control := Global.control
	var prev_palette := Palettes.current_palette
	var prev_projects := Global.projects.duplicate()
	var prev_current_idx := Global.current_project_index

	var mock_root := Control.new()
	var mock_canvas := MockCanvas.new()
	var mock_tabs := TabBar.new()
	mock_root.add_child(mock_canvas)
	mock_root.add_child(mock_tabs)
	tree.root.add_child(mock_root)
	Global.control = mock_root
	Global.canvas = mock_canvas
	Global.tabs = mock_tabs

	# 1) Orphan Tab & SymmetryGuide cleanup on corrupt .pxo and corrupt .aseprite.
	var tabs_baseline := mock_tabs.get_tab_count()
	var canvas_children_baseline := mock_canvas.get_child_count()

	var corrupt_pxo := SOURCES_DIR.path_join("corrupt_json.pxo")
	var bad_zip := ZIPPacker.new()
	bad_zip.open(corrupt_pxo)
	bad_zip.start_file("data.json")
	bad_zip.write_file("{not-valid-json".to_utf8_buffer())
	bad_zip.close_file()
	bad_zip.close()
	check_true(
		OpenSave.open_pxo_file(corrupt_pxo, false, false) == null,
		"corrupt PXO JSON must return null"
	)
	check_eq(
		mock_tabs.get_tab_count(),
		tabs_baseline,
		"failed open_pxo_file must remove its newly created orphan tab"
	)
	check_eq(
		mock_canvas.get_child_count(),
		canvas_children_baseline,
		"failed open_pxo_file must free SymmetryGuide nodes from Global.canvas"
	)

	var corrupt_ase := SOURCES_DIR.path_join("corrupt_cel.aseprite")
	_write_corrupt_aseprite_fixture(corrupt_ase)
	check_true(
		not AsepriteParser.open_aseprite_file(corrupt_ase),
		"corrupt Aseprite cel payload must fail to parse"
	)
	check_eq(
		mock_tabs.get_tab_count(),
		tabs_baseline,
		"failed open_aseprite_file must remove its newly created orphan tab"
	)
	check_eq(
		mock_canvas.get_child_count(),
		canvas_children_baseline,
		"failed open_aseprite_file must free SymmetryGuide nodes from Global.canvas"
	)

	# 2) Aseprite round-trip with Linked Cel (unsorted BaseCel link_set), Tilemap (cel_type == 3),
	# and project-owned palette while Palettes.current_palette is null.
	var ase_project := Project.new([], "ase_roundtrip", Vector2i(16, 16), true)
	var custom_palette := Palette.new("HeroPalette", false)
	custom_palette.is_project_palette = true
	custom_palette.add_color(Color.CRIMSON, 0)
	custom_palette.add_color(Color.SEA_GREEN, 1)
	ase_project.palettes["HeroPalette"] = custom_palette
	ase_project.project_current_palette_name = "HeroPalette"

	var pixel_layer := PixelLayer.new(ase_project, "LinkedInk")
	pixel_layer.index = 0
	ase_project.layers.append(pixel_layer)

	var tileset := TileSetCustom.new(Vector2i(8, 8), "GroundTiles", TileSet.TILE_SHAPE_SQUARE, true)
	var tile_one := Image.create(8, 8, false, Image.FORMAT_RGBA8)
	tile_one.fill(Color.TRANSPARENT)
	tile_one.set_pixel(0, 0, Color.RED)
	tile_one.set_pixel(7, 0, Color.BLUE)
	tileset.add_tile(tile_one, null, 0)
	var tile_layer := LayerTileMap.new(ase_project, tileset, "GroundMap")
	tile_layer.index = 1
	ase_project.layers.append(tile_layer)

	var frame_0 := Frame.new()
	var frame_1 := Frame.new()
	var shared_img := ImageExtended.create_custom(16, 16, false, Image.FORMAT_RGBA8, false)
	shared_img.set_pixel(2, 3, Color.CRIMSON)
	var cel_0 := PixelCel.new(shared_img, 1.0)
	var cel_1 := PixelCel.new(shared_img, 1.0)
	# Deliberately place [cel_1, cel_0] in reverse order to ensure no BaseCel.sort() crash
	# and verify timeline-order root resolution.
	var link_set := {"cels": [cel_1, cel_0], "hue": 0.5}
	cel_0.link_set = link_set
	cel_1.link_set = link_set
	pixel_layer.cel_link_sets.append(link_set)

	var tm_cel_0 := tile_layer.new_empty_cel() as CelTileMap
	var cell_a := tm_cel_0.get_cell_at(Vector2i(0, 0))
	tm_cel_0.set_index(cell_a, 1, true, false, false, false)
	var cell_b := tm_cel_0.get_cell_at(Vector2i(1, 1))
	tm_cel_0.set_index(cell_b, 1, true, true, false, true)
	var tm_cel_1 := tile_layer.new_empty_cel() as CelTileMap

	frame_0.cels.append(cel_0)
	frame_0.cels.append(tm_cel_0)
	frame_1.cels.append(cel_1)
	frame_1.cels.append(tm_cel_1)
	ase_project.frames.append(frame_0)
	ase_project.frames.append(frame_1)
	ase_project.order_layers()

	Palettes.current_palette = null
	var exported_ase := EXPORTS_DIR.path_join("roundtrip_tilemap_linked.aseprite")
	check_eq(
		AsepriteExporter.save_aseprite_file(ase_project, exported_ase),
		OK,
		"AsepriteExporter must succeed with linked cels, tilemaps, and null global palette"
	)
	Palettes.current_palette = prev_palette

	var projects_before_import := Global.projects.size()
	check_true(
		AsepriteParser.open_aseprite_file(exported_ase),
		"AsepriteParser must import compressed tilemap (width * height * bytes_per_tile) and linked cels"
	)
	check_eq(
		Global.projects.size(),
		projects_before_import + 1,
		"parsed Aseprite project must enter Global.projects"
	)
	if Global.projects.size() > projects_before_import:
		var imported_ase: Project = Global.projects[Global.projects.size() - 1]
		check_eq(imported_ase.frames.size(), 2, "imported Aseprite must preserve 2 frames")
		var imp_cel_0 := imported_ase.frames[0].cels[0]
		var imp_cel_1 := imported_ase.frames[1].cels[0]
		check_true(
			imp_cel_0.link_set != null and imp_cel_0.link_set == imp_cel_1.link_set,
			"frame 0 and frame 1 cels must remain linked after Aseprite round-trip"
		)
		var imp_tm := imported_ase.frames[0].cels[1] as CelTileMap
		check_true(imp_tm != null, "second layer cel must round-trip as CelTileMap")
		if imp_tm != null:
			check_eq(
				imp_tm.get_cell_at(Vector2i(0, 0)).index,
				1,
				"tile (0,0) index must survive compressed tilemap round-trip"
			)
			var imported_b := imp_tm.get_cell_at(Vector2i(1, 1))
			check_eq(imported_b.index, 1, "tile (1,1) index must survive round-trip")
			check_true(imported_b.flip_h, "tile (1,1) flip_h flag must survive round-trip")
			check_true(imported_b.transpose, "tile (1,1) transpose flag must survive round-trip")
		if mock_tabs.get_tab_count() > tabs_baseline:
			mock_tabs.remove_tab(mock_tabs.get_tab_count() - 1)
		imported_ase.remove()
	ase_project.remove()

	# 3) Verify Export.process_animation CropMode.SELECTION reads target project
	# rather than Global.current_project, and _scale_processed_images(100) is a no-op.
	var sentinel := _make_pixel_project("sentinel", Vector2i(16, 16), Color.WHITE, true)
	Global.projects = [sentinel]
	Global.current_project_index = 0

	var target_crop_proj := _make_pixel_project("crop_target", Vector2i(12, 10), Color.LIME, true)
	target_crop_proj.has_selection = true
	target_crop_proj.selection_map.select_rect(Rect2i(2, 3, 4, 5), true)
	target_crop_proj.export_profile.current_tab = Export.ExportTab.IMAGE
	target_crop_proj.export_profile.crop_mode = Export.CropMode.SELECTION
	Export.cache_blended_frames(target_crop_proj)
	Export.process_animation(target_crop_proj)
	check_eq(Export.processed_images.size(), 1, "CropMode.SELECTION must produce one frame")
	if not Export.processed_images.is_empty():
		var first_ref := Export.processed_images[0].image
		check_eq(
			first_ref.get_size(),
			Vector2i(4, 5),
			"CropMode.SELECTION must crop using passed project's selection_map"
		)
		var data_before := first_ref.get_data()
		Export._scale_processed_images(100)
		check_eq(
			Export.processed_images[0].image.get_size(),
			Vector2i(4, 5),
			"_scale_processed_images(100) must keep 100% dimensions untouched"
		)
		check_eq(
			Export.processed_images[0].image.get_data(),
			data_before,
			"_scale_processed_images(100) must skip redundant resampling"
		)

	target_crop_proj.remove()
	sentinel.remove()
	Export.processed_images.clear()
	Export.blended_frames.clear()

	Global.projects = prev_projects
	if not Global.projects.is_empty():
		Global.current_project_index = clampi(prev_current_idx, 0, Global.projects.size() - 1)
	Global.canvas = prev_canvas
	Global.tabs = prev_tabs
	Global.control = prev_control
	tree.root.remove_child(mock_root)
	mock_root.free()


func test_p1_15a_16_21_library_case_rename_cache_imports_and_spritesheet_guard() -> void:
	_reset_test_dirs()

	# 1) ProjectImportService multi-format classification (.gif, .apng, .psd, .kra, .ora).
	var import_service := ImportServiceScript.new()
	check_eq(
		import_service.classify_path("art/walk.GIF"),
		ImportServiceScript.ImportKind.GIF,
		"GIF must route to dedicated animated importer"
	)
	check_eq(
		import_service.classify_path("art/loop.apng"),
		ImportServiceScript.ImportKind.APNG,
		"APNG must route to dedicated animated importer"
	)
	check_eq(
		import_service.classify_path("art/char.PSD"),
		ImportServiceScript.ImportKind.PSD,
		"PSD must route to PhotoshopParser importer"
	)
	check_eq(
		import_service.classify_path("art/scene.kra"),
		ImportServiceScript.ImportKind.KRA,
		"KRA must route to KritaParser importer"
	)
	check_eq(
		import_service.classify_path("art/layers.ora"),
		ImportServiceScript.ImportKind.ORA,
		"ORA must route to OpenRaster importer"
	)

	# 2) ProjectLibrary case-only rename (hero -> Hero), export_profile.file_name sync,
	# and lightweight metadata index cache hits.
	var library := LibraryScript.new(PROJECTS_DIR)
	var hero_uuid := IdentityScript.generate_uuid()
	var hero_path := PROJECTS_DIR.path_join("hero.pxo")
	check_true(
		_write_library_pxo(hero_path, hero_uuid, Vector2i(24, 24), "hero"),
		"hero.pxo fixture should be writable"
	)
	for i in 5:
		var extra_path := PROJECTS_DIR.path_join("item_%d.pxo" % i)
		check_true(
			_write_library_pxo(
				extra_path, IdentityScript.generate_uuid(), Vector2i(16, 16), "item_%d" % i
			),
			"extra library fixture %d should be writable" % i
		)

	var first_scan := library.scan(false)
	check_eq(first_scan.size(), 6, "initial library scan should find 6 projects")
	check_eq(library.last_scan_cache_hits, 0, "initial cold scan must record 0 cache hits")
	check_eq(library.last_scan_cache_misses, 6, "initial cold scan must read all 6 files")

	var second_scan := library.scan(false)
	check_eq(second_scan.size(), 6, "cached rescan should keep all 6 projects")
	check_eq(
		library.last_scan_cache_hits,
		6,
		"unchanged rescan must hit metadata cache for all 6 files without reopening ZIPs"
	)
	check_eq(library.last_scan_cache_misses, 0, "unchanged rescan must have 0 cache misses")

	var case_rename := library.rename_project(hero_path, "Hero")
	check_true(
		bool(case_rename.get("ok", false)),
		"case-only rename hero -> Hero must succeed via two-step temporary rename"
	)
	var renamed_hero_path := str(case_rename.get("path", ""))
	check_eq(
		renamed_hero_path.get_file(), "Hero.pxo", "renamed file must use updated Hero.pxo case"
	)
	check_file_exists(renamed_hero_path, "Hero.pxo must exist on disk after case-only rename")

	var reader := ZIPReader.new()
	check_eq(reader.open(renamed_hero_path), OK, "Hero.pxo must remain a valid ZIP archive")
	var renamed_json := (
		JSON.parse_string(reader.read_file("data.json").get_string_from_utf8()) as Dictionary
	)
	reader.close()
	check_eq(
		str(renamed_json.get("project_uuid", "")),
		hero_uuid,
		"case-only rename must preserve project_uuid"
	)
	check_eq(
		str(renamed_json.get("export_file_name", "")),
		"Hero",
		"rename_project must sync export_file_name in data.json"
	)
	check_eq(
		str((renamed_json.get("export_profile", {}) as Dictionary).get("file_name", "")),
		"Hero",
		"rename_project must sync export_profile.file_name in data.json"
	)

	var post_rename_scan := library.scan(false)
	check_eq(post_rename_scan.size(), 6, "post-rename scan must still report 6 projects")
	check_eq(
		library.last_scan_cache_hits,
		5,
		"renaming 1 card must hit the metadata cache on the other 5 unchanged .pxo files"
	)
	check_eq(
		library.last_scan_cache_misses,
		1,
		"renaming 1 card must only re-read the single renamed .pxo file"
	)

	# 3) Batch image import intermediate Project release + cancel refresh + Gallery UI helpers.
	var prev_projects := Global.projects.duplicate()
	var prev_idx := Global.current_project_index
	var prev_canvas: Canvas = Global.canvas
	var prev_control := Global.control

	var host := Control.new()
	var mock_canvas := MockCanvas.new()
	var editor_root := Control.new()
	var gallery := GalleryScene.instantiate() as ProjectGallery
	var recovery_dialog := ConfirmationDialog.new()
	var new_dialog := NewProjectDialogScene.instantiate() as NewProjectDialog
	var mode_dialog := ImageModeDialogScene.instantiate() as ImageImportModeDialog
	var coordinator := SaveCoordinatorScript.new()
	var shell := AppShellScript.new()

	host.add_child(mock_canvas)
	host.add_child(editor_root)
	host.add_child(gallery)
	host.add_child(recovery_dialog)
	host.add_child(new_dialog)
	host.add_child(mode_dialog)
	host.add_child(coordinator)
	host.add_child(shell)
	tree.root.add_child(host)
	Global.control = host
	Global.canvas = mock_canvas

	var batch_dir := TEST_ROOT.path_join("batch_gallery")
	DirAccess.make_dir_recursive_absolute(batch_dir)
	coordinator.configure(true, batch_dir, false)
	gallery.configure(batch_dir)
	shell.configure(
		true, editor_root, gallery, recovery_dialog, coordinator, new_dialog, null, mode_dialog
	)
	shell.show_gallery(true, false)

	var img1_path := SOURCES_DIR.path_join("batch_one.png")
	var img2_path := SOURCES_DIR.path_join("batch_two.png")
	var sample_img := Image.create(16, 16, false, Image.FORMAT_RGBA8)
	sample_img.fill(Color.ORANGE)
	sample_img.save_png(img1_path)
	sample_img.save_png(img2_path)

	var initial_sentinel := _make_pixel_project(
		"untitled", Vector2i(16, 16), Color.TRANSPARENT, false
	)
	Global.projects = [initial_sentinel]
	Global.current_project_index = 0
	var count_before_batch := Global.projects.size()
	check_true(
		shell.handoff_import_path(img1_path, false),
		"first batch image handoff must open mode dialog"
	)
	mode_dialog._on_reference_pressed()
	check_file_exists(
		batch_dir.path_join("batch_one.pxo"), "first batch image must commit batch_one.pxo to disk"
	)
	check_eq(
		Global.projects.size(),
		count_before_batch,
		"intermediate batch import (enter_editor=false) must immediately release its temporary Project"
	)
	check_true(
		not Global.projects.any(func(p: Project) -> bool: return p.name == "batch_one"),
		"released intermediate batch Project must not remain in Global.projects"
	)

	# Second (final) item is canceled by user — gallery must still contain batch_one.pxo!
	check_true(
		shell.handoff_import_path(img2_path, true),
		"final batch image handoff must open mode dialog"
	)
	mode_dialog.hide()
	check_eq(
		gallery.entries.size(),
		1,
		"canceling final batch dialog must keep earlier imported items visible in Gallery"
	)

	# Verify ProjectGalleryCard drops CPU Image reference once GPU ImageTexture is created.
	var card := CardScene.instantiate() as ProjectGalleryCard
	host.add_child(card)
	var thumb_entry := EntryScript.new(batch_dir.path_join("batch_one.pxo"))
	thumb_entry.canvas_size = Vector2i(16, 16)
	var cpu_thumb := Image.create(4, 4, false, Image.FORMAT_RGBA8)
	cpu_thumb.fill(Color.CYAN)
	thumb_entry.thumbnail = cpu_thumb
	card.bind(thumb_entry)
	card.set_thumbnail(cpu_thumb)
	check_true(card.thumbnail_rect.texture != null, "card must create GPU ImageTexture")
	check_true(
		thumb_entry.thumbnail == null,
		"card.set_thumbnail must clear entry.thumbnail CPU Image copy after GPU upload"
	)

	# Verify virtual keyboard upward dialog positioning and <760px NewProjectDialog compact width.
	var shifted_pos := GalleryScript.dialog_position_above_virtual_keyboard(
		Vector2i(1180, 820), Vector2i(420, 150), 400, 1.0
	)
	check_true(
		shifted_pos.y + 150 <= 820 - 400,
		"virtual keyboard avoidance must position dialog above the iPad landscape soft keyboard"
	)
	var narrow_size := NewProjectDialogScript.compact_dialog_size_for_viewport(Vector2i(540, 720))
	check_true(
		narrow_size.x <= 540 - 24,
		"NewProjectDialog must shrink below viewport width on <760px Split View viewports"
	)
	new_dialog.apply_viewport_layout(Vector2i(540, 720))
	check_true(
		new_dialog.size.x <= 516,
		"live NewProjectDialog instance must apply compact width on narrow viewports"
	)

	# 4) Spritesheet 16384 dimension limit guard in Export.gd.
	var huge_sheet_proj := Project.new([], "huge_sheet", Vector2i(4096, 64), true)
	var sheet_layer := PixelLayer.new(huge_sheet_proj)
	huge_sheet_proj.layers.append(sheet_layer)
	for _f in 5:
		var frame := Frame.new()
		var cel_img := Image.create(4096, 64, false, Image.FORMAT_RGBA8)
		frame.cels.append(sheet_layer.new_cel_from_image(cel_img))
		huge_sheet_proj.frames.append(frame)
	huge_sheet_proj.order_layers()
	huge_sheet_proj.export_directory_path = EXPORTS_DIR
	huge_sheet_proj.file_name = "oversized_sheet"
	huge_sheet_proj.file_format = Export.FileFormat.PNG
	huge_sheet_proj.export_profile.current_tab = Export.ExportTab.SPRITESHEET
	huge_sheet_proj.export_profile.orientation = Export.Orientation.COLUMNS
	huge_sheet_proj.export_profile.lines_count = 1

	Export.cache_blended_frames(huge_sheet_proj)
	Export.process_spritesheet(huge_sheet_proj)
	check_eq(
		Export.processed_images.size(),
		0,
		"20480px-wide spritesheet (> 16384 limit) must be blocked before Image allocation"
	)
	var oversized_exported := await Export.export_processed_images(true, null, huge_sheet_proj)
	check_true(
		not oversized_exported,
		"export_processed_images must return false when spritesheet exceeds 16384px limit"
	)

	huge_sheet_proj.remove()
	for p: Project in Global.projects.duplicate():
		if p != null and not prev_projects.has(p):
			p.remove()
	Export.processed_images.clear()
	Export.blended_frames.clear()

	Global.projects = prev_projects
	if not Global.projects.is_empty():
		Global.current_project_index = clampi(prev_idx, 0, Global.projects.size() - 1)
	Global.canvas = prev_canvas
	Global.control = prev_control
	tree.root.remove_child(host)
	host.free()


func _make_pixel_project(
	project_name: String, canvas_size: Vector2i, fill: Color, transient: bool
) -> Project:
	var project := Project.new([], project_name, canvas_size, transient)
	var layer := PixelLayer.new(project)
	project.layers.append(layer)
	var frame := Frame.new()
	var img := Image.create(canvas_size.x, canvas_size.y, false, Image.FORMAT_RGBA8)
	img.fill(fill)
	frame.cels.append(layer.new_cel_from_image(img))
	project.frames.append(frame)
	project.order_layers()
	return project


func _read_preview_from_pxo(path: String) -> Image:
	var reader := ZIPReader.new()
	if reader.open(path) != OK:
		return null
	if not reader.file_exists("preview.png"):
		reader.close()
		return null
	var image := Image.new()
	var err := image.load_png_from_buffer(reader.read_file("preview.png"))
	reader.close()
	return image if err == OK else null


func _write_library_pxo(
	path: String, project_uuid: String, canvas_size: Vector2i, export_name: String
) -> bool:
	var packer := ZIPPacker.new()
	if packer.open(path) != OK:
		return false
	var data := {
		"project_uuid": project_uuid,
		"size_x": canvas_size.x,
		"size_y": canvas_size.y,
		"export_file_name": export_name,
		"export_profile": {"file_name": export_name},
		"layers": [{"type": 0, "new_cels_linked": false}],
		"frames": [{"cels": [{"opacity": 1.0}]}],
	}
	if packer.start_file("data.json") != OK:
		packer.close()
		return false
	packer.write_file(JSON.stringify(data).to_utf8_buffer())
	packer.close_file()

	var gallery := LibraryScript.build_gallery_metadata(project_uuid, canvas_size)
	packer.start_file(LibraryScript.GALLERY_ENTRY)
	packer.write_file(JSON.stringify(gallery).to_utf8_buffer())
	packer.close_file()

	var pixel_bytes := PackedByteArray()
	pixel_bytes.resize(canvas_size.x * canvas_size.y * 4)
	pixel_bytes.fill(0)
	packer.start_file("image_data/frames/1/layer_1")
	packer.write_file(pixel_bytes)
	packer.close_file()

	packer.start_file("mimetype")
	packer.write_file("application/x-pixelorama".to_utf8_buffer())
	packer.close_file()
	return packer.close() == OK


func _write_corrupt_aseprite_fixture(path: String) -> void:
	var buf := StreamPeerBuffer.new()
	buf.big_endian = false
	# 128-byte Aseprite header (1 frame, 8x8, 32bpp)
	buf.put_u32(0)
	buf.put_u16(0xA5E0)
	buf.put_u16(1)
	buf.put_u16(8)
	buf.put_u16(8)
	buf.put_u16(32)
	buf.put_u32(1)
	buf.put_u16(100)
	buf.put_u32(0)
	buf.put_u32(0)
	buf.put_u8(0)
	buf.put_data(PackedByteArray([0, 0, 0]))
	buf.put_u16(0)
	buf.put_u8(1)
	buf.put_u8(1)
	buf.put_16(0)
	buf.put_16(0)
	buf.put_u16(16)
	buf.put_u16(16)
	var reserved := PackedByteArray()
	reserved.resize(84)
	buf.put_data(reserved)

	# Layer chunk + truncated compressed Cel chunk so decompression fails mid-parse
	var layer_chunk := StreamPeerBuffer.new()
	layer_chunk.big_endian = false
	layer_chunk.put_u16(3)
	layer_chunk.put_u16(0)
	layer_chunk.put_u16(0)
	layer_chunk.put_u16(8)
	layer_chunk.put_u16(8)
	layer_chunk.put_u16(0)
	layer_chunk.put_u8(255)
	layer_chunk.put_data(PackedByteArray([0, 0, 0]))
	layer_chunk.put_u16(3)
	layer_chunk.put_data(" Layer".substr(1, 3).to_utf8_buffer())

	var cel_chunk := StreamPeerBuffer.new()
	cel_chunk.big_endian = false
	cel_chunk.put_u16(0)
	cel_chunk.put_16(0)
	cel_chunk.put_16(0)
	cel_chunk.put_u8(255)
	cel_chunk.put_u16(2)  # Compressed image
	cel_chunk.put_16(0)
	cel_chunk.put_data(PackedByteArray([0, 0, 0, 0, 0]))
	cel_chunk.put_u16(8)
	cel_chunk.put_u16(8)
	cel_chunk.put_data(PackedByteArray([0x78, 0x9C, 0xFF]))  # Corrupt zlib payload

	var chunks_total := (layer_chunk.data_array.size() + 6) + (cel_chunk.data_array.size() + 6)
	buf.put_u32(16 + chunks_total)
	buf.put_u16(0xF1FA)
	buf.put_u16(2)
	buf.put_u16(100)
	buf.put_u8(0)
	buf.put_u8(0)
	buf.put_u32(2)

	buf.put_u32(layer_chunk.data_array.size() + 6)
	buf.put_u16(0x2004)
	buf.put_data(layer_chunk.data_array)

	buf.put_u32(cel_chunk.data_array.size() + 6)
	buf.put_u16(0x2005)
	buf.put_data(cel_chunk.data_array)

	var raw := buf.data_array
	raw.encode_u32(0, raw.size())
	var file := FileAccess.open(path, FileAccess.WRITE)
	file.store_buffer(raw)
	file.close()


func _reset_test_dirs() -> void:
	_remove_tree(TEST_ROOT)
	DirAccess.make_dir_recursive_absolute(PROJECTS_DIR)
	DirAccess.make_dir_recursive_absolute(SOURCES_DIR)
	DirAccess.make_dir_recursive_absolute(EXPORTS_DIR)


func _remove_tree(path: String) -> void:
	if not DirAccess.dir_exists_absolute(path):
		return
	for directory in DirAccess.get_directories_at(path):
		_remove_tree(path.path_join(directory))
	for file_name in DirAccess.get_files_at(path):
		DirAccess.remove_absolute(path.path_join(file_name))
	DirAccess.remove_absolute(path)
