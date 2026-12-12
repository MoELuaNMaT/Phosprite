class_name ProjectSaveCoordinator
extends Node

signal save_succeeded(project: Project, reason: String)
signal save_failed(project: Project, reason: String, error: Error)

const StoragePolicy := preload("res://src/PlatformServices/StoragePolicy.gd")
const ProjectFactoryScript := preload("res://src/ProjectLibrary/ProjectFactory.gd")
const ProjectIdentityScript := preload("res://src/ProjectLibrary/ProjectIdentity.gd")
const RecoveryStore := preload("res://src/ProjectLibrary/ProjectRecoveryStore.gd")

const IDLE_SAVE_DELAY_MSEC := 2000
const MAX_DIRTY_AGE_MSEC := 30000
const MAX_FAILURE_BACKOFF_MSEC := 60000

var managed_storage_enabled := false
var managed_mode := false
var projects_directory := StoragePolicy.PROJECTS_DIRECTORY
var show_errors := true
var last_error := OK

var _states: Dictionary = {}


func configure(
	enabled: bool, directory := StoragePolicy.PROJECTS_DIRECTORY, report_errors := true
) -> void:
	managed_storage_enabled = enabled
	managed_mode = enabled
	projects_directory = directory
	show_errors = report_errors


func _ready() -> void:
	if not Global.project_data_changed.is_connected(_on_project_data_changed):
		Global.project_data_changed.connect(_on_project_data_changed)


func _exit_tree() -> void:
	if Global.project_data_changed.is_connected(_on_project_data_changed):
		Global.project_data_changed.disconnect(_on_project_data_changed)


func _can_auto_persist(project: Project) -> bool:
	return (
		project != null
		and not project.is_transient
		and not ProjectFactoryScript.is_placeholder_project(project)
		and not project.save_path.is_empty()
	)


func _process(_delta: float) -> void:
	if not managed_storage_enabled:
		return
	var now_msec := Time.get_ticks_msec()
	for project: Project in Global.projects:
		if not _can_auto_persist(project):
			continue
		if not project.has_changed:
			_reset_dirty_window(project)
			continue
		if _is_save_due(project, now_msec):
			flush_project(project, "autosave")


func mark_project_dirty(project: Project, now_msec := -1) -> void:
	if project == null or project.is_transient or not managed_storage_enabled:
		return
	var timestamp := Time.get_ticks_msec() if now_msec < 0 else now_msec
	var state := _state_for(project)
	state["generation"] = int(state["generation"]) + 1
	if int(state["first_dirty_msec"]) < 0:
		state["first_dirty_msec"] = timestamp
	state["last_dirty_msec"] = timestamp


func has_active_transform_preview(project: Project) -> bool:
	if project == null or project != Global.current_project:
		return false
	if not is_instance_valid(Global.canvas) or not is_instance_valid(Global.canvas.selection):
		return false
	var handles: TransformationHandles = Global.canvas.selection.transformation_handles
	return is_instance_valid(handles) and handles.is_transforming()


func commit_pending_transform_if_needed(project: Project) -> bool:
	if not has_active_transform_preview(project):
		return false
	Global.canvas.selection.transform_content_confirm(project)
	return true


func is_save_due(project: Project, now_msec := -1) -> bool:
	if not managed_storage_enabled or not _can_auto_persist(project) or not project.has_changed:
		return false
	if has_active_transform_preview(project):
		return false
	var state := _state_for(project)
	if bool(state["saving"]):
		return false
	var first_dirty := int(state["first_dirty_msec"])
	var last_dirty := int(state["last_dirty_msec"])
	if first_dirty < 0 or last_dirty < 0:
		return false
	var timestamp := Time.get_ticks_msec() if now_msec < 0 else now_msec
	var retry_not_before := int(state.get("retry_not_before_msec", -1))
	if retry_not_before >= 0 and timestamp < retry_not_before:
		return false
	return (
		timestamp - last_dirty >= IDLE_SAVE_DELAY_MSEC
		or timestamp - first_dirty >= MAX_DIRTY_AGE_MSEC
	)


func get_retry_not_before_msec(project: Project) -> int:
	if project == null or not _states.has(project.project_uuid):
		return -1
	return int((_states[project.project_uuid] as Dictionary).get("retry_not_before_msec", -1))


