extends "res://tests/test_base.gd"

const SHARE_SERVICE := preload("res://src/PlatformServices/ShareService.gd")
const GLOBAL_SCRIPT := preload("res://src/Autoload/Global.gd")
const NATIVE_DOCS_HEADER := "res://ios/native_documents_src/phosprite_native_documents.h"
const NATIVE_DOCS_SOURCE := "res://ios/native_documents_src/phosprite_native_documents.mm"
const EXPORT_PRESETS_PATH := "res://export_presets.cfg"


class MockShareSingleton:
	extends Object

	var call_count := 0

	func share(_payload: Dictionary) -> void:
		call_count += 1


class MockSharePlugin:
	extends RefCounted

	signal share_completed(activity_type: String)
	signal share_canceled
	signal share_failed(message: String)

	var last_payload := {}
	var call_count := 0
	var mode := "sync_completed"

	func share(payload: Dictionary) -> void:
		call_count += 1
		last_payload = payload.duplicate(true)
		match mode:
			"sync_completed":
				share_completed.emit("com.apple.UIKit.activity.SaveToFiles")
			"sync_canceled":
				share_canceled.emit()
			"sync_failed":
				share_failed.emit("Simulated synchronous failure")
			"deferred_completed":
				_emit_deferred_completed.call_deferred()

	func _emit_deferred_completed() -> void:
		share_completed.emit("com.apple.UIKit.activity.AirDrop")


class MockNativeDocumentsShare:
	extends Object

	signal share_completed(activity_type: String)
	signal share_canceled
	signal share_failed(message: String)

	var last_path := ""
	var last_title := ""
	var call_count := 0
	var should_start := true
	var emit_sync_complete := true

	func share_file(path: String, title: String = "") -> bool:
		call_count += 1
		last_path = path
		last_title = title
		if not should_start:
			return false
		if emit_sync_complete:
			share_completed.emit("com.apple.UIKit.activity.CopyToPasteboard")
		return true


func _write_temp_export_file(file_name: String) -> String:
	SHARE_SERVICE.reset_staging_directory()
	var full_path := SHARE_SERVICE.STAGING_DIRECTORY.path_join(file_name)
	var file := FileAccess.open(full_path, FileAccess.WRITE)
	if file != null:
		file.store_string("GIF89a-test-artifact")
		file.close()
	return full_path


func test_p0_04_share_completion_gate_handles_synchronous_and_async_signals() -> void:
	var artifact := _write_temp_export_file("hero_walk.gif")
	check_file_exists(artifact, "staged test artifact must exist before sharing")

	var sync_ok_plugin := MockSharePlugin.new()
	sync_ok_plugin.mode = "sync_completed"
	var ok_result := await SHARE_SERVICE.share_file_with_plugin_and_wait(
		sync_ok_plugin, artifact, "Walk Cycle"
	)
	check_true(ok_result, "synchronous share_completed must resolve true without deadlocking")
	check_eq(sync_ok_plugin.call_count, 1, "share() must be invoked exactly once")
	check_true(
		not sync_ok_plugin.get_signal_connection_list(&"share_completed").size() > 0,
		"ShareCompletionGate must disconnect share_completed after settling"
	)

	var sync_cancel_plugin := MockSharePlugin.new()
	sync_cancel_plugin.mode = "sync_canceled"
	var cancel_result := await SHARE_SERVICE.share_file_with_plugin_and_wait(
		sync_cancel_plugin, artifact, "Walk Cycle"
	)
	check_true(
		not cancel_result, "synchronous share_canceled must resolve false without hanging on await"
	)

	var sync_fail_plugin := MockSharePlugin.new()
	sync_fail_plugin.mode = "sync_failed"
	var fail_result := await SHARE_SERVICE.share_file_with_plugin_and_wait(
		sync_fail_plugin, artifact, "Walk Cycle"
	)
	check_true(
		not fail_result, "synchronous share_failed must resolve false without hanging on await"
	)

	var async_plugin := MockSharePlugin.new()
	async_plugin.mode = "deferred_completed"
	var async_result := await SHARE_SERVICE.share_file_with_plugin_and_wait(
		async_plugin, artifact, "Walk Cycle"
	)
	check_true(async_result, "deferred share_completed must still resolve true asynchronously")

	var unlaunchable_native := MockNativeDocumentsShare.new()
	unlaunchable_native.should_start = false
	var unstarted_result := await SHARE_SERVICE.share_file_with_plugin_and_wait(
		unlaunchable_native, artifact, "Walk Cycle"
	)
	check_true(
		not unstarted_result,
		"failed native share presentation must cancel the gate and return false immediately"
	)
	check_eq(
		unlaunchable_native.get_signal_connection_list(&"share_completed").size(),
		0,
		"failed presentation must not leak signal connections on the native singleton"
	)


