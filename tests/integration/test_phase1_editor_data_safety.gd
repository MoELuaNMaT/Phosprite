extends "res://tests/test_base.gd"

## 第一阶段（数据安全与保存/恢复核心修复）集成测试：
## 覆盖 P0-01、P0-02、P1-01、P1-03、P1-04（DrawingAlgos 撤销检查）、
## P1-06（data.json 部分损坏恢复）与 P1-07（导入 + 回收站全流程）。

const AppShellScript := preload("res://src/AppShell/AppShellController.gd")
const SaveCoordinatorScript := preload("res://src/ProjectLibrary/ProjectSaveCoordinator.gd")
const ProjectFactoryScript := preload("res://src/ProjectLibrary/ProjectFactory.gd")
const ProjectIdentityScript := preload("res://src/ProjectLibrary/ProjectIdentity.gd")
const ProjectLibraryScript := preload("res://src/ProjectLibrary/ProjectLibrary.gd")
const RecoveryStore := preload("res://src/ProjectLibrary/ProjectRecoveryStore.gd")
const ImportServiceScript := preload("res://src/ProjectLibrary/ProjectImportService.gd")
const ShareService := preload("res://src/PlatformServices/ShareService.gd")
const GalleryScene := preload("res://src/UI/ProjectGallery/ProjectGallery.tscn")
const ProjectPropertiesScene := preload("res://src/UI/Dialogs/ProjectProperties.tscn")

const TEST_ROOT := "user://phase1_integration_safety_tests"

var _created_projects: Array[Project] = []
var _created_uuids: Array[String] = []
var _recorded_paths: Array[String] = []
var _saved_index := 0


class MockSharePlugin:
	extends Object
	signal share_completed(activity_type: String)
	signal share_canceled
	signal share_failed(message: String)

	var next_outcome := "completed"

	func share_file(_path: String, _title: String) -> bool:
		match next_outcome:
			"completed":
				share_completed.emit("com.apple.UIKit.activity.SaveToFiles")
			"canceled":
				share_canceled.emit()
			"failed":
				share_failed.emit("mock share failed")
		return true


func teardown() -> void:
	var switch_guard := Global.project_switch_guard
	Global.project_switch_guard = Callable()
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
	var fallback_index := -1
	for i in Global.projects.size():
		if not _created_projects.has(Global.projects[i]):
			fallback_index = i
			break
	if fallback_index >= 0:
		Global.current_project_index = fallback_index
		if has_tabs and fallback_index < Global.tabs.tab_count:
			Global.tabs.current_tab = fallback_index
	for project in _created_projects:
		if is_instance_valid(project) and Global.projects.has(project):
			var idx := Global.projects.find(project)
			if idx >= 0 and has_tabs and idx < Global.tabs.tab_count:
				Global.tabs.remove_tab(idx)
			project.remove()
	_created_projects.clear()
	if has_tabs:
		Global.tabs.set_block_signals(true)
	for index in range(Global.projects.size() - 1, -1, -1):
		var surviving: Project = Global.projects[index]
		if surviving == null or surviving.layers.is_empty() or surviving.frames.is_empty():
			if has_tabs and index < Global.tabs.tab_count:
				Global.tabs.remove_tab(index)
			if surviving != null:
				surviving.remove()
			else:
				Global.projects.remove_at(index)
	if Global.projects.is_empty():
		var replacement := ProjectFactoryScript.create_blank_project(
			tr("untitled"), ProjectFactoryScript.DEFAULT_SIZE
		)
		if replacement != null:
			Global.projects.append(replacement)
	if has_tabs:
		while Global.tabs.tab_count > Global.projects.size():
			Global.tabs.remove_tab(Global.tabs.tab_count - 1)
		while Global.tabs.tab_count < Global.projects.size():
			var proj_for_tab: Project = Global.projects[Global.tabs.tab_count]
			Global.tabs.add_tab(proj_for_tab.name if proj_for_tab != null else tr("untitled"))
		Global.tabs.set_block_signals(false)
	if not Global.projects.is_empty():
		var next_idx := clampi(_saved_index, 0, Global.projects.size() - 1)
		Global.current_project_index = next_idx
		if has_tabs and next_idx < Global.tabs.tab_count:
			Global.tabs.current_tab = next_idx
	Global.project_switch_guard = switch_guard
	for uuid in _created_uuids:
		RecoveryStore.remove_staging(uuid)
		RecoveryStore.discard(uuid, true)
	_created_uuids.clear()
	for p in _recorded_paths:
		RecoveryStore.forget_path_record(p)
	_recorded_paths.clear()
	ShareService.reset_all_share_directories()
	Global.dialog_open(false)
	_remove_tree(TEST_ROOT)


