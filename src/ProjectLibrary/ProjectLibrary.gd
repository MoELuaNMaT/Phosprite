class_name ProjectLibrary
extends RefCounted

const StoragePolicy := preload("res://src/PlatformServices/StoragePolicy.gd")
const ProjectIdentityScript := preload("res://src/ProjectLibrary/ProjectIdentity.gd")
const Entry := preload("res://src/ProjectLibrary/ProjectLibraryEntry.gd")
const RecoveryStore := preload("res://src/ProjectLibrary/ProjectRecoveryStore.gd")
const TrashStoreScript := preload("res://src/ProjectLibrary/ProjectTrashStore.gd")

const GALLERY_SCHEMA := 1
const GALLERY_ENTRY := "gallery.json"
const DATA_ENTRY := "data.json"
const PREVIEW_ENTRY := "preview.png"

var projects_directory := StoragePolicy.PROJECTS_DIRECTORY
var trash_store: RefCounted
var last_scan_cache_hits := 0
var last_scan_cache_misses := 0

var _metadata_cache: Dictionary = {}


func _init(directory := StoragePolicy.PROJECTS_DIRECTORY) -> void:
	projects_directory = directory
	trash_store = TrashStoreScript.new(directory)


## Returns the current managed-project library without instantiating target documents.
## Only ZIP metadata, preview.png and filesystem timestamps are read on cache misses;
## unchanged files hit the in-memory (path + modified_time + file_size) index cache.
func scan(include_thumbnails := true) -> Array[ProjectLibraryEntry]:
	last_scan_cache_hits = 0
	last_scan_cache_misses = 0
	if trash_store != null:
		trash_store.purge_expired()
	var entries: Array[ProjectLibraryEntry] = []
	if not DirAccess.dir_exists_absolute(projects_directory):
		_metadata_cache.clear()
		var dir_error := DirAccess.make_dir_recursive_absolute(projects_directory)
		if dir_error != OK:
			return entries

	var seen_keys: Dictionary = {}
	var file_names := DirAccess.get_files_at(projects_directory)
	for file_name in file_names:
		if file_name.get_extension().to_lower() != StoragePolicy.PROJECT_EXTENSION.trim_prefix("."):
			continue
		var full_path := projects_directory.path_join(file_name)
		var cache_key := _normalized_path(full_path)
		seen_keys[cache_key] = true
		entries.append(_read_entry_cached(full_path, include_thumbnails))

	for existing_key in _metadata_cache.keys():
		if not seen_keys.has(existing_key):
			_metadata_cache.erase(existing_key)

	_repair_duplicate_uuids(entries)
	for entry: ProjectLibraryEntry in entries:
		if entry.health_state == ProjectLibraryEntry.HealthState.OK:
			if (
				ProjectIdentityScript.is_valid_uuid(entry.uuid)
				and RecoveryStore.lookup_uuid_for_path(entry.path) != entry.uuid
			):
				RecoveryStore.record_path_uuid(entry.path, entry.uuid)
			entry.has_pending_recovery = RecoveryStore.has_pending_recovery(entry.uuid)
			entry.has_previous_recovery = false
			entry.recovery_source_path = ""
		else:
			entry.has_pending_recovery = false
			var recoverable := RecoveryStore.find_recoverable_snapshot_for_path(
				entry.path, entry.uuid
			)
			if not recoverable.is_empty():
				entry.uuid = str(recoverable.get("uuid", ""))
				entry.recovery_source_path = str(recoverable.get("source_path", ""))
				entry.has_previous_recovery = true
	entries.sort_custom(_sort_newest_first)
	return entries


static func build_gallery_metadata(project_uuid: String, canvas_size: Vector2i) -> Dictionary:
	return {
		"schema": GALLERY_SCHEMA,
		"project_uuid": project_uuid,
		"size_x": canvas_size.x,
		"size_y": canvas_size.y,
	}


