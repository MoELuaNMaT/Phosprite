class_name AppShellController
extends Node

signal mode_changed(mode: Mode)
signal files_import_source_requested
signal photos_import_source_requested
signal import_flow_finished(success: bool)
signal launch_intro_finished

enum Mode { GALLERY, EDITOR }
enum NewProjectPurpose { NONE, BLANK, IMPORT_LAYER }

const Entry := preload("res://src/ProjectLibrary/ProjectLibraryEntry.gd")
const RecoveryStore := preload("res://src/ProjectLibrary/ProjectRecoveryStore.gd")
const ProjectFactoryScript := preload("res://src/ProjectLibrary/ProjectFactory.gd")
const ProjectImportServiceScript := preload("res://src/ProjectLibrary/ProjectImportService.gd")
const CanvasSizeResolverScript := preload("res://src/ProjectLibrary/CanvasSizeResolver.gd")
const EditorEntryTrace := preload("res://src/AppShell/EditorEntryTrace.gd")
const LaunchOverlayScript := preload("res://src/AppShell/PhospriteLaunchOverlay.gd")
const ShareService := preload("res://src/PlatformServices/ShareService.gd")

const MODE_TRANSITION_DURATION := 0.16
const MODE_TRANSITION_OFFSET := 10.0
const MODE_TRANSITION_START_ALPHA := 0.72
const ACTIVE_LAUNCH_OVERLAY_META := &"phosprite_active_launch_overlay"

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
var _save_failure_dialog: ConfirmationDialog
var _corrupted_recovery_dialog: ConfirmationDialog
var _pending_corrupted_entry_path := ""
var _pending_corrupted_uuid := ""
var _pending_corrupted_source_path := ""
var _save_toast_layer: CanvasLayer
var _save_toast_panel: PanelContainer
var _save_toast_label: Label
var _save_toast_tween: Tween
var _save_toast_generation := 0
var _busy_layer: CanvasLayer
var _busy_panel: PanelContainer
var _busy_label: Label
var _busy_depth := 0
var _import_busy_held := false
var _operation_in_progress := false
var _batch_import_index := 0
var _batch_import_total := 0
var _batch_import_mode := -1
var _batch_queue := PackedStringArray()
var _batch_queue_active := false
var _batch_queue_total := 0
var _batch_queue_index := 0
var _advancing_batch_queue := false
var _launch_intro_played := false
var _launch_overlay: CanvasLayer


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
	_connect_save_coordinator()
	reset_batch_import_preferences()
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
		_maybe_play_launch_intro()
		var interrupted_phase := EditorEntryTrace.consume_interrupted_phase()
		if not interrupted_phase.is_empty():
			Global.popup_error(tr("上次打开画布时异常中断，已自动回到作品库（诊断节点：%s）。") % interrupted_phase)
	else:
		_set_mode(Mode.EDITOR, false)


## 判断当前启动是否应当播放冷启动像素汇聚开屏动画（仅限非无头托管模式首次进入）
func should_play_launch_intro() -> bool:
	return (
		managed_mode
		and not _launch_intro_played
		and not Global.headless_test_mode
		and DisplayServer.get_name() != "headless"
	)


## 查询冷启动开屏动画当前是否仍在播放中
func is_launch_intro_active() -> bool:
	return is_instance_valid(_launch_overlay)


func _maybe_play_launch_intro() -> void:
	if not should_play_launch_intro():
		return
	_launch_intro_played = true
	var root: Window = get_tree().root if is_inside_tree() else null
	var overlay: CanvasLayer = null
	var adopted := false
	if root != null and root.has_meta(ACTIVE_LAUNCH_OVERLAY_META):
		var meta_overlay: Variant = root.get_meta(ACTIVE_LAUNCH_OVERLAY_META)
		root.remove_meta(ACTIVE_LAUNCH_OVERLAY_META)
		if is_instance_valid(meta_overlay) and meta_overlay is CanvasLayer:
			overlay = meta_overlay as CanvasLayer
			adopted = true
	if overlay == null:
		overlay = LaunchOverlayScript.new() as CanvasLayer
	if overlay == null:
		return
	_launch_overlay = overlay
	var emitted := [false]
	var complete_intro := func() -> void:
		if _launch_overlay == overlay:
			_launch_overlay = null
		if not emitted[0]:
			emitted[0] = true
			launch_intro_finished.emit()
	if overlay.has_signal(&"intro_finished"):
		overlay.connect(&"intro_finished", complete_intro)
	overlay.tree_exited.connect(complete_intro)
	if adopted:
		if overlay.has_method(&"notify_gallery_ready"):
			overlay.call(&"notify_gallery_ready")
	else:
		add_child(overlay)


func is_gallery() -> bool:
	return mode == Mode.GALLERY


