extends CanvasLayer

## Phosprite 冷启动程序化像素汇聚开屏动画层：
## 1) 0.00s 以纯暖夜炭黑 #1C1B1A 无缝衔接 iOS 启动页并立刻涌入像素；
## 2) 0.00s -> 0.16s 极速破黑透出作品库毛玻璃；0.00s -> 0.38s 完成 32x32 像素汇聚；
## 3) 0.38s -> 0.52s 完整徽章与 PHOSPRITE 字标短暂定格；
## 4) 0.52s -> 0.78s 图标上浮渐隐、毛玻璃平滑消散，切入可交互作品库后通知后台加载并销毁。

signal intro_finished

const CHARCOAL_BG := Color(0.109804, 0.105882, 0.101961, 1.0)
const WORDMARK_COLOR := Color(0.956863, 0.937255, 0.901961, 1.0)
const BADGE_FRAME_COLOR := Color(0.956863, 0.937255, 0.901961, 0.28)
const GIRAFFE_TEXTURE: Texture2D = preload("res://assets/graphics/boot_giraffe.png")
const BLUR_SHADER: Shader = preload("res://src/UI/DesignSystem/LaunchBlurBackdrop.gdshader")
const UIFont := preload("res://src/UI/DesignSystem/PhospriteUIFont.gd")

const GRID_SIZE := 32
const TINT_REVEAL_END := 0.16
const ASSEMBLE_END := 0.38
const HOLD_END := 0.52
const TOTAL_DURATION := 0.78
const SKIP_FADE_DURATION := 0.14
const SKIP_ARM_DELAY := 0.08
const PEAK_BLUR_RADIUS := 18.0
const GALLERY_TINT_ALPHA := 0.16

var _cells: Array[Dictionary] = []
var _elapsed := 0.0
var _skipping := false
var _skip_elapsed := 0.0
var _skip_start_state: Dictionary = {}
var _finished := false
var _first_process_frame := true
var _saved_low_processor_stored := false
var _saved_low_processor := true
var _backdrop: ColorRect
var _backdrop_mat: ShaderMaterial
var _canvas: Control
var _wordmark_font: Font


class _LaunchPixelCanvas:
	extends Control

	var overlay_owner: CanvasLayer

	func _draw() -> void:
		if overlay_owner == null:
			return
		overlay_owner._draw_overlay_content(self)

	func _gui_input(event: InputEvent) -> void:
		if overlay_owner != null:
			overlay_owner._handle_canvas_input(event)


func _ready() -> void:
	name = &"PhospriteLaunchOverlay"
	layer = 120
	process_mode = Node.PROCESS_MODE_ALWAYS

	var img := GIRAFFE_TEXTURE.get_image()
	_cells = extract_logical_cells(img, GRID_SIZE, false)

	var pixel_font := UIFont.load_bundled_pixel()
	_wordmark_font = pixel_font if pixel_font != null else ThemeDB.fallback_font

	_backdrop = ColorRect.new()
	_backdrop.name = &"LaunchBlurBackdrop"
	_backdrop.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	_backdrop.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_backdrop_mat = ShaderMaterial.new()
	_backdrop_mat.shader = BLUR_SHADER
	_backdrop_mat.set_shader_parameter("blur_radius", PEAK_BLUR_RADIUS)
	_backdrop_mat.set_shader_parameter("tint_color", CHARCOAL_BG)
	_backdrop_mat.set_shader_parameter("tint_alpha", 1.0)
	_backdrop_mat.set_shader_parameter("backdrop_opacity", 1.0)
	_backdrop.material = _backdrop_mat
	add_child(_backdrop)

	var pixel_canvas := _LaunchPixelCanvas.new()
	pixel_canvas.name = &"LaunchPixelCanvas"
	pixel_canvas.overlay_owner = self
	pixel_canvas.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	pixel_canvas.mouse_filter = Control.MOUSE_FILTER_STOP
	_canvas = pixel_canvas
	add_child(_canvas)

	# 动画播放期间暂时关闭低功耗模式，保证 120Hz ProMotion 满帧渲染，结束即还原
	_saved_low_processor = OS.low_processor_usage_mode
	_saved_low_processor_stored = true
	OS.low_processor_usage_mode = false

	_apply_phase_state(compute_phase_state(0.0))


