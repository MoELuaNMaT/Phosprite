extends "res://tests/test_base.gd"

const LaunchOverlayScript := preload("res://src/AppShell/PhospriteLaunchOverlay.gd")
const BootSceneScript := preload("res://src/AppShell/BootScene.gd")
const AppShellControllerScript := preload("res://src/AppShell/AppShellController.gd")
const GIRAFFE_TEXTURE: Texture2D = preload("res://assets/graphics/boot_giraffe.png")
const BLUR_SHADER_PATH := "res://src/UI/DesignSystem/LaunchBlurBackdrop.gdshader"
const BOOT_SCENE_PATH := "res://src/AppShell/BootScene.tscn"
const BOOT_SCRIPT_PATH := "res://src/AppShell/BootScene.gd"
const MAIN_SOURCE_PATH := "res://src/Main.gd"
const GLOBAL_SOURCE_PATH := "res://src/Autoload/Global.gd"
const APP_SHELL_PATH := "res://src/AppShell/AppShellController.gd"
const IOS_WORKFLOW_PATH := "res://.github/workflows/ios-build.yml"


func test_extract_logical_cells_preserves_full_giraffe_badge_and_stagger() -> void:
	var img := GIRAFFE_TEXTURE.get_image()
	check_true(img != null and not img.is_empty(), "boot_giraffe.png 必须可正常加载")

	var full_cells: Array[Dictionary] = LaunchOverlayScript.extract_logical_cells(img, 32, false)
	check_eq(full_cells.size(), 1024, "完整 32x32 徽章应精确提取 1024 个逻辑像素格")

	var fg_count := 0
	var bg_count := 0
	var bg_delay_sum := 0.0
	var fg_delay_sum := 0.0
	var min_fg_delay := 999.0
	for cell in full_cells:
		var delay := float(cell["delay"])
		var dur := float(cell["flight_duration"])
		check_true(delay + dur <= LaunchOverlayScript.ASSEMBLE_END + 0.0001, "每个像素块必须在汇聚阶段结束前归位")
		if bool(cell["is_fg"]):
			fg_count += 1
			fg_delay_sum += delay
			min_fg_delay = minf(min_fg_delay, delay)
		else:
			bg_count += 1
			bg_delay_sum += delay

	check_eq(fg_count, 424, "长颈鹿与星星主体应精确保留全部 424 格")
	check_eq(bg_count, 600, "深蓝星空底应精确保留全部 600 格")
	check_true(
		(bg_delay_sum / float(bg_count)) < (fg_delay_sum / float(fg_count)), "星空底像素平均应先于长颈鹿主体起飞汇聚"
	)
	check_true(min_fg_delay <= 0.02, "前景长颈鹿像素必须在冷启动接管首帧立即起飞，消除纯黑底等待感")

	var safe_rounded_cells: Array[Dictionary] = LaunchOverlayScript.extract_logical_cells(
		img, 32, true
	)
	var rounded_fg := 0
	for cell in safe_rounded_cells:
		if bool(cell["is_fg"]):
			rounded_fg += 1
	check_eq(rounded_fg, 424, "即使开启圆角裁剪也绝不裁掉任何长颈鹿或星星前景像素")