func load_thumbnail(entry: ProjectLibraryEntry) -> Image:
	if entry == null or entry.health_state != ProjectLibraryEntry.HealthState.OK:
		return null
	if entry.thumbnail != null:
		return entry.thumbnail
	if is_instance_valid(OpenSave):
		var warm_preview := OpenSave.get_cached_preview_if_fresh(
			entry.path, entry.modified_time, entry.file_size
		)
		if warm_preview != null:
			entry.thumbnail = warm_preview
			return warm_preview
	var reader := ZIPReader.new()
	if reader.open(entry.path) != OK:
		return null
	if not reader.file_exists(PREVIEW_ENTRY):
		reader.close()
		return null
	var image := Image.new()
	var error := image.load_png_from_buffer(reader.read_file(PREVIEW_ENTRY))
	reader.close()
	if error != OK:
		return null
	entry.thumbnail = image
	return image


func rename_project(path: String, requested_name: String) -> Dictionary:
	if not FileAccess.file_exists(path):
		return {"ok": false, "error": ERR_FILE_NOT_FOUND, "path": path, "name": ""}
	var entry := _read_entry(path, false)
	if entry.health_state != ProjectLibraryEntry.HealthState.OK:
		return {"ok": false, "error": ERR_FILE_CORRUPT, "path": path, "name": ""}

	var base_name := requested_name.strip_edges()
	if base_name.get_extension().to_lower() == StoragePolicy.PROJECT_EXTENSION.trim_prefix("."):
		base_name = base_name.get_basename().get_file()
	if base_name.is_empty() or base_name.validate_filename() != base_name:
		return {"ok": false, "error": ERR_INVALID_PARAMETER, "path": path, "name": base_name}

	var target_path := path.get_base_dir().path_join(base_name + StoragePolicy.PROJECT_EXTENSION)
	var normalized_source := _normalized_path(path)
	var normalized_target := _normalized_path(target_path)
	if normalized_target == normalized_source:
		var same_synced := _sync_renamed_export_file_name(path, base_name)
		_invalidate_cache_path(path)
		if not same_synced:
			return {
				"ok": false,
				"error": ERR_FILE_CANT_WRITE,
				"metadata_synced": false,
				"path": path,
				"name": base_name,
			}
		return {"ok": true, "error": OK, "metadata_synced": true, "path": path, "name": base_name}

	var is_case_only_rename := normalized_target.to_lower() == normalized_source.to_lower()
	if not is_case_only_rename:
		if FileAccess.file_exists(target_path):
			return {"ok": false, "error": ERR_ALREADY_EXISTS, "path": path, "name": base_name}
		var error := DirAccess.rename_absolute(path, target_path)
		if error != OK:
			return {"ok": false, "error": error, "path": path, "name": base_name}
	else:
		if _has_distinct_case_conflict(path, target_path, entry):
			return {"ok": false, "error": ERR_ALREADY_EXISTS, "path": path, "name": base_name}
		var temp_rename_path := _next_case_rename_temp_path(path, entry.uuid)
		var step_one := DirAccess.rename_absolute(path, temp_rename_path)
		if step_one != OK:
			return {"ok": false, "error": step_one, "path": path, "name": base_name}
		var step_two := DirAccess.rename_absolute(temp_rename_path, target_path)
		if step_two != OK:
			DirAccess.rename_absolute(temp_rename_path, path)
			return {"ok": false, "error": step_two, "path": path, "name": base_name}

	var metadata_synced := _sync_renamed_export_file_name(target_path, base_name)
	RecoveryStore.move_path_record(path, target_path, entry.uuid)
	_invalidate_cache_path(path)
	_invalidate_cache_path(target_path)
	if is_instance_valid(OpenSave):
		OpenSave.invalidate_cached_preview(path)
		OpenSave.invalidate_cached_preview(target_path)
	if not metadata_synced:
		return {
			"ok": true,
			"error": ERR_FILE_CANT_WRITE,
			"partial": true,
			"metadata_synced": false,
			"path": target_path,
			"name": base_name,
		}
	return {
		"ok": true,
		"error": OK,
		"partial": false,
		"metadata_synced": true,
		"path": target_path,
		"name": base_name,
	}


