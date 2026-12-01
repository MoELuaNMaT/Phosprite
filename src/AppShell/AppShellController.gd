class_name AppShellController
extends Node

signal mode_changed(mode: Mode)
signal files_import_source_requested
signal photos_import_source_requested
signal import_flow_finished(success: bool)

enum Mode { GALLERY, EDITOR }
enum NewProjectPurpose { NONE, BLANK, IMPORT_LAYER }

const Entry := preload("res://src/ProjectLibrary/ProjectLibraryEntry.gd")
const RecoveryStore := preload("res://src/ProjectLibrary/ProjectRecoveryStore.gd")
const ProjectFactoryScript := preload("res://src/ProjectLibrary/ProjectFactory.gd")
const ProjectImportServiceScript := preload("res://src/ProjectLibrary/ProjectImportService.gd")
const CanvasSizeResolverScript := preload("res://src/ProjectLibrary/CanvasSizeResolver.gd")
const EditorEntryTrace := preload("res://src/AppShell/EditorEntryTrace.gd")

const MODE_TRANSITION_DURATION := 0.16
const MODE_TRANSITION_OFFSET := 10.0
const MODE_TRANSITION_START_ALPHA := 0.72

var managed_mode := false
var mode := Mode.EDITOR
var editor_root: Control
var gallery_root: ProjectGallery
var recovery_dialog: ConfirmationDialog
var new_project_dialog: NewProjectDialog
var import_source_dialog: ImportSourceDialog
var image_import_mode_dialog: ImageImportModeDialog
var save_coordinator: ProjectSaveCoordinator
var import_service: ProjectImportService
var ensure_editor_ready_callback: Callable

var pending_recovery_uuid := ""
var pending_recovery_path := ""
var pending_import_path := ""
var pending_import_image: Image
var pending_import_enter_editor := true
var pending_new_project_purpose := NewProjectPurpose.NONE
var _batch_has_committed_imports := false
var _mode_tween: Tween
var _editor_base_position := Vector2.ZERO
var _gallery_base_position := Vector2.ZERO
var _editor_base_instance_id := 0
var _gallery_base_instance_id := 0
var _editor_entry_generation := 0


func configure(
	enabled: bool,
	editor: Control,
	gallery: ProjectGallery,
	dialog: ConfirmationDialog,
	coordinator: ProjectSaveCoordinator,
	new_project_panel: NewProjectDialog = null,
	import_source_panel: ImportSourceDialog = null,
	image_mode_panel: ImageImportModeDialog = null
) -> void:
	managed_mode = enabled
	editor_root = editor
	gallery_root = gallery
	recovery_dialog = dialog
	new_project_dialog = new_project_panel
	import_source_dialog = import_source_panel
	image_import_mode_dialog = image_mode_panel
	save_coordinator = coordinator
	if is_instance_valid(editor_root) and editor_root.get_instance_id() != _editor_base_instance_id:
		_editor_base_instance_id = editor_root.get_instance_id()
		_editor_base_position = editor_root.position
	if (
		is_instance_valid(gallery_root)
		and gallery_root.get_instance_id() != _gallery_base_instance_id
	):
		_gallery_base_instance_id = gallery_root.get_instance_id()
		_gallery_base_position = gallery_root.position
	if import_service == null:
		import_service = ProjectImportServiceScript.new()
	import_service.configure(save_coordinator, save_coordinator.projects_directory)
	_connect_gallery()
	_connect_recovery_dialog()
	_connect_new_project_dialog()
	_connect_import_dialogs()
	_sync_placeholder_projects_for_mode(managed_mode)
	if managed_mode:
		_set_mode(Mode.GALLERY, false)
	else:
		_set_mode(Mode.EDITOR, false)


func _sync_placeholder_projects_for_mode(is_managed: bool) -> void:
	var platform_managed := ProjectFactoryScript.StoragePolicy.uses_managed_project_storage()
	for project: Project in Global.projects:
		if project == null or not project.save_path.is_empty():
			continue
		if is_managed:
			ProjectFactoryScript.mark_placeholder_project(project, true)
			if is_instance_valid(save_coordinator):
				save_coordinator.forget_project(project, true)
		elif not platform_managed:
			ProjectFactoryScript.mark_placeholder_project(project, false)


