extends "res://tests/test_base.gd"

const TRASH_STORE_SCRIPT := preload("res://src/ProjectLibrary/ProjectTrashStore.gd")
const EXPORT_COORDINATOR_SCRIPT := preload("res://src/ProjectLibrary/ProjectExportCoordinator.gd")
const EXPORT_DIALOG_SCRIPT := preload("res://src/UI/Dialogs/ExportDialog.gd")
const SHARE_SERVICE_SCRIPT := preload("res://src/PlatformServices/ShareService.gd")


func _make_temp_dir(tag: String) -> String:
	var dir_path := "user://tmp_wave1_%s_%d" % [tag, Time.get_ticks_usec()]
	var err := DirAccess.make_dir_recursive_absolute(dir_path)
	check_eq(err, OK, "should create temporary test directory %s" % dir_path)
	return dir_path


func _write_dummy_file(path: String, bytes: PackedByteArray) -> void:
	var parent := path.get_base_dir()
	if not DirAccess.dir_exists_absolute(parent):
		DirAccess.make_dir_recursive_absolute(parent)
	var file := FileAccess.open(path, FileAccess.WRITE)
	check_true(file != null, "should open dummy file for writing: %s" % path)
	if file != null:
		file.store_buffer(bytes)
		file.close()


func _remove_dir_recursive(path: String) -> void:
	if not DirAccess.dir_exists_absolute(path):
		return
	var da := DirAccess.open(path)
	if da == null:
		return
	da.list_dir_begin()
	var item := da.get_next()
	while item != "":
		if item != "." and item != "..":
			var child := path.path_join(item)
			if da.current_is_dir():
				_remove_dir_recursive(child)
			else:
				DirAccess.remove_absolute(child)
		item = da.get_next()
	da.list_dir_end()
	DirAccess.remove_absolute(path)


func test_trash_store_lifecycle_and_restore_collision() -> void:
	var temp_dir := _make_temp_dir("trash")
	var store := TRASH_STORE_SCRIPT.new(temp_dir)
	var base_time := 1_700_000_000

	var proj_a := temp_dir.path_join("hero.pxo")
	var proj_b := temp_dir.path_join("villain.pxo")
	_write_dummy_file(proj_a, PackedByteArray([1, 2, 3, 4]))
	_write_dummy_file(proj_b, PackedByteArray([5, 6, 7]))

	var moved_a: Dictionary = store.move_to_trash(proj_a, "uuid-a", Vector2i(32, 32), base_time)
	check_true(bool(moved_a.get("ok", false)), "move_to_trash should succeed for proj_a")
	check_true(not FileAccess.file_exists(proj_a), "original proj_a should be removed after trash")
	check_eq(store.count(base_time), 1, "trash count should be 1")

	var moved_b: Dictionary = store.move_to_trash(proj_b, "uuid-b", Vector2i(64, 64), base_time)
	check_true(bool(moved_b.get("ok", false)), "move_to_trash should succeed for proj_b")
	var items := store.list_items(base_time + 86400)
	check_eq(items.size(), 2, "list_items should return 2 items")
	check_eq(int(items[0].get("days_left", -1)), 29, "days_left should decrease after 1 day")

	# 模拟原路径出现同名冲突时，恢复应当自动改名为 *_restored.pxo
	_write_dummy_file(proj_a, PackedByteArray([9, 9]))
	var trash_id_a := String(moved_a.get("item", {}).get("trash_id", ""))
	var restored_a: Dictionary = store.restore_item(trash_id_a)
	check_true(bool(restored_a.get("ok", false)), "restore_item should succeed on name collision")
	var restored_path := String(restored_a.get("path", ""))
	check_true(
		restored_path.get_file().contains("_restored"), "collision restore should suffix _restored"
	)
	check_file_exists(restored_path, "restored file should exist on disk")
	check_eq(
		FileAccess.get_file_as_bytes(restored_path), PackedByteArray([1, 2, 3, 4]), "bytes intact"
	)

	# 验证永久删除
	var trash_id_b := String(moved_b.get("item", {}).get("trash_id", ""))
	check_eq(store.permanently_delete(trash_id_b), OK, "permanently_delete should return OK")
	check_eq(store.count(base_time), 0, "trash should be empty after permanently_delete")

	_remove_dir_recursive(temp_dir)


func test_trash_store_expiration_and_empty_trash() -> void:
	var temp_dir := _make_temp_dir("expiry")
	var store := TRASH_STORE_SCRIPT.new(temp_dir)
	var base_time := 1_700_000_000

	var p1 := temp_dir.path_join("old.pxo")
	var p2 := temp_dir.path_join("recent.pxo")
	var p3 := temp_dir.path_join("extra.pxo")
	_write_dummy_file(p1, PackedByteArray([10]))
	_write_dummy_file(p2, PackedByteArray([20]))
	_write_dummy_file(p3, PackedByteArray([30]))

	store.move_to_trash(p1, "u1", Vector2i(16, 16), base_time)
	store.move_to_trash(p2, "u2", Vector2i(16, 16), base_time + 2 * 86400)
	store.move_to_trash(p3, "u3", Vector2i(16, 16), base_time + 5 * 86400)

	# 29 天后：未满 30 天，不应清理任何条目
	var purged_29d := store.purge_expired(base_time + 29 * 86400)
	check_eq(purged_29d, 0, "29 days should not purge items yet")
	check_eq(store.count(base_time + 29 * 86400), 3, "all 3 items should stay at 29 days")

	# 第 30 天边界：p1 刚好满 30 天被清理，p2/p3 保留
	var purged_30d := store.purge_expired(base_time + 30 * 86400)
	check_eq(purged_30d, 1, "exactly 30*86400 seconds should purge 1 expired item")
	check_eq(store.count(base_time + 30 * 86400), 2, "2 newer items should remain")

	var emptied := store.empty_trash()
	check_eq(emptied, 2, "empty_trash should clear remaining 2 items")
	check_eq(store.count(base_time + 30 * 86400), 0, "trash count should be 0 after empty_trash")

	_remove_dir_recursive(temp_dir)


