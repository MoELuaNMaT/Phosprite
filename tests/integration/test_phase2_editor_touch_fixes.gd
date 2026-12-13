extends "res://tests/test_base.gd"

## 第二阶段编辑器集成测试：
## 覆盖 P1-08（图块集列表对象身份绑定）、P1-10（图块面板触控多选与菜单）、
## P1-12（单件/批量分享等待真实结果）、P2-05（直线中心绘制运行时）、
## P2-06（调色板触控 Swap/Insert/Copy 与撤销）。

const ProjectFactoryScript := preload("res://src/ProjectLibrary/ProjectFactory.gd")
const CoordinatorScript := preload("res://src/ProjectLibrary/ProjectExportCoordinator.gd")
const ProfileScript := preload("res://src/ProjectLibrary/ExportProfile.gd")
const ShareService := preload("res://src/PlatformServices/ShareService.gd")
const ProjectPropertiesScene := preload("res://src/UI/Dialogs/ProjectProperties.tscn")
const TilesPanelScene := preload("res://src/UI/TilesPanel.tscn")
const RectangleToolScene := preload("res://src/Tools/DesignTools/RectangleTool.tscn")
const EllipseToolScene := preload("res://src/Tools/DesignTools/EllipseTool.tscn")
const LineToolScene := preload("res://src/Tools/DesignTools/LineTool.tscn")

const TEST_ROOT := "user://phase2_integration_tests"

var _created_projects: Array[Project] = []
var _spawned_nodes: Array[Node] = []
var _saved_index := 0
var _saved_palette_name := ""
var _created_palettes: Array[Palette] = []


func teardown() -> void:
	var main := tree.current_scene
	if main != null and is_instance_valid(main.export_dialog):
		main.export_dialog._force_share_export_platform_for_test = false
		main.export_dialog._share_outcome_runner = Callable()
		if is_instance_valid(main.export_dialog._error_dialog) and main.export_dialog._error_dialog.visible:
			main.export_dialog._error_dialog.hide()
		if main.export_dialog.visible:
			main.export_dialog.hide()
		main.export_dialog.clear_configured_project()
	for node in _spawned_nodes:
		if is_instance_valid(node):
			if node.get_parent() != null:
				node.get_parent().remove_child(node)
			node.queue_free()
	_spawned_nodes.clear()
	for pal in _created_palettes:
		if is_instance_valid(pal) and is_instance_valid(Global.current_project):
			if Global.current_project.palettes.has(pal.name):
				Global.current_project.palettes.erase(pal.name)
	_created_palettes.clear()
	if not _saved_palette_name.is_empty():
		Palettes.select_palette(_saved_palette_name)
		_saved_palette_name = ""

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
	ShareService.reset_all_share_directories()
	if is_instance_valid(Global.error_dialog) and Global.error_dialog.visible:
		Global.error_dialog.hide()
	Global.dialog_open(false)
	_remove_tree(TEST_ROOT)


func _create_active_project(name: String, size := Vector2i(8, 8)) -> Project:
	_saved_index = Global.current_project_index
	var project := ProjectFactoryScript.create_blank_project(name, size)
	Global.projects.append(project)
	_created_projects.append(project)
	var idx := Global.projects.find(project)
	if is_instance_valid(Global.tabs):
		while Global.tabs.tab_count < Global.projects.size():
			Global.tabs.add_tab(Global.projects[Global.tabs.tab_count].name)
		Global.tabs.current_tab = idx
	Global.current_project_index = idx
	return project


func _make_tileset(name: String, color: Color) -> TileSetCustom:
	var ts := TileSetCustom.new(Vector2i(4, 4), name, 0, false)
	var img := Image.create(4, 4, false, Image.FORMAT_RGBA8)
	img.fill(color)
	ts.add_tile(img, null)
	return ts


