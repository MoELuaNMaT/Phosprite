extends "res://tests/test_base.gd"

## 第三阶段集成测试：
## 覆盖 P2-01（PreferencesDialog iPad 隐藏 ShareOptionsCheckBox 与搜索过滤）、
## P2-08（托管模式 ProjectProperties 项目名只读防脱节）、
## P2-09（ProjectGallery 清空最近删除失败时同步真实列表）。

const PreferencesScene := preload("res://src/Preferences/PreferencesDialog.tscn")
const ProjectPropertiesScene := preload("res://src/UI/Dialogs/ProjectProperties.tscn")
const GalleryScene := preload("res://src/UI/ProjectGallery/ProjectGallery.tscn")
const ProjectFactoryScript := preload("res://src/ProjectLibrary/ProjectFactory.gd")
const ProjectLibraryScript := preload("res://src/ProjectLibrary/ProjectLibrary.gd")

const TEST_ROOT := "user://phase3_integration_tests"

var _spawned_nodes: Array[Node] = []
var _created_projects: Array[Project] = []
var _saved_index := 0


func teardown() -> void:
	for node in _spawned_nodes:
		if is_instance_valid(node):
			if node.get_parent() != null:
				node.get_parent().remove_child(node)
			node.queue_free()
	_spawned_nodes.clear()
	if is_instance_valid(Global.error_dialog) and Global.error_dialog.visible:
		Global.error_dialog.hide()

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
	Global.dialog_open(false)
	_remove_tree(TEST_ROOT)


func _create_active_project(name: String) -> Project:
	_saved_index = Global.current_project_index
	var project := ProjectFactoryScript.create_blank_project(name, Vector2i(8, 8))
	Global.projects.append(project)
	_created_projects.append(project)
	var idx := Global.projects.find(project)
	if is_instance_valid(Global.tabs):
		while Global.tabs.tab_count < Global.projects.size():
			Global.tabs.add_tab(Global.projects[Global.tabs.tab_count].name)
		Global.tabs.current_tab = idx
	Global.current_project_index = idx
	return project


func test_p2_01_ipad_preferences_hides_share_options_from_page_and_search() -> void:
	var prefs := PreferencesScene.instantiate() as AcceptDialog
	_spawned_nodes.append(prefs)
	tree.root.add_child(prefs)
	await tree.process_frame

	prefs.call("_hide_ipad_desktop_only_controls")
	var share_checkbox := prefs.right_side.get_node_or_null(
		^"Tools/ToolOptions/ShareOptionsCheckBox"
	) as Control
	var share_label := prefs.right_side.get_node_or_null(
		^"Tools/ToolOptions/ShareOptionsLabel"
	) as Control
	check_true(share_checkbox != null and not share_checkbox.visible, "ShareOptionsCheckBox hidden on iPad")
	check_true(share_label != null and not share_label.visible, "ShareOptionsLabel hidden on iPad")

	var tools_category := {"title": "Tools & Input", "pages": ["Tools", "Selection"]}
	check_true(
		not bool(prefs.call("_ipad_category_matches_query", tools_category, "Share options")),
		"hidden Share options label excluded from iPad settings search",
	)
	check_true(
		not bool(prefs.call("_ipad_category_matches_query", tools_category, "share_options_between_tools")),
		"hidden share_options_between_tools property excluded from iPad settings search",
	)


func test_p2_08_managed_storage_makes_project_properties_name_readonly() -> void:
	var project := _create_active_project("ManagedOriginal")
	await tree.process_frame

	var props := ProjectPropertiesScene.instantiate() as AcceptDialog
	props._force_managed_mode_for_test = true
	_spawned_nodes.append(props)
	tree.root.add_child(props)
	props.show()
	await tree.process_frame

	check_true(not props.name_line_edit.editable, "name_line_edit is readonly in managed storage")
	props._on_name_line_edit_text_changed("AttemptedRename")
	check_eq(project.name, "ManagedOriginal", "managed mode blocks direct name mutation")

	props.hide()
	props._force_managed_mode_for_test = false
	props.show()
	await tree.process_frame
	check_true(props.name_line_edit.editable, "desktop non-managed mode keeps name_line_edit editable")
	props.hide()