func flush_project(
	project: Project, reason := "forced", target_path_override := "", now_msec := -1
) -> bool:
	if project == null or project.is_transient or not managed_storage_enabled:
		return true
	if target_path_override.is_empty() and not _can_auto_persist(project):
		_reset_dirty_window(project)
		return true
	if has_active_transform_preview(project):
		if reason == "autosave":
			# 选区移动/浮动变换预览期间底图存在临时镂空，延后普通自动保存直到确认变换。
			return false
		commit_pending_transform_if_needed(project)
	if not project.has_changed:
		_reset_dirty_window(project)
		return true
	if not ProjectIdentityScript.is_valid_uuid(project.project_uuid):
		project.project_uuid = ProjectIdentityScript.generate_uuid()
	if not ProjectIdentityScript.is_valid_uuid(project.project_uuid):
		return _fail_save(project, reason, ERR_CANT_CREATE, now_msec)

	var state := _state_for(project)
	if int(state["first_dirty_msec"]) < 0:
		mark_project_dirty(project, now_msec)
		state = _state_for(project)
	if bool(state["saving"]):
		return false

	var directory_error := _ensure_projects_directory()
	if directory_error != OK:
		return _fail_save(project, reason, directory_error, now_msec)
	var recovery_error := RecoveryStore.ensure_directory()
	if recovery_error != OK:
		return _fail_save(project, reason, recovery_error, now_msec)

	var target_path := (
		target_path_override if not target_path_override.is_empty() else _target_path(project)
	)
	if target_path.is_empty():
		return _fail_save(project, reason, ERR_INVALID_PARAMETER, now_msec)
	var staged_path := RecoveryStore.staging_path(project.project_uuid)
	if staged_path.is_empty():
		return _fail_save(project, reason, ERR_INVALID_PARAMETER, now_msec)

	RecoveryStore.remove_staging(project.project_uuid)
	state["saving"] = true
	var start_generation := int(state["generation"])
	var snapshot_saved := OpenSave.save_pxo_file(staged_path, true, false, project, true)
	if not snapshot_saved:
		state["saving"] = false
		RecoveryStore.remove_staging(project.project_uuid)
		return _fail_save(project, reason, ERR_CANT_CREATE, now_msec)
	if not RecoveryStore.validate_snapshot(staged_path, project.project_uuid):
		state["saving"] = false
		RecoveryStore.remove_staging(project.project_uuid)
		return _fail_save(project, reason, ERR_FILE_CORRUPT, now_msec)

	var install_error := RecoveryStore.install_staging(project.project_uuid, true)
	if install_error != OK:
		state["saving"] = false
		RecoveryStore.remove_staging(project.project_uuid)
		return _fail_save(project, reason, install_error, now_msec)

	var commit_error := RecoveryStore.commit_to_project(project.project_uuid, target_path, true)
	if commit_error != OK:
		state["saving"] = false
		return _fail_save(project, reason, commit_error, now_msec)

	ProjectFactoryScript.mark_placeholder_project(project, false)
	var generation_is_current := int(state["generation"]) == start_generation
	OpenSave.finalize_project_save(target_path, project, false, generation_is_current)
	state["saving"] = false
	state["error_reported"] = false
	state["failure_count"] = 0
	state["retry_not_before_msec"] = -1
	last_error = OK
	save_succeeded.emit(project, reason)
	if generation_is_current:
		_reset_dirty_window(project)
		return true
	var last_dirty := int(state["last_dirty_msec"])
	state["first_dirty_msec"] = Time.get_ticks_msec() if last_dirty < 0 else last_dirty
	return reason == "autosave"


func reset_error_reported(project: Project) -> void:
	if project == null or not _states.has(project.project_uuid):
		return
	var state := _states[project.project_uuid] as Dictionary
	state["error_reported"] = false
	state["retry_not_before_msec"] = -1


## 显式丢弃内存中的未保存改动标记，清理本次待恢复副本，保留磁盘正式工程与历史上一版本。
func discard_unsaved_changes(project: Project) -> void:
	if project == null:
		return
	project.has_changed = false
	_reset_dirty_window(project)
	reset_error_reported(project)
	if ProjectIdentityScript.is_valid_uuid(project.project_uuid):
		RecoveryStore.remove_staging(project.project_uuid)
		RecoveryStore.discard(project.project_uuid, false)