func test_p1_08_tileset_delete_without_closing_dialog_targets_exact_item() -> void:
	var project := _create_active_project("P108Tilesets")
	await tree.process_frame
	var ts_a := _make_tileset("TilesetA", Color.RED)
	var ts_b := _make_tileset("TilesetB", Color.GREEN)
	var ts_c := _make_tileset("TilesetC", Color.BLUE)
	project.tilesets.append_array([ts_a, ts_b, ts_c])

	var props := ProjectPropertiesScene.instantiate() as AcceptDialog
	_spawned_nodes.append(props)
	tree.root.add_child(props)
	props.show()
	await tree.process_frame

	var list_tree := props.tilesets_list as Tree
	var root := list_tree.get_root()
	check_eq(root.get_child_count(), 3, "Tree renders all 3 tilesets")

	# 先删除第 0 项 A（不关闭窗口）
	var item_a := root.get_child(0)
	props._on_tilesets_list_button_clicked(item_a, 0, 2, MOUSE_BUTTON_LEFT)
	await tree.process_frame
	check_eq(project.tilesets.size(), 2, "TilesetA deleted")
	check_true(project.tilesets[0] == ts_b and project.tilesets[1] == ts_c, "B and C remain")

	# 重建后的第 0 项必须是 B，点 Export 验证选中的是 B 而非 C
	var item_b := list_tree.get_root().get_child(0)
	props._on_tilesets_list_button_clicked(item_b, 0, 0, MOUSE_BUTTON_LEFT)
	check_true(props._selected_tileset == ts_b, "clicking B Export must target B, never C")
	if props.export_tileset_confirmation_dialog.visible:
		props.export_tileset_confirmation_dialog.hide()

	# 再点 B Delete（即使旧 item_c 的边界也不会误删），只剩 C
	props._on_tilesets_list_button_clicked(item_b, 0, 2, MOUSE_BUTTON_LEFT)
	await tree.process_frame
	check_eq(project.tilesets.size(), 1, "TilesetB deleted")
	check_true(project.tilesets[0] == ts_c, "only TilesetC remains")

	# 连续两次撤销恢复 B 与 A
	project.undo_redo.undo()
	await tree.process_frame
	check_eq(project.tilesets.size(), 2, "first undo restores B")
	check_true(project.tilesets.has(ts_b), "B restored after undo")
	project.undo_redo.undo()
	await tree.process_frame
	check_eq(project.tilesets.size(), 3, "second undo restores A")
	check_true(project.tilesets[0] == ts_a and project.tilesets[1] == ts_b, "order restored")

	# 重命名图块集（问题 02 回归）：commit_action 重建列表后不得对已释放的 TreeItem 调用 set_text
	props._on_list_item_selected(props.Tabs.TILESETS)
	await tree.process_frame
	var rename_item := list_tree.get_root().get_child(0)
	rename_item.select(0)
	props._on_tilesets_list_item_activated()
	var edited_item := list_tree.get_edited()
	if edited_item == null:
		edited_item = list_tree.get_selected()
	check_true(edited_item != null, "activated tileset item stays valid for editing")
	if edited_item != null:
		edited_item.set_text(0, "TilesetA_Renamed")
		props._on_tilesets_list_item_edited()
		await tree.process_frame
		check_eq(ts_a.name, "TilesetA_Renamed", "tileset rename applies cleanly without errors")
		project.undo_redo.undo()
		await tree.process_frame
		check_eq(ts_a.name, "TilesetA", "undo restores original tileset name cleanly")
		project.undo_redo.redo()
		await tree.process_frame
		check_eq(ts_a.name, "TilesetA_Renamed", "redo reapplies renamed tileset cleanly")
	props.hide()