func startup() -> void:
	if managed_mode:
		show_gallery(true, false)
		if is_instance_valid(gallery_root):
			gallery_root.warm_initial_thumbnails()
		var interrupted_phase := EditorEntryTrace.consume_interrupted_phase()
		if not interrupted_phase.is_empty():
			Global.popup_error(
				(
					"Previous editor entry stopped at: %s. " % interrupted_phase
					+ "Please report this checkpoint and the iPad crash log."
				)
			)
	else:
		_set_mode(Mode.EDITOR, false)


func is_gallery() -> bool:
	return mode == Mode.GALLERY


func show_gallery(refresh := true, animate := true) -> bool:
	if not managed_mode:
		return false
	if refresh and is_instance_valid(gallery_root):
		gallery_root.refresh()
		gallery_root.reset_scroll_position()
	_set_mode(Mode.GALLERY, animate)
	return true


func attach_editor_root(editor: Control) -> void:
	editor_root = editor
	if is_instance_valid(editor_root) and editor_root.get_instance_id() != _editor_base_instance_id:
		_editor_base_instance_id = editor_root.get_instance_id()
		_editor_base_position = editor_root.position
	_sync_placeholder_projects_for_mode(managed_mode)
	if is_instance_valid(editor_root):
		editor_root.visible = mode == Mode.EDITOR
		editor_root.process_mode = (
			Node.PROCESS_MODE_INHERIT if mode == Mode.EDITOR else Node.PROCESS_MODE_DISABLED
		)
		editor_root.modulate = Color.WHITE
		editor_root.position = _editor_base_position


func _ensure_editor_ready() -> void:
	if ensure_editor_ready_callback.is_valid():
		ensure_editor_ready_callback.call()


func show_editor(animate := true) -> void:
	_ensure_editor_ready()
	_set_mode(Mode.EDITOR, animate)


func return_home() -> bool:
	if not managed_mode:
		return false
	if is_instance_valid(save_coordinator) and not save_coordinator.flush_before_leaving_editor():
		return false
	return show_gallery(true)


func open_project_path(path: String) -> bool:
	_ensure_editor_ready()
	EditorEntryTrace.record("01_open_requested")
	if not managed_mode:
		OpenSave.handle_loading_file(path)
		return true
	var existing_index := _find_open_project(path)
	if existing_index >= 0:
		var existing_project := Global.projects[existing_index]
		if not _activate_managed_editor_project(existing_project):
			return false
		show_editor()
		return true
	if not is_instance_valid(gallery_root):
		return false
	var entry := gallery_root.find_entry(path)
	if entry == null:
		gallery_root.refresh()
		entry = gallery_root.find_entry(path)
	if entry == null:
		return false
	if entry.health_state != Entry.HealthState.OK:
		Global.popup_error(tr("This project could not be opened because its file is corrupted."))
		return false
	if entry.has_pending_recovery:
		_show_recovery_prompt(entry)
		return false
	return _open_formal_project(entry.path)


func _connect_gallery() -> void:
	if not is_instance_valid(gallery_root):
		return
	if not gallery_root.project_open_requested.is_connected(open_project_path):
		gallery_root.project_open_requested.connect(open_project_path)
	if not gallery_root.new_project_requested.is_connected(_on_new_project_requested):
		gallery_root.new_project_requested.connect(_on_new_project_requested)
	if not gallery_root.import_requested.is_connected(_on_import_requested):
		gallery_root.import_requested.connect(_on_import_requested)
	if not gallery_root.project_renamed.is_connected(_on_gallery_project_renamed):
		gallery_root.project_renamed.connect(_on_gallery_project_renamed)
	if not gallery_root.projects_deleted.is_connected(_on_gallery_projects_deleted):
		gallery_root.projects_deleted.connect(_on_gallery_projects_deleted)


func _on_gallery_project_renamed(old_path: String, new_path: String, new_name: String) -> void:
	var project_index := _find_open_project(old_path)
	if project_index < 0:
		return
	var project := Global.projects[project_index]
	project.save_path = new_path
	project.file_name = new_name
	project.export_profile.file_name = new_name
	project.name = new_name
	if project_index < Global.tabs.get_tab_count():
		Global.tabs.set_tab_title(project_index, new_name)


