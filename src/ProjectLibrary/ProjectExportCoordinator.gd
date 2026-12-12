class_name ProjectExportCoordinator
extends Node

signal batch_started(total: int)
signal batch_progress(completed: int, total: int, path: String)
signal batch_finished(exported: PackedStringArray, failed: PackedStringArray)

const ShareService := preload("res://src/PlatformServices/ShareService.gd")
const BATCH_STAGING_DIR := "user://.batch_export_staging"

var export_dialog
var busy := false

var _paths := PackedStringArray()
var _batch_mode := false
var _preview_project: Project
var _preview_temporary := false
var _collecting_batch_dir := ""
var _collected_archive_entries: Array[Dictionary] = []
var _collected_archive_names: Dictionary = {}
var _force_share_export_platform_for_test := false
var _share_outcome_runner: Callable


func configure(dialog: ConfirmationDialog) -> void:
	export_dialog = dialog
	if not is_instance_valid(export_dialog):
		return
	if not export_dialog.gallery_profile_confirmed.is_connected(_on_gallery_profile_confirmed):
		export_dialog.gallery_profile_confirmed.connect(_on_gallery_profile_confirmed)
	if not export_dialog.configured_export_finished.is_connected(_on_configured_export_finished):
		export_dialog.configured_export_finished.connect(_on_configured_export_finished)
	if not export_dialog.configured_export_canceled.is_connected(_on_configured_export_canceled):
		export_dialog.configured_export_canceled.connect(_on_configured_export_canceled)


func begin_export(paths: PackedStringArray) -> bool:
	if busy or paths.is_empty() or not is_instance_valid(export_dialog):
		return false
	_paths = paths.duplicate()
	_batch_mode = _paths.size() > 1
	var acquired := _acquire_project(_paths[0])
	_preview_project = acquired.get("project") as Project
	_preview_temporary = bool(acquired.get("temporary", false))
	if _preview_project == null:
		_reset_request()
		Global.popup_error(tr("Could not load the selected project for export."))
		return false

	busy = true
	export_dialog.configure_for_project(_preview_project, _batch_mode)
	Global.dialog_open(true)
	export_dialog.popup_centered_clamped()
	return true


func run_batch(paths: PackedStringArray, profile: ExportProfile) -> Dictionary:
	var exported := PackedStringArray()
	var failed := PackedStringArray()
	var completed := 0
	var canceled := false
	var share_status := ""
	var share_batch := _is_share_export_platform()
	_begin_batch_collection(share_batch)

	for path in paths:
		var acquired := _acquire_project(path)
		var project := acquired.get("project") as Project
		var temporary := bool(acquired.get("temporary", false))
		if project == null:
			failed.append(path)
			completed += 1
			batch_progress.emit(completed, paths.size(), path)
			continue

		profile.apply_to(project)
		project.file_name = path.get_file().get_basename()
		project.export_overwrite = false
		var success := await _export_one(project)
		if success:
			exported.append(path)
		else:
			failed.append(path)

		_release_project(project, temporary)
		_clear_export_cache()
		completed += 1
		batch_progress.emit(completed, paths.size(), path)

	if share_batch and not exported.is_empty():
		var share_outcome := await _finalize_share_batch_zip()
		share_status = str(share_outcome.get("status", ""))
		if not bool(share_outcome.get("ok", false)):
			if share_status == "canceled":
				canceled = true
			else:
				for path in exported:
					failed.append(path)
			exported = PackedStringArray()

	_end_batch_collection()
	_restore_editor_export_ui()
	return {
		"exported": exported,
		"failed": failed,
		"unprocessed": paths.slice(completed),
		"canceled": canceled,
		"share_status": share_status,
	}


func _on_gallery_profile_confirmed(profile: ExportProfile) -> void:
	if not busy or not _batch_mode:
		return
	if is_instance_valid(export_dialog) and export_dialog.visible:
		export_dialog.hide()
	Global.dialog_open(false)
	_release_preview()
	export_dialog.clear_configured_project()
	batch_started.emit(_paths.size())
	var result := await run_batch(_paths, profile)
	var exported: PackedStringArray = result.get("exported", PackedStringArray())
	var failed: PackedStringArray = result.get("failed", PackedStringArray())
	var canceled := bool(result.get("canceled", false))
	if failed.is_empty():
		if canceled:
			Global.notification_label(tr("Export canceled"))
		else:
			Global.notification_label(tr("%d projects exported") % exported.size())
	else:
		var message := tr("%d project(s) exported; %d failed.") % [exported.size(), failed.size()]
		var unprocessed: PackedStringArray = result["unprocessed"]
		if not unprocessed.is_empty():
			var names := PackedStringArray()
			for path in unprocessed:
				names.append(path.get_file())
			message += "\n" + tr("Not processed (%d):") % names.size() + "\n" + "\n".join(names)
		Global.popup_error(message)
	batch_finished.emit(exported, failed)
	_reset_request()