func test_p0_01_selection_move_and_floating_paste_save_safety() -> void:
	_remove_tree(TEST_ROOT)
	DirAccess.make_dir_recursive_absolute(TEST_ROOT)
	_saved_index = Global.current_project_index

	var project := ProjectFactoryScript.create_blank_project("P0Selection", Vector2i(8, 8))
	project.project_uuid = ProjectIdentityScript.generate_uuid()
	_created_uuids.append(project.project_uuid)
	var formal_path := TEST_ROOT.path_join("P0Selection.pxo")
	_recorded_paths.append(formal_path)
	project.save_path = formal_path
	Global.projects.append(project)
	_created_projects.append(project)
	Global.current_project_index = Global.projects.find(project)
	await tree.process_frame

	var cel := project.frames[0].cels[0] as PixelCel
	cel.get_image().set_pixel(1, 1, Color.RED)
	cel.get_image().set_pixel(6, 6, Color.BLUE)
	cel.update_texture()
	project.has_changed = true

	var coordinator := SaveCoordinatorScript.new()
	coordinator.configure(true, TEST_ROOT, false)
	tree.current_scene.add_child(coordinator)
	check_true(coordinator.flush_project(project, "forced"), "初始保存应成功")

	# 1. 框选 (1,1) 并同步选区状态后再启动移动变换（底图 (1,1) 会被临时清空）
	var selection: SelectionNode = Global.canvas.selection
	selection.select_rect(Rect2i(1, 1, 1, 1))
	project.selection_map_changed()
	var handles: TransformationHandles = selection.transformation_handles
	handles.begin_transform(null, project)
	handles.preview_transform = handles.preview_transform.translated(Vector2(2, 0))
	check_true(handles.is_transforming(), "选区移动应处于活跃变换预览中")
	check_eq(cel.get_image().get_pixel(1, 1).a, 0.0, "预览期间底图原位置被临时清空")

	# 制造未保存标记，测试 2 秒普通自动保存必须延后，不能把空洞写入磁盘
	project.has_changed = true
	coordinator.mark_project_dirty(project, 0)
	check_true(
		not coordinator.is_save_due(project, 5000),
		"变换预览期间普通自动保存必须延后",
	)
	check_true(
		not coordinator.flush_project(project, "autosave"),
		"变换预览期间 autosave 必须跳过写盘",
	)

	var disk_during_preview: Project = OpenSave.open_pxo_file(formal_path, false, false, true)
	check_true(disk_during_preview != null, "预览期磁盘正式文件应保持完整")
	if disk_during_preview != null:
		var disk_cel := disk_during_preview.frames[0].cels[0] as PixelCel
		check_eq(disk_cel.get_image().get_pixel(1, 1), Color.RED, "预览期磁盘不得写入空洞")
		disk_during_preview.remove()

	# 2. 切后台/离开保存必须先确认变换再写盘，磁盘应拿到目标位置像素且无丢失
	check_true(coordinator.flush_project(project, "background"), "后台保存应先确认变换再落盘")
	check_true(not handles.is_transforming(), "后台保存后变换预览应已确认结束")
	var disk_after_bg: Project = OpenSave.open_pxo_file(formal_path, false, false, true)
	check_true(disk_after_bg != null, "后台保存后磁盘文件应可读")
	if disk_after_bg != null:
		var bg_cel := disk_after_bg.frames[0].cels[0] as PixelCel
		check_eq(bg_cel.get_image().get_pixel(3, 1), Color.RED, "移动后的像素应完整落盘到目标位置")
		check_eq(bg_cel.get_image().get_pixel(6, 6), Color.BLUE, "未移动像素应保持完整")
		disk_after_bg.remove()

	# 3. 干净项目上的浮动粘贴（has_changed == false）：离开/后台保存不可跳过
	check_true(not project.has_changed, "保存后项目应处于干净状态")
	var paste_img := Image.create(1, 1, false, project.get_image_format())
	paste_img.fill(Color.GREEN)
	project.selection_map.clear()
	selection.select_rect(Rect2i(0, 0, 1, 1))
	project.selection_map_changed()
	selection.is_pasting = true
	selection._paste_target_cels = [cel]
	selection.undo_data = selection.get_undo_data(true)
	handles.begin_transform(paste_img, project)
	handles.preview_transform = handles.preview_transform.translated(Vector2(4, 4))
	check_true(coordinator.flush_before_leaving_editor(), "干净项目浮动粘贴离开画布时必须提交并保存")
	var disk_after_paste: Project = OpenSave.open_pxo_file(formal_path, false, false, true)
	check_true(disk_after_paste != null, "浮动粘贴保存后应可读")
	if disk_after_paste != null:
		var paste_cel := disk_after_paste.frames[0].cels[0] as PixelCel
		check_eq(paste_cel.get_image().get_pixel(4, 4), Color.GREEN, "浮动粘贴像素必须已写入正式文件")
		disk_after_paste.remove()

	coordinator.queue_free()


