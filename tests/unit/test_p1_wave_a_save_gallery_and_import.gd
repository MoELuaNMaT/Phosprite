extends "res://tests/test_base.gd"

const SaveCoordinatorScript := preload("res://src/ProjectLibrary/ProjectSaveCoordinator.gd")
const AppShellScript := preload("res://src/AppShell/AppShellController.gd")
const StoragePolicy := preload("res://src/PlatformServices/StoragePolicy.gd")
const EntryScript := preload("res://src/ProjectLibrary/ProjectLibraryEntry.gd")
const GalleryScene := preload("res://src/UI/ProjectGallery/ProjectGallery.tscn")
const CardScene := preload("res://src/UI/ProjectGallery/ProjectGalleryCard.tscn")
const ImageModeDialogScene := preload("res://src/UI/ProjectGallery/ImageImportModeDialog.tscn")
const NewProjectDialogScene := preload("res://src/UI/ProjectGallery/NewProjectDialog.tscn")
const NewProjectDialogScript := preload("res://src/UI/ProjectGallery/NewProjectDialog.gd")
const IdentityScript := preload("res://src/ProjectLibrary/ProjectIdentity.gd")
const FactoryScript := preload("res://src/ProjectLibrary/ProjectFactory.gd")

const TEST_ROOT := "user://p1_wave_a_tests"

var _added_projects: Array = []


func teardown() -> void:
	NewProjectDialogScript.clear_remembered_size()
	Global.dialog_open(false)
	var has_tabs := is_instance_valid(Global.tabs)
	if has_tabs:
		Global.tabs.set_block_signals(true)
	for index in range(Global.projects.size() - 1, -1, -1):
		var project: Project = Global.projects[index]
		if _added_projects.has(project):
			if has_tabs and index < Global.tabs.tab_count:
				Global.tabs.remove_tab(index)
			project.remove()
	_added_projects.clear()
	if has_tabs:
		Global.tabs.set_block_signals(false)
	if not Global.projects.is_empty():
		Global.current_project_index = clampi(
			Global.current_project_index, 0, Global.projects.size() - 1
		)
		if has_tabs and Global.current_project_index < Global.tabs.tab_count:
			Global.tabs.current_tab = Global.current_project_index
	_remove_tree(TEST_ROOT)


func test_save_coordinator_does_not_swallow_interactive_failures_and_emits_signals() -> void:
	var coordinator := SaveCoordinatorScript.new()
	coordinator.configure(true, TEST_ROOT, false)
	tree.root.add_child(coordinator)

	var project := FactoryScript.create_blank_project("WaveASaveTest", Vector2i(16, 16))
	project.project_uuid = IdentityScript.generate_uuid()
	project.save_path = TEST_ROOT.path_join("WaveASaveTest.pxo")
	project.has_changed = true
	Global.projects.append(project)
	_added_projects.append(project)

	var failed_reasons: Array[String] = []
	coordinator.save_failed.connect(
		func(_proj: Project, reason: String, _err: Error) -> void: failed_reasons.append(reason)
	)
	var succeeded_reasons: Array[String] = []
	coordinator.save_succeeded.connect(
		func(_proj: Project, reason: String) -> void: succeeded_reasons.append(reason)
	)

	# 模拟第一次自动保存失败（写入不存在的目录且无法覆盖或目录路径被占用）
	_remove_tree(TEST_ROOT)
	var blocker := FileAccess.open(TEST_ROOT, FileAccess.WRITE)
	if blocker != null:
		blocker.store_string("blocker")
		blocker.close()

	check_true(
		not coordinator.flush_project(project, "autosave"),
		"当存储根目录被文件占用时，自动保存应失败",
	)
	check_eq(failed_reasons.size(), 1, "首次失败应发射 save_failed")
	check_true(
		not coordinator.flush_project(project, "leave_editor"),
		"历史 autosave 失败后，主动 leave_editor 保存仍应尝试并发射失败事件而非被静默忽略",
	)
	check_eq(failed_reasons, ["autosave", "leave_editor"], "两次失败原因均应准确上报")

	# 解除目录占用后，验证保存成功信号与放弃改动清理逻辑
	DirAccess.remove_absolute(TEST_ROOT)
	DirAccess.make_dir_recursive_absolute(TEST_ROOT)
	check_true(coordinator.flush_project(project, "forced"), "目录恢复后主动保存应成功")
	check_eq(succeeded_reasons, ["forced"], "保存成功应发射 save_succeeded")

	project.has_changed = true
	coordinator.discard_unsaved_changes(project)
	check_true(not project.has_changed, "discard_unsaved_changes 应清除内存未保存标记")
	check_eq(
		coordinator.format_save_reason("leave_editor"),
		tr("离开画布"),
		"内部保存原因应转换为可读中文",
	)

	coordinator.forget_project(project, true)
	project.remove()
	_added_projects.erase(project)
	coordinator.queue_free()


