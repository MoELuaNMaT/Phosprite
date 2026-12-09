extends Control

## 极轻冷启动引导场景：
## 仅依赖开屏覆盖层与存储策略，零编辑器重型脚本预加载。
## 在渲染长颈鹿像素汇聚动画的同时，通过工作线程异步加载 Main.tscn，避免纯黑底干等。

const LaunchOverlayScript := preload("res://src/AppShell/PhospriteLaunchOverlay.gd")
const StoragePolicy := preload("res://src/PlatformServices/StoragePolicy.gd")

const MAIN_SCENE_PATH := "res://src/Main.tscn"
const ACTIVE_OVERLAY_META := &"phosprite_active_launch_overlay"

var _threaded_loading := false
var _handoff_started := false
var _overlay: CanvasLayer


func _ready() -> void:
	set_meta(&"phosprite_boot_scene", true)
	if not should_use_threaded_boot():
		get_tree().change_scene_to_file.call_deferred(MAIN_SCENE_PATH)
		return

	# 在挂载开屏动画前同步显示缩放，确保 BootScene 与 Main.tscn 坐标系和徽章大小零跳变
	apply_initial_display_scale(get_window())

	var overlay := LaunchOverlayScript.new() as CanvasLayer
	if overlay != null:
		overlay.call(&"set_waiting_for_gallery", true)
		_overlay = overlay
		get_tree().root.set_meta(ACTIVE_OVERLAY_META, overlay)
		get_tree().root.add_child.call_deferred(overlay)

	var err := ResourceLoader.load_threaded_request(MAIN_SCENE_PATH, "PackedScene", true)
	if err != OK:
		_handoff_started = true
		get_tree().change_scene_to_file.call_deferred(MAIN_SCENE_PATH)
		return
	_threaded_loading = true


func _process(_delta: float) -> void:
	if not _threaded_loading or _handoff_started:
		return

	var status := ResourceLoader.load_threaded_get_status(MAIN_SCENE_PATH)
	if status == ResourceLoader.THREAD_LOAD_LOADED:
		var ready_for_handoff := true
		if is_instance_valid(_overlay) and _overlay.has_method(&"is_ready_for_scene_handoff"):
			ready_for_handoff = bool(_overlay.call(&"is_ready_for_scene_handoff"))
		if not ready_for_handoff:
			return
		_handoff_started = true
		var packed := ResourceLoader.load_threaded_get(MAIN_SCENE_PATH) as PackedScene
		if packed != null:
			get_tree().change_scene_to_packed(packed)
		else:
			get_tree().change_scene_to_file(MAIN_SCENE_PATH)
	elif (
		status == ResourceLoader.THREAD_LOAD_FAILED
		or status == ResourceLoader.THREAD_LOAD_INVALID_RESOURCE
	):
		_handoff_started = true
		get_tree().change_scene_to_file(MAIN_SCENE_PATH)


## 判断当前启动是否走多线程异步主场景加载路径
static func should_use_threaded_boot() -> bool:
	return (
		StoragePolicy.uses_managed_project_storage()
		and not Global.headless_test_mode
		and DisplayServer.get_name() != "headless"
	)


## 在挂载开屏动画前提前同步窗口缩放因子，确保 BootScene 与 Main.tscn 坐标系像素级一致
static func apply_initial_display_scale(win: Window) -> float:
	var scale := Global._get_auto_display_scale()
	Global.shrink = scale
	Global.auto_content_scale_factor = scale
	if win != null and DisplayServer.get_name() != "headless":
		win.content_scale_aspect = Window.CONTENT_SCALE_ASPECT_IGNORE
		win.content_scale_mode = Window.CONTENT_SCALE_MODE_DISABLED
		win.min_size = Vector2(320, 200)
		win.content_scale_factor = scale
	return scale