func duplicate_project(path: String) -> Dictionary:
	if not FileAccess.file_exists(path):
		return {"ok": false, "error": ERR_FILE_NOT_FOUND, "path": "", "uuid": ""}
	var entry := _read_entry(path, false)
	if entry.health_state != ProjectLibraryEntry.HealthState.OK:
		return {"ok": false, "error": ERR_FILE_CORRUPT, "path": "", "uuid": ""}

	var reserved_uuids: Dictionary = {}
	for existing: ProjectLibraryEntry in scan(false):
		if (
			existing.health_state == ProjectLibraryEntry.HealthState.OK
			and not existing.uuid.is_empty()
		):
			reserved_uuids[existing.uuid] = true
	if trash_store != null:
		for trashed_uuid in trash_store.list_reserved_uuids():
			reserved_uuids[trashed_uuid] = true

	var target_path := _next_duplicate_path(path)
	var copy_error := DirAccess.copy_absolute(path, target_path)
	if copy_error != OK:
		return {"ok": false, "error": copy_error, "path": "", "uuid": ""}

	var project_uuid := _unique_uuid(reserved_uuids)
	if project_uuid.is_empty():
		_remove_if_present(target_path)
		return {"ok": false, "error": ERR_CANT_CREATE, "path": "", "uuid": ""}
	if not _rewrite_project_identity(target_path, project_uuid, entry.canvas_size):
		_remove_if_present(target_path)
		return {"ok": false, "error": ERR_FILE_CORRUPT, "path": "", "uuid": ""}
	RecoveryStore.record_path_uuid(target_path, project_uuid)
	_invalidate_cache_path(target_path)
	return {"ok": true, "error": OK, "path": target_path, "uuid": project_uuid}


func delete_project(path: String, project_uuid := "") -> Error:
	if not FileAccess.file_exists(path):
		return ERR_FILE_NOT_FOUND
	var error := DirAccess.remove_absolute(path)
	if error != OK:
		return error
	_invalidate_cache_path(path)
	if is_instance_valid(OpenSave):
		OpenSave.invalidate_cached_preview(path)
	RecoveryStore.forget_path_record(path, project_uuid)
	if ProjectIdentityScript.is_valid_uuid(project_uuid):
		RecoveryStore.remove_staging(project_uuid)
		RecoveryStore.discard(project_uuid, true)
	return OK


func move_project_to_trash(
	path: String, project_uuid := "", canvas_size := Vector2i.ZERO
) -> Dictionary:
	if trash_store == null:
		trash_store = TrashStoreScript.new(projects_directory)
	var result: Dictionary = trash_store.move_to_trash(path, project_uuid, canvas_size)
	if bool(result.get("ok", false)):
		_invalidate_cache_path(path)
		if is_instance_valid(OpenSave):
			OpenSave.invalidate_cached_preview(path)
	return result


func restore_trashed_project(trash_id: String) -> Dictionary:
	if trash_store == null:
		trash_store = TrashStoreScript.new(projects_directory)
	var result: Dictionary = trash_store.restore_item(trash_id)
	if bool(result.get("ok", false)):
		var restored_path := str(result.get("path", ""))
		_invalidate_cache_path(restored_path)
		if is_instance_valid(OpenSave):
			OpenSave.invalidate_cached_preview(restored_path)
	return result


func permanently_delete_trashed(trash_id: String) -> Error:
	if trash_store == null:
		trash_store = TrashStoreScript.new(projects_directory)
	return trash_store.permanently_delete(trash_id)


func empty_trash() -> int:
	if trash_store == null:
		trash_store = TrashStoreScript.new(projects_directory)
	return trash_store.empty_trash()


func empty_trash_detailed() -> Dictionary:
	if trash_store == null:
		trash_store = TrashStoreScript.new(projects_directory)
	return trash_store.empty_trash_detailed()