func test_p0_03_share_service_preserves_animated_files_and_prefers_native_bridge() -> void:
	for file_name: String in ["anim.gif", "anim.apng", "anim.webp", "sprite.png"]:
		var payload := SHARE_SERVICE.build_share_plugin_payload(
			"user://.share_export/" + file_name, "Phosprite Export", "", ""
		)
		var mime := str(payload.get("mime_type", ""))
		check_eq(
			mime,
			"application/octet-stream",
			(
				"%s fallback payload must use application/octet-stream to preserve raw file URL"
				% file_name
			)
		)
		check_true(
			not mime.begins_with("image/"),
			"%s must never pass image/* to SharePlugin UIImage(contentsOfFile:)" % file_name
		)
		check_true(
			str(payload.get("file_path", "")).ends_with(file_name),
			"%s payload must retain the original filename on disk" % file_name
		)

	var artifact := _write_temp_export_file("loop_anim.apng")
	var had_native := Engine.has_singleton("PhospriteNativeDocuments")
	var had_share := Engine.has_singleton("SharePlugin")
	if not had_native and not had_share:
		var mock_native := MockNativeDocumentsShare.new()
		var mock_share := MockShareSingleton.new()
		Engine.register_singleton("PhospriteNativeDocuments", mock_native)
		Engine.register_singleton("SharePlugin", mock_share)
		var waited_ok := await SHARE_SERVICE.share_file_and_wait(artifact, "APNG Export")
		Engine.unregister_singleton("PhospriteNativeDocuments")
		Engine.unregister_singleton("SharePlugin")
		check_true(waited_ok, "PhospriteNativeDocuments.share_file must complete cleanly")
		check_eq(
			mock_native.call_count,
			1,
			"ShareService must prefer PhospriteNativeDocuments.share_file when available"
		)
		check_eq(
			mock_share.call_count,
			0,
			"SharePlugin fallback must not run when PhospriteNativeDocuments handles sharing"
		)
		check_true(
			mock_native.last_path.ends_with("loop_anim.apng"),
			"native share_file must receive the physical path with original filename"
		)
		mock_native.free()
		mock_share.free()


func test_p0_01_and_p0_03_native_plugin_contracts() -> void:
	var header := FileAccess.get_file_as_string(NATIVE_DOCS_HEADER)
	var source := FileAccess.get_file_as_string(NATIVE_DOCS_SOURCE)

	check_has(
		header, "bool share_file(", "PhospriteNativeDocuments header must declare share_file()"
	)
	check_has(
		source,
		"UIActivityViewController",
		"native file sharing must present UIActivityViewController with a file URL"
	)
	check_has(
		source,
		"popoverPresentationController",
		"iPad share sheet must configure UIPopoverPresentationController to prevent crash"
	)
	check_has(
		source,
		"permittedArrowDirections = 0",
		"iPad share sheet popover must anchor cleanly without arrow crash"
	)
	check_has(
		source,
		"UISceneWillConnectNotification",
		"cold-launch Open-In must observe UISceneWillConnectNotification in +load"
	)
	check_has(
		source,
		"object_getClass(p_scene.delegate)",
		"Open-In hook must target the runtime SwiftUI/UIKit scene delegate class"
	)
	check_has(
		source,
		"method_exchangeImplementations",
		"Open-In hook must swizzle existing delegate methods when class_addMethod returns NO"
	)
	check_has(
		source,
		"should_accept_open_in_url",
		"multi-path Open-In hooks must deduplicate repeated callbacks for the same URL"
	)
	check_has(
		source,
		"copy_external_url_with_scope",
		"security-scoped access must start synchronously on UIKit callback and release after copy"
	)


func test_p0_12_ipad_memory_entitlement_undo_cap_and_serial_photo_import() -> void:
	var presets := FileAccess.get_file_as_string(EXPORT_PRESETS_PATH)
	var ios_start := presets.find("[preset.9.options]")
	check_true(ios_start >= 0, "iOS preset options section must exist in export_presets.cfg")
	var ios_end := presets.find("\n[preset.", ios_start + 1)
	if ios_end < 0:
		ios_end = presets.length()
	var ios_options := presets.substr(ios_start, ios_end - ios_start)

	check_has(
		ios_options,
		"entitlements/increased_memory_limit=true",
		"iOS preset must enable increased_memory_limit to raise Jetsam ceiling on iPad"
	)
	check_has(
		ios_options,
		'application/min_ios_version="16.0"',
		"iOS preset must require iOS 16.0+ matching native plugin minimum deployment version"
	)

	check_eq(
		GLOBAL_SCRIPT.default_max_undo_steps_for_platform(false, "Linux"),
		0,
		"desktop builds keep unlimited undo steps (0) by default"
	)
	check_eq(
		GLOBAL_SCRIPT.default_max_undo_steps_for_platform(true, "Android"),
		64,
		"mobile feature builds cap default undo steps at 64"
	)
	check_eq(
		GLOBAL_SCRIPT.default_max_undo_steps_for_platform(false, "iOS"),
		64,
		"iOS builds cap default undo steps at 64 to prevent unbounded image snapshot OOM"
	)

	var native_src := FileAccess.get_file_as_string(NATIVE_DOCS_SOURCE)
	check_has(
		native_src,
		"configuration.selectionLimit = 16;",
		"PHPicker must cap multi-selection at 16 images instead of unbounded 0"
	)
	check_has(
		native_src,
		"DISPATCH_QUEUE_SERIAL",
		"PHPicker image decoding must run on a serial queue to bound peak RGBA memory"
	)
	check_has(
		native_src,
		"process_photo_results_serially",
		"PHPicker results must decode one photo at a time inside @autoreleasepool"
	)
	check_has(
		native_src,
		"p_image.CGImage != nil",
		"write_photo_png must only swap axes when reading raw CGImage pixel dimensions"
	)
