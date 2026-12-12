extends "res://tests/test_base.gd"

## 第一阶段（数据安全与保存/恢复核心修复）单元测试：
## 仅覆盖纯数据/存储层逻辑（P1-02、P1-04 工厂边界、P1-05、P1-06 整包损坏、P1-07 保留集与防护），
## 不触碰 Main.tscn / Global.tabs / Global.current_project_index 等编辑器 UI 节点。

const ProjectFactoryScript := preload("res://src/ProjectLibrary/ProjectFactory.gd")
const ProjectIdentityScript := preload("res://src/ProjectLibrary/ProjectIdentity.gd")
const ProjectLibraryScript := preload("res://src/ProjectLibrary/ProjectLibrary.gd")
const RecoveryStore := preload("res://src/ProjectLibrary/ProjectRecoveryStore.gd")
const TrashStoreScript := preload("res://src/ProjectLibrary/ProjectTrashStore.gd")
const SaveCoordinatorScript := preload("res://src/ProjectLibrary/ProjectSaveCoordinator.gd")

const TEST_ROOT := "user://phase1_unit_safety_tests"

var _created_uuids: Array[String] = []
var _recorded_paths: Array[String] = []


class FailingCloseProjectLibrary:
	extends ProjectLibrary

	func _close_zip_packer(packer: ZIPPacker) -> Error:
		packer.close()
		return ERR_FILE_CANT_WRITE


func teardown() -> void:
	for uuid in _created_uuids:
		RecoveryStore.remove_staging(uuid)
		RecoveryStore.discard(uuid, true)
	_created_uuids.clear()
	for p in _recorded_paths:
		RecoveryStore.forget_path_record(p)
	_recorded_paths.clear()
	_remove_tree(TEST_ROOT)


func test_p1_02_save_and_deserialize_preserve_project_attribution_and_license() -> void:
	_remove_tree(TEST_ROOT)
	DirAccess.make_dir_recursive_absolute(TEST_ROOT)

	var orig_display := Global.author_display_name
	var orig_real := Global.author_real_name
	var orig_contact := Global.author_contact
	var orig_company := Global.author_company
	var orig_license := Global.default_licence

	Global.author_display_name = "DeviceAuthor"
	Global.author_real_name = "DeviceReal"
	Global.author_contact = "device@example.com"
	Global.author_company = "DeviceStudio"
	Global.default_licence = "CC0-Device"

	var project := ProjectFactoryScript.create_blank_project("ImportedArt", Vector2i(8, 8), true)
	project.project_uuid = ProjectIdentityScript.generate_uuid()
	_created_uuids.append(project.project_uuid)
	project.author_display_name = "OriginalArtist"
	project.author_real_name = "OriginalReal"
	project.author_contact = "artist@example.com"
	project.author_company = "ArtStudio"
	project.license = "CC-BY-4.0"

	var pxo_path := TEST_ROOT.path_join("ImportedArt.pxo")
	check_true(OpenSave.save_pxo_file(pxo_path, true, false, project, true), "保存应成功")

	var reader := ZIPReader.new()
	check_eq(reader.open(pxo_path), OK, "保存的 PXO 应可读")
	var parsed: Variant = JSON.parse_string(reader.read_file("data.json").get_string_from_utf8())
	reader.close()
	check_true(parsed is Dictionary, "data.json 应为有效 Dictionary")
	if parsed is Dictionary:
		var data := parsed as Dictionary
		check_eq(str(data.get("author_display_name", "")), "OriginalArtist", "保存不得覆盖作品作者显示名")
		check_eq(str(data.get("author_real_name", "")), "OriginalReal", "保存不得覆盖作品作者真名")
		check_eq(str(data.get("author_contact", "")), "artist@example.com", "保存不得覆盖作品联系方式")
		check_eq(str(data.get("author_company", "")), "ArtStudio", "保存不得覆盖作品公司署名")
		check_eq(str(data.get("license", "")), "CC-BY-4.0", "保存不得覆盖作品许可")

	# 构造缺失 license 与 author_display_name 的旧版 PXO，走真实 open_pxo_file(transient=true) 反序列化路径
	var legacy_pxo_path := TEST_ROOT.path_join("LegacyNoLicense.pxo")
	check_true(
		_rewrite_pxo_data_json(
			pxo_path,
			legacy_pxo_path,
			func(d: Dictionary) -> void:
				d.erase("license")
				d.erase("author_display_name"),
		),
		"构造缺失署名与许可字段的旧版 PXO 应成功",
	)
	var reopened_legacy: Project = OpenSave.open_pxo_file(legacy_pxo_path, false, false, true)
	check_true(reopened_legacy != null, "旧版 PXO 应可正常打开")
	if reopened_legacy != null:
		check_eq(reopened_legacy.license, "", "缺失 license 字段反序列化不应注入设备默认许可")
		check_eq(
			reopened_legacy.author_display_name, "", "缺失 author 字段反序列化不应注入设备默认作者"
		)
		reopened_legacy.remove()

	project.remove()
	Global.author_display_name = orig_display
	Global.author_real_name = orig_real
	Global.author_contact = orig_contact
	Global.author_company = orig_company
	Global.default_licence = orig_license