func test_p2_09_gallery_empty_trash_reflects_actual_remaining_items_on_failure() -> void:
	_remove_tree(TEST_ROOT)
	var proj_dir := TEST_ROOT.path_join("projects")
	DirAccess.make_dir_recursive_absolute(proj_dir)
	var p1 := proj_dir.path_join("One.pxo")
	var p2 := proj_dir.path_join("Two.pxo")
	for p in [p1, p2]:
		var f := FileAccess.open(p, FileAccess.WRITE)
		f.store_string("pxo")
		f.close()

	var lib := ProjectLibraryScript.new(proj_dir)
	var r1: Dictionary = lib.move_project_to_trash(p1)
	var r2: Dictionary = lib.move_project_to_trash(p2)
	check_true(bool(r1.get("ok", false)) and bool(r2.get("ok", false)), "2 items moved to trash")

	var locked_trash_path := str((r1["item"] as Dictionary)["trash_path"])
	lib.trash_store._remove_file_override = func(path: String) -> Error:
		if path == locked_trash_path:
			return ERR_FILE_CANT_WRITE
		return DirAccess.remove_absolute(path)

	var gallery := GalleryScene.instantiate() as ProjectGallery
	_spawned_nodes.append(gallery)
	tree.root.add_child(gallery)
	await tree.process_frame
	gallery.library = lib
	gallery._on_trash_button_pressed()

	gallery._on_trash_empty_requested()
	await tree.process_frame
	check_has(
		gallery._trash_button.text,
		"(1)",
		"trash button updates to exact remaining count (1) after partial empty",
	)
	check_eq(lib.list_trashed_projects().size(), 1, "1 item actually remains in trash")
	check_true(
		is_instance_valid(gallery._trash_dialog)
		and is_instance_valid(gallery._trash_dialog._error_dialog)
		and gallery._trash_dialog._error_dialog.visible,
		"trash failure error opens on ProjectTrashDialog child error dialog",
	)
	check_true(
		not Global.error_dialog.visible,
		"trash failure avoids exclusive conflict with Global.error_dialog",
	)
	if is_instance_valid(gallery._trash_dialog):
		if is_instance_valid(gallery._trash_dialog._error_dialog):
			gallery._trash_dialog._error_dialog.hide()
		check_true(gallery._trash_dialog.visible, "trash dialog stays usable after error closes")
		gallery._trash_dialog.hide()


func test_p2_rapid_tool_switch_and_single_tool_toggle_lifecycle_safe() -> void:
	_create_active_project("P2RapidTools")
	await tree.process_frame
	var saved_single := Global.single_tool_mode
	var left_slot: Tools.Slot = Tools.get_tool(MOUSE_BUTTON_LEFT)
	var saved_tool_name: String = (
		left_slot.tool_node.name
		if left_slot != null and is_instance_valid(left_slot.tool_node)
		else "Pencil"
	)

	# 连续不等待帧切换工具与 single_tool_mode，验证异步 set_tool + attempt_config_share 不会操作已释放节点
	Global.single_tool_mode = true
	for name: String in ["Pencil", "RectangleTool", "CurveTool", "LineTool", "EllipseTool"]:
		Tools.assign_tool(name, MOUSE_BUTTON_LEFT, true)
	Global.single_tool_mode = false
	Tools.assign_tool("CurveTool", MOUSE_BUTTON_LEFT, true)
	Global.single_tool_mode = true
	Tools.assign_tool("Pencil", MOUSE_BUTTON_LEFT, true)

	# 显式模拟已释放的 right slot tool_node 后触发 attempt_config_share，确保 is_instance_valid 拦截成功
	var right_slot: Tools.Slot = Tools.get_tool(MOUSE_BUTTON_RIGHT)
	if right_slot != null and is_instance_valid(right_slot.tool_node):
		var old_right: Node = right_slot.tool_node
		if old_right.get_parent() != null:
			old_right.get_parent().remove_child(old_right)
		old_right.free()
		Tools.attempt_config_share(MOUSE_BUTTON_LEFT)

	await tree.process_frame
	await tree.process_frame
	Tools.assign_tool(saved_tool_name, MOUSE_BUTTON_LEFT, true)
	Global.single_tool_mode = saved_single
	await tree.process_frame
	check_true(
		is_instance_valid(Tools.get_tool(MOUSE_BUTTON_LEFT).tool_node),
		"rapid tool switches and single_tool_mode toggles leave valid active left tool node",
	)


func test_p2_new_project_failure_then_reopen_has_no_exclusive_conflict() -> void:
	var main := tree.current_scene
	check_true(main != null and is_instance_valid(main.new_project_dialog), "NewProjectDialog present")
	if main == null or not is_instance_valid(main.new_project_dialog):
		return
	var dialog := main.new_project_dialog as NewProjectDialog
	Global.popup_error(tr("Simulated creation failure"))
	await tree.process_frame
	check_true(Global.error_dialog.visible, "error dialog opens after simulated failure")

	dialog.popup_for_new_project()
	await tree.process_frame
	check_true(dialog.visible, "NewProjectDialog reopens cleanly after failure")
	check_true(
		not Global.error_dialog.visible,
		"reopening NewProjectDialog closes stale Global.error_dialog to avoid exclusive conflict",
	)
	dialog.hide()
	Global.dialog_open(false)


func _remove_tree(path: String) -> void:
	if not DirAccess.dir_exists_absolute(path):
		return
	for dir_name in DirAccess.get_directories_at(path):
		_remove_tree(path.path_join(dir_name))
	for file_name in DirAccess.get_files_at(path):
		DirAccess.remove_absolute(path.path_join(file_name))
	DirAccess.remove_absolute(path)