func test_p0_02_emergency_backup_does_not_hijack_formal_path_or_dirty_state() -> void:
	_remove_tree(TEST_ROOT)
	var projects_dir := TEST_ROOT.path_join("projects")
	var backups_dir := TEST_ROOT.path_join("backups")
	DirAccess.make_dir_recursive_absolute(projects_dir)
	DirAccess.make_dir_recursive_absolute(backups_dir)
	_saved_index = Global.current_project_index

	var formal_path := projects_dir.path_join("Hero.pxo")
	var project := ProjectFactoryScript.create_blank_project("Hero", Vector2i(8, 8))
	project.project_uuid = ProjectIdentityScript.generate_uuid()
	_created_uuids.append(project.project_uuid)
	_recorded_paths.append(formal_path)
	Global.projects.append(project)
	_created_projects.append(project)
	Global.current_project_index = Global.projects.find(project)
	await tree.process_frame

	var coordinator := SaveCoordinatorScript.new()
	coordinator.configure(true, projects_dir, false)
	tree.current_scene.add_child(coordinator)

	project.save_path = formal_path
	project.has_changed = true
	check_true(coordinator.flush_project(project, "forced"), "初始正式保存应成功")

	# 模拟第二次改动但正式目录提交失败，留下待恢复副本
	var cel := project.frames[0].cels[0] as PixelCel
	cel.get_image().set_pixel(0, 0, Color.RED)
	project.save_path = TEST_ROOT.path_join("missing_parent/Hero.pxo")
	project.has_changed = true
	check_true(not coordinator.flush_project(project, "leave_editor"), "正式路径不可写时应保存失败")
	check_true(RecoveryStore.has_pending_recovery(project.project_uuid), "失败后应保留待恢复副本")

	var shell := AppShellScript.new()
	shell.save_coordinator = coordinator
	tree.current_scene.add_child(shell)

	var plugin := MockSharePlugin.new()
	plugin.next_outcome = "canceled"
	var backup_result: Dictionary = await shell._export_emergency_backup(backups_dir, plugin)
	check_true(not bool(backup_result.get("ok", true)), "取消分享时不应判定导出完成")
	check_eq(str(backup_result.get("status", "")), "canceled", "取消分享应返回 canceled 状态")
	var backup_path := str(backup_result.get("backup_path", ""))
	check_file_exists(backup_path, "取消分享后本地紧急备份快照仍应写入")
	check_true(
		RecoveryStore.validate_snapshot(backup_path, project.project_uuid),
		"紧急备份文件本身应通过完整快照校验",
	)
	check_eq(project.name, "Hero", "紧急备份不得篡改原作品名称")
	check_eq(
		project.save_path,
		TEST_ROOT.path_join("missing_parent/Hero.pxo"),
		"紧急备份不得抢占原作品 save_path",
	)
	check_true(project.has_changed, "紧急备份不得清除原作品 has_changed 标记")
	check_true(
		RecoveryStore.has_pending_recovery(project.project_uuid),
		"紧急备份不得清除原作品待恢复副本",
	)

	# 恢复正式目录后重试保存仍可更新原作品
	project.save_path = formal_path
	check_true(coordinator.flush_project(project, "forced"), "取消分享后恢复路径重试保存应成功")
	var reopened: Project = OpenSave.open_pxo_file(formal_path, false, false, true)
	check_true(reopened != null, "重试保存后的正式文件应可重新打开")
	if reopened != null:
		var reopened_cel := reopened.frames[0].cels[0] as PixelCel
		check_eq(
			reopened_cel.get_image().get_pixel(0, 0),
			Color.RED,
			"重试保存后原正式文件必须包含最新像素",
		)
		reopened.remove()

	plugin.free()
	shell.queue_free()
	coordinator.queue_free()


