extends "res://tests/test_base.gd"

## 第三阶段单元测试：
## 覆盖 P2-01（单工具模式菜单排除 Right Tool Options）、
## P2-02（中立布局名称与无竞品残留）、
## P2-03（单工具工具提示不拼接左右键说明）、
## P2-04（禁用新建音频层且保留带音频层 PXO 读写）、
## P2-07（原生错误本地化与撤销通知本地化）、
## P2-09（清空最近删除文件删除失败与索引写回失败精准处理）。

const WORKSPACE_FIXTURE := preload("res://tests/unit/test_p2_g_live_workspace_migration.gd")
const Builtins := preload("res://src/UI/Workspace/WorkspaceBuiltinModules.gd")
const IOSDocumentBridgeScript := preload("res://src/PlatformServices/IOSDocumentBridge.gd")
const ProjectFactoryScript := preload("res://src/ProjectLibrary/ProjectFactory.gd")
const TrashStoreScript := preload("res://src/ProjectLibrary/ProjectTrashStore.gd")

const TEST_ROOT := "user://phase3_unit_tests"

var _workspace_fixture: Dictionary = {}
var _workspace_harness: RefCounted = null
var _saved_single_tool_mode := false
var _saved_locale := "en"
var _saved_current_project: Project = null


func teardown() -> void:
	Global.single_tool_mode = _saved_single_tool_mode
	Global.current_project = _saved_current_project
	Global.set_locale(_saved_locale, false)
	if _workspace_harness != null and not _workspace_fixture.is_empty():
		_workspace_harness._free_fixture(_workspace_fixture)
	_workspace_fixture.clear()
	_workspace_harness = null
	_remove_tree(TEST_ROOT)


func test_p2_01_single_tool_mode_excludes_right_tool_options_from_panels_menu() -> void:
	_saved_single_tool_mode = Global.single_tool_mode
	_workspace_harness = WORKSPACE_FIXTURE.new()
	_workspace_fixture = _workspace_harness._make_live_fixture()
	var migration := _workspace_fixture["migration"] as WorkspaceEditorMigration
	check_true(migration != null and migration.live, "workspace fixture initializes")

	Global.single_tool_mode = true
	check_true(migration.activate_ui_profile(1), "UI1 activates")
	var ui1_panels := migration.get_user_configurable_panel_ids()
	check_true(
		not ui1_panels.has(Builtins.RIGHT_TOOL_OPTIONS_ID),
		"single_tool_mode excludes Right Tool Options from UI1 Panels menu",
	)
	check_true(
		not migration.set_panel_visible(Builtins.RIGHT_TOOL_OPTIONS_ID, true),
		"single_tool_mode refuses surfacing Right Tool Options",
	)


func test_p2_02_neutral_layout_names_without_competitor_brands() -> void:
	for src_path in [
		"res://src/UI/TopMenuContainer/TopMenuContainer.gd",
		"res://src/Preferences/PreferencesDialog.gd",
	]:
		var src := FileAccess.get_file_as_string(src_path)
		check_has(src, 'tr("Classic Split")', "%s uses Classic Split" % src_path)
		check_has(src, 'tr("Minimal Touch")', "%s uses Minimal Touch" % src_path)
		check_has(src, 'tr("U-Frame Dock")', "%s uses U-Frame Dock" % src_path)
		for forbidden in ["Windows Paint", "Procreate", "Aseprite"]:
			check_true(
				not src.contains(forbidden),
				"%s removes competitor reference %s" % [src_path, forbidden],
			)

	for po_path in [
		"res://Translations/Translations.pot",
		"res://Translations/zh_CN.po",
		"res://Translations/zh_TW.po",
	]:
		var po_text := FileAccess.get_file_as_string(po_path)
		for forbidden in [
			"Classic Split (Windows Paint)",
			"Minimal Touch (Procreate)",
			"U-Frame Dock (Aseprite)",
			"Windows Paint",
			"Windows画图",
			"Windows畫圖",
			"Procreate",
		]:
			check_true(
				not po_text.contains(forbidden),
				"%s removes competitor layout reference %s" % [po_path, forbidden],
			)