func _on_gallery_projects_deleted(paths: PackedStringArray) -> void:
	var previous_current := Global.current_project
	var previous_index := Global.current_project_index
	for path in paths:
		var project_index := _find_open_project(path)
		if project_index < 0:
			continue
		var project := Global.projects[project_index]
		if is_instance_valid(save_coordinator):
			save_coordinator.forget_project(project, true)
		if project_index < Global.tabs.get_tab_count():
			Global.tabs.remove_tab(project_index)
		project.remove()

	if Global.projects.is_empty():
		var replacement := ProjectFactoryScript.create_placeholder_project(
			ProjectFactoryScript.DEFAULT_SIZE
		)
		Global.projects.append(replacement)
		Global.current_project_index = 0
	elif previous_current != null and Global.projects.has(previous_current):
		Global.current_project_index = Global.projects.find(previous_current)
	else:
		Global.current_project_index = mini(previous_index, Global.projects.size() - 1)


func _connect_recovery_dialog() -> void:
	if not is_instance_valid(recovery_dialog):
		return
	if not recovery_dialog.confirmed.is_connected(_on_restore_requested):
		recovery_dialog.confirmed.connect(_on_restore_requested)
	if not recovery_dialog.custom_action.is_connected(_on_recovery_custom_action):
		recovery_dialog.custom_action.connect(_on_recovery_custom_action)
	if not recovery_dialog.canceled.is_connected(_on_recovery_canceled):
		recovery_dialog.canceled.connect(_on_recovery_canceled)
	if not recovery_dialog.has_meta("p3_discard_button"):
		recovery_dialog.add_button(tr("Discard"), false, "Discard")
		recovery_dialog.set_meta("p3_discard_button", true)


func _connect_new_project_dialog() -> void:
	if not is_instance_valid(new_project_dialog):
		return
	if not new_project_dialog.create_requested.is_connected(_on_new_project_create_requested):
		new_project_dialog.create_requested.connect(_on_new_project_create_requested)
	if not new_project_dialog.canceled.is_connected(_on_new_project_canceled):
		new_project_dialog.canceled.connect(_on_new_project_canceled)


func handoff_import_path(source_path: String, enter_editor := true) -> bool:
	_ensure_editor_ready()
	if not managed_mode or import_service == null:
		import_flow_finished.emit(false)
		return false
	_clear_pending_import()
	pending_import_enter_editor = enter_editor
	match import_service.classify_path(source_path):
		ProjectImportService.ImportKind.PXO:
			var project := import_service.import_pxo(source_path)
			var success := _finish_managed_import(project, source_path, enter_editor)
			import_flow_finished.emit(success)
			return success
		ProjectImportService.ImportKind.ASEPRITE:
			var project := import_service.import_aseprite(source_path)
			var success := _finish_managed_import(project, source_path, enter_editor)
			import_flow_finished.emit(success)
			return success
		ProjectImportService.ImportKind.GIF:
			return _handoff_document_import(source_path, enter_editor)
		ProjectImportService.ImportKind.APNG:
			return _handoff_document_import(source_path, enter_editor)
		ProjectImportService.ImportKind.PSD:
			return _handoff_document_import(source_path, enter_editor)
		ProjectImportService.ImportKind.KRA:
			return _handoff_document_import(source_path, enter_editor)
		ProjectImportService.ImportKind.ORA:
			return _handoff_document_import(source_path, enter_editor)
		ProjectImportService.ImportKind.IMAGE:
			var image := import_service.load_image(source_path)
			if image == null:
				_report_import_failure(source_path)
				_refresh_gallery_after_partial_batch_if_needed()
				import_flow_finished.emit(false)
				return false
			pending_import_path = source_path
			pending_import_image = image
			if not is_instance_valid(image_import_mode_dialog):
				_report_import_failure(source_path)
				_clear_pending_import()
				_refresh_gallery_after_partial_batch_if_needed()
				import_flow_finished.emit(false)
				return false
			Global.dialog_open(true)
			image_import_mode_dialog.popup_for_image()
			return true
		_:
			Global.popup_error(
				tr("This file type is not supported by the Project Gallery import pipeline.")
			)
			_refresh_gallery_after_partial_batch_if_needed()
			import_flow_finished.emit(false)
			return false