func _process(delta: float) -> void:
	if _finished:
		return
	# 丢弃 Main._ready() 完成后的首帧超大 delta 尖峰，避免像素瞬间跳跃
	var step := minf(delta, 0.016) if _first_process_frame else clampf(delta, 0.0, 0.033)
	_first_process_frame = false
	if _skipping:
		_skip_elapsed += step
		var u := clampf(_skip_elapsed / SKIP_FADE_DURATION, 0.0, 1.0)
		var state := _compute_skip_state(u)
		_apply_phase_state(state)
		if is_instance_valid(_canvas):
			_canvas.queue_redraw()
		if u >= 1.0:
			_finish()
		return

	_elapsed += step
	var phase_state := compute_phase_state(_elapsed)
	_apply_phase_state(phase_state)
	if is_instance_valid(_canvas):
		_canvas.queue_redraw()
	if bool(phase_state["finished"]):
		_finish()


func _exit_tree() -> void:
	_restore_low_processor_mode()


## 判断逻辑格是否属于四角像素阶梯裁剪区域（仅在显式开启圆角裁剪时对纯背景格生效）
static func is_corner_cutout(gx: int, gy: int, grid_size: int = GRID_SIZE) -> bool:
	var dx := mini(gx, grid_size - 1 - gx)
	var dy := mini(gy, grid_size - 1 - gy)
	return (dx == 0 and dy <= 2) or (dx == 1 and dy <= 1) or (dx == 2 and dy == 0)


## 从原图提取逻辑像素格，并计算每个像素块的确定性起始方向与径向错峰时间
static func extract_logical_cells(
	img: Image, grid_size: int = GRID_SIZE, rounded_corners: bool = false
) -> Array[Dictionary]:
	var cells: Array[Dictionary] = []
	if img == null or img.is_empty() or grid_size <= 0:
		return cells
	var work_img := img
	if work_img.is_compressed():
		work_img = img.duplicate() as Image
		if work_img == null or work_img.decompress() != OK:
			return cells

	var w := work_img.get_width()
	var h := work_img.get_height()
	var step_x := maxi(1, int(w / float(grid_size)))
	var step_y := maxi(1, int(h / float(grid_size)))
	var bg_color := work_img.get_pixel(0, 0)
	var half := float(grid_size - 1) * 0.5
	var max_dist := maxf(1.0, Vector2(half, half).length())

	for gy in range(grid_size):
		for gx in range(grid_size):
			var sx := clampi(gx * step_x + int(step_x * 0.5), 0, w - 1)
			var sy := clampi(gy * step_y + int(step_y * 0.5), 0, h - 1)
			var col := work_img.get_pixel(sx, sy)
			var color_diff := (
				absf(col.r - bg_color.r) + absf(col.g - bg_color.g) + absf(col.b - bg_color.b)
			)
			var is_fg := color_diff > 0.04
			if rounded_corners and not is_fg and is_corner_cutout(gx, gy, grid_size):
				continue

			var h1 := float(((gx * 73856093) ^ (gy * 19349663)) & 1023) / 1023.0
			var h2 := float(((gx * 83492791) ^ (gy * 49979687)) & 1023) / 1023.0

			var offset_vec := Vector2(float(gx) - half, float(gy) - half)
			var dist_norm := clampf(offset_vec.length() / max_dist, 0.0, 1.0)
			var dir: Vector2
			if offset_vec.length_squared() < 0.05:
				dir = Vector2.UP.rotated(h1 * TAU)
			else:
				dir = offset_vec.normalized().rotated((h1 - 0.5) * 0.56)

			var travel_mult := 0.68 + h2 * 0.42
			var delay: float
			var flight_duration: float
			if is_fg:
				delay = 0.005 + (1.0 - dist_norm) * 0.030 + h2 * 0.015
				flight_duration = 0.28 + h1 * 0.05
			else:
				delay = dist_norm * 0.018 + h1 * 0.007
				flight_duration = 0.24 + h2 * 0.05

			(
				cells
				. append(
					{
						"gx": gx,
						"gy": gy,
						"color": col,
						"is_fg": is_fg,
						"dir": dir,
						"dist_norm": dist_norm,
						"travel_mult": travel_mult,
						"delay": delay,
						"flight_duration": flight_duration,
					}
				)
			)
	return cells