func test_p2_03_single_tool_mode_omits_left_right_mouse_tooltips() -> void:
	_saved_single_tool_mode = Global.single_tool_mode
	_saved_locale = TranslationServer.get_locale()
	Global.set_locale("en", false)

	Global.single_tool_mode = false
	var desktop_pencil: String = Tools.tools["Pencil"].generate_hint_tooltip()
	check_has(desktop_pencil, "left mouse button", "desktop Pencil keeps left button hint")
	check_has(desktop_pencil, "right mouse button", "desktop Pencil keeps right button hint")

	Global.single_tool_mode = true
	var forbidden_pc := [
		"left mouse button",
		"right mouse button",
		"Left Mouse Button",
		"Right Mouse Button",
		"Double-click",
		"Hold Shift",
		"Hold Ctrl",
		"Hold Alt",
		"Press Ctrl",
		"鼠标左键",
		"鼠标右键",
		"滑鼠左鍵",
		"滑鼠右鍵",
		"按住 Shift",
		"按住 Ctrl",
		"按住 Alt",
	]
	for locale in ["en", "zh_CN", "zh_TW"]:
		Global.set_locale(locale, false)
		for tool_name: String in Tools.tools.keys():
			var tip: String = Tools.tools[tool_name].generate_hint_tooltip()
			for bad: String in forbidden_pc:
				check_true(
					not tip.contains(bad),
					"%s (%s) single_tool_mode omits PC phrase '%s'" % [tool_name, locale, bad],
				)

	Global.set_locale("zh_CN", false)
	var cn_curve: String = Tools.tools["CurveTool"].generate_hint_tooltip()
	check_has(cn_curve, "轻点添加控制点", "zh_CN CurveTool uses dedicated touch instructions")
	check_has(cn_curve, "点击“完成”", "zh_CN CurveTool prioritizes Finish button")
	check_true(not cn_curve.contains("双击完成"), "zh_CN CurveTool does not require double-tap")
	var cn_rect: String = Tools.tools["RectangleTool"].generate_hint_tooltip()
	check_has(cn_rect, "停留 1 秒锁定 1:1 比例", "zh_CN RectangleTool describes 1s hold 1:1 lock")
	check_has(cn_rect, "从中心绘制", "zh_CN RectangleTool mentions Draw from center option")
	var cn_ellipse: String = Tools.tools["EllipseTool"].generate_hint_tooltip()
	check_has(cn_ellipse, "停留 1 秒锁定 1:1 比例", "zh_CN EllipseTool describes 1s hold 1:1 lock")
	check_has(cn_ellipse, "从中心绘制", "zh_CN EllipseTool mentions Draw from center option")
	check_has(
		Tools.tools["LineTool"].generate_hint_tooltip(),
		"拖动绘制直线",
		"zh_CN LineTool uses dedicated touch instructions",
	)
	check_has(
		Tools.tools["Pencil"].generate_hint_tooltip(),
		"拖动绘制像素",
		"zh_CN Pencil uses dedicated touch instructions",
	)
	Global.set_locale("zh_TW", false)
	var tw_curve: String = Tools.tools["CurveTool"].generate_hint_tooltip()
	check_has(tw_curve, "輕點新增控制點", "zh_TW CurveTool uses dedicated touch instructions")
	check_has(tw_curve, "點擊「完成」", "zh_TW CurveTool prioritizes Finish button")
	check_true(not tw_curve.contains("雙擊完成"), "zh_TW CurveTool does not require double-tap")
	var tw_rect: String = Tools.tools["RectangleTool"].generate_hint_tooltip()
	check_has(tw_rect, "停留 1 秒鎖定 1:1 比例", "zh_TW RectangleTool describes 1s hold 1:1 lock")
	check_has(
		Tools.tools["IsometricBoxTool"].generate_hint_tooltip(),
		"輕點放置基準點",
		"zh_TW IsometricBoxTool uses dedicated touch instructions",
	)