func _on_configured_export_finished(success: bool, project: Project) -> void:
	if not success or not busy or _batch_mode or project != _preview_project:
		return
	Global.dialog_open(false)
	var exported := PackedStringArray()
	var failed := PackedStringArray()
	exported.append(_paths[0])
	_release_preview()
	export_dialog.clear_configured_project()
	_restore_editor_export_ui()
	batch_finished.emit(exported, failed)
	_reset_request()


func _on_configured_export_canceled(project: Project) -> void:
	if not busy or project != _preview_project:
		return
	Global.dialog_open(false)
	_release_preview()
	export_dialog.clear_configured_project()
	_restore_editor_export_ui()
	batch_finished.emit(PackedStringArray(), _paths.duplicate())
	_reset_request()


func _export_one(project: Project) -> bool:
	_clear_export_cache()
	Export.cache_blended_frames(project)
	Export.process_data(project)

	var share_export := _is_share_export_platform()
	var collecting := not _collecting_batch_dir.is_empty()
	if share_export:
		if not _supports_single_share_artifact(project):
			if not collecting:
				Global.popup_error(
					tr(
						(
							"Batch Share Export requires one output file per project. "
							+ "Use an animated format or a spritesheet for multi-frame projects."
						)
					)
				)
			return false
		var staging_error := ShareService.reset_staging_directory()
		if staging_error != OK:
			if not collecting:
				Global.popup_error(
					(
						tr("Could not prepare the Share Export folder. Error code %s (%s)")
						% [staging_error, error_string(staging_error)]
					)
				)
			return false
		project.export_directory_path = ShareService.STAGING_DIRECTORY

	if not await Export.export_processed_images(false, export_dialog, project):
		return false
	while Export.gif_export_thread.is_alive():
		await get_tree().process_frame
	if Export.gif_export_thread.is_started():
		Export.gif_export_thread.wait_to_finish()
	if not share_export:
		return true

	var extension := Export.file_format_string(project.file_format, true)
	var artifacts := ShareService.find_staged_files(extension)
	if artifacts.size() != 1 or not _is_non_empty_file(artifacts[0]):
		if not collecting:
			Global.popup_error(
				tr("Share Export expected one finished file, but found %d.") % artifacts.size()
			)
		return false
	if collecting:
		return _collect_batch_artifact(artifacts[0])
	var single_outcome := await _await_share_outcome(artifacts[0], tr("Phosprite Export"))
	return bool(single_outcome.get("ok", false))


static func unique_archive_name(desired_name: String, used: Dictionary) -> String:
	var candidate := desired_name
	var base := desired_name.get_basename()
	var ext := desired_name.get_extension()
	var suffix := 2
	while used.has(candidate.to_lower()):
		candidate = (
			"%s_%d.%s" % [base, suffix, ext] if not ext.is_empty() else "%s_%d" % [base, suffix]
		)
		suffix += 1
	used[candidate.to_lower()] = true
	return candidate


static func pack_files_to_zip(entries: Array[Dictionary], zip_path: String) -> Error:
	if entries.is_empty():
		return ERR_INVALID_PARAMETER
	var dir_err := DirAccess.make_dir_recursive_absolute(zip_path.get_base_dir())
	if dir_err != OK:
		return dir_err
	var packer := ZIPPacker.new()
	var open_err := packer.open(zip_path)
	if open_err != OK:
		return open_err
	for entry in entries:
		var archive_name := str(entry.get("archive_name", ""))
		var source_path := str(entry.get("source_path", ""))
		if archive_name.is_empty() or not FileAccess.file_exists(source_path):
			packer.close()
			return ERR_FILE_NOT_FOUND
		var bytes := FileAccess.get_file_as_bytes(source_path)
		if packer.start_file(archive_name) != OK:
			packer.close()
			return ERR_CANT_CREATE
		if packer.write_file(bytes) != OK or packer.close_file() != OK:
			packer.close()
			return ERR_FILE_CANT_WRITE
	return packer.close()