func show_gallery(refresh := true, animate := true, reset_scroll := true) -> bool:
	if not managed_mode:
		return false
	if refresh and is_instance_valid(gallery_root):
		gallery_root.refresh()
		if reset_scroll:
			gallery_root.reset_scroll_position()
		else:
			gallery_root.restore_saved_scroll_position()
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
	if not is_instance_valid(editor_root) and ensure_editor_ready_callback.is_valid():
		begin_busy_operation(tr("正在准备画布…"))
		ensure_editor_ready_callback.call()
		end_busy_operation()


func show_editor(animate := true) -> void:
	_ensure_editor_ready()
	_set_mode(Mode.EDITOR, animate)


func return_home() -> bool:
	if not managed_mode or _operation_in_progress:
		return false
	_operation_in_progress = true
	begin_busy_operation(tr("正在保存作品…"))
	var saved_ok := true
	if is_instance_valid(save_coordinator):
		saved_ok = save_coordinator.flush_before_leaving_editor()
	end_busy_operation()
	_operation_in_progress = false
	if not saved_ok:
		_show_save_failure_escape_dialog()
		return false
	return show_gallery(true, true, false)


func force_leave_editor_discarding_unsaved() -> bool:
	if not managed_mode:
		return false
	if (
		is_instance_valid(Global.canvas)
		and is_instance_valid(Global.canvas.selection)
		and is_instance_valid(Global.canvas.selection.transformation_handles)
		and Global.canvas.selection.transformation_handles.is_transforming()
	):
		Global.canvas.selection.transform_content_cancel(Global.current_project)
	var has_tabs := is_instance_valid(Global.tabs)
	if has_tabs:
		Global.tabs.set_block_signals(true)
	for index in range(Global.projects.size() - 1, -1, -1):
		var project: Project = Global.projects[index]
		if is_instance_valid(save_coordinator):
			save_coordinator.discard_unsaved_changes(project)
		if project == null:
			Global.projects.remove_at(index)
			continue
		if not ProjectFactoryScript.is_placeholder_project(project) or not project.save_path.is_empty():
			if is_instance_valid(save_coordinator):
				save_coordinator.forget_project(project, false)
			if has_tabs and index < Global.tabs.tab_count:
				Global.tabs.remove_tab(index)
			project.remove()
	if has_tabs:
		Global.tabs.set_block_signals(false)
	var switch_guard := Global.project_switch_guard
	Global.project_switch_guard = Callable()
	if Global.projects.is_empty():
		if is_instance_valid(Global.control):
			var replacement := ProjectFactoryScript.create_placeholder_project(
				ProjectFactoryScript.DEFAULT_SIZE
			)
			if replacement != null:
				Global.projects.append(replacement)
				Global.current_project_index = 0
				if has_tabs and Global.tabs.tab_count > 0:
					Global.tabs.current_tab = 0
	else:
		Global.current_project_index = clampi(
			Global.current_project_index, 0, Global.projects.size() - 1
		)
		if has_tabs and Global.current_project_index < Global.tabs.tab_count:
			Global.tabs.current_tab = Global.current_project_index
	Global.project_switch_guard = switch_guard
	if is_instance_valid(_save_failure_dialog):
		_save_failure_dialog.hide()
	Global.dialog_open(false)
	return show_gallery(true, true, false)


func open_project_path(path: String) -> bool:
	if _operation_in_progress:
		return false
	_operation_in_progress = true
	if managed_mode and is_instance_valid(gallery_root):
		gallery_root.remember_scroll_position()
	begin_busy_operation(tr("正在打开作品…"))
	var result := _open_project_path_inner(path)
	end_busy_operation()
	_operation_in_progress = false
	return result


func _open_project_path_inner(path: String) -> bool:
	_ensure_editor_ready()
	EditorEntryTrace.record("01_open_requested")
	if not managed_mode:
		OpenSave.handle_loading_file(path)
		return true
	var existing_index := _find_open_project(path)
	if existing_index >= 0:
		var existing_project: Project = Global.projects[existing_index]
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
		var recoverable := RecoveryStore.find_recoverable_snapshot_for_path(entry.path, entry.uuid)
		if not recoverable.is_empty():
			_show_corrupted_recovery_prompt(entry, recoverable)
			return false
		if is_instance_valid(Global.error_dialog):
			Global.popup_error(tr("This project could not be opened because its file is corrupted."))
		return false
	if entry.has_pending_recovery:
		_show_recovery_prompt(entry)
		return false
	if _open_formal_project(entry.path):
		return true
	var fallback_recoverable := RecoveryStore.find_recoverable_snapshot_for_path(
		entry.path, entry.uuid
	)
	if not fallback_recoverable.is_empty():
		entry.health_state = Entry.HealthState.CORRUPTED
		entry.uuid = str(fallback_recoverable.get("uuid", ""))
		entry.recovery_source_path = str(fallback_recoverable.get("source_path", ""))
		entry.has_previous_recovery = true
		_show_corrupted_recovery_prompt(entry, fallback_recoverable)
	return false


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
	var project: Project = Global.projects[project_index]
	project.save_path = new_path
	project.file_name = new_name
	project.export_profile.file_name = new_name
	project.name = new_name
	if project_index < Global.tabs.get_tab_count():
		Global.tabs.set_tab_title(project_index, new_name)