func _connect_import_dialogs() -> void:
	if is_instance_valid(import_source_dialog):
		if not import_source_dialog.files_requested.is_connected(_on_files_source_requested):
			import_source_dialog.files_requested.connect(_on_files_source_requested)
		if not import_source_dialog.photos_requested.is_connected(_on_photos_source_requested):
			import_source_dialog.photos_requested.connect(_on_photos_source_requested)
		if not import_source_dialog.dismissed.is_connected(_on_import_source_dismissed):
			import_source_dialog.dismissed.connect(_on_import_source_dismissed)
	if is_instance_valid(image_import_mode_dialog):
		if not image_import_mode_dialog.layer_requested.is_connected(_on_image_layer_requested):
			image_import_mode_dialog.layer_requested.connect(_on_image_layer_requested)
		if not image_import_mode_dialog.reference_requested.is_connected(
			_on_image_reference_requested
		):
			image_import_mode_dialog.reference_requested.connect(_on_image_reference_requested)
		if not image_import_mode_dialog.dismissed.is_connected(_on_image_mode_dismissed):
			image_import_mode_dialog.dismissed.connect(_on_image_mode_dismissed)


func create_new_project(canvas_size: Vector2i) -> bool:
	_ensure_editor_ready()
	EditorEntryTrace.record("01_new_requested")
	if not managed_mode or not is_instance_valid(save_coordinator):
		return false
	if not ProjectFactoryScript.is_canvas_size_supported(canvas_size):
		Global.popup_error(ProjectFactoryScript.canvas_size_limit_message(canvas_size))
		return false
	var allocation := ProjectFactoryScript.allocate_untitled_project_target(
		save_coordinator.projects_directory
	)
	var project_name := str(allocation["name"])
	var target_path := str(allocation["path"])
	var project := ProjectFactoryScript.create_blank_project(project_name, canvas_size)
	if project == null:
		Global.popup_error(ProjectFactoryScript.canvas_size_limit_message(canvas_size))
		return false
	project.set_meta(
		AnimationTimeline.TIMELINE_MODE_META, AnimationTimeline.TimelineMode.SINGLE_FRAME
	)
	Global.projects.append(project)
	project.has_changed = true

	if not save_coordinator.flush_project(project, "new_project", target_path):
		_rollback_uncommitted_project(project, target_path)
		return false

	EditorEntryTrace.record("02_new_saved")
	if not _activate_managed_editor_project(project):
		_rollback_uncommitted_project(project, target_path)
		return false
	show_editor()
	return true


func _rollback_uncommitted_project(project: Project, target_path: String) -> void:
	var project_index := Global.projects.find(project)
	if project_index >= 0 and project_index < Global.tabs.tab_count:
		Global.tabs.remove_tab(project_index)
	save_coordinator.forget_project(project, true)
	project.remove()
	if FileAccess.file_exists(target_path):
		DirAccess.remove_absolute(target_path)


func _on_new_project_requested() -> void:
	if not managed_mode or not is_instance_valid(new_project_dialog):
		return
	_clear_pending_import()
	pending_new_project_purpose = NewProjectPurpose.BLANK
	Global.dialog_open(true)
	new_project_dialog.popup_for_new_project()


func _on_import_requested() -> void:
	if not managed_mode or not is_instance_valid(import_source_dialog):
		return
	_clear_pending_import()
	Global.dialog_open(true)
	import_source_dialog.popup_for_import()


func _on_files_source_requested() -> void:
	Global.dialog_open(false)
	files_import_source_requested.emit()


func _on_photos_source_requested() -> void:
	Global.dialog_open(false)
	photos_import_source_requested.emit()


func _on_import_source_dismissed() -> void:
	Global.dialog_open(false)


func _on_image_layer_requested() -> void:
	if pending_import_image == null or pending_import_path.is_empty():
		_clear_pending_import()
		Global.dialog_open(false)
		import_flow_finished.emit(false)
		return
	pending_new_project_purpose = NewProjectPurpose.IMPORT_LAYER
	# Import-as-layer is a pixel-preserving path. The default project must match
	# the decoded source exactly so a 64×64 sprite opens as a 64×64 project with
	# no preset expansion or resampling. The user may still choose another size.
	var source_size := pending_import_image.get_size()
	new_project_dialog.popup_with_size(source_size)