func test_p1_01_discard_unsaved_unloads_memory_and_clears_pending_recovery() -> void:
	_remove_tree(TEST_ROOT)
	DirAccess.make_dir_recursive_absolute(TEST_ROOT)
	_saved_index = Global.current_project_index

	var host := Control.new()
	var editor := Control.new()
	var gallery := GalleryScene.instantiate() as ProjectGallery
	var recovery_dialog := ConfirmationDialog.new()
	var coordinator := SaveCoordinatorScript.new()
	var shell := AppShellScript.new()
	host.add_child(editor)
	host.add_child(gallery)
	host.add_child(recovery_dialog)
	host.add_child(coordinator)
	host.add_child(shell)
	tree.current_scene.add_child(host)

	coordinator.configure(true, TEST_ROOT, false)
	gallery.configure(TEST_ROOT)
	shell.configure(true, editor, gallery, recovery_dialog, coordinator)
	shell.show_editor(false)

	var project := ProjectFactoryScript.create_blank_project("DiscardReal", Vector2i(8, 8))
	var uuid := ProjectIdentityScript.generate_uuid()
	_created_uuids.append(uuid)
	var formal_path := TEST_ROOT.path_join("DiscardReal.pxo")
	_recorded_paths.append(formal_path)
	project.project_uuid = uuid
	project.save_path = formal_path
	Global.projects.append(project)
	_created_projects.append(project)
	Global.current_project_index = Global.projects.find(project)
	await tree.process_frame

	# 保存版本 A（白色像素在 (0,0)）
	var cel := project.frames[0].cels[0] as PixelCel
	cel.get_image().set_pixel(0, 0, Color.WHITE)
	project.has_changed = true
	check_true(coordinator.flush_project(project, "forced"), "版本 A 正式保存应成功")

	# 改为版本 B（红色像素在 (2,2)），制造提交失败并写入待恢复副本
	cel.get_image().set_pixel(2, 2, Color.RED)
	project.save_path = TEST_ROOT.path_join("missing_dir/DiscardReal.pxo")
	project.has_changed = true
	check_true(not coordinator.flush_project(project, "leave_editor"), "故意制造提交失败")
	check_true(RecoveryStore.has_pending_recovery(uuid), "失败后存在待恢复副本")

	# 放弃改动并返回：必须卸载内存中的脏对象并清理待恢复副本
	check_true(shell.force_leave_editor_discarding_unsaved(), "放弃改动并返回应成功")
	_created_projects.erase(project)
	check_true(not RecoveryStore.has_pending_recovery(uuid), "放弃改动必须清除待恢复副本")
	check_true(not Global.projects.has(project), "放弃改动必须卸载内存中的脏 Project 对象")

	# 立即重新打开：只能加载磁盘上的版本 A
	check_true(shell.open_project_path(formal_path), "放弃后应能直接从正式文件重开")
	await tree.process_frame
	var reopened: Project = Global.current_project
	check_true(reopened != null and reopened != project, "重开应加载新的磁盘实例而非复用已放弃实例")
	if reopened != null:
		_created_projects.append(reopened)
		var reopened_cel := reopened.frames[0].cels[0] as PixelCel
		check_eq(reopened_cel.get_image().get_pixel(0, 0), Color.WHITE, "重开应保留版本 A")
		check_eq(reopened_cel.get_image().get_pixel(2, 2).a, 0.0, "已放弃的版本 B 像素不得再次出现")

	host.queue_free()