## 计算任意时刻开屏各层（毛玻璃模糊、炭黑遮罩、徽章与字标不透明度）的状态
static func compute_phase_state(elapsed: float) -> Dictionary:
	if elapsed <= 0.0:
		return {
			"phase": "assemble",
			"blur_radius": PEAK_BLUR_RADIUS,
			"tint_alpha": 1.0,
			"backdrop_opacity": 1.0,
			"icon_alpha": 1.0,
			"icon_lift_y": 0.0,
			"wordmark_alpha": 0.0,
			"frame_alpha": 0.0,
			"allow_passthrough": false,
			"finished": false,
		}
	if elapsed < ASSEMBLE_END:
		var tint_u := clampf(elapsed / TINT_REVEAL_END, 0.0, 1.0)
		var tint := lerpf(1.0, GALLERY_TINT_ALPHA, _ease_out_cubic(tint_u))
		var wm_u := clampf((elapsed - 0.18) / (ASSEMBLE_END - 0.18), 0.0, 1.0)
		var frame_u := clampf((elapsed - 0.26) / (ASSEMBLE_END - 0.26), 0.0, 1.0)
		return {
			"phase": "assemble",
			"blur_radius": PEAK_BLUR_RADIUS,
			"tint_alpha": tint,
			"backdrop_opacity": 1.0,
			"icon_alpha": 1.0,
			"icon_lift_y": 0.0,
			"wordmark_alpha": _ease_out_quad(wm_u),
			"frame_alpha": _ease_out_quad(frame_u),
			"allow_passthrough": false,
			"finished": false,
		}
	if elapsed < HOLD_END:
		return {
			"phase": "hold",
			"blur_radius": PEAK_BLUR_RADIUS,
			"tint_alpha": GALLERY_TINT_ALPHA,
			"backdrop_opacity": 1.0,
			"icon_alpha": 1.0,
			"icon_lift_y": 0.0,
			"wordmark_alpha": 1.0,
			"frame_alpha": 1.0,
			"allow_passthrough": false,
			"finished": false,
		}
	if elapsed < TOTAL_DURATION:
		var u := clampf((elapsed - HOLD_END) / (TOTAL_DURATION - HOLD_END), 0.0, 1.0)
		var e := _ease_in_out_cubic(u)
		var icon_fade := clampf(u / 0.78, 0.0, 1.0)
		var icon_a := 1.0 - _ease_out_quad(icon_fade)
		return {
			"phase": "reveal",
			"blur_radius": lerpf(PEAK_BLUR_RADIUS, 0.0, e),
			"tint_alpha": lerpf(GALLERY_TINT_ALPHA, 0.0, e),
			"backdrop_opacity": 1.0 - smoothstep(0.65, 1.0, u),
			"icon_alpha": icon_a,
			"icon_lift_y": -14.0 * _ease_out_cubic(u),
			"wordmark_alpha": icon_a,
			"frame_alpha": icon_a,
			"allow_passthrough": u >= 0.65,
			"finished": false,
		}
	return {
		"phase": "done",
		"blur_radius": 0.0,
		"tint_alpha": 0.0,
		"backdrop_opacity": 0.0,
		"icon_alpha": 0.0,
		"icon_lift_y": -14.0,
		"wordmark_alpha": 0.0,
		"frame_alpha": 0.0,
		"allow_passthrough": true,
		"finished": true,
	}


