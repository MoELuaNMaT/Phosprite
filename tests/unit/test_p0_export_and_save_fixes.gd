extends "res://tests/test_base.gd"

const Coordinator := preload("res://src/ProjectLibrary/ProjectSaveCoordinator.gd")
const Identity := preload("res://src/ProjectLibrary/ProjectIdentity.gd")
const RecoveryStore := preload("res://src/ProjectLibrary/ProjectRecoveryStore.gd")

const TEST_ROOT := "user://p0_export_and_save_fixes_tests"
const EXPORT_DIR := "user://p0_export_and_save_fixes_tests/exports"
const PROJECTS_DIR := "user://p0_export_and_save_fixes_tests/projects"

const EXPORT_SOURCE := "res://src/Autoload/Export.gd"
const EXPORT_DIALOG_SOURCE := "res://src/UI/Dialogs/ExportDialog.gd"
const EXPORT_COORDINATOR_SOURCE := "res://src/ProjectLibrary/ProjectExportCoordinator.gd"
const SAVE_COORDINATOR_SOURCE := "res://src/ProjectLibrary/ProjectSaveCoordinator.gd"
const MAIN_SOURCE := "res://src/Main.gd"


class SuspendingTestExporter:
	extends AImgIOBaseExporter

	var scene_tree: SceneTree
	var suspended_frames := 0
	var finished_encoding := false
	var payload := "ASYNC_ANIMATED_EXPORT_COMPLETE".to_utf8_buffer()

	func _init(_tree: SceneTree) -> void:
		scene_tree = _tree
		mime_type = "image/apng"

	func export_animation(
		frames: Array,
		_fps_hint: float,
		progress_report_obj: Object,
		progress_report_method,
		progress_report_args,
		_export_file: FileAccess = null
	) -> PackedByteArray:
		for _frame in frames:
			suspended_frames += 1
			progress_report_obj.callv(progress_report_method, progress_report_args)
			await scene_tree.process_frame
		finished_encoding = true
		return payload


func test_empty_audio_before_wav_survives_save_and_legacy_numbering() -> void:
	_reset_test_root()
	var path := PROJECTS_DIR.path_join("audio.pxo")
	var project := _create_test_project("audio", Vector2i(8, 8), [Color.RED], true)
	var empty := AudioLayer.new(project)
	var track := AudioLayer.new(project)
	var wav := AudioStreamWAV.new()
	wav.data = PackedByteArray([0, 11, 22, 33])
	track.audio = wav
	for layer: AudioLayer in [empty, track]:
		project.layers.append(layer)
		project.frames[0].cels.append(layer.new_empty_cel())
	project.order_layers()
	check_true(OpenSave.save_pxo_file(path, true, false, project, true), "write audio project")
	var legacy_path := PROJECTS_DIR.path_join("legacy.pxo")
	var reader := ZIPReader.new()
	check_eq(reader.open(path), OK, "open modern fixture")
	var packer := ZIPPacker.new()
	check_eq(packer.open(legacy_path), OK, "open legacy fixture")
	for entry in reader.get_files():
		packer.start_file("audio/0" if entry == "audio/1" else entry)
		packer.write_file(reader.read_file(entry))
		packer.close_file()
	packer.close()
	reader.close()
	for fixture: String in [path, legacy_path]:
		check_true(RecoveryStore.validate_snapshot(fixture, project.project_uuid), "valid snapshot")
		var loaded: Project = OpenSave.open_pxo_file(fixture, false, false, true)
		check_true(loaded != null, "reload audio project")
		if loaded != null:
			var tracks := loaded.get_all_audio_layers(false)
			check_eq(tracks.size(), 2, "retain both audio layers")
			if tracks.size() == 2:
				check_true(tracks[0].audio == null, "retain empty track")
				var restored := tracks[1].audio as AudioStreamWAV
				check_true(restored != null, "retain WAV in its original layer")
				if restored != null:
					check_eq(restored.data, wav.data, "retain all samples")
			loaded.remove()
	project.remove()


func test_failed_final_rename_preserves_dirty_project() -> void:
	_reset_test_root()
	var project := _create_test_project("keep", Vector2i(8, 8), [Color.RED], false)
	project.has_changed = true
	var target := PROJECTS_DIR.path_join("occupied.pxo")
	DirAccess.make_dir_recursive_absolute(target)
	check_true(not OpenSave.save_pxo_file(target, false, false, project, true), "replace must fail")
	check_true(project.has_changed, "failed replace must retain edits")
	check_eq(project.name, "keep", "failed replace must retain the display name")
	check_true(DirAccess.dir_exists_absolute(target), "original destination must survive")
	project.remove()