func test_p1_04_project_factory_canvas_size_limits() -> void:
	check_true(ProjectFactoryScript.is_canvas_size_supported(Vector2i(4096, 4096)), "4096x4096 应受支持")
	check_true(ProjectFactoryScript.is_canvas_size_supported(Vector2i(8192, 2048)), "8192x2048 应受支持")
	check_true(not ProjectFactoryScript.is_canvas_size_supported(Vector2i(4097, 4096)), "4097x4096 面积超限应拒绝")
	check_true(not ProjectFactoryScript.is_canvas_size_supported(Vector2i(0, 64)), "宽度小于 1 应拒绝")
	check_true(
		not ProjectFactoryScript.canvas_size_limit_message(Vector2i(4097, 4096)).is_empty(),
		"超限尺寸应返回非空限制提示",
	)


func test_p1_05_archive_close_failure_preserves_original_and_reports_sync_failure() -> void:
	_remove_tree(TEST_ROOT)
	DirAccess.make_dir_recursive_absolute(TEST_ROOT)

	var project := ProjectFactoryScript.create_blank_project("RenameGuard", Vector2i(8, 8), true)
	project.project_uuid = ProjectIdentityScript.generate_uuid()
	_created_uuids.append(project.project_uuid)
	var path := TEST_ROOT.path_join("RenameGuard.pxo")
	_recorded_paths.append(path)
	check_true(OpenSave.save_pxo_file(path, true, false, project, true), "初始保存应成功")
	var original_bytes := FileAccess.get_file_as_bytes(path)

	var failing_lib := FailingCloseProjectLibrary.new(TEST_ROOT)
	var renamed := failing_lib.rename_project(path, "RenamedTarget")
	var renamed_path := str(renamed.get("path", ""))
	_recorded_paths.append(renamed_path)
	check_true(bool(renamed.get("ok", false)), "文件系统改名本身应完成")
	check_true(not bool(renamed.get("metadata_synced", true)), "close() 失败时必须如实标记内部导出名同步失败")
	check_true(bool(renamed.get("partial", false)), "必须标记 partial 防止误报全部成功")
	check_eq(FileAccess.get_file_as_bytes(renamed_path), original_bytes, "临时包 close() 失败不得用残缺包覆盖原作品")

	var new_uuid := ProjectIdentityScript.generate_uuid()
	check_true(
		not failing_lib._rewrite_project_identity(renamed_path, new_uuid, Vector2i(8, 8)),
		"UUID 改写遇到 close() 失败应返回 false",
	)
	check_eq(FileAccess.get_file_as_bytes(renamed_path), original_bytes, "UUID 改写失败不得破坏原作品字节")
	project.remove()