func test_launch_phase_state_and_async_gallery_wait_timeline() -> void:
	var s0: Dictionary = LaunchOverlayScript.compute_phase_state(0.0)
	check_eq(str(s0["phase"]), "assemble", "0.0s 应处于汇聚阶段")
	check_true(is_equal_approx(float(s0["tint_alpha"]), 1.0), "0.0s 炭黑遮罩必须为 1.0，与原生启动页零闪烁衔接")
	check_true(float(s0["blur_radius"]) > 0.0, "0.0s 应已准备好高斯模糊参数")
	check_eq(bool(s0["finished"]), false, "0.0s 不得提前结束")

	# 异步等待底层作品库尚未就绪时：像素可照常定格，但不得提前透出空白底图
	var s_wait_hold: Dictionary = LaunchOverlayScript.compute_phase_state(0.60, false, 0.0)
	check_eq(str(s_wait_hold["phase"]), "hold", "作品库未就绪前应停留在 hold 阶段等待")
	check_true(is_equal_approx(float(s_wait_hold["tint_alpha"]), 1.0), "作品库尚未就绪前不得提前揭开遮罩，防止露出未渲染底面")
	check_eq(bool(s_wait_hold["finished"]), false, "作品库未就绪前动画不得结束")

	# 作品库就绪并推进破黑计时 0.10s 时应迅速亮出毛玻璃
	var s_revealed: Dictionary = LaunchOverlayScript.compute_phase_state(0.45, true, 0.10)
	check_eq(str(s_revealed["phase"]), "hold", "0.45s 就绪后应在毛玻璃背景上短暂定格")
	check_true(float(s_revealed["tint_alpha"]) < 0.50, "作品库就绪后 0.10s 内炭黑遮罩应降至半透以下，迅速亮出控制台毛玻璃")
	check_true(is_equal_approx(float(s_revealed["wordmark_alpha"]), 1.0), "定格阶段字标应完全显现")

	var img := GIRAFFE_TEXTURE.get_image()
	var full_cells: Array[Dictionary] = LaunchOverlayScript.extract_logical_cells(img, 32, false)
	var origin := Vector2(100.0, 200.0)
	var cell_px := 6.0
	for cell in full_cells:
		var tf: Dictionary = LaunchOverlayScript.compute_cell_transform(
			cell, 0.45, origin, cell_px, 400.0
		)
		check_eq(bool(tf["settled"]), true, "进入定格期后所有像素格必须全部归位")
		var expected_pos := (
			origin + Vector2(float(cell["gx"]) * cell_px, float(cell["gy"]) * cell_px)
		)
		check_true((tf["pos"] as Vector2).is_equal_approx(expected_pos), "归位像素坐标必须精确对齐目标像素网格")

	var s_done: Dictionary = LaunchOverlayScript.compute_phase_state(0.95, true, 0.55)
	check_eq(bool(s_done["finished"]), true, "0.95s 后动画必须彻底完成")
	check_true(is_zero_approx(float(s_done["blur_radius"])), "结束时毛玻璃模糊半径必须归零")
	check_true(is_zero_approx(float(s_done["tint_alpha"])), "结束时炭黑遮罩必须归零")
	check_true(is_zero_approx(float(s_done["backdrop_opacity"])), "结束时遮罩图层必须完全透明")


func test_lightweight_boot_scene_threaded_handoff_and_clean_pck_contracts() -> void:
	check_eq(
		str(ProjectSettings.get_setting("application/run/main_scene")),
		BOOT_SCENE_PATH,
		"应用主入口必须是极轻量化 BootScene.tscn，避免等待 Main.gd 编译才进第一帧"
	)

	var boot_tscn := FileAccess.get_file_as_string(BOOT_SCENE_PATH)
	check_true(
		not boot_tscn.contains("Main.gd") and not boot_tscn.contains("ProjectGallery.tscn"),
		"BootScene.tscn 严禁挂载 Main.gd 或任何重型 UI 子场景"
	)

	var boot_src := FileAccess.get_file_as_string(BOOT_SCRIPT_PATH)
	check_has(
		boot_src, "ResourceLoader.load_threaded_request", "BootScene 必须通过工作线程后台异步加载 Main.tscn"
	)
	check_has(
		boot_src,
		"apply_initial_display_scale(get_window())",
		"BootScene 必须在挂载开屏动画前同步显示缩放，消除切入 Main.tscn 时的尺寸跳变"
	)
	var orig_shrink := Global.shrink
	var orig_auto_scale := Global.auto_content_scale_factor
	var expected_scale := Global._get_auto_display_scale()
	var applied_scale: float = BootSceneScript.apply_initial_display_scale(null)
	check_true(
		is_equal_approx(applied_scale, expected_scale), "BootScene 初始缩放因子必须与 Main/Global 自动缩放因子一致"
	)
	check_true(
		is_equal_approx(Global.shrink, expected_scale),
		"apply_initial_display_scale 必须同步设置 Global.shrink"
	)
	Global.shrink = orig_shrink
	Global.auto_content_scale_factor = orig_auto_scale
	check_eq(BootSceneScript.should_use_threaded_boot(), false, "无头回归模式下 BootScene 不启用视觉开屏阻塞")

	var app_shell_src := FileAccess.get_file_as_string(APP_SHELL_PATH)
	check_has(
		app_shell_src,
		"ACTIVE_LAUNCH_OVERLAY_META",
		"AppShellController 必须认领 BootScene 提前挂起的开屏层，做到零闪烁衔接"
	)
	check_has(app_shell_src, "notify_gallery_ready", "AppShellController 在作品库首帧就绪后必须通知开屏层点亮毛玻璃背景")

	var shader_src := FileAccess.get_file_as_string(BLUR_SHADER_PATH)
	check_has(shader_src, "shader_type canvas_item;", "毛玻璃着色器必须是 canvas_item 类型")
	check_has(shader_src, "hint_screen_texture", "毛玻璃着色器必须通过 hint_screen_texture 采样控制台")
	for uniform_name in ["blur_radius", "tint_color", "tint_alpha", "backdrop_opacity"]:
		check_has(shader_src, uniform_name, "毛玻璃着色器必须暴露 uniform %s" % uniform_name)
	check_true(
		(
			not shader_src.contains("MODE_TEXTURE_BLIT")
			and not shader_src.contains("DrawableTexture2D")
		),
		"着色器严禁包含 Godot 4.7 专属 API 以兼容双端测试与打包"
	)

	var main_src := FileAccess.get_file_as_string(MAIN_SOURCE_PATH)
	check_has(
		main_src,
		"app_shell_controller.is_launch_intro_active()",
		"Main 后台编辑器预热必须检查开屏动画状态，防止主线程加载导致动画中途卡顿"
	)
	check_has(
		main_src,
		"await app_shell_controller.launch_intro_finished",
		"Main 必须等待开屏动画完成或跳过后再开始后台加载编辑器子场景"
	)

	var global_src := FileAccess.get_file_as_string(GLOBAL_SOURCE_PATH).replace("\r\n", "\n")
	check_true(
		not global_src.contains('preload("res://src/UI/Timeline/LayerButton.tscn")'),
		"Global 不得在冷启动期急切 preload LayerButton.tscn"
	)
	check_has(
		global_src,
		"if not saved_font_name.is_empty():\n\t\tvar font_names := get_available_font_names()",
		"默认未指定自定义字体时冷启动不得全量扫描 OS 系统字体表"
	)

	var ios_wf := FileAccess.get_file_as_string(IOS_WORKFLOW_PATH)
	check_has(
		ios_wf,
		"/tmp/godot-headless/Godot.app/Contents/MacOS/Godot",
		"iOS CI 必须把 Godot.app 解压到 /tmp，避免 macOS 引擎包混入 Phosprite.pck"
	)
	check_has(ios_wf, 'if b"Godot.app/" in data:', "iOS CI 归档校验必须拦截 Godot.app 残留泄漏进 Phosprite.pck")

	var controller := AppShellControllerScript.new()
	controller.managed_mode = true
	check_eq(controller.should_play_launch_intro(), false, "无头测试模式下必须跳过开屏动画，防止干扰回归用例")
	controller.free()