func teardown() -> void:
	Export._animation_exporter_override = null
	Export.processed_images.clear()
	Export.blended_frames.clear()
	_remove_tree(TEST_ROOT)


func test_p0_05_transient_project_never_triggers_autosave_or_overwrites_source_pxo() -> void:
	_reset_test_root()
	var source_path := PROJECTS_DIR.path_join("gallery_source.pxo")
	var source_uuid := Identity.generate_uuid()
	var original_project := _create_test_project(
		"gallery_source", Vector2i(8, 8), [Color(0.9, 0.1, 0.2, 1.0)], false
	)
	original_project.project_uuid = source_uuid
	check_true(
		OpenSave.save_pxo_file(source_path, true, false, original_project, true),
		"fixture source PXO must save cleanly",
	)
	original_project.remove()
	var original_bytes := FileAccess.get_file_as_bytes(source_path)
	check_true(not original_bytes.is_empty(), "fixture source PXO must be non-empty on disk")

	var projects_before := Global.projects.size()
	var transient_project: Project = OpenSave.open_pxo_file(source_path, false, false, true)
	check_true(transient_project != null, "transient open_pxo_file must return a Project")
	if transient_project == null:
		return

	check_true(
		transient_project.is_transient,
		"transient PXO load must mark new_project.is_transient = true",
	)
	check_eq(
		transient_project.save_path,
		"",
		"transient preview project must not retain the formal source save_path",
	)
	check_eq(
		Global.projects.size(),
		projects_before,
		"transient preview project must not enter Global.projects",
	)
	check_true(
		transient_project.x_symmetry_axis == null,
		"transient preview project must not allocate orphan SymmetryGuide scene nodes",
	)

	var coordinator := Coordinator.new()
	coordinator.configure(true, PROJECTS_DIR, false)

	# Simulate ExportDialog format changes mutating the transient project and marking it dirty.
	transient_project.file_format = Export.FileFormat.GIF
	transient_project.has_changed = true
	coordinator.mark_project_dirty(transient_project, 0)
	check_true(
		not coordinator.is_save_due(transient_project, 5000),
		"dirty transient project must never be considered due for autosave",
	)
	check_true(
		not coordinator.is_save_due(transient_project, 60000),
		"dirty transient project must never trigger max-age autosave",
	)
	check_true(
		coordinator.flush_project(transient_project, "autosave", source_path),
		"flush_project on a transient project must be a non-destructive no-op",
	)

	# Even if a caller mistakenly pushes a transient project into Global.projects,
	# _process() and flush_all() must skip it without touching disk.
	Global.projects.append(transient_project)
	coordinator._process(0.016)
	check_true(
		coordinator.flush_all("paused"),
		"flush_all must ignore transient projects in Global.projects",
	)
	Global.projects.erase(transient_project)

	check_eq(
		FileAccess.get_file_as_bytes(source_path),
		original_bytes,
		"source PXO bytes on disk must remain untouched after transient dirtying and flushes",
	)
	check_true(
		not RecoveryStore.has_pending_recovery(source_uuid),
		"transient preview project must never create recovery artifacts",
	)

	coordinator.free()
	transient_project.remove()
	RecoveryStore.remove_staging(source_uuid)
	RecoveryStore.discard(source_uuid, true)


