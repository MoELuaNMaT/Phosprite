extends RefCounted

## iOS share-export policy and bridge.
##
## Phosprite keeps Pixelorama's exporter as the source of truth for rendering and
## encoding. On iOS the finished artifact is written into a short-lived directory
## under user:// and copied into a per-share active slot before handing off to
## PhospriteNativeDocuments.share_file() (preserving raw file URL, filename, and
## animated GIF/APNG/WebP frames via UIActivityViewController without letting a
## second export wipe an in-flight share extension file), falling back to
## godot-share v6.0 with an octet-stream payload.

const NATIVE_DOCUMENTS_SINGLETON_NAME := "PhospriteNativeDocuments"
const PLUGIN_SINGLETON_NAME := "SharePlugin"
const STAGING_DIRECTORY := "user://.share_export"
const ACTIVE_SHARE_DIRECTORY := "user://.share_export_active"
const SETTLED_SHARE_RETENTION_MSEC := 60000
const MAX_RETAINED_SETTLED_SHARES := 2

static var _share_slot_counter := 0
static var _active_share_records: Array[Dictionary] = []
static var _active_gates: Array = []
static var last_active_share_path := ""


class ShareCompletionGate:
	extends RefCounted

	signal finished(success: bool)

	var plugin: Object
	var _settled: bool = false
	var _result: bool = false
	var _status: String = "failed"
	var _message: String = ""

	func bind(target: Object) -> void:
		plugin = target
		plugin.connect(&"share_completed", _on_completed)
		plugin.connect(&"share_canceled", _on_canceled)
		plugin.connect(&"share_failed", _on_failed)

	func is_settled() -> bool:
		return _settled

	func result() -> bool:
		return _result

	func status() -> String:
		return _status

	func message() -> String:
		return _message

	func outcome() -> Dictionary:
		return {"ok": _result, "status": _status, "message": _message}

	func cancel() -> void:
		_finish(false, "canceled")

	func _on_completed(_activity_type: String = "") -> void:
		_finish(true, "completed")

	func _on_canceled() -> void:
		_finish(false, "canceled")

	func _on_failed(err_message: String = "") -> void:
		_finish(false, "failed", err_message)

	func _finish(success: bool, final_status := "", err_message := "") -> void:
		if _settled:
			return
		_settled = true
		_result = success
		_status = final_status if not final_status.is_empty() else ("completed" if success else "failed")
		_message = err_message
		_disconnect_all()
		finished.emit(success)

	func _disconnect_all() -> void:
		if plugin == null:
			return
		if plugin.is_connected(&"share_completed", _on_completed):
			plugin.disconnect(&"share_completed", _on_completed)
		if plugin.is_connected(&"share_canceled", _on_canceled):
			plugin.disconnect(&"share_canceled", _on_canceled)
		if plugin.is_connected(&"share_failed", _on_failed):
			plugin.disconnect(&"share_failed", _on_failed)


static func is_share_export_platform() -> bool:
	return OS.get_name() == "iOS"


## Removes artifacts from the previous staging build and leaves a clean staging folder,
## while preserving any in-flight or recently settled share copies in ACTIVE_SHARE_DIRECTORY.
static func reset_staging_directory() -> Error:
	prune_settled_share_artifacts()
	var err := _clear_directory(STAGING_DIRECTORY)
	if err != OK:
		return err
	if DirAccess.dir_exists_absolute(STAGING_DIRECTORY):
		return OK
	return DirAccess.make_dir_recursive_absolute(STAGING_DIRECTORY)


## Returns every staged file whose extension matches [param extension].
## Tag-based exports can create subdirectories, so discovery is recursive.
static func find_staged_files(extension: String) -> PackedStringArray:
	var normalized := extension.to_lower()
	if normalized.begins_with("."):
		normalized = normalized.trim_prefix(".")
	var files := PackedStringArray()
	_collect_files(STAGING_DIRECTORY, normalized, files)
	return files


## Opens the native iOS share sheet for one already-written artifact.
## The bridge consumes a physical sandbox path, not Godot's user:// URI.
static func share_file(
	path: String, title := "Phosprite Export", subject := "", content := ""
) -> bool:
	var plugin := _share_plugin_for_path(path)
	if plugin == null:
		return false
	var record := _stage_active_share_copy(path)
	if record.is_empty():
		return false
	var share_path := str(record["file_path"])
	var gate: ShareCompletionGate = null
	if _plugin_has_completion_signals(plugin):
		gate = ShareCompletionGate.new()
		gate.bind(plugin)
		_active_gates.append(gate)
		gate.finished.connect(
			func(_ok: bool) -> void:
				_mark_share_record_settled(record)
				_active_gates.erase(gate)
		)
	var started := _call_share(plugin, share_path, title, subject, content)
	if not started:
		if gate != null:
			gate.cancel()
			_active_gates.erase(gate)
		_discard_share_record(record)
		return false
	if gate == null:
		# Plugin has no completion callback; keep the copy protected for the grace window.
		_mark_share_record_settled(record)
	return true