func test_p1_10_tiles_panel_touch_multiselect_actions_and_scroll_cancel() -> void:
	var project := _create_active_project("P110TilesPanel")
	TileSetPanel.selected_tile_index = 0
	var ts := TileSetCustom.new(Vector2i(4, 4), "PanelSet", 0, true)
	for color in [Color.RED, Color.GREEN, Color.BLUE]:
		var img := Image.create(4, 4, false, Image.FORMAT_RGBA8)
		img.fill(color)
		ts.add_tile(img, null)
	project.tilesets.append(ts)

	var panel := TilesPanelScene.instantiate() as TileSetPanel
	_spawned_nodes.append(panel)
	tree.root.add_child(panel)
	await tree.process_frame

	panel.set_tileset(ts)
	panel._update_tileset()
	await tree.process_frame
	check_eq(panel.tile_button_container.get_child_count(), 4, "empty tile + 3 tiles rendered")

	# 显式开启多选模式，无需 Shift/Ctrl 进行非连续多选
	panel.multi_select_button.button_pressed = true
	check_true(panel.multi_select_mode, "multi_select_mode enabled")
	panel._on_tile_button_toggled(true, 1)
	panel._on_tile_button_toggled(true, 3)
	check_true(
		TileSetPanel.selected_tiles.has(1) and TileSetPanel.selected_tiles.has(3),
		"non-contiguous tiles 1 and 3 selected in multi-select mode",
	)
	check_true(not TileSetPanel.selected_tiles.has(2), "tile 2 remains unselected")

	# 再点击 0 号，若已选则切换取消（这里默认起初包含 0，切 0 可取消 0；剩 1 和 3；再切 1 剩 3）
	if TileSetPanel.selected_tiles.has(0):
		panel._on_tile_button_toggled(false, 0)
	panel._on_tile_button_toggled(false, 1)
	check_eq(TileSetPanel.selected_tiles, [3], "toggling again removes tile 1 while keeping tile 3")
	# 尝试取消最后一个图块不允许清空
	panel._on_tile_button_toggled(false, 3)
	check_eq(TileSetPanel.selected_tiles, [3], "last selected tile cannot be deselected")

	# 点击 TileActionsButton 打开弹出菜单并执行 Duplicate
	panel._on_tile_actions_button_pressed()
	check_eq(panel.tile_index_menu_popped, 3, "TileActionsButton targets active tile 3")
	panel._on_tile_button_popup_menu_index_pressed(3)  # Duplicate tile
	await tree.process_frame
	check_eq(ts.tiles.size(), 5, "Duplicate via popup menu adds new tile")
	if panel.tile_button_popup_menu.visible:
		panel.tile_button_popup_menu.hide()

	# 验证触摸拖动超过阈值取消长按，不误弹菜单
	panel.tile_index_menu_popped = 0
	var touch_down := InputEventScreenTouch.new()
	touch_down.index = 0
	touch_down.pressed = true
	touch_down.position = Vector2(16, 16)
	panel._on_tile_button_gui_input(touch_down, 2)
	check_eq(panel._long_press_tile_index, 2, "touch press arms long-press on tile 2")
	var touch_drag := InputEventScreenDrag.new()
	touch_drag.index = 0
	touch_drag.position = Vector2(16, 48)
	panel._on_tile_button_gui_input(touch_drag, 2)
	check_eq(panel._long_press_tile_index, -1, "dragging past slop cancels tile long-press")

	# 退出多选模式后重置状态
	panel.multi_select_button.button_pressed = false
	panel.set_tileset(null)