func list_trashed_projects() -> Array[Dictionary]:
	if trash_store == null:
		trash_store = TrashStoreScript.new(projects_directory)
	return trash_store.list_items()


func get_trash_count() -> int:
	if trash_store == null:
		trash_store = TrashStoreScript.new(projects_directory)
	return trash_store.count()


func _read_entry_cached(path: String, include_thumbnail := true) -> ProjectLibraryEntry:
	var cache_key := _normalized_path(path)
	var modified_time := FileAccess.get_modified_time(path)
	var file_size := _get_file_size(path)
	if _metadata_cache.has(cache_key):
		var cached := _metadata_cache[cache_key] as Dictionary
		if (
			int(cached.get("modified_time", -1)) == modified_time
			and int(cached.get("file_size", -2)) == file_size
		):
			last_scan_cache_hits += 1
			var cached_entry := Entry.new(path)
			cached_entry.modified_time = modified_time
			cached_entry.file_size = file_size
			cached_entry.health_state = (
				int(cached.get("health_state", Entry.HealthState.CORRUPTED))
				as ProjectLibraryEntry.HealthState
			)
			cached_entry.uuid = str(cached.get("uuid", ""))
			cached_entry.canvas_size = cached.get("canvas_size", Vector2i.ZERO) as Vector2i
			if (
				include_thumbnail
				and cached_entry.health_state == ProjectLibraryEntry.HealthState.OK
			):
				load_thumbnail(cached_entry)
			return cached_entry

	last_scan_cache_misses += 1
	var entry := _read_entry(path, include_thumbnail, file_size)
	_store_cache_entry(path, entry, file_size)
	return entry


func _store_cache_entry(path: String, entry: ProjectLibraryEntry, precomputed_size := -2) -> void:
	var file_size := precomputed_size if precomputed_size >= -1 else _get_file_size(path)
	_metadata_cache[_normalized_path(path)] = {
		"modified_time": entry.modified_time,
		"file_size": file_size,
		"health_state": entry.health_state,
		"uuid": entry.uuid,
		"canvas_size": entry.canvas_size,
	}


func _invalidate_cache_path(path: String) -> void:
	if path.is_empty():
		return
	_metadata_cache.erase(_normalized_path(path))


func _get_file_size(path: String) -> int:
	var file := FileAccess.open(path, FileAccess.READ)
	if file == null:
		return -1
	var length := file.get_length()
	file.close()
	return length


func _has_distinct_case_conflict(
	source_path: String, target_path: String, source_entry: ProjectLibraryEntry
) -> bool:
	if not FileAccess.file_exists(target_path):
		return false
	var source_file := source_path.get_file()
	var target_file := target_path.get_file()
	if source_file != target_file:
		var siblings := DirAccess.get_files_at(source_path.get_base_dir())
		if siblings.has(source_file) and siblings.has(target_file):
			return true
	var target_entry := _read_entry(target_path, false)
	if target_entry.health_state != ProjectLibraryEntry.HealthState.OK:
		return true
	return source_entry.uuid.is_empty() or target_entry.uuid != source_entry.uuid


func _next_case_rename_temp_path(path: String, project_uuid: String) -> String:
	var directory := path.get_base_dir()
	var token := project_uuid if not project_uuid.is_empty() else str(Time.get_ticks_usec())
	var suffix := 0
	var candidate := directory.path_join(
		".phosprite_case_rename_%s%s" % [token, StoragePolicy.PROJECT_EXTENSION]
	)
	while FileAccess.file_exists(candidate):
		suffix += 1
		candidate = directory.path_join(
			".phosprite_case_rename_%s_%d%s" % [token, suffix, StoragePolicy.PROJECT_EXTENSION]
		)
	return candidate