static func share_file_and_wait(
	path: String, title := "Phosprite Export", subject := "", content := ""
) -> bool:
	var plugin := _share_plugin_for_path(path)
	if plugin == null:
		return false
	return await share_file_with_plugin_and_wait(plugin, path, title, subject, content)


static func share_file_with_plugin_and_wait(
	plugin: Object, path: String, title := "Phosprite Export", subject := "", content := ""
) -> bool:
	var outcome := await share_file_with_plugin_outcome_and_wait(
		plugin, path, title, subject, content, false
	)
	return bool(outcome.get("ok", false))


static func share_file_with_outcome_and_wait(
	path: String, title := "Phosprite Export", subject := "", content := ""
) -> Dictionary:
	var plugin := _share_plugin_for_path(path)
	if plugin == null:
		return {"ok": false, "status": "failed", "message": "Share plugin unavailable."}
	return await share_file_with_plugin_outcome_and_wait(
		plugin, path, title, subject, content, true
	)


static func share_file_with_plugin_outcome_and_wait(
	plugin: Object,
	path: String,
	title := "Phosprite Export",
	subject := "",
	content := "",
	allow_legacy_fallback := true
) -> Dictionary:
	if plugin == null:
		return {"ok": false, "status": "failed", "message": "Share plugin unavailable."}
	var share_path := path
	var record: Dictionary = {}
	if FileAccess.file_exists(path):
		record = _stage_active_share_copy(path)
		if record.is_empty():
			return {"ok": false, "status": "failed", "message": "Could not stage share copy."}
		share_path = str(record["file_path"])
	if not _plugin_has_completion_signals(plugin):
		if not allow_legacy_fallback:
			if not record.is_empty():
				_discard_share_record(record)
			push_error("%s does not expose share completion signals" % PLUGIN_SINGLETON_NAME)
			return {"ok": false, "status": "failed", "message": "Completion signals unavailable."}
		var legacy_started := _call_share(plugin, share_path, title, subject, content)
		if not legacy_started:
			if not record.is_empty():
				_discard_share_record(record)
			return {"ok": false, "status": "failed", "message": ""}
		if not record.is_empty():
			_mark_share_record_settled(record)
		return {"ok": true, "status": "started", "message": ""}
	var gate := ShareCompletionGate.new()
	gate.bind(plugin)
	var started := _call_share(plugin, share_path, title, subject, content)
	if not started:
		gate.cancel()
		if not record.is_empty():
			_discard_share_record(record)
		return {"ok": false, "status": "failed", "message": ""}
	if not gate.is_settled():
		await gate.finished
	if not record.is_empty():
		_mark_share_record_settled(record)
	return gate.outcome()


static func prune_settled_share_artifacts(now_msec := -1, force_all_settled := false) -> void:
	var timestamp := Time.get_ticks_msec() if now_msec < 0 else now_msec
	var settled_records: Array[Dictionary] = []
	for record: Dictionary in _active_share_records:
		if not bool(record.get("in_flight", false)):
			settled_records.append(record)

	var overflow := maxi(settled_records.size() - MAX_RETAINED_SETTLED_SHARES, 0)
	var to_remove: Array[Dictionary] = []
	for index in settled_records.size():
		var record := settled_records[index]
		var settled_msec := int(record.get("settled_msec", 0))
		var expired := timestamp - settled_msec >= SETTLED_SHARE_RETENTION_MSEC
		if force_all_settled or expired or index < overflow:
			to_remove.append(record)

	for record in to_remove:
		_discard_share_record(record)

	if DirAccess.dir_exists_absolute(ACTIVE_SHARE_DIRECTORY):
		var tracked_dirs: Dictionary = {}
		for record: Dictionary in _active_share_records:
			tracked_dirs[str(record.get("slot_dir", "")).get_file()] = true
		for child_dir in DirAccess.get_directories_at(ACTIVE_SHARE_DIRECTORY):
			if not tracked_dirs.has(child_dir):
				var orphan := ACTIVE_SHARE_DIRECTORY.path_join(child_dir)
				_clear_directory(orphan)
				DirAccess.remove_absolute(ProjectSettings.globalize_path(orphan))


static func reset_all_share_directories() -> void:
	for gate in _active_gates.duplicate():
		if gate != null:
			gate.cancel()
	_active_gates.clear()
	_active_share_records.clear()
	last_active_share_path = ""
	_clear_directory(STAGING_DIRECTORY)
	if DirAccess.dir_exists_absolute(ACTIVE_SHARE_DIRECTORY):
		_clear_directory(ACTIVE_SHARE_DIRECTORY)
		DirAccess.remove_absolute(ProjectSettings.globalize_path(ACTIVE_SHARE_DIRECTORY))


static func _plugin_has_completion_signals(plugin: Object) -> bool:
	return (
		plugin != null
		and plugin.has_signal("share_completed")
		and plugin.has_signal("share_canceled")
		and plugin.has_signal("share_failed")
	)


