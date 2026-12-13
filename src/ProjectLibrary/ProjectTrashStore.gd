class_name ProjectTrashStore
extends RefCounted

## 托管作品 30 天“最近删除”回收箱存储层。
##
## 将删除的作品从正式库移入 `<projects_dir>/.trash/` 并记录 `index.json` 元数据，
## 支持 5 秒撤销、30 天内按原名（冲突时自动加 `_restored` 后缀）恢复、过期自动彻底清理，
## 以及在用户确认后手动永久删除或清空。

const StoragePolicy := preload("res://src/PlatformServices/StoragePolicy.gd")
const ProjectIdentityScript := preload("res://src/ProjectLibrary/ProjectIdentity.gd")
const RecoveryStore := preload("res://src/ProjectLibrary/ProjectRecoveryStore.gd")

const TRASH_DIR_NAME := ".trash"
const INDEX_FILE_NAME := "index.json"
const RETENTION_DAYS := 30
const RETENTION_SECONDS := 30 * 86400

static var _sequence := 0

var projects_directory := StoragePolicy.PROJECTS_DIRECTORY
var trash_directory := StoragePolicy.PROJECTS_DIRECTORY.path_join(TRASH_DIR_NAME)
var _remove_file_override: Callable
var _write_index_override: Callable


func _init(directory := StoragePolicy.PROJECTS_DIRECTORY) -> void:
	projects_directory = directory
	trash_directory = directory.path_join(TRASH_DIR_NAME)


func move_to_trash(
	path: String, project_uuid := "", canvas_size := Vector2i.ZERO, now_unix := -1
) -> Dictionary:
	if not FileAccess.file_exists(path):
		return {"ok": false, "error": ERR_FILE_NOT_FOUND, "item": {}}
	var dir_err := DirAccess.make_dir_recursive_absolute(trash_directory)
	if dir_err != OK:
		return {"ok": false, "error": dir_err, "item": {}}

	var timestamp := _resolve_now(now_unix)
	var trash_id := _allocate_trash_id(timestamp)
	var trash_path := trash_directory.path_join(trash_id + StoragePolicy.PROJECT_EXTENSION)
	var move_err := _move_file(path, trash_path)
	if move_err != OK:
		return {"ok": false, "error": move_err, "item": {}}

	if ProjectIdentityScript.is_valid_uuid(project_uuid):
		RecoveryStore.remove_staging(project_uuid)

	var item := {
		"trash_id": trash_id,
		"original_name": path.get_file().get_basename(),
		"original_path": path,
		"trash_path": trash_path,
		"project_uuid": project_uuid,
		"canvas_size": [canvas_size.x, canvas_size.y],
		"deleted_at": timestamp,
	}
	var items := _read_index()
	items.append(item)
	var write_err := _write_index(items)
	if write_err != OK:
		_move_file(trash_path, path)
		return {"ok": false, "error": write_err, "item": {}}

	return {"ok": true, "error": OK, "item": item.duplicate(true)}


func purge_expired(now_unix := -1) -> int:
	if not FileAccess.file_exists(_index_path()):
		return 0
	var now := _resolve_now(now_unix)
	var items := _read_index()
	var kept: Array[Dictionary] = []
	var candidates: Array[Dictionary] = []
	var candidate_expired: Array[bool] = []
	var purged := 0
	var dirty := false
	for item in items:
		var deleted_at := int(item.get("deleted_at", 0))
		var trash_path := str(item.get("trash_path", ""))
		var expired := (now - deleted_at) >= RETENTION_SECONDS
		var missing := trash_path.is_empty() or not FileAccess.file_exists(trash_path)
		if expired or missing:
			candidates.append(item)
			candidate_expired.append(expired)
		else:
			kept.append(item)
	for idx in candidates.size():
		var remaining: Array[Dictionary] = kept.duplicate()
		remaining.append_array(candidates.slice(idx + 1))
		if _purge_entry_files(candidates[idx], remaining):
			dirty = true
			if candidate_expired[idx]:
				purged += 1
		else:
			kept.append(candidates[idx])
	if dirty:
		if _save_index(kept) != OK:
			return 0
	return purged


func list_reserved_uuids() -> Dictionary:
	var reserved: Dictionary = {}
	for item in _read_index():
		var project_uuid := str(item.get("project_uuid", ""))
		if ProjectIdentityScript.is_valid_uuid(project_uuid):
			reserved[project_uuid] = true
	return reserved