func _begin_batch_collection(enabled: bool) -> void:
	_end_batch_collection()
	if not enabled:
		return
	_collecting_batch_dir = BATCH_STAGING_DIR
	ShareService._clear_directory(_collecting_batch_dir)
	DirAccess.make_dir_recursive_absolute(_collecting_batch_dir)


func _end_batch_collection() -> void:
	if (
		not _collecting_batch_dir.is_empty()
		and DirAccess.dir_exists_absolute(_collecting_batch_dir)
	):
		ShareService._clear_directory(_collecting_batch_dir)
		DirAccess.remove_absolute(ProjectSettings.globalize_path(_collecting_batch_dir))
	_collecting_batch_dir = ""
	_collected_archive_entries.clear()
	_collected_archive_names.clear()


func _collect_batch_artifact(source_path: String) -> bool:
	var archive_name := unique_archive_name(source_path.get_file(), _collected_archive_names)
	var dest_path := _collecting_batch_dir.path_join(archive_name)
	if DirAccess.copy_absolute(source_path, dest_path) != OK:
		return false
	_collected_archive_entries.append({"archive_name": archive_name, "source_path": dest_path})
	return true


func _finalize_share_batch_zip() -> Dictionary:
	if _collected_archive_entries.is_empty():
		return {"ok": false, "status": "failed", "message": "No batch artifacts collected."}
	var staging_err := ShareService.reset_staging_directory()
	if staging_err != OK:
		return {"ok": false, "status": "failed", "message": "Could not reset Share staging directory."}
	var zip_name := "Phosprite_Export_%d.zip" % int(Time.get_unix_time_from_system())
	var zip_path := ShareService.STAGING_DIRECTORY.path_join(zip_name)
	if pack_files_to_zip(_collected_archive_entries, zip_path) != OK:
		return {"ok": false, "status": "failed", "message": "Could not pack batch export ZIP."}
	if not _is_non_empty_file(zip_path):
		return {"ok": false, "status": "failed", "message": "Batch export ZIP is empty."}
	return await _await_share_outcome(zip_path, tr("Phosprite Export"))


func _is_share_export_platform() -> bool:
	return _force_share_export_platform_for_test or ShareService.is_share_export_platform()


func _await_share_outcome(path: String, title: String) -> Dictionary:
	if _share_outcome_runner.is_valid():
		var injected: Variant = await _share_outcome_runner.call(path, title)
		if injected is Dictionary:
			return injected as Dictionary
		return {"ok": bool(injected), "status": "completed" if bool(injected) else "failed", "message": ""}
	return await ShareService.share_file_with_outcome_and_wait(path, title)


func _supports_single_share_artifact(project: Project) -> bool:
	return Export.is_single_file_format(project) or Export.processed_images.size() == 1


static func _is_non_empty_file(path: String) -> bool:
	var file := FileAccess.open(path, FileAccess.READ)
	if file == null:
		return false
	var length := file.get_length()
	file.close()
	return length > 0


func _acquire_project(path: String) -> Dictionary:
	var normalized := _normalized_path(path)
	for project: Project in Global.projects:
		if _normalized_path(project.save_path) == normalized:
			return {"project": project, "temporary": false}

	var project: Project = OpenSave.open_pxo_file(path, false, false, true)
	if project == null:
		return {"project": null, "temporary": false}
	return {"project": project, "temporary": true}


func _release_preview() -> void:
	_dispose_preview_project(_preview_project, _preview_temporary)
	_preview_project = null
	_preview_temporary = false
	_clear_export_cache()


func _release_project(project: Project, temporary: bool) -> void:
	_dispose_preview_project(project, temporary)


func _dispose_preview_project(project: Project, temporary: bool) -> void:
	if project == null or not temporary:
		return
	var index := Global.projects.find(project)
	if is_instance_valid(Global.tabs) and index >= 0 and index < Global.tabs.get_tab_count():
		Global.tabs.remove_tab(index)
	project.remove()


func _restore_editor_export_ui() -> void:
	if is_instance_valid(Global.top_menu_container) and Global.current_project != null:
		Global.top_menu_container.call("_update_file_menu_buttons", Global.current_project)


func _clear_export_cache() -> void:
	Export.processed_images.clear()
	Export.blended_frames.clear()


func _reset_request() -> void:
	busy = false
	_paths.clear()
	_batch_mode = false
	_preview_project = null
	_preview_temporary = false


func _normalized_path(path: String) -> String:
	if path.is_empty():
		return ""
	return ProjectSettings.globalize_path(path).replace("\\", "/").simplify_path()