func _on_gallery_projects_deleted(paths: PackedStringArray) -> void:
	var previous_current: Project = Global.current_project
	var previous_index := Global.current_project_index
	for path in paths:
		var project_index := _find_open_project(path)
		if project_index < 0:
			continue
		var project: Project = Global.projects[project_index]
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


func _connect_save_coordinator() -> void:
	if not is_instance_valid(save_coordinator):
		return
	if not save_coordinator.save_succeeded.is_connected(_on_save_succeeded):
		save_coordinator.save_succeeded.connect(_on_save_succeeded)


func set_import_batch_context(index: int, total: int) -> void:
	_batch_import_index = maxi(index, 0)
	_batch_import_total = maxi(total, 0)


func reset_batch_import_preferences() -> void:
	_batch_import_index = 0
	_batch_import_total = 0
	_batch_import_mode = -1


func handoff_import_paths(paths: PackedStringArray) -> bool:
	var valid_paths := PackedStringArray()
	for path in paths:
		if not path.is_empty():
			valid_paths.append(path)
	if valid_paths.is_empty():
		return false
	if valid_paths.size() == 1 and not _batch_queue_active:
		reset_batch_import_preferences()
		return handoff_import_path(valid_paths[0], true)
	for path in valid_paths:
		_batch_queue.append(path)
	if not _batch_queue_active:
		_batch_queue_active = true
		_batch_queue_total = _batch_queue.size()
		_batch_queue_index = 0
		reset_batch_import_preferences()
		_advance_batch_queue()
	else:
		_batch_queue_total += valid_paths.size()
	return true


func _advance_batch_queue() -> void:
	if not _batch_queue_active or _advancing_batch_queue:
		return
	_advancing_batch_queue = true
	while _batch_queue_active:
		if _batch_queue.is_empty():
			_batch_queue_active = false
			_batch_queue_total = 0
			_batch_queue_index = 0
			reset_batch_import_preferences()
			break
		var next_path := _batch_queue[0]
		_batch_queue.remove_at(0)
		_batch_queue_index += 1
		var total := maxi(_batch_queue_total, _batch_queue_index)
		set_import_batch_context(_batch_queue_index, total)
		var enter_editor := _batch_queue.is_empty()
		handoff_import_path(next_path, enter_editor)
		var waiting_dialog := (
			not pending_import_path.is_empty()
			or pending_new_project_purpose == NewProjectPurpose.IMPORT_LAYER
		)
		if waiting_dialog:
			break
	_advancing_batch_queue = false


func _emit_import_flow_finished(success: bool) -> void:
	if _import_busy_held:
		_import_busy_held = false
		end_busy_operation()
	import_flow_finished.emit(success)
	if _batch_queue_active and not _advancing_batch_queue:
		call_deferred("_advance_batch_queue")


func handoff_import_path(source_path: String, enter_editor := true) -> bool:
	_ensure_editor_ready()
	if not managed_mode or import_service == null:
		_emit_import_flow_finished(false)
		return false
	_clear_pending_import()
	pending_import_enter_editor = enter_editor
	_import_busy_held = true
	begin_busy_operation(tr("正在导入文件…"))
	match import_service.classify_path(source_path):
		ProjectImportService.ImportKind.PXO:
			var project := import_service.import_pxo(source_path)
			var success := _finish_managed_import(project, source_path, enter_editor)
			_emit_import_flow_finished(success)
			return success
		ProjectImportService.ImportKind.ASEPRITE:
			var project := import_service.import_aseprite(source_path)
			var success := _finish_managed_import(project, source_path, enter_editor)
			_emit_import_flow_finished(success)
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
				_emit_import_flow_finished(false)
				return false
			if _batch_import_total > 1 and _batch_import_mode != -1:
				var batch_canvas := (
					image.get_size()
					if _batch_import_mode == ProjectImportService.ImageMode.LAYER
					else CanvasSizeResolverScript.resolve(image.get_size())
				)
				var batch_project := import_service.import_image(
					source_path, image, _batch_import_mode, batch_canvas
				)
				var batch_ok := _finish_managed_import(batch_project, source_path, enter_editor)
				_emit_import_flow_finished(batch_ok)
				return batch_ok
			pending_import_path = source_path
			pending_import_image = image
			if not is_instance_valid(image_import_mode_dialog):
				_report_import_failure(source_path)
				_clear_pending_import()
				_refresh_gallery_after_partial_batch_if_needed()
				_emit_import_flow_finished(false)
				return false
			if _import_busy_held:
				_import_busy_held = false
				end_busy_operation()
			Global.dialog_open(true)
			image_import_mode_dialog.popup_for_image(
				_batch_import_index, _batch_import_total, source_path.get_file()
			)
			return true
		_:
			Global.popup_error(
				tr("This file type is not supported by the Project Gallery import pipeline.")
			)
			_refresh_gallery_after_partial_batch_if_needed()
			_emit_import_flow_finished(false)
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
	if _operation_in_progress:
		return false
	_operation_in_progress = true
	begin_busy_operation(tr("正在创建画布…"))
	var created := _create_new_project_inner(canvas_size)
	end_busy_operation()
	_operation_in_progress = false
	return created