func test_p1_06_corrupted_formal_project_offers_previous_version_recovery() -> void:
	_remove_tree(TEST_ROOT)
	DirAccess.make_dir_recursive_absolute(TEST_ROOT)

	var uuid := ProjectIdentityScript.generate_uuid()
	_created_uuids.append(uuid)
	var formal_path := TEST_ROOT.path_join("Work.pxo")
	_recorded_paths.append(formal_path)

	var project := ProjectFactoryScript.create_blank_project("Work", Vector2i(8, 8), true)
	project.is_transient = false
	project.project_uuid = uuid
	project.save_path = formal_path

	var coordinator := SaveCoordinatorScript.new()
	coordinator.configure(true, TEST_ROOT, false)
	tree.root.add_child(coordinator)

	# 第一次提交：蓝色版本
	var cel := project.frames[0].cels[0] as PixelCel
	cel.get_image().set_pixel(1, 1, Color.BLUE)
	project.has_changed = true
	check_true(coordinator.flush_project(project, "forced"), "第一版正式提交应成功")

	# 第二次提交：绿色版本（自动将蓝色版本写入 .previous）
	cel.get_image().set_pixel(1, 1, Color.GREEN)
	project.has_changed = true
	check_true(coordinator.flush_project(project, "forced"), "第二版正式提交应成功")
	check_true(RecoveryStore.has_previous_version(uuid), "第二次提交后应保留 .previous 上一版本")

	# 人为损坏正式文件
	var corrupt := FileAccess.open(formal_path, FileAccess.WRITE)
	corrupt.store_string("CORRUPTED_ZIP_DATA")
	corrupt.close()

	var lib := ProjectLibraryScript.new(TEST_ROOT)
	var entries := lib.scan(false)
	check_eq(entries.size(), 1, "损坏的作品仍应出现在扫描列表中")
	if entries.size() == 1:
		check_eq(
			entries[0].health_state,
			ProjectLibraryEntry.HealthState.CORRUPTED,
			"损坏文件应识别为 CORRUPTED",
		)
		check_true(entries[0].has_previous_recovery, "有可靠路径关联且 .previous 有效时应标记可恢复")
		var recovered := RecoveryStore.recover_snapshot_to_new_project(
			entries[0].recovery_source_path,
			entries[0].uuid,
			TEST_ROOT,
			"Work",
			{},
		)
		check_true(bool(recovered.get("ok", false)), "另存恢复上一版本应成功")
		var recovered_path := str(recovered.get("path", ""))
		_recorded_paths.append(recovered_path)
		_created_uuids.append(str(recovered.get("uuid", "")))
		check_ne(recovered_path, formal_path, "恢复输出必须另存为新文件，不得静默覆盖原损坏文件")
		check_eq(
			FileAccess.get_file_as_string(formal_path),
			"CORRUPTED_ZIP_DATA",
			"原损坏文件应保持不动等待用户处置",
		)
		var reopened: Project = OpenSave.open_pxo_file(recovered_path, false, false, true)
		check_true(reopened != null, "另存恢复的新作品应可正常打开")
		if reopened != null:
			var reopened_cel := reopened.frames[0].cels[0] as PixelCel
			check_eq(
				reopened_cel.get_image().get_pixel(1, 1),
				Color.BLUE,
				"另存恢复的内容应为上一有效版本（蓝色）",
			)
			reopened.remove()

	# 验证无路径映射关联的孤立损坏文件绝不瞎猜
	var orphan_path := TEST_ROOT.path_join("OrphanCorrupted.pxo")
	var orphan_file := FileAccess.open(orphan_path, FileAccess.WRITE)
	orphan_file.store_string("BAD")
	orphan_file.close()
	check_true(
		RecoveryStore.find_recoverable_snapshot_for_path(orphan_path).is_empty(),
		"无可靠路径映射时绝不猜测关联历史版本",
	)

	project.remove()
	coordinator.queue_free()