func test_p1_12_single_and_batch_share_distinguish_completed_canceled_failed() -> void:
	var main := tree.current_scene
	check_true(main != null, "Main scene loaded")
	if main == null:
		return
	var project := _create_active_project("P112Share", Vector2i(4, 4))
	await tree.process_frame

	var dialog: ConfirmationDialog = main.export_dialog
	Export.processed_images.clear()
	dialog.configure_for_project(project, false)
	dialog._force_share_export_platform_for_test = true
	project.file_format = Export.FileFormat.PNG
	project.file_name = "p112_single"

	# 1) 使用正式弹窗入口初始化（问题 03 回归：不依赖其他测试遗留缓存）
	dialog._share_outcome_runner = func(_p: String, _t: String) -> Dictionary:
		await tree.process_frame
		return {"ok": false, "status": "canceled", "message": ""}
	dialog.popup_centered_clamped()
	await tree.process_frame
	check_eq(
		Export.processed_images.size(),
		1,
		"popup_centered_clamped initializes Export.processed_images independently",
	)
	var cancel_ok: bool = await dialog.export()
	check_true(not cancel_ok, "canceled share must return false")
	check_eq(
		dialog.last_export_outcome.get("status"),
		"canceled",
		"ExportDialog records canceled status",
	)
	check_true(dialog.visible, "ExportDialog remains open for retry after share cancel")

	# 2) 原生分享失败：export() 返回 false，通过 ExportDialog 子错误窗展示且不与全局弹窗冲突（问题 07）
	dialog._share_outcome_runner = func(_p: String, _t: String) -> Dictionary:
		await tree.process_frame
		return {"ok": false, "status": "failed", "message": "Share failed"}
	var fail_ok: bool = await dialog.export()
	check_true(not fail_ok, "failed share must return false")
	check_eq(dialog.last_export_outcome.get("status"), "failed", "ExportDialog records failed status")
	check_true(
		is_instance_valid(dialog._error_dialog) and dialog._error_dialog.visible,
		"failed share shows ExportDialog child error dialog",
	)
	check_true(
		not Global.error_dialog.visible,
		"failed share does not conflict with root Global.error_dialog",
	)
	if is_instance_valid(dialog._error_dialog):
		dialog._error_dialog.hide()
	check_true(dialog.visible, "ExportDialog stays operable after dismissing child error dialog")

	# 3) 用户完成分享：export() 返回 true 并关闭对话框
	dialog._share_outcome_runner = func(_p: String, _t: String) -> Dictionary:
		await tree.process_frame
		return {"ok": true, "status": "completed", "message": ""}
	var complete_ok: bool = await dialog.export()
	check_true(complete_ok, "completed share must return true")
	check_true(not dialog.visible, "ExportDialog hides after completed share")

	dialog._force_share_export_platform_for_test = false
	dialog._share_outcome_runner = Callable()
	dialog.clear_configured_project()

	# 4) 批量分享取消 vs 失败区分
	_remove_tree(TEST_ROOT)
	DirAccess.make_dir_recursive_absolute(TEST_ROOT)
	var batch_path := TEST_ROOT.path_join("batch_one.pxo")
	var batch_proj := ProjectFactoryScript.create_blank_project("BatchOne", Vector2i(4, 4))
	batch_proj.has_changed = true
	check_true(OpenSave.save_pxo_file(batch_path, true, false, batch_proj, true), "save batch pxo")
	batch_proj.remove()

	var coordinator := CoordinatorScript.new()
	coordinator.configure(dialog)
	coordinator._force_share_export_platform_for_test = true
	_spawned_nodes.append(coordinator)
	tree.root.add_child(coordinator)

	var profile := ProfileScript.capture(project)
	profile.current_tab = Export.ExportTab.IMAGE
	profile.file_format = Export.FileFormat.PNG
	profile.frame_current_tag = Export.ExportFrames.ALL_FRAMES
	profile.export_layers = Export.VISIBLE_LAYERS
	profile.split_layers = false
	profile.export_json = false
	profile.resize = 100

	coordinator._share_outcome_runner = func(_p: String, _t: String) -> Dictionary:
		await tree.process_frame
		return {"ok": false, "status": "canceled", "message": ""}
	var cancel_res := await coordinator.run_batch(PackedStringArray([batch_path]), profile)
	check_true(bool(cancel_res.get("canceled", false)), "batch cancel reports canceled=true")
	check_eq(
		(cancel_res.get("failed", PackedStringArray()) as PackedStringArray).size(),
		0,
		"batch cancel must not mark projects as failed",
	)
	check_eq(
		(cancel_res.get("exported", PackedStringArray()) as PackedStringArray).size(),
		0,
		"batch cancel must not report exported count",
	)

	coordinator._share_outcome_runner = func(_p: String, _t: String) -> Dictionary:
		await tree.process_frame
		return {"ok": false, "status": "failed", "message": "Share error"}
	var fail_res := await coordinator.run_batch(PackedStringArray([batch_path]), profile)
	check_true(not bool(fail_res.get("canceled", false)), "batch failure is not canceled")
	check_eq(
		(fail_res.get("failed", PackedStringArray()) as PackedStringArray).size(),
		1,
		"batch failure marks project as failed",
	)