func list_items(now_unix := -1) -> Array[Dictionary]:
	purge_expired(now_unix)
	var now := _resolve_now(now_unix)
	var items := _read_index()
	items.sort_custom(
		func(a: Dictionary, b: Dictionary) -> bool:
			return int(a.get("deleted_at", 0)) > int(b.get("deleted_at", 0))
	)
	var result: Array[Dictionary] = []
	for item in items:
		var copy := item.duplicate(true)
		var elapsed := maxi(0, now - int(item.get("deleted_at", 0)))
		var remaining := maxi(0, RETENTION_SECONDS - elapsed)
		copy["days_left"] = maxi(1, int(ceil(float(remaining) / 86400.0)))
		result.append(copy)
	return result


func count(now_unix := -1) -> int:
	purge_expired(now_unix)
	return _read_index().size()


func restore_item(trash_id: String) -> Dictionary:
	if trash_id.is_empty():
		return {"ok": false, "error": ERR_INVALID_PARAMETER, "path": "", "name": ""}
	var items := _read_index()
	var target_idx := -1
	for idx in items.size():
		if str(items[idx].get("trash_id", "")) == trash_id:
			target_idx = idx
			break
	if target_idx < 0:
		return {"ok": false, "error": ERR_FILE_NOT_FOUND, "path": "", "name": ""}

	var item := items[target_idx]
	var trash_path := str(item.get("trash_path", ""))
	if trash_path.is_empty() or not FileAccess.file_exists(trash_path):
		items.remove_at(target_idx)
		_write_index(items)
		return {"ok": false, "error": ERR_FILE_NOT_FOUND, "path": "", "name": ""}

	var dir_err := DirAccess.make_dir_recursive_absolute(projects_directory)
	if dir_err != OK:
		return {"ok": false, "error": dir_err, "path": "", "name": ""}

	var base_name := str(item.get("original_name", "")).strip_edges()
	if base_name.is_empty():
		base_name = "restored_project"
	var target_path := _next_restore_target(base_name)
	var move_err := _move_file(trash_path, target_path)
	if move_err != OK:
		return {"ok": false, "error": move_err, "path": "", "name": ""}

	items.remove_at(target_idx)
	_write_index(items)
	return {
		"ok": true,
		"error": OK,
		"path": target_path,
		"name": target_path.get_file().get_basename(),
	}


func permanently_delete(trash_id: String) -> Error:
	if trash_id.is_empty():
		return ERR_INVALID_PARAMETER
	var items := _read_index()
	var target_idx := -1
	for idx in items.size():
		if str(items[idx].get("trash_id", "")) == trash_id:
			target_idx = idx
			break
	if target_idx < 0:
		return ERR_FILE_NOT_FOUND

	var target := items[target_idx]
	var remaining := items.duplicate()
	remaining.remove_at(target_idx)
	if not _purge_entry_files(target, remaining):
		return ERR_FILE_CANT_WRITE
	return _save_index(remaining)


func empty_trash() -> int:
	var result := empty_trash_detailed()
	if int(result.get("index_error", OK)) != OK:
		return 0
	return int(result.get("removed", 0))


func empty_trash_detailed() -> Dictionary:
	var items := _read_index()
	var removed := 0
	var failed := 0
	var kept_items: Array[Dictionary] = []
	for idx in items.size():
		var item := items[idx]
		var remaining: Array[Dictionary] = []
		remaining.append_array(kept_items)
		remaining.append_array(items.slice(idx + 1))
		if _purge_entry_files(item, remaining):
			removed += 1
		else:
			failed += 1
			kept_items.append(item)
	var index_err := _save_index(kept_items)
	return {
		"ok": index_err == OK and failed == 0,
		"removed": removed,
		"failed": failed,
		"index_error": index_err,
		"remaining": kept_items.size() if index_err == OK else _read_index().size(),
	}


func _purge_entry_files(item: Dictionary, remaining_items: Array[Dictionary] = []) -> bool:
	var trash_path := str(item.get("trash_path", ""))
	if not trash_path.is_empty() and FileAccess.file_exists(trash_path):
		var rm_err := _remove_file(trash_path)
		if rm_err != OK and FileAccess.file_exists(trash_path):
			return false
	var project_uuid := str(item.get("project_uuid", ""))
	if not ProjectIdentityScript.is_valid_uuid(project_uuid):
		return true
	for other in remaining_items:
		if str(other.get("project_uuid", "")) == project_uuid:
			return true
	if _is_uuid_in_use_by_active_projects(project_uuid):
		return true
	RecoveryStore.remove_staging(project_uuid)
	RecoveryStore.discard(project_uuid, true)
	RecoveryStore.forget_path_record(str(item.get("original_path", "")), project_uuid)
	return true