static func _stage_active_share_copy(path: String) -> Dictionary:
	prune_settled_share_artifacts()
	if not FileAccess.file_exists(path):
		return {}
	_share_slot_counter += 1
	var slot_name := "slot_%d_%d" % [Time.get_ticks_usec(), _share_slot_counter]
	var slot_dir := ACTIVE_SHARE_DIRECTORY.path_join(slot_name)
	if DirAccess.make_dir_recursive_absolute(slot_dir) != OK:
		return {}
	var dest_path := slot_dir.path_join(path.get_file())
	if DirAccess.copy_absolute(path, dest_path) != OK:
		DirAccess.remove_absolute(ProjectSettings.globalize_path(slot_dir))
		return {}
	var record := {
		"slot_dir": slot_dir,
		"file_path": dest_path,
		"in_flight": true,
		"settled_msec": -1,
	}
	_active_share_records.append(record)
	last_active_share_path = dest_path
	return record


static func _mark_share_record_settled(record: Dictionary) -> void:
	record["in_flight"] = false
	record["settled_msec"] = Time.get_ticks_msec()
	prune_settled_share_artifacts()


static func _discard_share_record(record: Dictionary) -> void:
	_active_share_records.erase(record)
	var slot_dir := str(record.get("slot_dir", ""))
	if not slot_dir.is_empty() and DirAccess.dir_exists_absolute(slot_dir):
		_clear_directory(slot_dir)
		DirAccess.remove_absolute(ProjectSettings.globalize_path(slot_dir))


static func _share_plugin_for_path(path: String) -> Object:
	if not FileAccess.file_exists(path):
		push_error("Share export artifact does not exist: %s" % path)
		return null
	if Engine.has_singleton(NATIVE_DOCUMENTS_SINGLETON_NAME):
		var native_docs := Engine.get_singleton(NATIVE_DOCUMENTS_SINGLETON_NAME)
		if native_docs != null and native_docs.has_method("share_file"):
			return native_docs
	if not Engine.has_singleton(PLUGIN_SINGLETON_NAME):
		push_error("%s singleton is not available" % PLUGIN_SINGLETON_NAME)
		return null
	var plugin := Engine.get_singleton(PLUGIN_SINGLETON_NAME)
	if plugin == null or not plugin.has_method("share"):
		push_error("%s does not expose share()" % PLUGIN_SINGLETON_NAME)
		return null
	return plugin


static func build_share_plugin_payload(
	path: String, title: String, subject: String, content: String
) -> Dictionary:
	return {
		"title": title,
		"subject": subject,
		"content": content,
		"file_path": ProjectSettings.globalize_path(path),
		"mime_type": share_plugin_mime_type_for_path(path),
	}


## SharePlugin v6.0 decodes any "image/*" payload through UIImage(contentsOfFile:),
## flattening animated GIF/APNG/WebP into a single static frame and discarding the
## original filename. Force SharePlugin onto its raw URL(fileURLWithPath:) branch.
static func share_plugin_mime_type_for_path(_path: String) -> String:
	return "application/octet-stream"


static func _call_share(
	plugin: Object, path: String, title: String, subject: String, content: String
) -> bool:
	var global_path := ProjectSettings.globalize_path(path)
	if plugin.has_method("share_file"):
		return bool(plugin.call("share_file", global_path, title))
	if not plugin.has_method("share"):
		push_error("%s does not expose share()" % PLUGIN_SINGLETON_NAME)
		return false
	plugin.call("share", build_share_plugin_payload(path, title, subject, content))
	return true


static func mime_type_for_path(path: String) -> String:
	match path.get_extension().to_lower():
		"png":
			return "image/png"
		"webp":
			return "image/webp"
		"jpg", "jpeg":
			return "image/jpeg"
		"exr":
			return "image/x-exr"
		"gif":
			return "image/gif"
		"apng":
			return "image/apng"
		"mp4":
			return "video/mp4"
		"avi":
			return "video/x-msvideo"
		"ogv":
			return "video/ogg"
		"mkv":
			return "video/x-matroska"
		"webm":
			return "video/webm"
		"zip":
			return "application/zip"
		_:
			return "application/octet-stream"


static func _clear_directory(path: String) -> Error:
	if not DirAccess.dir_exists_absolute(path):
		return OK
	var dir := DirAccess.open(path)
	if dir == null:
		return DirAccess.get_open_error()
	for file: String in dir.get_files():
		var err := dir.remove(file)
		if err != OK:
			return err
	for child_name: String in dir.get_directories():
		var child_path := path.path_join(child_name)
		var err := _clear_directory(child_path)
		if err != OK:
			return err
		err = DirAccess.remove_absolute(ProjectSettings.globalize_path(child_path))
		if err != OK:
			return err
	return OK


static func _collect_files(path: String, extension: String, out: PackedStringArray) -> void:
	if not DirAccess.dir_exists_absolute(path):
		return
	var dir := DirAccess.open(path)
	if dir == null:
		return
	for file: String in dir.get_files():
		if extension.is_empty() or file.get_extension().to_lower() == extension:
			out.append(path.path_join(file))
	for child_name: String in dir.get_directories():
		_collect_files(path.path_join(child_name), extension, out)
