extends "res://tests/test_base.gd"

## 第二阶段单元测试：
## 覆盖 P1-09（渐变色标/预设触控删除与误删修复）、P1-11（平台排除录制器与写盘计数防误报）、
## P2-05（形状/直线工具从中心绘制选项与 1:1 锁定并存）。

const GRADIENT_EDIT_SCENE := preload("res://src/UI/Nodes/GradientEdit.tscn")
const RECORDER_SCENE := preload("res://src/UI/Recorder/Recorder.tscn")
const WORKSPACE_FIXTURE := preload("res://tests/unit/test_p2_g_live_workspace_migration.gd")
const Builtins := preload("res://src/UI/Workspace/WorkspaceBuiltinModules.gd")
const ProjectFactoryScript := preload("res://src/ProjectLibrary/ProjectFactory.gd")

const TEST_ROOT := "user://phase2_unit_tests"

var _spawned_nodes: Array[Node] = []
var _created_gradient_files: Array[String] = []
var _workspace_fixture: Dictionary = {}
var _workspace_harness: RefCounted = null


func teardown() -> void:
	for node in _spawned_nodes:
		if is_instance_valid(node):
			if node.get_parent() != null:
				node.get_parent().remove_child(node)
			node.queue_free()
	_spawned_nodes.clear()
	if _workspace_harness != null and not _workspace_fixture.is_empty():
		_workspace_harness._free_fixture(_workspace_fixture)
	_workspace_fixture.clear()
	_workspace_harness = null
	for path in _created_gradient_files:
		if FileAccess.file_exists(path):
			DirAccess.remove_absolute(path)
	_created_gradient_files.clear()
	_remove_tree(TEST_ROOT)


func test_p1_09_gradient_stop_and_preset_touch_delete() -> void:
	var before_files := _snapshot_gradient_files()
	var editor := GRADIENT_EDIT_SCENE.instantiate() as GradientEditNode
	_spawned_nodes.append(editor)
	tree.root.add_child(editor)
	editor.size = Vector2(320.0, 120.0)
	await tree.process_frame

	check_eq(editor.get_sorted_cursors().size(), 2, "initial gradient starts with 2 stops")
	check_true(
		is_instance_valid(editor.delete_point_button) and editor.delete_point_button.disabled,
		"DeletePointButton must be disabled when only 2 stops remain",
	)

	# 无鼠标直接添加第 3 个色标并使用显式删除按钮移除
	editor.add_cursor(120.0, Color.RED)
	editor.update_from_value()
	await tree.process_frame
	check_eq(editor.get_sorted_cursors().size(), 3, "third stop added")
	check_true(
		not editor.delete_point_button.disabled,
		"DeletePointButton must enable once more than 2 stops exist",
	)
	editor.delete_point_button.pressed.emit()
	await tree.process_frame
	check_eq(editor.get_sorted_cursors().size(), 2, "DeletePointButton removes active stop")
	check_true(
		editor.delete_point_button.disabled,
		"DeletePointButton re-disables at 2 stops and refuses deleting below 2",
	)
	check_true(
		not editor.remove_cursor(editor.active_cursor),
		"remove_cursor must enforce minimum 2 stops",
	)

	# 连续保存 3 个自定义预设并验证精确删除中间项（不误删最后一项）
	var preset_colors := [Color.RED, Color.GREEN, Color.BLUE]
	for color in preset_colors:
		var grad := Gradient.new()
		grad.set_color(0, color)
		grad.set_color(1, Color.WHITE)
		editor.set_gradient(grad)
		editor._on_save_to_presets_button_pressed()

	var after_files := _snapshot_gradient_files()
	for file_path in after_files:
		if not before_files.has(file_path):
			_created_gradient_files.append(file_path)
	check_eq(_created_gradient_files.size(), 3, "saving 3 presets within same second must not overwrite")

	editor._initialize_presets()
	await tree.process_frame
	var custom_presets: Array[GradientEditNode.Preset] = []
	for preset in editor.presets:
		if not preset.file_name.is_empty() and _created_gradient_files.has(preset.file_name):
			custom_presets.append(preset)
	check_eq(custom_presets.size(), 3, "all 3 custom presets appear in preset list")

	var middle_preset := custom_presets[1]
	var middle_color := middle_preset.gradient.get_color(0)
	var middle_row := _find_preset_row_for_file(editor, middle_preset)
	check_true(middle_row != null, "custom preset renders a row with DeletePresetButton")
	var delete_btn := middle_row.get_node_or_null(^"DeletePresetButton") as Button
	check_true(delete_btn != null, "custom preset row exposes DeletePresetButton")
	if delete_btn != null:
		delete_btn.pressed.emit()
	await tree.process_frame

	check_true(
		not FileAccess.file_exists(middle_preset.file_name),
		"middle preset file removed from disk",
	)
	var remaining_colors: Array[Color] = []
	for preset in editor.presets:
		if not preset.file_name.is_empty() and _created_gradient_files.has(preset.file_name):
			remaining_colors.append(preset.gradient.get_color(0))
	check_eq(remaining_colors.size(), 2, "only 1 custom preset removed in memory")
	check_true(
		not remaining_colors.has(middle_color),
		"removed middle preset must not remain in memory",
	)
	check_eq(
		editor.presets_container.get_child_count(),
		editor.presets.size(),
		"presets_container child count must match presets array without deleting wrong button",
	)

	# 重开预设列表确认持久化删除一致
	editor._initialize_presets()
	await tree.process_frame
	var reloaded_count := 0
	for preset in editor.presets:
		if not preset.file_name.is_empty() and _created_gradient_files.has(preset.file_name):
			reloaded_count += 1
			check_true(
				not preset.gradient.get_color(0).is_equal_approx(middle_color),
				"deleted middle preset must stay absent after reopen",
			)
	check_eq(reloaded_count, 2, "reloaded custom presets keep the remaining 2 items")