func _remove_file(path: String) -> Error:
	if _remove_file_override.is_valid():
		return int(_remove_file_override.call(path)) as Error
	return DirAccess.remove_absolute(path)


func _save_index(items: Array[Dictionary]) -> Error:
	if _write_index_override.is_valid():
		return int(_write_index_override.call(items)) as Error
	return _write_index(items)


func _is_uuid_in_use_by_active_projects(project_uuid: String) -> bool:
	for project: Project in Global.projects:
		if (
			project != null
			and not project.save_path.is_empty()
			and project.project_uuid == project_uuid
		):
			return true
	if not DirAccess.dir_exists_absolute(projects_directory):
		return false
	var ext := StoragePolicy.PROJECT_EXTENSION.trim_prefix(".")
	for file_name in DirAccess.get_files_at(projects_directory):
		if file_name.get_extension().to_lower() != ext:
			continue
		var full_path := projects_directory.path_join(file_name)
		if _read_project_uuid_from_archive(full_path) == project_uuid:
			return true
	return false


func _read_project_uuid_from_archive(path: String) -> String:
	var reader := ZIPReader.new()
	if reader.open(path) != OK:
		return ""
	var uuid := ""
	for entry_name in ["gallery.json", "data.json"]:
		if not reader.file_exists(entry_name):
			continue
		var parsed: Variant = JSON.parse_string(reader.read_file(entry_name).get_string_from_utf8())
		if parsed is Dictionary:
			var candidate := str((parsed as Dictionary).get("project_uuid", ""))
			if ProjectIdentityScript.is_valid_uuid(candidate):
				uuid = candidate
				break
	reader.close()
	return uuid


func _next_restore_target(base_name: String) -> String:
	var candidate := projects_directory.path_join(base_name + StoragePolicy.PROJECT_EXTENSION)
	if not FileAccess.file_exists(candidate):
		return candidate
	var restored_base := "%s_restored" % base_name
	candidate = projects_directory.path_join(restored_base + StoragePolicy.PROJECT_EXTENSION)
	var suffix := 2
	while FileAccess.file_exists(candidate):
		candidate = projects_directory.path_join(
			"%s_%d%s" % [restored_base, suffix, StoragePolicy.PROJECT_EXTENSION]
		)
		suffix += 1
	return candidate


func _allocate_trash_id(timestamp: int) -> String:
	_sequence += 1
	var candidate := "%d_%d" % [timestamp, _sequence]
	while FileAccess.file_exists(
		trash_directory.path_join(candidate + StoragePolicy.PROJECT_EXTENSION)
	):
		_sequence += 1
		candidate = "%d_%d" % [timestamp, _sequence]
	return candidate


func _move_file(source_path: String, dest_path: String) -> Error:
	var err := DirAccess.rename_absolute(source_path, dest_path)
	if err == OK:
		return OK
	var copy_err := DirAccess.copy_absolute(source_path, dest_path)
	if copy_err != OK:
		return copy_err
	var remove_err := DirAccess.remove_absolute(source_path)
	if remove_err != OK:
		if FileAccess.file_exists(dest_path):
			DirAccess.remove_absolute(dest_path)
		return remove_err
	return OK


func _index_path() -> String:
	return trash_directory.path_join(INDEX_FILE_NAME)


func _read_index() -> Array[Dictionary]:
	var path := _index_path()
	if not FileAccess.file_exists(path):
		return []
	var text := FileAccess.get_file_as_string(path)
	if text.is_empty():
		return []
	var parsed: Variant = JSON.parse_string(text)
	if parsed is not Array:
		return []
	var items: Array[Dictionary] = []
	for raw: Variant in parsed:
		if raw is Dictionary:
			items.append(raw as Dictionary)
	return items


func _write_index(items: Array[Dictionary]) -> Error:
	var dir_err := DirAccess.make_dir_recursive_absolute(trash_directory)
	if dir_err != OK:
		return dir_err
	var path := _index_path()
	var temp_path := path + ".tmp"
	var file := FileAccess.open(temp_path, FileAccess.WRITE)
	if file == null:
		return FileAccess.get_open_error()
	file.store_string(JSON.stringify(items))
	file.close()
	var rename_err := DirAccess.rename_absolute(temp_path, path)
	if rename_err != OK:
		if FileAccess.file_exists(temp_path):
			DirAccess.remove_absolute(temp_path)
		return rename_err
	return OK


func _resolve_now(now_unix: int) -> int:
	if now_unix >= 0:
		return now_unix
	return int(Time.get_unix_time_from_system())