func test_p0_02_animated_export_awaits_coroutine_completion_before_returning() -> void:
	_reset_test_root()
	var anim_project := _create_test_project(
		"ipad_anim",
		Vector2i(6, 6),
		[Color(1.0, 0.2, 0.2, 1.0), Color(0.2, 0.9, 0.3, 1.0), Color(0.2, 0.4, 1.0, 1.0)],
		true
	)
	anim_project.export_directory_path = EXPORT_DIR
	anim_project.file_name = "suspended_anim"
	anim_project.file_format = Export.FileFormat.APNG

	Export.cache_blended_frames(anim_project)
	Export.process_data(anim_project)
	check_eq(Export.processed_images.size(), 3, "three animation frames must be prepared")

	var async_exporter := SuspendingTestExporter.new(tree)
	Export._animation_exporter_override = async_exporter
	var completed_flag := [false]
	var export_ok := [false]
	var run_export := func() -> void:
		export_ok[0] = await Export.export_processed_images(true, null, anim_project)
		completed_flag[0] = true
	run_export.call()

	var staged_apng := EXPORT_DIR.path_join("suspended_anim.apng")
	check_true(
		not completed_flag[0],
		"export_processed_images must suspend while animated frames await rendering",
	)
	check_eq(
		async_exporter.suspended_frames,
		1,
		"first frame must suspend inside export_animated before export_processed_images returns",
	)
	check_eq(
		FileAccess.get_file_as_bytes(staged_apng).size(),
		0,
		"before frame coroutines finish, buffered APNG has not flushed its final bytes yet",
	)

	for _step in range(5):
		if completed_flag[0]:
			break
		await tree.process_frame

	check_true(completed_flag[0], "export_processed_images must finish after all frame awaits")
	check_true(export_ok[0], "awaited animated export must report success")
	check_eq(async_exporter.suspended_frames, 3, "all three frames must be encoded")
	check_eq(
		FileAccess.get_file_as_bytes(staged_apng),
		async_exporter.payload,
		"file on disk must contain the complete flushed animation payload when await resolves",
	)

	# Verify real built-in APNG and GIF exporters via awaited external_export.
	Export._animation_exporter_override = null
	anim_project.file_name = "real_anim_apng"
	anim_project.file_format = Export.FileFormat.APNG
	check_true(
		await Export.external_export(anim_project),
		"external_export must await real APNG encoding",
	)
	var real_apng_bytes := FileAccess.get_file_as_bytes(EXPORT_DIR.path_join("real_anim_apng.apng"))
	check_true(real_apng_bytes.size() > 32, "real APNG export must write non-empty PNG chunks")
	check_true(
		_bytes_contain_ascii(real_apng_bytes, "acTL"),
		"real APNG export must contain animation control chunk",
	)
	check_true(
		_bytes_contain_ascii(real_apng_bytes, "IEND"),
		"real APNG export must contain closing IEND chunk",
	)

	anim_project.file_name = "real_anim_gif"
	anim_project.file_format = Export.FileFormat.GIF
	check_true(
		await Export.external_export(anim_project),
		"external_export must await real GIF encoding",
	)
	var real_gif_bytes := FileAccess.get_file_as_bytes(EXPORT_DIR.path_join("real_anim_gif.gif"))
	check_true(real_gif_bytes.size() > 32, "real GIF export must write non-empty GIF stream")
	check_eq(
		real_gif_bytes.slice(0, 6).get_string_from_ascii(),
		"GIF89a",
		"real GIF export must begin with GIF89a header",
	)
	check_eq(
		real_gif_bytes[real_gif_bytes.size() - 1],
		0x3B,
		"real GIF export must end with 0x3B trailer byte",
	)

	anim_project.remove()
	Export.processed_images.clear()
	Export.blended_frames.clear()


func test_p0_11_single_validation_per_save_and_pause_flush_idempotency() -> void:
	_reset_test_root()
	var save_uuid := Identity.generate_uuid()
	var formal_path := PROJECTS_DIR.path_join("managed_anim.pxo")
	var colors := []
	for i in 16:
		colors.append(Color.from_hsv(float(i) / 16.0, 0.6, 0.8))
	var managed_project := _create_test_project("managed_anim", Vector2i(256, 256), colors, true)
	for i in 3:
		var layer := PixelLayer.new(managed_project)
		managed_project.layers.append(layer)
		for frame in managed_project.frames:
			frame.cels.append(layer.new_cel_from_image(frame.cels[0].get_image()))
	managed_project.order_layers()
	# Use non-transient project for formal managed autosave verification.
	managed_project.is_transient = false
	managed_project.project_uuid = save_uuid
	managed_project.save_path = formal_path
	managed_project.has_changed = true

	var coordinator := Coordinator.new()
	coordinator.configure(true, PROJECTS_DIR, false)

	RecoveryStore.reset_validation_count()
	var start_usec := Time.get_ticks_usec()
	check_true(
		coordinator.flush_project(managed_project, "autosave"),
		"initial managed autosave must succeed",
	)
	print(
		"256x256, 16 frames, 4 solid layers: first save us = ", Time.get_ticks_usec() - start_usec
	)
	check_eq(
		RecoveryStore.snapshot_validation_count,
		1,
		"initial flush_project must call validate_snapshot exactly once instead of 3x",
	)
	check_file_exists(formal_path, "initial managed autosave must write formal PXO")
	check_true(not managed_project.has_changed, "clean save must clear project.has_changed")

	# Second save over an existing formal_path (tests overwrite + .previous preservation).
	var second_cel := managed_project.frames[1].cels[0] as PixelCel
	second_cel.get_image().fill(Color(0.9, 0.8, 0.1, 1.0))
	managed_project.has_changed = true
	RecoveryStore.reset_validation_count()
	start_usec = Time.get_ticks_usec()
	check_true(
		coordinator.flush_project(managed_project, "background"),
		"background flush over existing formal PXO must succeed",
	)
	print("256x256, 16 frames, 4 solid layers: overwrite us = ", Time.get_ticks_usec() - start_usec)
	check_eq(
		RecoveryStore.snapshot_validation_count,
		1,
		"overwrite flush_project must still run validate_snapshot only once",
	)
	check_file_exists(
		RecoveryStore.previous_path(save_uuid),
		"overwrite commit must retain the previous verified PXO snapshot",
	)

	# Simulate NOTIFICATION_APPLICATION_PAUSED firing immediately after FOCUS_OUT:
	# project.has_changed is already false, so the second flush must be a zero-IO no-op.
	check_true(
		coordinator.flush_project(managed_project, "paused"),
		"follow-up paused flush on clean project must return true immediately",
	)
	check_eq(
		RecoveryStore.snapshot_validation_count,
		1,
		"idempotent paused flush after background flush must perform zero extra validations",
	)

	coordinator.free()
	managed_project.remove()
	RecoveryStore.remove_staging(save_uuid)
	RecoveryStore.discard(save_uuid, true)