func _sync_renamed_export_file_name(path: String, new_name: String) -> bool:
	var source_is_full_snapshot := RecoveryStore.validate_snapshot(path)
	var reader := ZIPReader.new()
	if reader.open(path) != OK or not reader.file_exists(DATA_ENTRY):
		return false
	var data_value: Variant = _parse_json(reader.read_file(DATA_ENTRY))
	if not data_value is Dictionary:
		reader.close()
		return false
	var data := data_value as Dictionary
	var expected_uuid := str(data.get("project_uuid", ""))
	var current_export_name := str(data.get("export_file_name", ""))
	var profile_needs_update := false
	if data.get("export_profile") is Dictionary:
		var export_profile := data["export_profile"] as Dictionary
		if str(export_profile.get("file_name", "")) != new_name:
			export_profile["file_name"] = new_name
			profile_needs_update = true
	if current_export_name == new_name and not profile_needs_update:
		reader.close()
		return true
	data["export_file_name"] = new_name

	var temp_path := path + ".p3_rename_meta_tmp"
	_remove_if_present(temp_path)
	var packer := ZIPPacker.new()
	if packer.open(temp_path) != OK:
		reader.close()
		return false

	var write_ok := true
	for file_path in reader.get_files():
		if file_path.ends_with("/"):
			continue
		var bytes := reader.read_file(file_path)
		if file_path == DATA_ENTRY:
			bytes = JSON.stringify(data).to_utf8_buffer()
		packer.compression_level = reader.get_compression_level(file_path)
		if packer.start_file(file_path) != OK:
			write_ok = false
			break
		if packer.write_file(bytes) != OK or packer.close_file() != OK:
			write_ok = false
			break

	if _close_zip_packer(packer) != OK:
		write_ok = false
	reader.close()
	if (
		not write_ok
		or not _verify_rewritten_archive(
			temp_path, expected_uuid, new_name, source_is_full_snapshot
		)
	):
		_remove_if_present(temp_path)
		return false
	if DirAccess.rename_absolute(temp_path, path) != OK:
		_remove_if_present(temp_path)
		return false
	return true


func _read_entry(
	path: String, include_thumbnail := true, precomputed_size := -2
) -> ProjectLibraryEntry:
	var entry := Entry.new(path)
	entry.modified_time = FileAccess.get_modified_time(path)
	entry.file_size = precomputed_size if precomputed_size >= -1 else _get_file_size(path)

	var reader := ZIPReader.new()
	if reader.open(path) != OK:
		entry.health_state = ProjectLibraryEntry.HealthState.CORRUPTED
		return entry
	if not reader.file_exists(DATA_ENTRY):
		reader.close()
		entry.health_state = ProjectLibraryEntry.HealthState.CORRUPTED
		return entry

	var metadata := _read_gallery_metadata(reader)
	if metadata.is_empty():
		metadata = _read_legacy_metadata(reader)
	if metadata.is_empty():
		reader.close()
		entry.health_state = ProjectLibraryEntry.HealthState.CORRUPTED
		return entry

	entry.uuid = metadata["project_uuid"]
	entry.canvas_size = Vector2i(metadata["size_x"], metadata["size_y"])
	if include_thumbnail and reader.file_exists(PREVIEW_ENTRY):
		var image := Image.new()
		if image.load_png_from_buffer(reader.read_file(PREVIEW_ENTRY)) == OK:
			entry.thumbnail = image
	reader.close()
	return entry


func _read_gallery_metadata(reader: ZIPReader) -> Dictionary:
	if not reader.file_exists(GALLERY_ENTRY):
		return {}
	var value: Variant = _parse_json(reader.read_file(GALLERY_ENTRY))
	if not value is Dictionary:
		return {}
	var gallery := value as Dictionary
	if int(gallery.get("schema", 0)) != GALLERY_SCHEMA:
		return {}
	var project_uuid := str(gallery.get("project_uuid", ""))
	if not ProjectIdentityScript.is_valid_uuid(project_uuid):
		return {}
	var size_x := int(gallery.get("size_x", 0))
	var size_y := int(gallery.get("size_y", 0))
	if size_x <= 0 or size_y <= 0:
		return {}
	return build_gallery_metadata(project_uuid, Vector2i(size_x, size_y))