func test_app_shell_escape_dialog_recovery_comparison_and_busy_lock() -> void:
	_remove_tree(TEST_ROOT)
	DirAccess.make_dir_recursive_absolute(TEST_ROOT)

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
	tree.root.add_child(host)

	coordinator.configure(true, TEST_ROOT, false)
	gallery.configure(TEST_ROOT)
	shell.configure(true, editor, gallery, recovery_dialog, coordinator)
	shell.show_editor(false)

	var project := FactoryScript.create_blank_project("EscapeTest", Vector2i(16, 16))
	project.project_uuid = IdentityScript.generate_uuid()
	project.save_path = TEST_ROOT.path_join("EscapeTest.pxo")
	project.has_changed = true
	Global.projects.append(project)
	_added_projects.append(project)
	Global.current_project_index = Global.projects.size() - 1

	# 堵住存储路径使离开画布时保存失败
	_remove_tree(TEST_ROOT)
	var blocker := FileAccess.open(TEST_ROOT, FileAccess.WRITE)
	if blocker != null:
		blocker.store_string("block")
		blocker.close()

	check_true(not shell.return_home(), "保存失败时 return_home 应阻止静默离开并返回 false")
	check_true(
		is_instance_valid(shell._save_failure_dialog) and shell._save_failure_dialog.visible,
		"保存失败时应弹出带逃生路径的提示对话框",
	)
	check_true(not shell.is_busy(), "保存失败返回前必须释放 Loading 遮罩锁")

	check_true(
		shell.force_leave_editor_discarding_unsaved(),
		"点击放弃改动并返回必须允许从死锁状态安全退回作品库",
	)
	check_true(shell.is_gallery(), "强制放弃改动后应回到作品库界面")

	# 测试 Loading 遮罩引用计数
	shell.begin_busy_operation("测试加载")
	shell.begin_busy_operation("嵌套加载")
	check_true(shell.is_busy(), "begin_busy_operation 应激活忙状态")
	shell.end_busy_operation()
	check_true(shell.is_busy(), "引用计数未归零前应保持忙状态")
	shell.end_busy_operation()
	check_true(not shell.is_busy(), "引用计数归零后应释放忙状态")

	# 测试恢复弹窗时间/大小对比文本
	DirAccess.remove_absolute(TEST_ROOT)
	DirAccess.make_dir_recursive_absolute(TEST_ROOT)
	var formal_file := TEST_ROOT.path_join("Compare.pxo")
	var rec_file := TEST_ROOT.path_join("Compare_rec.pxo")
	var f1 := FileAccess.open(formal_file, FileAccess.WRITE)
	f1.store_string("abc")
	f1.close()
	var f2 := FileAccess.open(rec_file, FileAccess.WRITE)
	f2.store_string("abcdefghij")
	f2.close()
	var rec_entry := EntryScript.new(formal_file)
	rec_entry.modified_time = 1700000000
	rec_entry.file_size = 3
	var comparison := AppShellScript.build_recovery_comparison_text(
		rec_entry, formal_file, rec_file
	)
	check_has(comparison, "3 B", "恢复对比文案应展示正式文件大小")
	check_has(comparison, "10 B", "恢复对比文案应展示恢复副本大小")

	# 验证保留滚动位置接口存在
	gallery.scroll_container.scroll_vertical = 0
	gallery._saved_scroll_vertical = 120
	var reset_before := gallery.scroll_reset_count
	shell.show_gallery(true, false, false)
	check_eq(gallery.scroll_reset_count, reset_before, "保留滚动返回不应触发 reset_scroll_position")

	coordinator.forget_project(project, true)
	project.remove()
	_added_projects.erase(project)
	host.queue_free()


