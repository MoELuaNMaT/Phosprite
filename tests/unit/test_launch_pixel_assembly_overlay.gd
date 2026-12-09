extends "res://tests/test_base.gd"

const LaunchOverlayScript := preload("res://src/AppShell/PhospriteLaunchOverlay.gd")
const AppShellControllerScript := preload("res://src/AppShell/AppShellController.gd")
const GIRAFFE_TEXTURE: Texture2D = preload("res://assets/graphics/boot_giraffe.png")
const BLUR_SHADER_PATH := "res://src/UI/DesignSystem/LaunchBlurBackdrop.gdshader"
const MAIN_SOURCE_PATH := "res://src/Main.gd"
const GLOBAL_SOURCE_PATH := "res://src/Autoload/Global.gd"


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


func test_launch_phase_state_and_cell_convergence_timeline() -> void:
	var s0: Dictionary = LaunchOverlayScript.compute_phase_state(0.0)
	check_eq(str(s0["phase"]), "assemble", "0.0s 应处于汇聚阶段")
	check_true(is_equal_approx(float(s0["tint_alpha"]), 1.0), "0.0s 炭黑遮罩必须为 1.0，与原生启动页零闪烁衔接")
	check_true(float(s0["blur_radius"]) > 0.0, "0.0s 应已准备好高斯模糊参数")
	check_eq(bool(s0["finished"]), false, "0.0s 不得提前结束")

	var s_mid: Dictionary = LaunchOverlayScript.compute_phase_state(0.08)
	check_eq(str(s_mid["phase"]), "assemble", "0.08s 仍在快速汇聚与破黑阶段")
	check_true(
		(
			float(s_mid["tint_alpha"]) < 0.50
			and float(s_mid["tint_alpha"]) > LaunchOverlayScript.GALLERY_TINT_ALPHA
		),
		"0.08s 内炭黑遮罩必须已降至半透以下，迅速亮出控制台毛玻璃"
	)

	var s_hold: Dictionary = LaunchOverlayScript.compute_phase_state(0.45)
	check_eq(str(s_hold["phase"]), "hold", "0.45s 应已进入拼合定格阶段")
	check_true(is_equal_approx(float(s_hold["wordmark_alpha"]), 1.0), "定格阶段字标应完全显现")
	check_true(is_equal_approx(float(s_hold["icon_alpha"]), 1.0), "定格阶段徽章应完全显形")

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

	var s_done: Dictionary = LaunchOverlayScript.compute_phase_state(0.82)
	check_eq(bool(s_done["finished"]), true, "0.82s 后动画必须彻底完成")
	check_true(is_zero_approx(float(s_done["blur_radius"])), "结束时毛玻璃模糊半径必须归零")
	check_true(is_zero_approx(float(s_done["tint_alpha"])), "结束时炭黑遮罩必须归零")
	check_true(is_zero_approx(float(s_done["backdrop_opacity"])), "结束时遮罩图层必须完全透明")


func test_cold_boot_lazy_resources_and_background_mount_barrier() -> void:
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

	var controller := AppShellControllerScript.new()
	controller.managed_mode = true
	check_eq(controller.should_play_launch_intro(), false, "无头测试模式下必须跳过开屏动画，防止干扰回归用例")
	controller.free()