func _create_new_project_inner(canvas_size: Vector2i) -> bool:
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
		_emit_import_flow_finished(false)
		return
	if (
		_batch_import_total > 1
		and is_instance_valid(image_import_mode_dialog)
		and image_import_mode_dialog.should_apply_to_remaining()
	):
		_batch_import_mode = ProjectImportService.ImageMode.LAYER
		var source_path := pending_import_path
		var image := pending_import_image
		var enter_editor := pending_import_enter_editor
		var canvas_size := image.get_size()
		_import_busy_held = true
		begin_busy_operation(tr("正在导入图层…"))
		var project := import_service.import_image(
			source_path, image, ProjectImportService.ImageMode.LAYER, canvas_size
		)
		_clear_pending_import()
		Global.dialog_open(false)
		var success := _finish_managed_import(project, source_path, enter_editor)
		_emit_import_flow_finished(success)
		return
	pending_new_project_purpose = NewProjectPurpose.IMPORT_LAYER
	# Import-as-layer is a pixel-preserving path. The default project must match
	# the decoded source exactly so a 64×64 sprite opens as a 64×64 project with
	# no preset expansion or resampling. The user may still choose another size.
	var source_size := pending_import_image.get_size()
	if is_instance_valid(image_import_mode_dialog) and image_import_mode_dialog.visible:
		image_import_mode_dialog.hide()
	new_project_dialog.popup_with_size(source_size)


func _on_image_reference_requested() -> void:
	_ensure_editor_ready()
	if pending_import_image == null or pending_import_path.is_empty():
		_clear_pending_import()
		Global.dialog_open(false)
		_emit_import_flow_finished(false)
		return
	if (
		_batch_import_total > 1
		and is_instance_valid(image_import_mode_dialog)
		and image_import_mode_dialog.should_apply_to_remaining()
	):
		_batch_import_mode = ProjectImportService.ImageMode.REFERENCE
	var source_path := pending_import_path
	var image := pending_import_image
	var enter_editor := pending_import_enter_editor
	var canvas_size := CanvasSizeResolverScript.resolve(image.get_size())
	_import_busy_held = true
	begin_busy_operation(tr("正在导入参考图…"))
	var project := import_service.import_image(
		source_path, image, ProjectImportService.ImageMode.REFERENCE, canvas_size
	)
	_clear_pending_import()
	Global.dialog_open(false)
	var success := _finish_managed_import(project, source_path, enter_editor)
	_emit_import_flow_finished(success)


func _on_image_mode_dismissed() -> void:
	_batch_import_mode = -1
	_clear_pending_import()
	Global.dialog_open(false)
	_refresh_gallery_after_partial_batch_if_needed()
	_emit_import_flow_finished(false)


func _on_new_project_create_requested(canvas_size: Vector2i) -> void:
	_ensure_editor_ready()
	if is_instance_valid(new_project_dialog) and new_project_dialog.visible:
		new_project_dialog.hide()
	Global.dialog_open(false)
	if pending_new_project_purpose == NewProjectPurpose.IMPORT_LAYER:
		var source_path := pending_import_path
		var image := pending_import_image
		var enter_editor := pending_import_enter_editor
		_import_busy_held = true
		begin_busy_operation(tr("正在导入图层…"))
		var project := import_service.import_image(
			source_path, image, ProjectImportService.ImageMode.LAYER, canvas_size
		)
		_clear_pending_import()
		pending_new_project_purpose = NewProjectPurpose.NONE
		var success := _finish_managed_import(project, source_path, enter_editor)
		_emit_import_flow_finished(success)
		return
	pending_new_project_purpose = NewProjectPurpose.NONE
	if create_new_project(canvas_size):
		NewProjectDialog.remember_last_created_size(canvas_size)


func _on_new_project_canceled() -> void:
	var canceled_import := pending_new_project_purpose == NewProjectPurpose.IMPORT_LAYER
	if canceled_import:
		_batch_import_mode = -1
		_clear_pending_import()
	pending_new_project_purpose = NewProjectPurpose.NONE
	Global.dialog_open(false)
	if canceled_import:
		_refresh_gallery_after_partial_batch_if_needed()
		_emit_import_flow_finished(false)