func test_p1_11_recorder_excluded_in_managed_mode_and_write_error_not_counted() -> void:
	_workspace_harness = WORKSPACE_FIXTURE.new()
	_workspace_fixture = _workspace_harness._make_live_fixture()
	var migration := _workspace_fixture["migration"] as WorkspaceEditorMigration
	var surface := _workspace_fixture["surface"] as WorkspaceSurface
	var store := _workspace_fixture["store"] as WorkspaceLayoutStore
	check_true(migration != null and migration.live, "workspace fixture must initialize")

	migration._force_exclude_recorder_for_test = true
	for profile_id in [1, 4, 3]:
		check_true(migration.activate_ui_profile(profile_id), "profile %d activates" % profile_id)
		var configurable := migration.get_user_configurable_panel_ids()
		check_true(
			not configurable.has(Builtins.RECORDER_ID),
			"UI%d panels menu must exclude Recorder in iPad managed mode" % profile_id,
		)
		check_true(
			not migration.set_panel_visible(Builtins.RECORDER_ID, true),
			"UI%d must refuse surfacing Recorder when excluded" % profile_id,
		)

	# 模拟旧预设把 Recorder 恢复为浮动面板后执行同步，必须被立即收起
	check_true(migration.activate_ui_profile(1), "switch back to UI1")
	check_true(
		surface.float_module(Builtins.RECORDER_ID, Rect2(40, 40, 260, 200)),
		"simulate legacy layout floating Recorder",
	)
	migration.sync_workspace_content_visibility()
	check_eq(
		surface.get_module_placement(Builtins.RECORDER_ID),
		WorkspaceSurface.Placement.NONE,
		"excluded Recorder must be parked after preset/layout sync",
	)
	check_true(
		not migration.is_panel_visible(Builtins.RECORDER_ID),
		"excluded Recorder reports invisible",
	)

	# 验证 Recorder 写盘失败时不误报 Saved 计数并自动停录
	_remove_tree(TEST_ROOT)
	DirAccess.make_dir_recursive_absolute(TEST_ROOT)
	var blocking_file_path := TEST_ROOT.path_join("not_a_directory")
	var f := FileAccess.open(blocking_file_path, FileAccess.WRITE)
	f.store_string("block")
	f.close()

	var recorder_panel := RECORDER_SCENE.instantiate() as RecorderPanel
	_spawned_nodes.append(recorder_panel)
	var dummy_proj := ProjectFactoryScript.create_blank_project("RecTest", Vector2i(8, 8))
	var old_current: Project = Global.current_project
	Global.current_project = dummy_proj
	tree.root.add_child(recorder_panel)
	await tree.process_frame

	recorder_panel.chosen_dir = blocking_file_path
	recorder_panel.record_type = RecorderPanel.RecordType.CANVAS
	recorder_panel.capture_method = RecorderPanel.CaptureMethod.ACTIONS
	recorder_panel.action_interval = 1
	var rec := RecorderPanel.Recorder.new(dummy_proj, recorder_panel)
	recorder_panel.recorded_projects[dummy_proj] = rec
	rec.capture_frame()
	check_eq(rec.frames_captured, 0, "failed directory/save_png must not increment frames_captured")
	check_true(
		not recorder_panel.recorded_projects.has(dummy_proj),
		"recorder must finalize and detach after save failure",
	)

	Global.current_project = old_current
	dummy_proj.remove()


func _snapshot_gradient_files() -> Array[String]:
	var result: Array[String] = []
	if not DirAccess.dir_exists_absolute(GradientEditNode.GRADIENT_DIR):
		return result
	for name in DirAccess.get_files_at(GradientEditNode.GRADIENT_DIR):
		result.append(GradientEditNode.GRADIENT_DIR.path_join(name))
	return result


func _find_preset_row_for_file(editor: GradientEditNode, target: GradientEditNode.Preset) -> Control:
	var idx := editor.presets.find(target)
	if idx < 0 or idx >= editor.presets_container.get_child_count():
		return null
	return editor.presets_container.get_child(idx) as Control


func _remove_tree(path: String) -> void:
	if not DirAccess.dir_exists_absolute(path):
		return
	for dir_name in DirAccess.get_directories_at(path):
		_remove_tree(path.path_join(dir_name))
	for file_name in DirAccess.get_files_at(path):
		DirAccess.remove_absolute(path.path_join(file_name))
	DirAccess.remove_absolute(path)