func _on_image_reference_requested() -> void:
	_ensure_editor_ready()
	if pending_import_image == null or pending_import_path.is_empty():
		_clear_pending_import()
		Global.dialog_open(false)
		import_flow_finished.emit(false)
		return
	var source_path := pending_import_path
	var image := pending_import_image
	var enter_editor := pending_import_enter_editor
	var canvas_size := CanvasSizeResolverScript.resolve(image.get_size())
	var project := import_service.import_image(
		source_path, image, ProjectImportService.ImageMode.REFERENCE, canvas_size
	)
	_clear_pending_import()
	Global.dialog_open(false)
	var success := _finish_managed_import(project, source_path, enter_editor)
	import_flow_finished.emit(success)


func _on_image_mode_dismissed() -> void:
	_clear_pending_import()
	Global.dialog_open(false)
	_refresh_gallery_after_partial_batch_if_needed()
	import_flow_finished.emit(false)


func _on_new_project_create_requested(canvas_size: Vector2i) -> void:
	_ensure_editor_ready()
	Global.dialog_open(false)
	if pending_new_project_purpose == NewProjectPurpose.IMPORT_LAYER:
		var source_path := pending_import_path
		var image := pending_import_image
		var enter_editor := pending_import_enter_editor
		var project := import_service.import_image(
			source_path, image, ProjectImportService.ImageMode.LAYER, canvas_size
		)
		_clear_pending_import()
		pending_new_project_purpose = NewProjectPurpose.NONE
		var success := _finish_managed_import(project, source_path, enter_editor)
		import_flow_finished.emit(success)
		return
	pending_new_project_purpose = NewProjectPurpose.NONE
	create_new_project(canvas_size)


func _on_new_project_canceled() -> void:
	var canceled_import := pending_new_project_purpose == NewProjectPurpose.IMPORT_LAYER
	if canceled_import:
		_clear_pending_import()
	pending_new_project_purpose = NewProjectPurpose.NONE
	Global.dialog_open(false)
	if canceled_import:
		_refresh_gallery_after_partial_batch_if_needed()
		import_flow_finished.emit(false)


func _handoff_document_import(source_path: String, enter_editor: bool) -> bool:
	var project := import_service.import_document(source_path)
	var success := _finish_managed_import(project, source_path, enter_editor)
	import_flow_finished.emit(success)
	return success


func _finish_managed_import(project: Project, source_path: String, enter_editor := true) -> bool:
	if project == null:
		_report_import_failure(source_path)
		_refresh_gallery_after_partial_batch_if_needed()
		return false
	var project_index := Global.projects.find(project)
	if project_index < 0:
		_report_import_failure(source_path)
		_refresh_gallery_after_partial_batch_if_needed()
		return false
	if not enter_editor:
		_release_intermediate_imported_project(project)
		_batch_has_committed_imports = true
		if mode == Mode.GALLERY and is_instance_valid(gallery_root):
			gallery_root.refresh()
		return true
	if not _activate_managed_editor_project(project):
		_report_import_failure(source_path)
		_refresh_gallery_after_partial_batch_if_needed()
		return false
	_batch_has_committed_imports = false
	show_editor()
	return true


func _release_intermediate_imported_project(project: Project) -> void:
	if project == null:
		return
	var previous_current := Global.current_project
	var previous_index := Global.current_project_index
	var project_index := Global.projects.find(project)
	if is_instance_valid(save_coordinator):
		save_coordinator.forget_project(project, false)
	if is_instance_valid(Global.tabs):
		Global.tabs.set_block_signals(true)
		if project_index >= 0 and project_index < Global.tabs.get_tab_count():
			Global.tabs.remove_tab(project_index)
		Global.tabs.set_block_signals(false)
	project.remove()
	if Global.projects.is_empty():
		var replacement := ProjectFactoryScript.create_placeholder_project(
			ProjectFactoryScript.DEFAULT_SIZE
		)
		Global.projects.append(replacement)
		Global.current_project_index = 0
	elif (
		previous_current != null
		and previous_current != project
		and Global.projects.has(previous_current)
	):
		Global.current_project_index = Global.projects.find(previous_current)
	else:
		Global.current_project_index = clampi(previous_index, 0, Global.projects.size() - 1)
	if (
		is_instance_valid(Global.tabs)
		and Global.current_project_index < Global.tabs.get_tab_count()
	):
		Global.tabs.set_block_signals(true)
		Global.tabs.current_tab = Global.current_project_index
		Global.tabs.set_block_signals(false)


