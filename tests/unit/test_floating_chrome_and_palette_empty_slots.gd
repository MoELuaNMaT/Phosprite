extends "res://tests/test_base.gd"

const VisualThemeScript := preload("res://src/UI/Workspace/WorkspaceVisualTheme.gd")
const Tokens := preload("res://src/UI/DesignSystem/PhospriteTokens.gd")
const PixelDraw := preload("res://src/UI/DesignSystem/PhospriteDraw.gd")


class _DrawSpy:
	var calls: Array[Dictionary] = []

	func draw_rect(rect: Rect2, color: Color) -> void:
		calls.append({"rect": Rect2i(rect), "color": color})


func test_floating_window_pixel_chrome_has_no_l_shaped_shadow_margin() -> void:
	var visual := VisualThemeScript.new()
	var source := Theme.new()
	source.default_font = ThemeDB.fallback_font
	source.default_font_size = 16
	var base := Tokens.color(Tokens.SUNNY, &"panel_surface")
	var accent := Tokens.color(Tokens.SUNNY, &"accent_primary")

	for unit in [1, 2, 3]:
		check_true(visual.refresh(source, base, accent, 0.3, unit), "视觉主题刷新应成功")
		for state in [&"floating", &"peek"]:
			var box := visual.get_render_module_style(state) as StyleBoxTexture
			check_true(box != null, "%s 样式应存在" % state)
			check_eq(
				box.content_margin_right,
				box.content_margin_left,
				"%s 浮窗右侧不得留有 L 形阴影额外边距 (unit=%d)" % [state, unit],
			)
			check_eq(
				box.content_margin_bottom,
				box.content_margin_top,
				"%s 浮窗底部不得留有 L 形阴影额外边距 (unit=%d)" % [state, unit],
			)
			var img := box.texture.get_image()
			var mid_y := int(img.get_height() / 2.0)
			check_eq(
				img.get_pixel(img.get_width() - 1, mid_y),
				img.get_pixel(0, mid_y),
				"无阴影浮窗纹理左右外边框应完全对称（无 L 形额外阴影条）",
			)
			check_eq(
				img.get_pixel(img.get_width() - 1 - unit, mid_y),
				Tokens.color(Tokens.SUNNY, &"panel_surface"),
				"右侧边在 unit 边框之后直接是面板底色，无 2x 阴影厚度条",
			)


func test_pixel_swatch_is_rounded_without_corner_dots_and_empty_slots_invisible() -> void:
	var orig_unit := Global.pixel_ui_unit
	Global.pixel_ui_unit = 2

	var empty_spy := _DrawSpy.new()
	PixelDraw.draw_pixel_swatch_r4(
		empty_spy, Vector2(32, 32), Color.WHITE, Tokens.SUNNY, true, false, false
	)
	check_eq(empty_spy.calls.size(), 0, "空位平时必须完全不可见（0 次绘制调用）")

	var filled_spy := _DrawSpy.new()
	var sample_col := Color("3A7AFE")
	PixelDraw.draw_pixel_swatch_r4(
		filled_spy, Vector2(32, 32), sample_col, Tokens.SUNNY, false, false, false
	)
	check_true(filled_spy.calls.size() > 0, "非空色块应完成绘制")
	var inner_fill := filled_spy.calls[filled_spy.calls.size() - 1]
	check_eq(inner_fill["color"], sample_col, "最后一次绘制应为饱满完整的用户填充色")
	check_eq(
		inner_fill["rect"],
		Rect2i(4, 4, 24, 24),
		"内部填充应为规整无缺角矩形，不留十字内凸点",
	)

	Global.pixel_ui_unit = orig_unit


func test_palette_ample_invisible_slots_expand_and_two_tap_preview() -> void:
	var pal := Palette.new("AmpleTest", 8, 2)
	for i in range(16):
		pal.add_color(Color.from_hsv(float(i) / 16.0, 0.7, 0.9), i)
	var slots := PaletteGrid.compute_display_slot_count(pal, 8)
	check_true(slots >= 16 + 48, "满 2 行调色板应额外提供至少 48 个不可见空位")
	check_eq(slots % 8, 0, "展示总槽位应按整行对齐")

	# 在远处扩展空位直接加色（如第 5 行第 4 列 index=35）
	pal.add_color(Color.CORAL, 35)
	check_eq(pal.height, 5, "在远处空位加色应自动扩容调色板高度到第 5 行")
	check_eq(pal.get_color(35), Color.CORAL, "新增颜色应准确落入目标空位 35")

	# 将色块跨行换位到未扩容的扩展空位 42
	pal.swap_colors(35, 42)
	check_eq(pal.height, 6, "拖放到扩展空位应自动扩充高度")
	check_eq(pal.get_color(42), Color.CORAL, "色块应顺利移动到扩展空位 42")
	check_true(pal.get_color(35) == null, "原位置应变为空槽")

	var swatch := PaletteSwatch.new()
	swatch.empty = true
	swatch.show_pending_empty_highlight(true, Color.MAGENTA)
	check_true(swatch._show_pending_empty_highlight, "首次点击空位应开启待添加高亮")
	check_eq(swatch._pending_preview_color, Color.MAGENTA, "待添加预览应保留当前画笔颜色")
	swatch.show_pending_empty_highlight(false)
	check_true(not swatch._show_pending_empty_highlight, "清除后应恢复不可见空位")
	swatch.free()