func _read_legacy_metadata(reader: ZIPReader) -> Dictionary:
	var value: Variant = _parse_json(reader.read_file(DATA_ENTRY))
	if not value is Dictionary:
		return {}
	var data := value as Dictionary
	var size_x := int(data.get("size_x", 0))
	var size_y := int(data.get("size_y", 0))
	if size_x <= 0 or size_y <= 0:
		return {}
	var project_uuid := str(data.get("project_uuid", ""))
	if not ProjectIdentityScript.is_valid_uuid(project_uuid):
		project_uuid = ProjectIdentityScript.generate_uuid()
	if project_uuid.is_empty():
		return {}
	return build_gallery_metadata(project_uuid, Vector2i(size_x, size_y))


func _repair_duplicate_uuids(entries: Array[ProjectLibraryEntry]) -> void:
	var groups: Dictionary = {}
	for entry in entries:
		if entry.health_state != ProjectLibraryEntry.HealthState.OK or entry.uuid.is_empty():
			continue
		if not groups.has(entry.uuid):
			groups[entry.uuid] = []
		(groups[entry.uuid] as Array).append(entry)

	var reserved_uuids: Dictionary = {}
	for uuid in groups:
		reserved_uuids[uuid] = true
	if trash_store != null:
		for trashed_uuid in trash_store.list_reserved_uuids():
			reserved_uuids[trashed_uuid] = true
	for uuid in groups:
		var duplicates := groups[uuid] as Array
		if duplicates.size() < 2:
			continue
		duplicates.sort_custom(
			func(a: ProjectLibraryEntry, b: ProjectLibraryEntry):
				return _normalized_path(a.path) < _normalized_path(b.path)
		)
		for index in range(1, duplicates.size()):
			var entry := duplicates[index] as ProjectLibraryEntry
			var replacement_uuid := _unique_uuid(reserved_uuids)
			if replacement_uuid.is_empty():
				entry.health_state = ProjectLibraryEntry.HealthState.CORRUPTED
				entry.uuid = ""
				_invalidate_cache_path(entry.path)
				continue
			if not _rewrite_project_identity(entry.path, replacement_uuid, entry.canvas_size):
				entry.health_state = ProjectLibraryEntry.HealthState.CORRUPTED
				entry.uuid = ""
				_invalidate_cache_path(entry.path)
				continue
			entry.uuid = replacement_uuid
			entry.modified_time = FileAccess.get_modified_time(entry.path)
			entry.file_size = _get_file_size(entry.path)
			_store_cache_entry(entry.path, entry, entry.file_size)
			RecoveryStore.record_path_uuid(entry.path, replacement_uuid)
			reserved_uuids[replacement_uuid] = true


func _rewrite_project_identity(path: String, project_uuid: String, canvas_size: Vector2i) -> bool:
	var source_is_full_snapshot := RecoveryStore.validate_snapshot(path)
	var reader := ZIPReader.new()
	if reader.open(path) != OK or not reader.file_exists(DATA_ENTRY):
		return false
	var data_value: Variant = _parse_json(reader.read_file(DATA_ENTRY))
	if not data_value is Dictionary:
		reader.close()
		return false
	var data := data_value as Dictionary
	data["project_uuid"] = project_uuid

	var temp_path := path + ".p3_uuid_tmp"
	_remove_if_present(temp_path)

	var packer := ZIPPacker.new()
	if packer.open(temp_path) != OK:
		reader.close()
		return false

	var write_ok := true
	for file_path in reader.get_files():
		if file_path.ends_with("/") or file_path == GALLERY_ENTRY:
			continue
		var bytes := reader.read_file(file_path)
		if file_path == DATA_ENTRY:
			bytes = JSON.stringify(data).to_utf8_buffer()
		packer.compression_level = reader.get_compression_level(file_path)
		if packer.start_file(file_path) != OK:
			write_ok = false
			break
		if packer.write_file(bytes) != OK or packer.close_file() != OK:
			write_ok = false
			break

	if write_ok:
		var gallery_bytes := (
			JSON.stringify(build_gallery_metadata(project_uuid, canvas_size)).to_utf8_buffer()
		)
		packer.compression_level = ZIPPacker.COMPRESSION_DEFAULT
		if packer.start_file(GALLERY_ENTRY) != OK:
			write_ok = false
		elif packer.write_file(gallery_bytes) != OK or packer.close_file() != OK:
			write_ok = false

	if _close_zip_packer(packer) != OK:
		write_ok = false
	reader.close()
	if (
		not write_ok
		or not _verify_rewritten_archive(
			temp_path, project_uuid, "", source_is_full_snapshot
		)
	):
		_remove_if_present(temp_path)
		return false

	if DirAccess.rename_absolute(temp_path, path) != OK:
		_remove_if_present(temp_path)
		return false
	return true