func test_p2_05_shape_and_line_tools_draw_from_center_runtime() -> void:
	var project := _create_active_project("P205LineCenter", Vector2i(16, 16))
	await tree.process_frame

	var shape_cases := [
		{"name": "RectangleTool", "scene": RectangleToolScene},
		{"name": "EllipseTool", "scene": EllipseToolScene},
	]
	for entry: Dictionary in shape_cases:
		var tool_name: String = str(entry["name"])
		var scene := entry["scene"] as PackedScene
		var shape_tool: Node = scene.instantiate()
		shape_tool.name = tool_name
		var shape_slot := Tools.Slot.new("Left tool")
		shape_slot.button = MOUSE_BUTTON_LEFT
		shape_tool.tool_slot = shape_slot
		shape_tool.prepare_stacked_option_layout()
		_spawned_nodes.append(shape_tool)
		tree.root.add_child(shape_tool)
		await tree.process_frame

		var checkbox := shape_tool.get_node_or_null(^"DrawFromCenterCheckbox") as CheckBox
		check_true(checkbox != null, "%s exposes DrawFromCenterCheckbox" % tool_name)
		if checkbox == null:
			continue
		checkbox.toggled.emit(true)
		check_true(shape_tool._draw_from_center, "%s toggling updates _draw_from_center" % tool_name)
		var centered_rect: Rect2i = shape_tool._get_result_rect(
			Vector2i(10, 10), Vector2i(13, 12)
		)
		check_eq(centered_rect.position, Vector2i(7, 8), "%s centered rect position" % tool_name)
		check_eq(centered_rect.size, Vector2i(7, 5), "%s centered rect size" % tool_name)

		# 验证与现有 1:1 比例锁定兼容
		shape_tool._touch_perfect_locked = true
		var square_centered_rect: Rect2i = shape_tool._get_result_rect(
			Vector2i(10, 10), Vector2i(13, 12)
		)
		check_eq(square_centered_rect.position, Vector2i(7, 7), "%s centered + 1:1 position" % tool_name)
		check_eq(square_centered_rect.size, Vector2i(7, 7), "%s centered + 1:1 size" % tool_name)
		shape_tool._touch_perfect_locked = false

		var cfg: Dictionary = shape_tool.get_config()
		check_eq(cfg.get("draw_from_center"), true, "%s persists draw_from_center" % tool_name)
		cfg["draw_from_center"] = false
		shape_tool.set_config(cfg)
		shape_tool.update_config()
		check_true(not shape_tool._draw_from_center, "%s set_config restores draw_from_center" % tool_name)
		check_true(not checkbox.button_pressed, "%s update_config syncs checkbox" % tool_name)

	var line_tool: Node = LineToolScene.instantiate()
	line_tool.name = "LineTool"
	var line_slot := Tools.Slot.new("Left tool")
	line_slot.button = MOUSE_BUTTON_LEFT
	line_tool.tool_slot = line_slot
	line_tool.prepare_stacked_option_layout()
	_spawned_nodes.append(line_tool)
	tree.root.add_child(line_tool)
	await tree.process_frame

	var line_cb := line_tool.get_node_or_null(^"DrawFromCenterCheckbox") as CheckBox
	check_true(line_cb != null, "LineTool exposes DrawFromCenterCheckbox")
	if line_cb != null:
		line_cb.toggled.emit(true)
		var line_cfg: Dictionary = line_tool.get_config()
		check_eq(line_cfg.get("draw_from_center"), true, "LineTool persists draw_from_center")
	line_tool.draw_start(Vector2i(8, 8))
	line_tool.draw_move(Vector2i(11, 8))
	check_eq(line_tool._start, Vector2i(5, 8), "LineTool mirrors start around center (8,8) -> (5,8)")
	check_eq(line_tool._dest, Vector2i(11, 8), "LineTool destination stays at (11,8)")
	line_tool.cancel_tool()