func _handoff_document_import(source_path: String, enter_editor: bool) -> bool:
	var project := import_service.import_document(source_path)
	var success := _finish_managed_import(project, source_path, enter_editor)
	_emit_import_flow_finished(success)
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
	var previous_current: Project = Global.current_project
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


static func format_file_size(byte_count: int) -> String:
	if byte_count < 0:
		return "--"
	if byte_count < 1024:
		return "%d B" % byte_count
	if byte_count < 1048576:
		return "%.1f KB" % (float(byte_count) / 1024.0)
	return "%.2f MB" % (float(byte_count) / 1048576.0)


static func format_unix_datetime(unix_time: int) -> String:
	if unix_time <= 0:
		return "--"
	var tz := Time.get_time_zone_from_system()
	var local_unix := unix_time + int(tz.get("bias", 0)) * 60
	var dt := Time.get_datetime_dict_from_unix_time(local_unix)
	return (
		"%04d-%02d-%02d %02d:%02d:%02d"
		% [
			int(dt.get("year", 0)),
			int(dt.get("month", 0)),
			int(dt.get("day", 0)),
			int(dt.get("hour", 0)),
			int(dt.get("minute", 0)),
			int(dt.get("second", 0)),
		]
	)


static func _read_file_byte_length(path: String) -> int:
	if path.is_empty() or not FileAccess.file_exists(path):
		return -1
	var file := FileAccess.open(path, FileAccess.READ)
	if file == null:
		return -1
	return file.get_length()


static func build_recovery_comparison_text(
	entry: ProjectLibraryEntry, formal_path: String, recovery_path: String
) -> String:
	var formal_mtime := entry.modified_time if entry != null else 0
	if formal_mtime <= 0 and not formal_path.is_empty() and FileAccess.file_exists(formal_path):
		formal_mtime = int(FileAccess.get_modified_time(formal_path))
	var formal_size := entry.file_size if entry != null else -1
	if formal_size < 0:
		formal_size = _read_file_byte_length(formal_path)
	var recovery_mtime := (
		int(FileAccess.get_modified_time(recovery_path))
		if not recovery_path.is_empty() and FileAccess.file_exists(recovery_path)
		else 0
	)
	var recovery_size := _read_file_byte_length(recovery_path)
	var project_title: String = (
		formal_path.get_file().get_basename()
		if not formal_path.is_empty()
		else str(TranslationServer.translate("当前作品"))
	)
	return (
		str(
			TranslationServer.translate(
				(
					"检测到作品“%s”存在未合并的恢复副本：\n"
					+ "• 正式文件：%s（大小：%s）\n"
					+ "• 恢复副本：%s（大小：%s）\n\n"
					+ "是否在打开前从恢复副本还原？"
				)
			)
		)
		% [
			project_title,
			format_unix_datetime(formal_mtime),
			format_file_size(formal_size),
			format_unix_datetime(recovery_mtime),
			format_file_size(recovery_size),
		]
	)