## 计算单像素块在指定时间点的屏幕位置、尺寸与透明度
static func compute_cell_transform(
	cell: Dictionary, elapsed: float, origin: Vector2, cell_px: float, spread_radius: float
) -> Dictionary:
	var gx := int(cell["gx"])
	var gy := int(cell["gy"])
	var target_pos := origin + Vector2(float(gx) * cell_px, float(gy) * cell_px)
	var dir := cell["dir"] as Vector2
	var travel_mult := float(cell["travel_mult"])
	var start_pos := target_pos + dir * spread_radius * travel_mult
	var delay := float(cell["delay"])
	var dur := maxf(0.001, float(cell["flight_duration"]))

	if elapsed <= delay:
		return {
			"pos": start_pos,
			"size": cell_px * 1.45,
			"alpha": 0.0,
			"settled": false,
		}
	if elapsed >= delay + dur:
		return {
			"pos": target_pos,
			"size": cell_px,
			"alpha": 1.0,
			"settled": true,
		}
	var t := clampf((elapsed - delay) / dur, 0.0, 1.0)
	var e := _ease_out_cubic(t)
	return {
		"pos": start_pos.lerp(target_pos, e),
		"size": lerpf(cell_px * 1.45, cell_px, e),
		"alpha": clampf(0.55 + t * 4.5, 0.0, 1.0),
		"settled": false,
	}


## 请求快速跳过开屏动画
func request_skip() -> void:
	if _finished or _skipping:
		return
	_skipping = true
	_skip_elapsed = 0.0
	_skip_start_state = compute_phase_state(_elapsed)


func _compute_skip_state(u: float) -> Dictionary:
	var e := _ease_out_quad(u)
	var start_blur := float(_skip_start_state.get("blur_radius", PEAK_BLUR_RADIUS))
	var start_tint := float(_skip_start_state.get("tint_alpha", GALLERY_TINT_ALPHA))
	var start_bg_op := float(_skip_start_state.get("backdrop_opacity", 1.0))
	var start_icon := float(_skip_start_state.get("icon_alpha", 1.0))
	var start_wm := float(_skip_start_state.get("wordmark_alpha", 0.0))
	var start_frame := float(_skip_start_state.get("frame_alpha", 0.0))
	var start_lift := float(_skip_start_state.get("icon_lift_y", 0.0))
	return {
		"phase": "reveal",
		"blur_radius": lerpf(start_blur, 0.0, e),
		"tint_alpha": lerpf(start_tint, 0.0, e),
		"backdrop_opacity": lerpf(start_bg_op, 0.0, e),
		"icon_alpha": lerpf(start_icon, 0.0, e),
		"icon_lift_y": lerpf(start_lift, -14.0, e),
		"wordmark_alpha": lerpf(start_wm, 0.0, e),
		"frame_alpha": lerpf(start_frame, 0.0, e),
		"allow_passthrough": true,
		"finished": u >= 1.0,
	}


func _apply_phase_state(state: Dictionary) -> void:
	if _backdrop_mat != null:
		_backdrop_mat.set_shader_parameter("blur_radius", float(state["blur_radius"]))
		_backdrop_mat.set_shader_parameter("tint_alpha", float(state["tint_alpha"]))
		_backdrop_mat.set_shader_parameter("backdrop_opacity", float(state["backdrop_opacity"]))
	if is_instance_valid(_canvas):
		_canvas.mouse_filter = (
			Control.MOUSE_FILTER_IGNORE
			if bool(state["allow_passthrough"])
			else Control.MOUSE_FILTER_STOP
		)