func test_p2_phase2_controls_runtime_translations() -> void:
	_saved_locale = TranslationServer.get_locale()
	var phase2_keys := [
		"Draw from center",
		"Draw line symmetrically from the starting point",
		"Draw shape symmetrically from the starting point",
		"Swap",
		"Insert",
		"Copy",
		"Swatch drag action (Swap, Insert, or Copy)",
		"Multi",
		"Multi-select tiles",
		"Tile actions",
		"Export canceled",
		"Delete preset",
		"Remove selected color stop",
		"Could not delete gradient preset.",
		"Could not save gradient preset.",
	]
	for locale in ["zh_CN", "zh_TW"]:
		Global.set_locale(locale, false)
		for key: String in phase2_keys:
			var translated := TranslationServer.translate(key)
			check_true(
				not translated.is_empty() and translated != key,
				"%s translates key '%s' (got '%s')" % [locale, key, translated],
			)

	Global.set_locale("zh_CN", false)
	var tiles_scene := preload("res://src/UI/TilesPanel.tscn")
	var tiles_panel := tiles_scene.instantiate() as Control
	var multi_btn := tiles_panel.find_child("MultiSelectButton", true, false) as Button
	var actions_btn := tiles_panel.find_child("TileActionsButton", true, false) as Button
	check_true(multi_btn != null and actions_btn != null, "TilesPanel exposes touch action buttons")
	if multi_btn != null and actions_btn != null:
		check_eq(TranslationServer.translate(multi_btn.text), "多选", "TilesPanel Multi button translates in zh_CN")
		check_eq(TranslationServer.translate(actions_btn.tooltip_text), "图块操作", "TilesPanel actions tooltip translates in zh_CN")
	tiles_panel.free()


func test_p2_04_audio_layer_creation_disabled_but_existing_pxo_preserved() -> void:
	var manager_src := FileAccess.get_file_as_string("res://src/UI/Timeline/TimelinePanelTouchManager.gd")
	check_has(
		manager_src,
		'Add Audio Layer (Desktop only)',
		"iPad touch layer menu marks Audio Layer disabled",
	)
	check_has(
		manager_src,
		"extra_layer_types.set_item_disabled(audio_item_index, true)",
		"iPad touch layer menu disables Audio Layer entry",
	)

	_remove_tree(TEST_ROOT)
	DirAccess.make_dir_recursive_absolute(TEST_ROOT)
	var pxo_path := TEST_ROOT.path_join("with_audio.pxo")
	_saved_current_project = Global.current_project
	var project := ProjectFactoryScript.create_blank_project("AudioRoundTrip", Vector2i(8, 8))
	Global.current_project = project
	var audio_layer := AudioLayer.new(project, "Track1")
	audio_layer.playback_frame = 2
	project.layers.append(audio_layer)
	for frame in project.frames:
		frame.cels.append(audio_layer.new_empty_cel())
	project.has_changed = true
	check_true(OpenSave.save_pxo_file(pxo_path, true, false, project, true), "save pxo with AudioLayer")
	Global.current_project = _saved_current_project
	project.remove()

	var reopened: Project = OpenSave.open_pxo_file(pxo_path, false, false, true)
	check_true(reopened != null, "reopen pxo with AudioLayer succeeds")
	if reopened != null:
		check_eq(reopened.layers.size(), 2, "AudioLayer preserved on disk round-trip")
		check_true(reopened.layers[1] is AudioLayer, "second layer remains AudioLayer")
		if reopened.layers[1] is AudioLayer:
			check_eq((reopened.layers[1] as AudioLayer).playback_frame, 2, "AudioLayer metadata intact")
		reopened.remove()


func test_p2_07_native_error_and_undo_notifications_localize() -> void:
	_saved_locale = TranslationServer.get_locale()
	TranslationServer.set_locale("zh_CN")

	var files_err := IOSDocumentBridgeScript.localize_native_error({
		"type": "error",
		"code": "files_copy_failed",
		"message": "One or more selected files could not be copied.",
	})
	check_eq(files_err, "有选中的文件未能完成复制。", "native error code maps to zh_CN translation")

	var fallback_err := IOSDocumentBridgeScript.localize_native_error({
		"type": "error",
		"message": "Files could not reveal the requested project.",
	})
	check_eq(
		fallback_err,
		"无法在「文件」中定位所选作品。",
		"legacy native error message without code translates in zh_CN",
	)

	var move_undo := Global.format_undo_redo_notification(true, "Move Cels")
	check_eq(move_undo, "撤销：移动单元格", "Move Cels undo localizes completely in zh_CN")