func test_p2_06_palette_touch_swap_insert_copy_and_undo() -> void:
	var project := _create_active_project("P206Palette")
	await tree.process_frame
	if is_instance_valid(Palettes.current_palette):
		_saved_palette_name = Palettes.current_palette.name

	var test_pal := Palette.new("P206_TouchModes", 4, 1, "test")
	test_pal.is_project_palette = true
	test_pal.add_color(Color.RED, 0)    # A
	test_pal.add_color(Color.GREEN, 1)  # B
	test_pal.add_color(Color.BLUE, 2)   # C
	Palettes.add_palette_as_project_palette(test_pal)
	_created_palettes.append(test_pal)

	var panel := tree.current_scene.find_child("Palettes", true, false) as PalettePanel
	if panel == null and is_instance_valid(Global.control):
		panel = Global.control.find_child("Palettes", true, false) as PalettePanel
	check_true(panel != null, "PalettePanel found in live editor")
	if panel == null:
		return
	panel.setup_palettes_selector()
	Palettes.select_palette(test_pal.name)
	check_true(is_instance_valid(panel.swatch_drag_mode_button), "PalettePanel exposes SwatchDragMode MenuButton")

	# 1) Swap 模式（不按 Shift/Ctrl）：A(0) <-> C(2) => C, B, A
	panel.set_swatch_drop_mode(PalettePanel.SwatchDropMode.SWAP)
	panel._on_PaletteGrid_swatch_dropped(0, 2)
	check_true(test_pal.get_color(0).is_equal_approx(Color.BLUE), "Swap puts C at 0")
	check_true(test_pal.get_color(2).is_equal_approx(Color.RED), "Swap puts A at 2")
	project.undo_redo.undo()
	check_true(test_pal.get_color(0).is_equal_approx(Color.RED), "Undo Swap restores A at 0")
	check_true(test_pal.get_color(2).is_equal_approx(Color.BLUE), "Undo Swap restores C at 2")

	# 2) Insert 模式（不按 Shift/Ctrl）：A(0) 插入到 C(2) => B(0), A(2), C(3)
	panel.set_swatch_drop_mode(PalettePanel.SwatchDropMode.INSERT)
	panel._on_PaletteGrid_swatch_dropped(0, 2)
	check_true(test_pal.get_color(0) == null, "Insert removes source A from 0")
	check_true(test_pal.get_color(1).is_equal_approx(Color.GREEN), "B stays at 1")
	check_true(test_pal.get_color(2).is_equal_approx(Color.RED), "Insert places A at 2")
	check_true(test_pal.get_color(3).is_equal_approx(Color.BLUE), "Insert shifts C to 3")
	project.undo_redo.undo()
	check_true(test_pal.get_color(0).is_equal_approx(Color.RED), "Undo Insert restores A at 0")
	check_true(test_pal.get_color(2).is_equal_approx(Color.BLUE), "Undo Insert restores C at 2")
	check_true(test_pal.get_color(3) == null, "Undo Insert clears shifted slot 3")

	# 3) Copy 模式（不按 Shift/Ctrl）：A(0) 复制到空槽位 3 与已有槽位 1
	panel.set_swatch_drop_mode(PalettePanel.SwatchDropMode.COPY)
	panel._on_PaletteGrid_swatch_dropped(0, 3)
	check_true(test_pal.get_color(0).is_equal_approx(Color.RED), "Copy keeps source A at 0")
	check_true(test_pal.get_color(3).is_equal_approx(Color.RED), "Copy writes A to empty slot 3")
	project.undo_redo.undo()
	check_true(test_pal.get_color(3) == null, "Undo Copy to empty slot clears slot 3")

	panel._on_PaletteGrid_swatch_dropped(0, 1)
	check_true(test_pal.get_color(1).is_equal_approx(Color.RED), "Copy overwrites slot 1 with A")
	project.undo_redo.undo()
	check_true(test_pal.get_color(1).is_equal_approx(Color.GREEN), "Undo Copy restores slot 1 to B")
	panel.set_swatch_drop_mode(PalettePanel.SwatchDropMode.SWAP)