func _show_recovery_prompt(entry: ProjectLibraryEntry) -> void:
	pending_recovery_uuid = entry.uuid
	pending_recovery_path = entry.path
	recovery_dialog.dialog_text = build_recovery_comparison_text(
		entry, entry.path, RecoveryStore.recovery_path(entry.uuid)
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
	var project: Project = OpenSave.open_pxo_file(path, false, false)
	EditorEntryTrace.record("03_after_deserialize")
	if project != null and (project.layers.is_empty() or project.frames.is_empty()):
		var bad_index := Global.projects.find(project)
		if bad_index >= 0 and is_instance_valid(Global.tabs) and bad_index < Global.tabs.tab_count:
			Global.tabs.set_block_signals(true)
			Global.tabs.remove_tab(bad_index)
			Global.tabs.set_block_signals(false)
		project.remove()
		project = null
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
		var other: Project = Global.projects[index]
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
		var project: Project = Global.projects[index]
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


func is_busy() -> bool:
	return _busy_depth > 0


func begin_busy_operation(message := "") -> void:
	_busy_depth += 1
	if is_instance_valid(gallery_root):
		gallery_root.set_interaction_locked(&"busy_op", true)
	_ensure_busy_overlay()
	if is_instance_valid(_busy_label):
		_busy_label.text = message if not message.is_empty() else tr("正在处理，请稍候…")
	if is_instance_valid(_busy_layer):
		_busy_layer.visible = true


func end_busy_operation() -> void:
	_busy_depth = maxi(_busy_depth - 1, 0)
	if _busy_depth > 0:
		return
	if is_instance_valid(_busy_layer):
		_busy_layer.visible = false
	if is_instance_valid(gallery_root):
		gallery_root.set_interaction_locked(&"busy_op", false)


func _ensure_busy_overlay() -> void:
	if is_instance_valid(_busy_layer):
		return
	_busy_layer = CanvasLayer.new()
	_busy_layer.name = &"AppShellBusyOverlay"
	_busy_layer.layer = 95
	_busy_layer.visible = false
	add_child(_busy_layer)

	var blocker := ColorRect.new()
	blocker.set_anchors_preset(Control.PRESET_FULL_RECT)
	blocker.color = Color(0.02, 0.03, 0.05, 0.34)
	blocker.mouse_filter = Control.MOUSE_FILTER_STOP
	_busy_layer.add_child(blocker)

	var center := CenterContainer.new()
	center.set_anchors_preset(Control.PRESET_FULL_RECT)
	center.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_busy_layer.add_child(center)

	_busy_panel = PanelContainer.new()
	_busy_panel.mouse_filter = Control.MOUSE_FILTER_IGNORE
	var style := StyleBoxFlat.new()
	style.bg_color = Color(0.11, 0.12, 0.16, 0.94)
	style.border_color = Color(0.32, 0.36, 0.45, 1.0)
	style.set_border_width_all(1)
	style.set_corner_radius_all(10)
	style.content_margin_left = 18.0
	style.content_margin_right = 18.0
	style.content_margin_top = 12.0
	style.content_margin_bottom = 12.0
	_busy_panel.add_theme_stylebox_override(&"panel", style)
	center.add_child(_busy_panel)

	_busy_label = Label.new()
	_busy_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_busy_label.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	_busy_label.add_theme_color_override(&"font_color", Color.WHITE)
	_busy_label.text = tr("正在处理，请稍候…")
	_busy_panel.add_child(_busy_label)


func _on_save_succeeded(_project: Project, reason: String) -> void:
	if not managed_mode or mode != Mode.EDITOR:
		return
	if reason in ["autosave", "shortcut_save", "forced"]:
		show_save_toast(tr("已保存"))


func show_save_toast(message: String, duration := 1.5) -> void:
	_ensure_save_toast()
	if not is_instance_valid(_save_toast_layer) or not is_instance_valid(_save_toast_label):
		return
	_save_toast_generation += 1
	var generation := _save_toast_generation
	_save_toast_label.text = message
	_save_toast_layer.visible = true
	if is_instance_valid(_save_toast_panel):
		_save_toast_panel.modulate = Color(1.0, 1.0, 1.0, 0.0)
		if is_instance_valid(_save_toast_tween):
			_save_toast_tween.kill()
		_save_toast_tween = create_tween()
		_save_toast_tween.tween_property(_save_toast_panel, "modulate:a", 1.0, 0.15)
		_save_toast_tween.tween_interval(maxf(duration, 0.2))
		_save_toast_tween.tween_property(_save_toast_panel, "modulate:a", 0.0, 0.25)
		_save_toast_tween.tween_callback(_hide_save_toast_if_current.bind(generation))


func _hide_save_toast_if_current(generation: int) -> void:
	if generation != _save_toast_generation:
		return
	if is_instance_valid(_save_toast_layer):
		_save_toast_layer.visible = false


func _ensure_save_toast() -> void:
	if is_instance_valid(_save_toast_layer):
		return
	_save_toast_layer = CanvasLayer.new()
	_save_toast_layer.name = &"EditorSaveToastLayer"
	_save_toast_layer.layer = 92
	_save_toast_layer.visible = false
	add_child(_save_toast_layer)

	var anchor := Control.new()
	anchor.set_anchors_preset(Control.PRESET_TOP_WIDE)
	anchor.offset_top = 48.0
	anchor.offset_bottom = 84.0
	anchor.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_save_toast_layer.add_child(anchor)

	var center := CenterContainer.new()
	center.set_anchors_preset(Control.PRESET_FULL_RECT)
	center.mouse_filter = Control.MOUSE_FILTER_IGNORE
	anchor.add_child(center)

	_save_toast_panel = PanelContainer.new()
	_save_toast_panel.mouse_filter = Control.MOUSE_FILTER_IGNORE
	var style := StyleBoxFlat.new()
	style.bg_color = Color(0.10, 0.12, 0.16, 0.86)
	style.border_color = Color(0.32, 0.72, 0.50, 0.85)
	style.set_border_width_all(1)
	style.set_corner_radius_all(14)
	style.content_margin_left = 14.0
	style.content_margin_right = 14.0
	style.content_margin_top = 5.0
	style.content_margin_bottom = 5.0
	_save_toast_panel.add_theme_stylebox_override(&"panel", style)
	center.add_child(_save_toast_panel)

	_save_toast_label = Label.new()
	_save_toast_label.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_save_toast_label.add_theme_font_size_override(&"font_size", 13)
	_save_toast_label.add_theme_color_override(&"font_color", Color(0.92, 0.98, 0.94, 1.0))
	_save_toast_panel.add_child(_save_toast_label)


func _ensure_save_failure_dialog() -> void:
	if is_instance_valid(_save_failure_dialog):
		return
	_save_failure_dialog = ConfirmationDialog.new()
	_save_failure_dialog.name = &"SaveFailureEscapeDialog"
	_save_failure_dialog.title = tr("保存失败")
	_save_failure_dialog.ok_button_text = tr("重试保存")
	_save_failure_dialog.cancel_button_text = tr("继续编辑")
	_save_failure_dialog.add_button(tr("导出 .pxo 备份"), false, &"export_backup")
	_save_failure_dialog.add_button(tr("放弃改动并返回"), false, &"discard_and_leave")
	_save_failure_dialog.confirmed.connect(_on_save_failure_retry_pressed)
	_save_failure_dialog.custom_action.connect(_on_save_failure_custom_action)
	_save_failure_dialog.canceled.connect(_on_save_failure_canceled)
	add_child(_save_failure_dialog)


func _show_save_failure_escape_dialog() -> void:
	_ensure_save_failure_dialog()
	if not is_instance_valid(_save_failure_dialog):
		return
	var err_code := save_coordinator.last_error if is_instance_valid(save_coordinator) else FAILED
	var project_name: String = (
		(Global.current_project as Project).name if Global.current_project != null else tr("当前作品")
	)
	_save_failure_dialog.dialog_text = (
		tr("离开画布前无法保存作品“%s”（错误码 %s：%s）。\n" + "你可以重试保存、先导出临时 .pxo 备份，或放弃未保存改动并返回作品库。")
		% [project_name, err_code, error_string(err_code)]
	)
	Global.dialog_open(true)
	_save_failure_dialog.popup_centered_clamped()


func _on_save_failure_retry_pressed() -> void:
	Global.dialog_open(false)
	return_home()


func _on_save_failure_custom_action(action: StringName) -> void:
	if action == &"discard_and_leave":
		force_leave_editor_discarding_unsaved()
		return
	if action == &"export_backup":
		_export_emergency_backup()


func _on_save_failure_canceled() -> void:
	Global.dialog_open(false)


func _export_emergency_backup(
	backup_dir := "user://backups", share_plugin_override: Object = null
) -> Dictionary:
	var project: Project = Global.current_project
	if project == null:
		return {"ok": false, "status": "no_project", "backup_path": ""}
	if is_instance_valid(save_coordinator):
		save_coordinator.commit_pending_transform_if_needed(project)
	elif (
		is_instance_valid(Global.canvas)
		and is_instance_valid(Global.canvas.selection)
		and is_instance_valid(Global.canvas.selection.transformation_handles)
		and Global.canvas.selection.transformation_handles.is_transforming()
	):
		Global.canvas.selection.transform_content_confirm(project)
	var safe_name := ProjectFactoryScript.StoragePolicy.sanitize_project_name(project.name)
	if not DirAccess.dir_exists_absolute(backup_dir):
		DirAccess.make_dir_recursive_absolute(backup_dir)
	var base_stamp := int(Time.get_unix_time_from_system())
	var backup_path := backup_dir.path_join("emergency_%s_%d.pxo" % [safe_name, base_stamp])
	var collision_index := 1
	while FileAccess.file_exists(backup_path):
		collision_index += 1
		backup_path = backup_dir.path_join(
			"emergency_%s_%d_%d.pxo" % [safe_name, base_stamp, collision_index]
		)
	# 紧急备份仅写出纯快照（autosave=true, quiet=true），绝不改写正式路径、名称、已修改标记或恢复槽。
	var saved := OpenSave.save_pxo_file(backup_path, true, false, project, true)
	if not saved or not RecoveryStore.validate_snapshot(backup_path, project.project_uuid):
		if FileAccess.file_exists(backup_path):
			DirAccess.remove_absolute(backup_path)
		if is_instance_valid(Global.error_dialog):
			Global.popup_error(tr("未能导出紧急 .pxo 备份，请检查设备剩余存储空间。"))
		return {"ok": false, "status": "write_failed", "backup_path": ""}
	if ShareService.is_share_export_platform() or share_plugin_override != null:
		var outcome: Dictionary
		if share_plugin_override != null:
			outcome = await ShareService.share_file_with_plugin_outcome_and_wait(
				share_plugin_override, backup_path, tr("紧急备份 .pxo")
			)
		else:
			outcome = await ShareService.share_file_with_outcome_and_wait(
				backup_path, tr("紧急备份 .pxo")
			)
		var share_status := str(outcome.get("status", "failed"))
		if share_status == "completed" or share_status == "started":
			if is_instance_valid(Global.error_dialog):
				Global.popup_error(
					(
						tr("紧急备份已导出并分享，原作品仍未保存，修复问题后请继续重试保存。\n本地备份：%s")
						% ProjectSettings.globalize_path(backup_path)
					)
				)
			return {"ok": true, "status": share_status, "backup_path": backup_path}
		if share_status == "canceled":
			if is_instance_valid(Global.error_dialog):
				Global.popup_error(
					(
						tr("已取消分享紧急备份。本地备份已保留，原作品仍未保存：\n%s")
						% ProjectSettings.globalize_path(backup_path)
					)
				)
			return {"ok": false, "status": "canceled", "backup_path": backup_path}
		if is_instance_valid(Global.error_dialog):
			Global.popup_error(
				(
					tr("未能完成分享紧急备份，但本地备份已写入：\n%s")
					% ProjectSettings.globalize_path(backup_path)
				)
			)
		return {"ok": false, "status": "share_failed", "backup_path": backup_path}
	if is_instance_valid(Global.error_dialog):
		Global.popup_error(tr("已导出紧急备份：\n%s") % ProjectSettings.globalize_path(backup_path))
	return {"ok": true, "status": "local_saved", "backup_path": backup_path}


func _ensure_corrupted_recovery_dialog() -> void:
	if is_instance_valid(_corrupted_recovery_dialog):
		return
	_corrupted_recovery_dialog = ConfirmationDialog.new()
	_corrupted_recovery_dialog.name = &"CorruptedProjectRecoveryDialog"
	_corrupted_recovery_dialog.title = tr("恢复历史版本")
	_corrupted_recovery_dialog.ok_button_text = tr("另存为新作品并打开")
	_corrupted_recovery_dialog.cancel_button_text = tr("取消")
	_corrupted_recovery_dialog.confirmed.connect(_on_corrupted_recovery_confirmed)
	_corrupted_recovery_dialog.canceled.connect(_on_corrupted_recovery_canceled)
	add_child(_corrupted_recovery_dialog)


func _show_corrupted_recovery_prompt(
	entry: ProjectLibraryEntry, recoverable: Dictionary
) -> void:
	_ensure_corrupted_recovery_dialog()
	if not is_instance_valid(_corrupted_recovery_dialog):
		return
	if is_instance_valid(Global.error_dialog) and Global.error_dialog.visible:
		Global.error_dialog.hide()
	_pending_corrupted_entry_path = entry.path
	_pending_corrupted_uuid = str(recoverable.get("uuid", ""))
	_pending_corrupted_source_path = str(recoverable.get("source_path", ""))
	var kind_label := (
		tr("待合并的恢复副本")
		if str(recoverable.get("kind", "")) == "recovery"
		else tr("上一有效保存版本")
	)
	var project_name := entry.path.get_file().get_basename()
	_corrupted_recovery_dialog.dialog_text = (
		tr(
			"正式作品文件“%s”已损坏，无法直接打开。\n\n"
			+ "系统检测到一份已通过校验的%s（%s）。\n"
			+ "是否将其另存为新作品并打开？（不会覆盖原损坏文件）"
		)
		% [
			project_name,
			kind_label,
			format_unix_datetime(FileAccess.get_modified_time(_pending_corrupted_source_path)),
		]
	)
	Global.dialog_open(true)
	_corrupted_recovery_dialog.popup_centered_clamped()


func _on_corrupted_recovery_confirmed() -> void:
	var original_path := _pending_corrupted_entry_path
	var expected_uuid := _pending_corrupted_uuid
	var source_path := _pending_corrupted_source_path
	_clear_pending_corrupted_recovery()
	Global.dialog_open(false)
	if original_path.is_empty() or expected_uuid.is_empty() or source_path.is_empty():
		return
	var target_dir := original_path.get_base_dir()
	var reserved: Dictionary = {}
	if is_instance_valid(gallery_root) and gallery_root.library != null:
		for existing in gallery_root.library.scan(false):
			if not existing.uuid.is_empty():
				reserved[existing.uuid] = true
		if gallery_root.library.trash_store != null:
			for trashed_uuid in gallery_root.library.trash_store.list_reserved_uuids():
				reserved[trashed_uuid] = true
	var result := RecoveryStore.recover_snapshot_to_new_project(
		source_path, expected_uuid, target_dir, original_path.get_file().get_basename(), reserved
	)
	if not bool(result.get("ok", false)):
		var err := int(result.get("error", FAILED))
		if is_instance_valid(Global.error_dialog):
			Global.popup_error(
				tr("无法从历史版本恢复该作品（错误码 %s：%s）。") % [err, error_string(err)]
			)
		return
	if is_instance_valid(gallery_root):
		gallery_root.refresh()
	_open_formal_project(str(result.get("path", "")))


func _on_corrupted_recovery_canceled() -> void:
	_clear_pending_corrupted_recovery()
	Global.dialog_open(false)


func _clear_pending_corrupted_recovery() -> void:
	_pending_corrupted_entry_path = ""
	_pending_corrupted_uuid = ""
	_pending_corrupted_source_path = ""