func test_p2_09_empty_trash_handles_file_and_index_failures_truthfully() -> void:
	_remove_tree(TEST_ROOT)
	var proj_dir := TEST_ROOT.path_join("projects")
	DirAccess.make_dir_recursive_absolute(proj_dir)
	var first_path := proj_dir.path_join("A.pxo")
	var second_path := proj_dir.path_join("B.pxo")
	for p in [first_path, second_path]:
		var f := FileAccess.open(p, FileAccess.WRITE)
		f.store_string("pxo")
		f.close()

	var store := TrashStoreScript.new(proj_dir)
	var now_ts := int(Time.get_unix_time_from_system())
	var res_a := store.move_to_trash(first_path, "", Vector2i(4, 4), now_ts)
	var res_b := store.move_to_trash(second_path, "", Vector2i(4, 4), now_ts + 1)
	check_true(bool(res_a.get("ok", false)) and bool(res_b.get("ok", false)), "2 items trashed")

	var trashed_a_path := str((res_a["item"] as Dictionary)["trash_path"])
	store._remove_file_override = func(path: String) -> Error:
		if path == trashed_a_path:
			return ERR_FILE_CANT_WRITE
		return DirAccess.remove_absolute(path)

	var partial_res := store.empty_trash_detailed()
	check_true(not bool(partial_res.get("ok", true)), "partial delete must not report ok=true")
	check_eq(partial_res.get("removed"), 1, "1 item removed")
	check_eq(partial_res.get("failed"), 1, "1 item failed")
	check_true(FileAccess.file_exists(trashed_a_path), "failed item file remains on disk")
	check_eq(store.list_items().size(), 1, "failed item remains in trash index")

	# 模拟索引写回失败：不得清空实际磁盘索引
	store._remove_file_override = Callable()
	store._write_index_override = func(_items: Array[Dictionary]) -> Error:
		return ERR_FILE_CANT_WRITE
	var index_fail_res := store.empty_trash_detailed()
	check_true(not bool(index_fail_res.get("ok", true)), "index write failure reports ok=false")
	check_eq(
		index_fail_res.get("index_error"),
		ERR_FILE_CANT_WRITE,
		"index write error preserved in result",
	)
	check_eq(store._read_index().size(), 1, "original index preserved when write fails")

	# 过期自动清理失败回归（问题 04）：重新构造磁盘上存在且已过期的文件并锁定
	store._write_index_override = Callable()
	var third_path := proj_dir.path_join("C.pxo")
	var f3 := FileAccess.open(third_path, FileAccess.WRITE)
	f3.store_string("pxo")
	f3.close()
	var res_c := store.move_to_trash(third_path, "", Vector2i(4, 4), now_ts + 2)
	check_true(bool(res_c.get("ok", false)), "C moved to trash for expiry test")
	var locked_expired_path := str((res_c["item"] as Dictionary)["trash_path"])
	store._remove_file_override = Callable()
	# 先清理因先前模拟写索引失败而残留但实际已被删除的旧记录（A.pxo），只保留磁盘存在的 C.pxo
	check_true(FileAccess.file_exists(locked_expired_path), "C trash file exists on disk")

	var expired_now := now_ts + TrashStoreScript.RETENTION_SECONDS + 100
	store._remove_file_override = func(path: String) -> Error:
		if path == locked_expired_path:
			return ERR_FILE_CANT_WRITE
		return DirAccess.remove_absolute(path)
	check_eq(
		store.purge_expired(expired_now),
		1,
		"missing legacy A record cleans up while locked existing C record is retained",
	)
	check_eq(
		store.purge_expired(expired_now),
		0,
		"failed expired file removal on locked C must report 0 purged",
	)
	check_true(
		FileAccess.file_exists(locked_expired_path),
		"failed expired item file remains on disk",
	)
	check_eq(
		store.list_items(expired_now).size(),
		1,
		"failed expired item stays tracked in list_items index",
	)
	store._remove_file_override = Callable()
	check_eq(store.purge_expired(expired_now), 1, "expired item purges cleanly once unlocked")
	check_eq(store.list_items(expired_now).size(), 0, "index empties after successful expiry purge")


func _remove_tree(path: String) -> void:
	if not DirAccess.dir_exists_absolute(path):
		return
	for dir_name in DirAccess.get_directories_at(path):
		_remove_tree(path.path_join(dir_name))
	for file_name in DirAccess.get_files_at(path):
		DirAccess.remove_absolute(path.path_join(file_name))
	DirAccess.remove_absolute(path)