func _draw_overlay_content(canvas: Control) -> void:
	var state: Dictionary
	if _skipping:
		state = _compute_skip_state(clampf(_skip_elapsed / SKIP_FADE_DURATION, 0.0, 1.0))
	else:
		state = compute_phase_state(_elapsed)
	var icon_alpha := float(state["icon_alpha"])
	var wordmark_alpha := float(state["wordmark_alpha"])
	var frame_alpha := float(state["frame_alpha"])
	if icon_alpha <= 0.005 and wordmark_alpha <= 0.005:
		return

	var vp := canvas.size
	var badge_target_px := clampf(minf(vp.x, vp.y) * 0.24, 144.0, 240.0)
	var cell_px := maxf(4.0, floorf(badge_target_px / float(GRID_SIZE)))
	var badge_size := cell_px * float(GRID_SIZE)
	var lift_y := float(state["icon_lift_y"])
	var origin := Vector2(
		floorf((vp.x - badge_size) * 0.5),
		floorf((vp.y - badge_size) * 0.5 - cell_px * 1.5 + lift_y)
	)
	var spread_radius := minf(vp.x, vp.y) * 0.42

	if frame_alpha > 0.01 and icon_alpha > 0.01:
		var rim_col := Color(
			BADGE_FRAME_COLOR.r,
			BADGE_FRAME_COLOR.g,
			BADGE_FRAME_COLOR.b,
			BADGE_FRAME_COLOR.a * frame_alpha * icon_alpha
		)
		var pad := cell_px * 0.5
		canvas.draw_rect(
			Rect2(origin + Vector2(-pad, -pad), Vector2(badge_size + pad * 2.0, pad)), rim_col
		)
		canvas.draw_rect(
			Rect2(origin + Vector2(-pad, badge_size), Vector2(badge_size + pad * 2.0, pad)), rim_col
		)
		canvas.draw_rect(Rect2(origin + Vector2(-pad, 0.0), Vector2(pad, badge_size)), rim_col)
		canvas.draw_rect(
			Rect2(origin + Vector2(badge_size, 0.0), Vector2(pad, badge_size)), rim_col
		)

	var anim_t := _elapsed
	for cell in _cells:
		var tf := compute_cell_transform(cell, anim_t, origin, cell_px, spread_radius)
		var a := float(tf["alpha"]) * icon_alpha
		if a <= 0.005:
			continue
		var c := cell["color"] as Color
		var draw_col := Color(c.r, c.g, c.b, c.a * a)
		var pos := tf["pos"] as Vector2
		if bool(tf["settled"]):
			canvas.draw_rect(Rect2(pos, Vector2(cell_px + 0.5, cell_px + 0.5)), draw_col)
		else:
			var cur_size := float(tf["size"])
			var grow := (cur_size - cell_px) * 0.5
			canvas.draw_rect(
				Rect2(pos - Vector2(grow, grow), Vector2(cur_size, cur_size)), draw_col
			)

	if wordmark_alpha > 0.01 and _wordmark_font != null:
		var font_size := clampi(int(cell_px * 3.2), 14, 24)
		var label := "PHOSPRITE"
		var wm_col := Color(
			WORDMARK_COLOR.r, WORDMARK_COLOR.g, WORDMARK_COLOR.b, WORDMARK_COLOR.a * wordmark_alpha
		)
		var text_y := origin.y + badge_size + cell_px * 4.5 + float(font_size) * 0.75
		canvas.draw_string(
			_wordmark_font,
			Vector2(0.0, text_y),
			label,
			HORIZONTAL_ALIGNMENT_CENTER,
			vp.x,
			font_size,
			wm_col
		)


func _handle_canvas_input(event: InputEvent) -> void:
	if _finished or _skipping or _elapsed < SKIP_ARM_DELAY:
		return
	var pressed := false
	if event is InputEventScreenTouch:
		pressed = (event as InputEventScreenTouch).pressed
	elif event is InputEventMouseButton:
		pressed = (event as InputEventMouseButton).pressed
	if pressed:
		request_skip()


func _finish() -> void:
	if _finished:
		return
	_finished = true
	_restore_low_processor_mode()
	intro_finished.emit()
	queue_free()


func _restore_low_processor_mode() -> void:
	if _saved_low_processor_stored:
		OS.low_processor_usage_mode = _saved_low_processor
		_saved_low_processor_stored = false


static func _ease_out_cubic(t: float) -> float:
	var inv := 1.0 - clampf(t, 0.0, 1.0)
	return 1.0 - inv * inv * inv


static func _ease_out_quad(t: float) -> float:
	var inv := 1.0 - clampf(t, 0.0, 1.0)
	return 1.0 - inv * inv


static func _ease_in_out_cubic(t: float) -> float:
	var c := clampf(t, 0.0, 1.0)
	if c < 0.5:
		return 4.0 * c * c * c
	var inv := -2.0 * c + 2.0
	return 1.0 - (inv * inv * inv) * 0.5