func test_gallery_card_explicit_menu_and_recovery_badge() -> void:
	var card := CardScene.instantiate() as ProjectGalleryCard
	tree.root.add_child(card)
	await tree.process_frame

	var entry := EntryScript.new("user://fake/Demo.pxo")
	entry.canvas_size = Vector2i(32, 32)
	entry.modified_time = 1700000000
	entry.has_pending_recovery = true
	card.bind(entry)
	card.set_multiselect_mode(false)

	check_true(is_instance_valid(card.menu_button), "卡片必须包含显式 ⋯ 操作按钮")
	check_true(card.menu_button.visible, "非多选模式下显式 ⋯ 按钮应可见")
	check_true(
		(
			card.menu_button.custom_minimum_size.x >= 36.0
			and card.menu_button.custom_minimum_size.y >= 36.0
		),
		"卡片 ⋯ 按钮热区不应小于 36×36",
	)
	check_true(
		is_instance_valid(card.recovery_badge) and card.recovery_badge.visible, "待恢复卡片应显示可恢复角标"
	)

	var emitted: Array[String] = []
	card.menu_requested.connect(func(path: String, _pos: Vector2) -> void: emitted.append(path))
	card.menu_button.pressed.emit()
	check_eq(emitted, ["user://fake/Demo.pxo"], "点击 ⋯ 按钮应发射 menu_requested")

	card.set_multiselect_mode(true)
	check_true(not card.menu_button.visible, "多选模式下 ⋯ 按钮应自动隐藏让位给勾选框")

	card.queue_free()


func test_named_import_collision_uses_incrementing_suffix_and_batch_dialog() -> void:
	_remove_tree(TEST_ROOT)
	DirAccess.make_dir_recursive_absolute(TEST_ROOT)
	var first := StoragePolicy.allocate_project_target("Knight", TEST_ROOT)
	check_eq(str(first["name"]), "Knight", "无碰撞的命名导入应保留原始名称")
	var f1 := FileAccess.open(str(first["path"]), FileAccess.WRITE)
	f1.store_string("pxo")
	f1.close()

	var second := StoragePolicy.allocate_project_target("Knight", TEST_ROOT)
	check_eq(str(second["name"]), "Knight_1", "命名导入首次冲突应使用 _1 递增后缀")
	var f2 := FileAccess.open(str(second["path"]), FileAccess.WRITE)
	f2.store_string("pxo")
	f2.close()

	var third := StoragePolicy.allocate_project_target("Knight", TEST_ROOT)
	check_eq(str(third["name"]), "Knight_2", "命名导入后续冲突应依次递增至 _2")

	var mode_dialog := ImageModeDialogScene.instantiate() as ImageImportModeDialog
	tree.root.add_child(mode_dialog)
	await tree.process_frame

	mode_dialog.popup_for_image(2, 5, "sprite.png")
	check_true(mode_dialog.apply_all_checkbox.visible, "多图导入时必须展示“全部应用”复选框")
	check_has(mode_dialog.title_label.text, "2/5", "多图导入标题必须展示第 X/N 张进度")
	mode_dialog.apply_all_checkbox.button_pressed = true
	mode_dialog._on_reference_pressed()
	check_true(mode_dialog.should_apply_to_remaining(), "勾选并点击模式后应记录 apply_to_remaining")
	mode_dialog.hide()

	mode_dialog.popup_for_image(0, 1, "single.png")
	check_true(not mode_dialog.apply_all_checkbox.visible, "单图导入不应展示“全部应用”复选框")
	mode_dialog.hide()
	mode_dialog.queue_free()


func test_new_project_dialog_hides_custom_ratio_and_remembers_last_size() -> void:
	NewProjectDialogScript.clear_remembered_size()
	var dialog := NewProjectDialogScene.instantiate() as NewProjectDialog
	tree.root.add_child(dialog)
	await tree.process_frame

	check_true(dialog.custom_ratio.disabled, "保留节点 CustomRatio 应保持 disabled 契约")
	check_true(not dialog.custom_ratio.visible, "无用的永久禁用 CustomRatio 按钮应在界面隐藏")

	NewProjectDialogScript.remember_last_created_size(Vector2i(192, 108))
	dialog.popup_for_new_project()
	check_eq(
		dialog.selected_size,
		Vector2i(192, 108),
		"再次新建画布时应自动记住上次确认创建的自定义尺寸",
	)
	dialog.hide()
	dialog.queue_free()


func _remove_tree(path: String) -> void:
	if not DirAccess.dir_exists_absolute(path):
		return
	for directory in DirAccess.get_directories_at(path):
		_remove_tree(path.path_join(directory))
	for file_name in DirAccess.get_files_at(path):
		DirAccess.remove_absolute(path.path_join(file_name))
	DirAccess.remove_absolute(path)