func test_p1_03_fps_license_and_user_data_changes_mark_dirty() -> void:
	_saved_index = Global.current_project_index
	var project := ProjectFactoryScript.create_blank_project("MetaDirty", Vector2i(8, 8))
	Global.projects.append(project)
	_created_projects.append(project)
	Global.current_project_index = Global.projects.find(project)
	await tree.process_frame

	project.has_changed = false
	var timeline := Global.animation_timeline
	check_true(is_instance_valid(timeline), "Global.animation_timeline 应有效")
	if is_instance_valid(timeline):
		timeline.project_changed()
		check_true(not project.has_changed, "切换项目回填 FPS 不得误标记 has_changed")
		timeline._on_FPSValue_value_changed(12.0)
		check_true(project.has_changed, "用户修改 FPS 必须标记 project.has_changed = true")

	project.has_changed = false
	var props := ProjectPropertiesScene.instantiate()
	tree.current_scene.add_child(props)
	await tree.process_frame
	props._on_visibility_changed()
	check_true(not project.has_changed, "打开项目属性弹窗回填字段不得误标记 has_changed")
	props.license_text_edit.text = "MIT"
	props._on_license_text_edit_text_changed()
	check_true(project.has_changed, "修改 license 必须标记 project.has_changed = true")

	project.has_changed = false
	props.user_data_text_edit.text = "note=1"
	props._on_user_data_text_edit_text_changed()
	check_true(project.has_changed, "修改 user_data 必须标记 project.has_changed = true")
	props.queue_free()


func test_p1_04_drawing_algos_rejects_oversized_canvas_without_undo() -> void:
	_saved_index = Global.current_project_index
	var project := ProjectFactoryScript.create_blank_project("LimitEditorTest", Vector2i(16, 16))
	Global.projects.append(project)
	_created_projects.append(project)
	Global.current_project_index = Global.projects.find(project)
	await tree.process_frame

	var before_version: int = project.undo_redo.get_version()
	DrawingAlgos.resize_canvas(4097, 4096, 0, 0)
	check_eq(project.size, Vector2i(16, 16), "超限 resize_canvas 不得修改画布尺寸")
	check_eq(project.undo_redo.get_version(), before_version, "超限 resize_canvas 不得提交撤销记录")
	check_true(not project.undo_redo.has_undo(), "超限 resize_canvas 不得产生 undo 步数")

	DrawingAlgos.scale_project(4097, 4096, Image.INTERPOLATE_NEAREST)
	check_eq(project.size, Vector2i(16, 16), "超限 scale_project 不得修改画布尺寸")
	check_eq(project.undo_redo.get_version(), before_version, "超限 scale_project 不得提交撤销记录")
	check_true(not project.undo_redo.has_undo(), "超限 scale_project 不得产生 undo 步数")