func _close_zip_packer(packer: ZIPPacker) -> Error:
	return packer.close()


func _verify_rewritten_archive(
	temp_path: String,
	expected_uuid := "",
	expected_export_name := "",
	require_full_snapshot := false
) -> bool:
	if temp_path.is_empty() or not FileAccess.file_exists(temp_path):
		return false
	var reader := ZIPReader.new()
	if reader.open(temp_path) != OK:
		return false
	if not reader.file_exists(DATA_ENTRY):
		reader.close()
		return false
	var data_value: Variant = _parse_json(reader.read_file(DATA_ENTRY))
	if not data_value is Dictionary:
		reader.close()
		return false
	var data := data_value as Dictionary
	if not expected_uuid.is_empty():
		if str(data.get("project_uuid", "")) != expected_uuid:
			reader.close()
			return false
		var gallery_meta := _read_gallery_metadata(reader)
		if gallery_meta.is_empty() or str(gallery_meta.get("project_uuid", "")) != expected_uuid:
			reader.close()
			return false
	if not expected_export_name.is_empty():
		if str(data.get("export_file_name", "")) != expected_export_name:
			reader.close()
			return false
	reader.close()
	if require_full_snapshot and not RecoveryStore.validate_snapshot(temp_path, expected_uuid):
		return false
	return true


func _next_duplicate_path(path: String) -> String:
	var directory := path.get_base_dir()
	var base_name := path.get_file().get_basename()
	if (
		StoragePolicy.is_generated_untitled_name(base_name)
		or StoragePolicy.is_untitled_placeholder_name(base_name)
	):
		return str(StoragePolicy.allocate_untitled_project_target(directory)["path"])
	var suffix := 1
	var candidate := directory.path_join(
		"%s_%d%s" % [base_name, suffix, StoragePolicy.PROJECT_EXTENSION]
	)
	while FileAccess.file_exists(candidate):
		suffix += 1
		candidate = directory.path_join(
			"%s_%d%s" % [base_name, suffix, StoragePolicy.PROJECT_EXTENSION]
		)
	return candidate


func _unique_uuid(reserved_uuids: Dictionary) -> String:
	for _attempt in 16:
		var project_uuid := ProjectIdentityScript.generate_uuid()
		if not project_uuid.is_empty() and not reserved_uuids.has(project_uuid):
			return project_uuid
	return ""


func _parse_json(bytes: PackedByteArray) -> Variant:
	var parser := JSON.new()
	if parser.parse(bytes.get_string_from_utf8()) != OK:
		return null
	return parser.data


func _sort_newest_first(a: ProjectLibraryEntry, b: ProjectLibraryEntry) -> bool:
	if a.modified_time != b.modified_time:
		return a.modified_time > b.modified_time
	return _normalized_path(a.path) < _normalized_path(b.path)


func _normalized_path(path: String) -> String:
	return ProjectSettings.globalize_path(path).replace("\\", "/").simplify_path()


func _remove_if_present(path: String) -> void:
	if FileAccess.file_exists(path):
		DirAccess.remove_absolute(path)