func test_p1_07_trash_store_reserved_uuids_and_active_recovery_guard() -> void:
	_remove_tree(TEST_ROOT)
	DirAccess.make_dir_recursive_absolute(TEST_ROOT)

	var active_uuid := ProjectIdentityScript.generate_uuid()
	var trashed_uuid := ProjectIdentityScript.generate_uuid()
	_created_uuids.append(active_uuid)
	_created_uuids.append(trashed_uuid)

	# 创建一个仍在活动作品库中的正式作品及其 .previous 与待恢复副本
	var active_proj := ProjectFactoryScript.create_blank_project("Active", Vector2i(8, 8), true)
	active_proj.is_transient = false
	active_proj.project_uuid = active_uuid
	var active_path := TEST_ROOT.path_join("Active.pxo")
	_recorded_paths.append(active_path)
	active_proj.save_path = active_path

	var coordinator := SaveCoordinatorScript.new()
	coordinator.configure(true, TEST_ROOT, false)
	tree.root.add_child(coordinator)
	active_proj.has_changed = true
	check_true(coordinator.flush_project(active_proj, "forced"), "活动作品第一版保存应成功")
	(active_proj.frames[0].cels[0] as PixelCel).get_image().set_pixel(0, 0, Color.CYAN)
	active_proj.has_changed = true
	check_true(coordinator.flush_project(active_proj, "forced"), "活动作品第二版保存应生成 .previous")
	check_true(
		DirAccess.copy_absolute(active_path, RecoveryStore.recovery_path(active_uuid)) == OK,
		"写入活动作品待恢复副本应成功",
	)

	# 在回收站中放入一个普通记录 + 一个意外同 UUID 的历史记录
	var lib := ProjectLibraryScript.new(TEST_ROOT)
	var old_path := TEST_ROOT.path_join("Old.pxo")
	var f1 := FileAccess.open(old_path, FileAccess.WRITE)
	f1.store_string("old")
	f1.close()
	var move_res := lib.move_project_to_trash(old_path, trashed_uuid, Vector2i(8, 8))
	check_true(bool(move_res.get("ok", false)), "移入普通回收站条目应成功")

	var trash_store := TrashStoreScript.new(TEST_ROOT)
	var reserved := trash_store.list_reserved_uuids()
	check_true(reserved.has(trashed_uuid), "list_reserved_uuids 必须包含回收站中占用的 UUID")

	var ghost_path := TEST_ROOT.path_join("GhostSameUuid.pxo")
	var f2 := FileAccess.open(ghost_path, FileAccess.WRITE)
	f2.store_string("ghost")
	f2.close()
	lib.move_project_to_trash(ghost_path, active_uuid, Vector2i(8, 8))

	var emptied := lib.empty_trash()
	check_eq(emptied, 2, "empty_trash 应清理 2 条回收站记录")
	check_true(
		RecoveryStore.has_pending_recovery(active_uuid),
		"清空回收站绝不可删除活动作品仍在使用的待恢复副本",
	)
	check_true(
		RecoveryStore.has_previous_version(active_uuid),
		"清空回收站绝不可删除活动作品仍在使用的 .previous 历史版本",
	)

	active_proj.remove()
	coordinator.queue_free()


func _rewrite_pxo_data_json(src_path: String, dst_path: String, mutator: Callable) -> bool:
	var reader := ZIPReader.new()
	if reader.open(src_path) != OK or not reader.file_exists("data.json"):
		return false
	var parsed: Variant = JSON.parse_string(reader.read_file("data.json").get_string_from_utf8())
	if not parsed is Dictionary:
		reader.close()
		return false
	var data := (parsed as Dictionary).duplicate(true)
	mutator.call(data)

	var packer := ZIPPacker.new()
	if packer.open(dst_path) != OK:
		reader.close()
		return false
	var ok := true
	for entry_name in reader.get_files():
		if entry_name.ends_with("/"):
			continue
		var bytes := reader.read_file(entry_name)
		if entry_name == "data.json":
			bytes = JSON.stringify(data).to_utf8_buffer()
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
	return ok


func _remove_tree(path: String) -> void:
	if not DirAccess.dir_exists_absolute(path):
		return
	for directory in DirAccess.get_directories_at(path):
		_remove_tree(path.path_join(directory))
	for file_name in DirAccess.get_files_at(path):
		DirAccess.remove_absolute(path.path_join(file_name))
	DirAccess.remove_absolute(path)