func forget_project(project: Project, discard_recovery := false) -> void:
	if project == null:
		return
	_states.erase(project.project_uuid)
	RecoveryStore.remove_staging(project.project_uuid)
	if discard_recovery:
		RecoveryStore.discard(project.project_uuid, true)


func flush_all(reason := "forced") -> bool:
	if not managed_storage_enabled:
		return true
	var success := true
	for project: Project in Global.projects:
		if not _can_auto_persist(project):
			continue
		if reason != "autosave":
			commit_pending_transform_if_needed(project)
		if project.has_changed and not flush_project(project, reason):
			success = false
	return success


func flush_before_leaving_editor() -> bool:
	return flush_all("leave_editor")


func can_switch_project(current_project: Project, _next_project: Project) -> bool:
	if not managed_storage_enabled or not _can_auto_persist(current_project):
		return true
	return flush_project(current_project, "switch_project")


func _on_project_data_changed(project: Project) -> void:
	if not _can_auto_persist(project):
		return
	mark_project_dirty(project)


func _is_save_due(project: Project, now_msec: int) -> bool:
	return is_save_due(project, now_msec)


func _state_for(project: Project) -> Dictionary:
	var key := project.project_uuid
	if not _states.has(key):
		_states[key] = {
			"generation": 0,
			"first_dirty_msec": -1,
			"last_dirty_msec": -1,
			"saving": false,
			"error_reported": false,
			"failure_count": 0,
			"retry_not_before_msec": -1,
		}
	return _states[key] as Dictionary


func _reset_dirty_window(project: Project) -> void:
	if project == null or not _states.has(project.project_uuid):
		return
	var state := _states[project.project_uuid] as Dictionary
	state["first_dirty_msec"] = -1
	state["last_dirty_msec"] = -1
	state["failure_count"] = 0
	state["retry_not_before_msec"] = -1


func _ensure_projects_directory() -> Error:
	if DirAccess.dir_exists_absolute(projects_directory):
		return OK
	return DirAccess.make_dir_recursive_absolute(projects_directory)


func _target_path(project: Project) -> String:
	return project.save_path


static func format_save_reason(reason: String) -> String:
	match reason:
		"autosave":
			return TranslationServer.translate("自动保存")
		"leave_editor":
			return TranslationServer.translate("离开画布")
		"shortcut_save":
			return TranslationServer.translate("手动保存")
		"switch_project":
			return TranslationServer.translate("切换作品")
		"new_project":
			return TranslationServer.translate("新建作品")
		"single_project_handoff":
			return TranslationServer.translate("切换活动作品")
		"forced":
			return TranslationServer.translate("保存改动")
		_:
			return reason if not reason.is_empty() else TranslationServer.translate("保存操作")


static func failure_backoff_msec_for_attempt(failure_count: int) -> int:
	var clamped_shift := clampi(failure_count, 1, 5)
	return mini(IDLE_SAVE_DELAY_MSEC * (1 << clamped_shift), MAX_FAILURE_BACKOFF_MSEC)


func _fail_save(project: Project, reason: String, error: Error, now_msec := -1) -> bool:
	last_error = error
	var state := _state_for(project)
	state["saving"] = false
	var failure_count := int(state.get("failure_count", 0)) + 1
	state["failure_count"] = failure_count
	var timestamp := Time.get_ticks_msec() if now_msec < 0 else now_msec
	state["first_dirty_msec"] = timestamp
	state["last_dirty_msec"] = timestamp
	state["retry_not_before_msec"] = timestamp + failure_backoff_msec_for_attempt(failure_count)
	var is_autosave := reason == "autosave"
	if show_errors:
		if is_autosave:
			if not bool(state["error_reported"]):
				state["error_reported"] = true
				Global.popup_error(
					(
						tr("无法保存作品“%s”（%s），错误码 %s（%s）")
						% [project.name, format_save_reason(reason), error, error_string(error)]
					)
				)
		elif reason != "leave_editor":
			# 交互式主动保存绝不被历史 autosave 报错标记静默吞掉；
			# leave_editor 由 AppShellController 统一弹出带备份/放弃逃生选项的对话框。
			Global.popup_error(
				(
					tr("无法保存作品“%s”（%s），错误码 %s（%s）")
					% [project.name, format_save_reason(reason), error, error_string(error)]
				)
			)
	save_failed.emit(project, reason, error)
	return false