func test_p1_06_partial_data_json_corruption_recovers_previous_version() -> void:
	_remove_tree(TEST_ROOT)
	DirAccess.make_dir_recursive_absolute(TEST_ROOT)
	_saved_index = Global.current_project_index

	var host := Control.new()
	var editor := Control.new()
	var gallery := GalleryScene.instantiate() as ProjectGallery
	var recovery_dialog := ConfirmationDialog.new()
	var coordinator := SaveCoordinatorScript.new()
	var shell := AppShellScript.new()
	host.add_child(editor)
	host.add_child(gallery)
	host.add_child(recovery_dialog)
	host.add_child(coordinator)
	host.add_child(shell)
	tree.current_scene.add_child(host)

	coordinator.configure(true, TEST_ROOT, false)
	gallery.configure(TEST_ROOT)
	shell.configure(true, editor, gallery, recovery_dialog, coordinator)
	shell.show_editor(false)

	var uuid := ProjectIdentityScript.generate_uuid()
	_created_uuids.append(uuid)
	var formal_path := TEST_ROOT.path_join("PartialCorrupt.pxo")
	_recorded_paths.append(formal_path)

	var project := ProjectFactoryScript.create_blank_project("PartialCorrupt", Vector2i(8, 8))
	project.project_uuid = uuid
	project.save_path = formal_path
	Global.projects.append(project)
	_created_projects.append(project)
	Global.current_project_index = Global.projects.find(project)
	await tree.process_frame

	var cel := project.frames[0].cels[0] as PixelCel
	cel.get_image().set_pixel(1, 1, Color.BLUE)
	project.has_changed = true
	check_true(coordinator.flush_project(project, "forced"), "第一版保存（蓝色）应成功")

	cel.get_image().set_pixel(1, 1, Color.GREEN)
	project.has_changed = true
	check_true(coordinator.flush_project(project, "forced"), "第二版保存（绿色）应生成 .previous")
	check_true(RecoveryStore.has_previous_version(uuid), "第二版后必须保留 .previous")

	# 从内存卸载项目以便测试真实冷开盘逻辑
	var switch_guard := Global.project_switch_guard
	Global.project_switch_guard = Callable()
	var idx := Global.projects.find(project)
	if idx >= 0 and is_instance_valid(Global.tabs) and idx < Global.tabs.tab_count:
		Global.tabs.set_block_signals(true)
		Global.tabs.remove_tab(idx)
		Global.tabs.set_block_signals(false)
	project.remove()
	_created_projects.erase(project)
	if not Global.projects.is_empty():
		Global.current_project_index = 0
	Global.project_switch_guard = switch_guard
	await tree.process_frame

	# 破坏正式文件中的 data.json，同时保留完整的 ZIP 结构与 gallery.json
	check_true(
		_corrupt_only_data_json(formal_path),
		"构造仅 data.json 损坏的局部损坏 PXO 应成功",
	)
	gallery.refresh()
	var entry := gallery.find_entry(formal_path)
	check_true(entry != null, "局部损坏文件仍应在作品库列表中可见")
	if entry != null:
		check_eq(
			entry.health_state,
			ProjectLibraryEntry.HealthState.OK,
			"gallery.json 完整时扫描阶段按预期判为 OK",
		)

	# 实际打开失败后，必须兜底触发历史版本恢复弹窗
	check_true(not shell.open_project_path(formal_path), "data.json 损坏的正式作品不得直接进入画布")
	check_true(
		is_instance_valid(shell._corrupted_recovery_dialog)
		and shell._corrupted_recovery_dialog.visible,
		"data.json 损坏但有可靠路径映射与 .previous 时必须弹出历史版本恢复确认框",
	)
	if entry != null:
		check_eq(
			entry.health_state,
			ProjectLibraryEntry.HealthState.CORRUPTED,
			"兜底触发后应将 entry 标记为 CORRUPTED",
		)
		check_true(entry.has_previous_recovery, "兜底触发后应标记 has_previous_recovery")

	shell._on_corrupted_recovery_confirmed()
	await tree.process_frame
	var recovered_project: Project = Global.current_project
	check_true(recovered_project != null, "确认恢复后应成功另存并打开上一版本")
	if recovered_project != null:
		_created_projects.append(recovered_project)
		_recorded_paths.append(recovered_project.save_path)
		_created_uuids.append(recovered_project.project_uuid)
		check_ne(
			recovered_project.save_path,
			formal_path,
			"部分损坏恢复必须另存为新作品，不得静默覆盖原损坏文件",
		)
		var recovered_cel := recovered_project.frames[0].cels[0] as PixelCel
		check_eq(
			recovered_cel.get_image().get_pixel(1, 1),
			Color.BLUE,
			"恢复打开的新作品应包含上一有效版本（蓝色）",
		)

	# 确认原损坏文件仍然保持原状（data.json 未被静默覆写）
	var verify_reader := ZIPReader.new()
	check_eq(verify_reader.open(formal_path), OK, "原损坏压缩包仍应保持原样")
	check_eq(
		verify_reader.read_file("data.json").get_string_from_utf8(),
		"{corrupted_json",
		"原损坏文件中的损坏 data.json 不得被自动覆写",
	)
	verify_reader.close()

	host.queue_free()