func test_p0_source_contracts_for_export_transient_and_pause_handlers() -> void:
	var export_src := FileAccess.get_file_as_string(EXPORT_SOURCE)
	var dialog_src := FileAccess.get_file_as_string(EXPORT_DIALOG_SOURCE)
	var export_coord_src := FileAccess.get_file_as_string(EXPORT_COORDINATOR_SOURCE)
	var save_coord_src := FileAccess.get_file_as_string(SAVE_COORDINATOR_SOURCE)
	var main_src := FileAccess.get_file_as_string(MAIN_SOURCE)

	check_has(
		export_src,
		"if not await export_animated(details):",
		"Export.export_processed_images must await export_animated coroutine",
	)
	check_true(
		not export_src.contains("gif_export_thread.start(export_animated"),
		"Export.gd must not run main-thread UI/await export_animated on a worker Thread",
	)
	check_has(
		export_src,
		"return await export_processed_images(true, Global.export_dialog, project)",
		"Export.external_export must await export_processed_images",
	)
	check_has(
		dialog_src,
		"_is_non_empty_file(artifacts[0])",
		"ExportDialog must verify the staged share artifact is non-empty before sharing",
	)
	check_has(
		export_coord_src,
		"_is_non_empty_file(artifacts[0])",
		"ProjectExportCoordinator must verify staged share artifacts are non-empty",
	)
	check_has(
		save_coord_src,
		"project.is_transient",
		"ProjectSaveCoordinator must explicitly guard against transient preview projects",
	)
	check_has(
		main_src,
		'NOTIFICATION_APPLICATION_PAUSED:\n\t\t\t_flush_managed_projects("paused")',
		"Main._notification must flush managed projects on NOTIFICATION_APPLICATION_PAUSED",
	)


func test_p0_11_central_directory_validator_rejects_corrupt_and_truncated_entries() -> void:
	_reset_test_root()
	var test_uuid := Identity.generate_uuid()
	var valid_zip := PROJECTS_DIR.path_join("cd_valid.pxo")
	check_true(
		_write_custom_pxo(valid_zip, test_uuid, Vector2i(8, 8), 8 * 8 * 4, false, false),
		"valid multi-cel PXO fixture should be writable",
	)
	check_true(
		RecoveryStore.validate_snapshot(valid_zip, test_uuid),
		"Central Directory validator must accept valid multi-cel PXO",
	)

	var truncated_cel_zip := PROJECTS_DIR.path_join("cd_truncated_cel.pxo")
	check_true(
		_write_custom_pxo(
			truncated_cel_zip, test_uuid, Vector2i(8, 8), 8 * 8 * 4 - 4, false, false
		),
		"truncated cel PXO fixture should be writable",
	)
	check_true(
		not RecoveryStore.validate_snapshot(truncated_cel_zip, test_uuid),
		"Central Directory validator must reject cel payload smaller than expected RGBA8 byte count",
	)

	var missing_index_zip := PROJECTS_DIR.path_join("cd_missing_indices.pxo")
	check_true(
		_write_custom_pxo(missing_index_zip, test_uuid, Vector2i(8, 8), 8 * 8 * 4, true, true),
		"indexed PXO missing indices_layer_1 should be writable",
	)
	check_true(
		not RecoveryStore.validate_snapshot(missing_index_zip, test_uuid),
		"Central Directory validator must reject indexed PXO missing indices_layer payload",
	)

	var truncated_archive := PROJECTS_DIR.path_join("cd_cut_archive.pxo")
	var valid_bytes := FileAccess.get_file_as_bytes(valid_zip)
	var cut_file := FileAccess.open(truncated_archive, FileAccess.WRITE)
	if cut_file != null:
		cut_file.store_buffer(valid_bytes.slice(0, valid_bytes.size() - 10))
		cut_file.close()
	check_true(
		not RecoveryStore.validate_snapshot(truncated_archive, test_uuid),
		"validator must reject archive truncated mid-central-directory/EOCD",
	)