func test_p2_06_cross_palette_undo_redo_preserves_other_palette() -> void:
	var project := _create_active_project("P206CrossPalette")
	await tree.process_frame
	if is_instance_valid(Palettes.current_palette):
		_saved_palette_name = Palettes.current_palette.name

	var pal_a := Palette.new("P206_CrossA", 4, 1, "a")
	pal_a.is_project_palette = true
	pal_a.add_color(Color.RED, 0)
	pal_a.add_color(Color.BLUE, 1)
	Palettes.add_palette_as_project_palette(pal_a)
	_created_palettes.append(pal_a)

	var pal_b := Palette.new("P206_CrossB", 4, 1, "b")
	pal_b.is_project_palette = true
	pal_b.add_color(Color.GREEN, 0)
	pal_b.add_color(Color.WHITE, 1)
	Palettes.add_palette_as_project_palette(pal_b)
	_created_palettes.append(pal_b)

	var panel := tree.current_scene.find_child("Palettes", true, false) as PalettePanel
	if panel == null and is_instance_valid(Global.control):
		panel = Global.control.find_child("Palettes", true, false) as PalettePanel
	check_true(panel != null, "PalettePanel found for cross-palette test")
	if panel == null:
		return
	panel.setup_palettes_selector()

	# Swap: A 交换 (0,1)，切到 B 后 undo/redo 必须只影响 A，绝对不能改动 B
	Palettes.select_palette(pal_a.name)
	panel.set_swatch_drop_mode(PalettePanel.SwatchDropMode.SWAP)
	panel._on_PaletteGrid_swatch_dropped(0, 1)
	check_true(pal_a.get_color(0).is_equal_approx(Color.BLUE), "A[0] swapped to blue")
	check_true(pal_a.get_color(1).is_equal_approx(Color.RED), "A[1] swapped to red")

	Palettes.select_palette(pal_b.name)
	project.undo_redo.undo()
	check_true(pal_a.get_color(0).is_equal_approx(Color.RED), "Undo Swap while on B restores A[0]")
	check_true(pal_a.get_color(1).is_equal_approx(Color.BLUE), "Undo Swap while on B restores A[1]")
	check_true(pal_b.get_color(0).is_equal_approx(Color.GREEN), "B[0] stays green after Swap undo")
	check_true(pal_b.get_color(1).is_equal_approx(Color.WHITE), "B[1] stays white after Swap undo")

	project.undo_redo.redo()
	check_true(pal_a.get_color(0).is_equal_approx(Color.BLUE), "Redo Swap while on B updates A[0]")
	check_true(pal_a.get_color(1).is_equal_approx(Color.RED), "Redo Swap while on B updates A[1]")
	check_true(pal_b.get_color(0).is_equal_approx(Color.GREEN), "B[0] stays green after Swap redo")
	check_true(pal_b.get_color(1).is_equal_approx(Color.WHITE), "B[1] stays white after Swap redo")

	# Insert: 在 A 插入 (0->1) 并切到 B 执行 undo/redo
	Palettes.select_palette(pal_a.name)
	panel.set_swatch_drop_mode(PalettePanel.SwatchDropMode.INSERT)
	panel._on_PaletteGrid_swatch_dropped(0, 1)
	Palettes.select_palette(pal_b.name)
	project.undo_redo.undo()
	check_true(pal_a.get_color(0).is_equal_approx(Color.BLUE), "Undo Insert while on B restores A[0]")
	check_true(pal_b.get_color(0).is_equal_approx(Color.GREEN), "B[0] stays green after Insert undo")
	project.undo_redo.redo()
	check_true(pal_a.get_color(1).is_equal_approx(Color.BLUE), "Redo Insert while on B places blue at A[1]")
	check_true(pal_b.get_color(0).is_equal_approx(Color.GREEN), "B[0] stays green after Insert redo")

	# Copy: 在 A 复制到空槽 (1->3) 并切到 B 执行 undo/redo（此时 A[1]=BLUE, A[2]=RED, A[3]=null? wait: after Insert(0->1) on [BLUE, RED] -> A[0]=null, A[1]=BLUE, A[2]=RED）
	Palettes.select_palette(pal_a.name)
	panel.set_swatch_drop_mode(PalettePanel.SwatchDropMode.COPY)
	panel._on_PaletteGrid_swatch_dropped(1, 3)
	check_true(pal_a.get_color(3).is_equal_approx(Color.BLUE), "A[3] copied from A[1]")
	Palettes.select_palette(pal_b.name)
	project.undo_redo.undo()
	check_true(pal_a.get_color(3) == null, "Undo Copy to empty slot while on B clears A[3]")
	check_true(pal_b.get_color(0).is_equal_approx(Color.GREEN), "B[0] stays green after Copy undo")
	project.undo_redo.redo()
	check_true(pal_a.get_color(3).is_equal_approx(Color.BLUE), "Redo Copy to empty slot while on B writes A[3]")
	check_true(pal_b.get_color(0).is_equal_approx(Color.GREEN), "B[0] stays green after Copy redo")

	# 再测 Copy 覆盖已有槽 (1->2) 并切到 B 执行 undo/redo
	Palettes.select_palette(pal_a.name)
	panel._on_PaletteGrid_swatch_dropped(1, 2)
	check_true(pal_a.get_color(2).is_equal_approx(Color.BLUE), "A[2] overwritten by A[1]")
	Palettes.select_palette(pal_b.name)
	project.undo_redo.undo()
	check_true(pal_a.get_color(2).is_equal_approx(Color.RED), "Undo Copy overwrite while on B restores A[2]")
	check_true(pal_b.get_color(0).is_equal_approx(Color.GREEN), "B[0] stays green after Copy overwrite undo")
	project.undo_redo.redo()
	check_true(pal_a.get_color(2).is_equal_approx(Color.BLUE), "Redo Copy overwrite while on B updates A[2]")
	check_true(pal_b.get_color(0).is_equal_approx(Color.GREEN), "B[0] stays green after Copy overwrite redo")
	panel.set_swatch_drop_mode(PalettePanel.SwatchDropMode.SWAP)


func _remove_tree(path: String) -> void:
	if not DirAccess.dir_exists_absolute(path):
		return
	for dir_name in DirAccess.get_directories_at(path):
		_remove_tree(path.path_join(dir_name))
	for file_name in DirAccess.get_files_at(path):
		DirAccess.remove_absolute(path.path_join(file_name))
	DirAccess.remove_absolute(path)