func test_p1_07_trash_and_reimport_never_share_or_delete_active_recovery() -> void:
	_remove_tree(TEST_ROOT)
	var src_dir := TEST_ROOT.path_join("external")
	var lib_dir := TEST_ROOT.path_join("library")
	DirAccess.make_dir_recursive_absolute(src_dir)
	DirAccess.make_dir_recursive_absolute(lib_dir)
	_saved_index = Global.current_project_index

	var source_pxo := src_dir.path_join("Sprite.pxo")
	var src_project := ProjectFactoryScript.create_blank_project("Sprite", Vector2i(8, 8), true)
	var shared_uuid := ProjectIdentityScript.generate_uuid()
	_created_uuids.append(shared_uuid)
	src_project.project_uuid = shared_uuid
	check_true(OpenSave.save_pxo_file(source_pxo, false, false, src_project, true), "源 PXO 保存应成功")
	src_project.remove()

	var coordinator := SaveCoordinatorScript.new()
	coordinator.configure(true, lib_dir, false)
	tree.current_scene.add_child(coordinator)
	var importer := ImportServiceScript.new()
	importer.configure(coordinator, lib_dir)

	# 1. 首次导入
	var first := importer.import_pxo(source_pxo)
	check_true(first != null, "首次导入应成功")
	_created_projects.append(first)
	var first_uuid := first.project_uuid
	var first_path := first.save_path
	_recorded_paths.append(first_path)

	# 2. 移入最近删除
	var lib := ProjectLibraryScript.new(lib_dir)
	var trashed := lib.move_project_to_trash(first_path, first_uuid, Vector2i(8, 8))
	check_true(bool(trashed.get("ok", false)), "移入最近删除应成功")
	first.save_path = ""
	coordinator.forget_project(first, false)

	# 3. 再次导入同一 PXO：必须避开最近删除中的 UUID
	var second := importer.import_pxo(source_pxo)
	check_true(second != null, "再次导入应成功")
	_created_projects.append(second)
	var second_uuid := second.project_uuid
	_created_uuids.append(second_uuid)
	_recorded_paths.append(second.save_path)
	check_ne(second_uuid, first_uuid, "再次导入不得与最近删除中的旧作品共用 UUID")

	# 保存两次以生成新作品的 .previous，并写入一份待恢复副本
	second.has_changed = true
	check_true(coordinator.flush_project(second, "forced"), "新作品首次提交应成功")
	var second_cel := second.frames[0].cels[0] as PixelCel
	second_cel.get_image().set_pixel(0, 0, Color.YELLOW)
	second.has_changed = true
	check_true(coordinator.flush_project(second, "forced"), "新作品第二次提交应生成 .previous")
	check_true(
		DirAccess.copy_absolute(second.save_path, RecoveryStore.recovery_path(second_uuid)) == OK,
		"模拟新作品待恢复副本应成功",
	)

	# 4. 清空最近删除：新作品的恢复副本与 .previous 必须完好
	var emptied := lib.empty_trash()
	check_eq(emptied, 1, "清空最近删除应清理 1 条旧记录")
	check_true(
		RecoveryStore.has_pending_recovery(second_uuid),
		"清空最近删除不得删除新作品的待恢复副本",
	)
	check_true(
		RecoveryStore.has_previous_version(second_uuid),
		"清空最近删除不得删除新作品的 .previous 历史版本",
	)
	await tree.process_frame

	coordinator.queue_free()


func _corrupt_only_data_json(pxo_path: String) -> bool:
	var tmp_path := pxo_path + ".partial_corrupt_tmp"
	var reader := ZIPReader.new()
	if reader.open(pxo_path) != OK:
		return false
	var packer := ZIPPacker.new()
	if packer.open(tmp_path) != OK:
		reader.close()
		return false
	var ok := true
	for entry_name in reader.get_files():
		if entry_name.ends_with("/"):
			continue
		var bytes := reader.read_file(entry_name)
		if entry_name == "data.json":
			bytes = "{corrupted_json".to_utf8_buffer()
		packer.compression_level = reader.get_compression_level(entry_name)
		if packer.start_file(entry_name) != OK:
			ok = false
			break
		if packer.write_file(bytes) != OK or packer.close_file() != OK:
			ok = false
			break
	if packer.close() != OK:
		ok = false
	reader.close()
	if not ok:
		if FileAccess.file_exists(tmp_path):
			DirAccess.remove_absolute(tmp_path)
		return false
	return DirAccess.rename_absolute(tmp_path, pxo_path) == OK


func _remove_tree(path: String) -> void:
	if not DirAccess.dir_exists_absolute(path):
		return
	for directory in DirAccess.get_directories_at(path):
		_remove_tree(path.path_join(directory))
	for file_name in DirAccess.get_files_at(path):
		DirAccess.remove_absolute(path.path_join(file_name))
	DirAccess.remove_absolute(path)