func test_export_coordinator_unique_name_and_zip_packing() -> void:
	var temp_dir := _make_temp_dir("zip")
	var used: Dictionary = {}
	var n1: String = EXPORT_COORDINATOR_SCRIPT.unique_archive_name("sprite.png", used)
	var n2: String = EXPORT_COORDINATOR_SCRIPT.unique_archive_name("sprite.png", used)
	var n3: String = EXPORT_COORDINATOR_SCRIPT.unique_archive_name("sprite.png", used)
	check_eq(n1, "sprite.png", "first archive name should stay unchanged")
	check_ne(n2, n1, "duplicate archive name should be deduplicated")
	check_ne(n3, n2, "third archive name should also be unique")

	var src_a := temp_dir.path_join("a.bin")
	var src_b := temp_dir.path_join("b.bin")
	_write_dummy_file(src_a, PackedByteArray([65, 66, 67]))
	_write_dummy_file(src_b, PackedByteArray([68, 69]))

	var zip_path := temp_dir.path_join("bundle.zip")
	var entries: Array[Dictionary] = [
		{"archive_name": "a.png", "source_path": src_a},
		{"archive_name": "sub/b.png", "source_path": src_b},
	]
	var zip_err: Error = EXPORT_COORDINATOR_SCRIPT.pack_files_to_zip(entries, zip_path)
	check_eq(zip_err, OK, "pack_files_to_zip should succeed")
	check_file_exists(zip_path, "packed zip should exist")

	var reader := ZIPReader.new()
	check_eq(reader.open(zip_path), OK, "ZIPReader should open packed zip")
	check_true(reader.file_exists("a.png"), "zip should contain a.png")
	check_true(reader.file_exists("sub/b.png"), "zip should contain sub/b.png")
	check_eq(reader.read_file("a.png"), PackedByteArray([65, 66, 67]), "zip payload a.png matches")
	check_eq(reader.read_file("sub/b.png"), PackedByteArray([68, 69]), "zip payload b.png matches")
	reader.close()

	_remove_dir_recursive(temp_dir)


func test_export_dialog_helpers_and_share_mime() -> void:
	check_eq(
		EXPORT_DIALOG_SCRIPT.replace_export_extension("hero", ".png"),
		"hero.png",
		"filename without dot should append new extension"
	)
	check_eq(
		EXPORT_DIALOG_SCRIPT.replace_export_extension("a.b.hero.png", ".gif"),
		"a.b.hero.gif",
		"multi-dot filename should replace only trailing extension"
	)
	check_eq(
		EXPORT_DIALOG_SCRIPT.replace_export_extension("dir/sprite.webp", "png"),
		"dir/sprite.png",
		"extension without leading dot should still produce valid separator"
	)

	var small_size: Vector2i = EXPORT_DIALOG_SCRIPT.compute_responsive_dialog_size(
		Vector2(640, 480)
	)
	check_true(
		small_size.x <= 640 and small_size.y <= 480,
		"responsive dialog size must fit within small viewport"
	)
	var large_size: Vector2i = EXPORT_DIALOG_SCRIPT.compute_responsive_dialog_size(
		Vector2(2048, 1536)
	)
	check_true(
		large_size.x >= 500 and large_size.y >= 400 and large_size.x <= 1600,
		"responsive dialog size should expand sensibly on desktop/iPad Pro"
	)

	check_eq(
		SHARE_SERVICE_SCRIPT.mime_type_for_path("out.zip"),
		"application/zip",
		"zip mime type should resolve to application/zip"
	)


func test_wave1_ui_and_coordinator_source_contracts() -> void:
	var gallery_src := (
		FileAccess
		. get_file_as_string("res://src/UI/ProjectGallery/ProjectGallery.gd")
		. replace("\r\n", "\n")
	)
	check_has(gallery_src, "UndoDeleteToast", "ProjectGallery should build 5s UndoDeleteToast")
	check_has(gallery_src, "RecentlyDeleted", "ProjectGallery should expose RecentlyDeleted button")
	check_has(
		gallery_src,
		"BatchExportProgressOverlay",
		"ProjectGallery should build batch export progress overlay"
	)
	check_has(
		gallery_src,
		"func restore_trashed_projects(",
		"ProjectGallery should expose restore_trashed_projects()"
	)

	var main_src := FileAccess.get_file_as_string("res://src/Main.gd").replace("\r\n", "\n")
	check_has(main_src, "batch_started", "Main.gd should wire batch_started")
	check_has(main_src, "batch_progress", "Main.gd should wire batch_progress")
	check_has(main_src, "batch_finished", "Main.gd should wire batch_finished")

	var export_src := FileAccess.get_file_as_string("res://src/UI/Dialogs/ExportDialog.gd").replace(
		"\r\n", "\n"
	)
	check_has(
		export_src,
		"_apply_ios_single_file_option_visibility",
		"ExportDialog should guard iOS multi-file checkboxes without hiding FileFormat"
	)