func _refresh_gallery_after_partial_batch_if_needed() -> void:
	if not _batch_has_committed_imports:
		return
	_batch_has_committed_imports = false
	if mode == Mode.GALLERY and is_instance_valid(gallery_root):
		gallery_root.refresh()


func _report_import_failure(source_path: String) -> void:
	var detail := ""
	if import_service != null:
		detail = import_service.last_error
	var file_name := source_path.uri_decode().get_file()
	if detail.is_empty():
		Global.popup_error(tr("Could not import '%s'.") % file_name)
	else:
		Global.popup_error(tr("Could not import '%s'. %s") % [file_name, detail])


func _clear_pending_import() -> void:
	pending_import_path = ""
	pending_import_image = null
	pending_import_enter_editor = true
	if pending_new_project_purpose == NewProjectPurpose.IMPORT_LAYER:
		pending_new_project_purpose = NewProjectPurpose.NONE


func _show_recovery_prompt(entry: ProjectLibraryEntry) -> void:
	pending_recovery_uuid = entry.uuid
	pending_recovery_path = entry.path
	recovery_dialog.dialog_text = tr(
		"Phosprite found recovery data for this project. Restore it before opening the project?"
	)
	Global.dialog_open(true)
	recovery_dialog.popup_centered_clamped()


func _on_restore_requested() -> void:
	var project_uuid := pending_recovery_uuid
	var project_path := pending_recovery_path
	if project_uuid.is_empty() or project_path.is_empty():
		_clear_pending_recovery()
		Global.dialog_open(false)
		return
	var error := RecoveryStore.restore_to_project(project_uuid, project_path)
	if error != OK:
		Global.popup_error(
			tr("Could not restore this project. Error code %s (%s)") % [error, error_string(error)]
		)
		Global.dialog_open(false)
		return
	_clear_pending_recovery()
	Global.dialog_open(false)
	_open_formal_project(project_path)


func _on_recovery_custom_action(action: StringName) -> void:
	if action != &"Discard":
		return
	var project_uuid := pending_recovery_uuid
	var project_path := pending_recovery_path
	if project_uuid.is_empty() or project_path.is_empty():
		_clear_pending_recovery()
		Global.dialog_open(false)
		return
	var error := RecoveryStore.discard(project_uuid)
	if error != OK:
		Global.popup_error(
			tr("Could not discard recovery data. Error code %s (%s)") % [error, error_string(error)]
		)
		Global.dialog_open(false)
		return
	_clear_pending_recovery()
	recovery_dialog.hide()
	Global.dialog_open(false)
	_open_formal_project(project_path)


func _on_recovery_canceled() -> void:
	# Cancel is intentionally non-destructive. The same project must ask again next time.
	_clear_pending_recovery()
	Global.dialog_open(false)


func _open_formal_project(path: String) -> bool:
	EditorEntryTrace.record("02_before_deserialize")
	var project := OpenSave.open_pxo_file(path, false, false)
	EditorEntryTrace.record("03_after_deserialize")
	if (
		project == null
		or _normalized_path(project.save_path) != _normalized_path(path)
		or not _activate_managed_editor_project(project)
	):
		return false
	show_editor()
	return true


func _activate_managed_editor_project(project: Project) -> bool:
	EditorEntryTrace.record("04_activation_begin")
	if project == null:
		return false
	var target_index := Global.projects.find(project)
	if target_index < 0:
		return false

	if Global.current_project != project:
		Global.tabs.current_tab = target_index
		if Global.current_project_index != target_index:
			return false

	EditorEntryTrace.record("05_project_selected")
	# P3 managed storage has one Editor project at a time. Keep the Gallery-only
	# sentinel/previous saved project out of the active runtime so legacy Pixelorama
	# tabs cannot leak a second "untitled" document into the editor.
	if is_instance_valid(save_coordinator):
		for other: Project in Global.projects:
			if (
				other != project
				and other.has_changed
				and not other.save_path.is_empty()
				and not save_coordinator.flush_project(other, "single_project_handoff")
			):
				return false

	Global.tabs.set_block_signals(true)
	for index in range(Global.projects.size() - 1, -1, -1):
		var other := Global.projects[index]
		if other == project:
			continue
		if is_instance_valid(save_coordinator):
			save_coordinator.forget_project(other, false)
		if index < Global.tabs.tab_count:
			Global.tabs.remove_tab(index)
		other.remove()
	Global.tabs.set_block_signals(false)
	EditorEntryTrace.record("06_old_projects_pruned")

	var final_index := Global.projects.find(project)
	if final_index < 0:
		return false
	if final_index < Global.tabs.tab_count:
		Global.tabs.current_tab = final_index
	Global.current_project_index = final_index
	EditorEntryTrace.record("07_activation_complete")
	return Global.projects.size() == 1 and Global.current_project == project


