class_name IOSDocumentBridge
extends Node

const SINGLETON_NAME := &"PhospriteNativeDocuments"

var app_shell: AppShellController
var native_bridge: Object
var active := false

var _pending_paths := PackedStringArray()
var _busy := false
var _current_temp_path := ""
var _batch_total := 0
var _batch_index := 0
var _reference_import_source := ""
var _reference_import_project: Project


func configure(shell: AppShellController) -> void:
	app_shell = shell
	if not is_instance_valid(app_shell):
		return
	if not app_shell.files_import_source_requested.is_connected(_on_files_source_requested):
		app_shell.files_import_source_requested.connect(_on_files_source_requested)
	if not app_shell.photos_import_source_requested.is_connected(_on_photos_source_requested):
		app_shell.photos_import_source_requested.connect(_on_photos_source_requested)
	if not app_shell.import_flow_finished.is_connected(_on_import_flow_finished):
		app_shell.import_flow_finished.connect(_on_import_flow_finished)


func _ready() -> void:
	if OS.get_name() == "iOS" and Engine.has_singleton(SINGLETON_NAME):
		native_bridge = Engine.get_singleton(SINGLETON_NAME)
	set_process(false)


func start() -> void:
	active = true
	set_process(native_bridge != null)
	call_deferred("_drain_next")


func _process(_delta: float) -> void:
	if not active or native_bridge == null:
		return
	while int(native_bridge.get_pending_event_count()) > 0:
		var event: Dictionary = native_bridge.pop_event()
		_handle_native_event(event)


func enqueue_import_paths(paths: PackedStringArray) -> void:
	var added_count := 0
	var starting_new_batch := not _busy and _pending_paths.is_empty()
	for path in paths:
		if not path.is_empty():
			_pending_paths.append(path)
			added_count += 1
	if starting_new_batch:
		_batch_total = added_count
		_batch_index = 0
	else:
		_batch_total += added_count
	call_deferred("_drain_next")


## Reference imports stay in the editor and do not create a Gallery project.
func request_reference_image_import(use_photos: bool) -> bool:
	if _reference_import_project != null and not is_instance_valid(_reference_import_project):
		_reference_import_source = ""
		_reference_import_project = null
	if (
		not active
		or native_bridge == null
		or _busy
		or not _pending_paths.is_empty()
		or not _reference_import_source.is_empty()
		or Global.current_project == null
	):
		return false
	var started := (
		bool(native_bridge.present_photo_picker())
		if use_photos
		else bool(native_bridge.present_document_picker())
	)
	if started:
		_reference_import_source = "photos" if use_photos else "files"
		_reference_import_project = Global.current_project
	return started


func is_reference_import_pending() -> bool:
	return not _reference_import_source.is_empty()


func _import_reference_paths(paths: PackedStringArray) -> void:
	for path in paths:
		if Global.current_project == _reference_import_project and FileAccess.file_exists(path):
			var image := Image.load_from_file(path)
			if is_instance_valid(image) and not image.is_empty():
				OpenSave.import_reference_image_from_image(image)
			else:
				Global.popup_error(tr("Could not load reference image: %s") % path.get_file())
		if native_bridge != null:
			native_bridge.cleanup_temp_file(path)


func reveal_in_files(path: String) -> bool:
	if native_bridge == null or path.is_empty():
		return false
	return bool(native_bridge.reveal_in_files(ProjectSettings.globalize_path(path)))


static func localize_native_error(event: Dictionary) -> String:
	var code := str(event.get("code", "")).strip_edges()
	match code:
		"open_document_copy_failed":
			return TranslationServer.translate("Could not copy the document opened by Files.")
		"files_copy_failed":
			return TranslationServer.translate("One or more selected files could not be copied.")
		"photos_prepare_failed":
			return TranslationServer.translate(
				"One or more selected photos could not be prepared for import."
			)
		"reveal_in_files_failed":
			return TranslationServer.translate("Files could not reveal the requested project.")
	var message := str(event.get("message", "")).strip_edges()
	if message.is_empty():
		return ""
	return TranslationServer.translate(message)


func _handle_native_event(event: Dictionary) -> void:
	var event_type := str(event.get("type", ""))
	if event_type == "paths":
		var paths: PackedStringArray = event.get("paths", PackedStringArray())
		if (
			str(event.get("source", "")) == _reference_import_source
			and not _reference_import_source.is_empty()
		):
			_import_reference_paths(paths)
		else:
			enqueue_import_paths(paths)
	elif event_type == "picker_finished":
		var source := str(event.get("source", ""))
		if source.is_empty() or source == _reference_import_source:
			_reference_import_source = ""
			_reference_import_project = null
	elif event_type == "error":
		var message := localize_native_error(event)
		if not message.is_empty():
			Global.popup_error(message)


func _drain_next() -> void:
	if not active or _busy or not is_instance_valid(app_shell):
		return
	if _pending_paths.is_empty():
		_batch_total = 0
		_batch_index = 0
		if app_shell.has_method(&"reset_batch_import_preferences"):
			app_shell.reset_batch_import_preferences()
		return
	_busy = true
	_batch_index += 1
	_current_temp_path = _pending_paths[0]
	_pending_paths.remove_at(0)
	if app_shell.has_method(&"set_import_batch_context"):
		app_shell.set_import_batch_context(_batch_index, maxi(_batch_total, _batch_index))
	var enter_editor := _pending_paths.is_empty()
	app_shell.handoff_import_path(_current_temp_path, enter_editor)


func _on_import_flow_finished(_success: bool) -> void:
	if not _busy:
		return
	if native_bridge != null and not _current_temp_path.is_empty():
		native_bridge.cleanup_temp_file(_current_temp_path)
	_current_temp_path = ""
	_busy = false
	if _pending_paths.is_empty():
		_batch_total = 0
		_batch_index = 0
		if is_instance_valid(app_shell) and app_shell.has_method(&"reset_batch_import_preferences"):
			app_shell.reset_batch_import_preferences()
	call_deferred("_drain_next")


func _on_files_source_requested() -> void:
	if native_bridge == null or not bool(native_bridge.present_document_picker()):
		Global.popup_error(tr("The iOS document picker is unavailable."))


func _on_photos_source_requested() -> void:
	if native_bridge == null or not bool(native_bridge.present_photo_picker()):
		Global.popup_error(tr("The iOS photo picker is unavailable."))