func test_autoloads_avoid_static_editor_preloads_and_heavy_classes() -> void:
	var autoload_paths: PackedStringArray = [
		"res://src/Autoload/Global.gd",
		"res://src/Autoload/Import.gd",
		"res://src/Autoload/OpenSave.gd",
		"res://src/Autoload/DrawingAlgos.gd",
		"res://src/Autoload/Tools.gd",
		"res://src/Autoload/Export.gd",
		"res://src/Autoload/Palettes.gd",
		"res://src/Autoload/ExtensionsApi.gd",
	]
	var forbidden_classes: PackedStringArray = [
		"Project",
		"Canvas",
		"AnimationTimeline",
		"ShaderLoader",
		"Brushes",
	]
	var heavy_preload_re := RegEx.new()
	heavy_preload_re.compile("preload\\s*\\(\\s*[\"'][^\"']*(?:\\.tscn|\\.gdshader)[\"']\\s*\\)")
	var class_regexes: Dictionary[String, RegEx] = {}
	for cls_name in forbidden_classes:
		var re := RegEx.new()
		re.compile("\\b" + cls_name + "\\b")
		class_regexes[cls_name] = re

	for path in autoload_paths:
		var raw := FileAccess.get_file_as_string(path).replace("\r\n", "\n")
		check_true(
			heavy_preload_re.search(raw) == null, "%s 不得包含静态 .tscn 或 .gdshader preload" % path
		)
		var stripped := _strip_gd_comments_and_strings(raw)
		for cls_name in forbidden_classes:
			check_true(
				class_regexes[cls_name].search(stripped) == null,
				"%s 不得在代码中静态引用重型类 %s" % [path, cls_name]
			)


static func _strip_gd_comments_and_strings(text: String) -> String:
	var out := PackedStringArray()
	var i := 0
	var n := text.length()
	while i < n:
		var ch := text.substr(i, 1)
		var tri := text.substr(i, 3)
		if tri == '"""' or tri == "'''":
			i += 3
			while i < n and text.substr(i, 3) != tri:
				i += 2 if text.substr(i, 1) == "\\" else 1
			i += 3
			out.append(" ")
		elif ch == '"' or ch == "'":
			i += 1
			while i < n and text.substr(i, 1) != ch:
				i += 2 if text.substr(i, 1) == "\\" else 1
			i += 1
			out.append(" ")
		elif ch == "#":
			while i < n and text.substr(i, 1) != "\n":
				i += 1
		else:
			out.append(ch)
			i += 1
	return "".join(out)