func _write_custom_pxo(
	path: String,
	project_uuid: String,
	canvas_size: Vector2i,
	cel_byte_count: int,
	indexed_mode: bool,
	omit_indices: bool
) -> bool:
	var packer := ZIPPacker.new()
	if packer.open(path) != OK:
		return false
	var data := {
		"project_uuid": project_uuid,
		"size_x": canvas_size.x,
		"size_y": canvas_size.y,
		"color_mode": -1 if indexed_mode else Image.FORMAT_RGBA8,
		"layers": [{"type": 0, "new_cels_linked": false}],
		"frames": [{"cels": [{"opacity": 1.0}]}, {"cels": [{"opacity": 1.0}]}],
		"brushes": [{"size_x": 2, "size_y": 2}],
	}
	if packer.start_file("data.json") != OK:
		packer.close()
		return false
	packer.write_file(JSON.stringify(data).to_utf8_buffer())
	packer.close_file()

	for frame_idx in [1, 2]:
		var cel_bytes := PackedByteArray()
		cel_bytes.resize(cel_byte_count)
		cel_bytes.fill(frame_idx)
		packer.start_file("image_data/frames/%d/layer_1" % frame_idx)
		packer.write_file(cel_bytes)
		packer.close_file()
		if indexed_mode and not omit_indices:
			var idx_bytes := PackedByteArray()
			idx_bytes.resize(canvas_size.x * canvas_size.y)
			idx_bytes.fill(0)
			packer.start_file("image_data/frames/%d/indices_layer_1" % frame_idx)
			packer.write_file(idx_bytes)
			packer.close_file()

	var brush_bytes := PackedByteArray()
	brush_bytes.resize(2 * 2 * 4)
	brush_bytes.fill(255)
	packer.start_file("image_data/brushes/brush_0")
	packer.write_file(brush_bytes)
	packer.close_file()
	return packer.close() == OK


func _create_test_project(
	project_name: String, canvas_size: Vector2i, frame_colors: Array, transient: bool
) -> Project:
	var project := Project.new([], project_name, canvas_size, transient)
	var layer := PixelLayer.new(project)
	project.layers.append(layer)
	for color: Color in frame_colors:
		var frame := Frame.new()
		var image := Image.create(canvas_size.x, canvas_size.y, false, Image.FORMAT_RGBA8)
		image.fill(color)
		frame.cels.append(layer.new_cel_from_image(image))
		project.frames.append(frame)
	project.order_layers()
	return project


func _reset_test_root() -> void:
	_remove_tree(TEST_ROOT)
	DirAccess.make_dir_recursive_absolute(EXPORT_DIR)
	DirAccess.make_dir_recursive_absolute(PROJECTS_DIR)


func _remove_tree(path: String) -> void:
	if not DirAccess.dir_exists_absolute(path):
		return
	for directory in DirAccess.get_directories_at(path):
		_remove_tree(path.path_join(directory))
	for file_name in DirAccess.get_files_at(path):
		DirAccess.remove_absolute(path.path_join(file_name))
	DirAccess.remove_absolute(path)


func _bytes_contain_ascii(haystack: PackedByteArray, needle_str: String) -> bool:
	var needle := needle_str.to_ascii_buffer()
	if needle.is_empty() or haystack.size() < needle.size():
		return false
	var limit := haystack.size() - needle.size()
	for i in range(limit + 1):
		var matched := true
		for j in range(needle.size()):
			if haystack[i + j] != needle[j]:
				matched = false
				break
		if matched:
			return true
	return false