func _find_open_project(path: String) -> int:
	var normalized := _normalized_path(path)
	for index in Global.projects.size():
		var project := Global.projects[index]
		if _normalized_path(project.save_path) == normalized:
			return index
	return -1


func _set_mode(next_mode: Mode, animate := true) -> void:
	if managed_mode and next_mode == Mode.EDITOR:
		EditorEntryTrace.record("08_before_editor_visible")
	mode = next_mode
	if is_instance_valid(_mode_tween):
		_mode_tween.kill()

	if is_instance_valid(editor_root):
		editor_root.visible = mode == Mode.EDITOR
		editor_root.process_mode = (
			Node.PROCESS_MODE_INHERIT if mode == Mode.EDITOR else Node.PROCESS_MODE_DISABLED
		)
		editor_root.modulate = Color.WHITE
		editor_root.position = _editor_base_position
	if managed_mode and next_mode == Mode.EDITOR:
		EditorEntryTrace.record("09_editor_visible")
	if is_instance_valid(gallery_root):
		gallery_root.visible = mode == Mode.GALLERY
		gallery_root.process_mode = (
			Node.PROCESS_MODE_INHERIT if mode == Mode.GALLERY else Node.PROCESS_MODE_DISABLED
		)
		gallery_root.modulate = Color.WHITE
		gallery_root.position = _gallery_base_position
		gallery_root.set_interaction_locked(&"mode_transition", animate)

	var target: Control = editor_root if mode == Mode.EDITOR else gallery_root
	if animate and is_instance_valid(target):
		target.modulate = Color(1.0, 1.0, 1.0, MODE_TRANSITION_START_ALPHA)
		var base_position := (
			_editor_base_position if mode == Mode.EDITOR else _gallery_base_position
		)
		target.position = base_position + Vector2(0.0, MODE_TRANSITION_OFFSET)
		_mode_tween = create_tween().set_parallel(true)
		_mode_tween.set_trans(Tween.TRANS_QUAD).set_ease(Tween.EASE_OUT)
		_mode_tween.tween_property(target, "modulate:a", 1.0, MODE_TRANSITION_DURATION)
		_mode_tween.tween_property(target, "position", base_position, MODE_TRANSITION_DURATION)
		_mode_tween.chain().tween_callback(_finish_mode_transition.bind(next_mode))
	elif is_instance_valid(gallery_root):
		gallery_root.set_interaction_locked(&"mode_transition", false)

	mode_changed.emit(mode)
	if managed_mode and next_mode == Mode.EDITOR:
		_editor_entry_generation += 1
		_confirm_editor_stable_after_delay.call_deferred(_editor_entry_generation)


func cancel_pending_entry_trace() -> void:
	_editor_entry_generation += 1
	EditorEntryTrace.clear_in_progress_on_background()


func _confirm_editor_stable_after_delay(generation: int) -> void:
	await get_tree().create_timer(1.0).timeout
	if generation != _editor_entry_generation or mode != Mode.EDITOR:
		return
	EditorEntryTrace.record(EditorEntryTrace.STABLE)


func _finish_mode_transition(expected_mode: Mode) -> void:
	if mode != expected_mode:
		return
	if is_instance_valid(gallery_root):
		gallery_root.set_interaction_locked(&"mode_transition", false)


func _clear_pending_recovery() -> void:
	pending_recovery_uuid = ""
	pending_recovery_path = ""


func _normalized_path(path: String) -> String:
	if path.is_empty():
		return ""
	return ProjectSettings.globalize_path(path).replace("\\", "/").simplify_path()
