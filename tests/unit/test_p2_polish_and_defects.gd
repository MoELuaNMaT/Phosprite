extends "res://tests/test_base.gd"

const VisualThemeScript := preload("res://src/UI/Workspace/WorkspaceVisualTheme.gd")
const Tokens := preload("res://src/UI/DesignSystem/PhospriteTokens.gd")
const GalleryCardScript := preload("res://src/UI/ProjectGallery/ProjectGalleryCard.gd")
const BucketScript := preload("res://src/Tools/DesignTools/Bucket.gd")
const PreviewScript := preload("res://src/UI/CanvasPreviewContainer/CanvasPreviewContainer.gd")


func test_workspace_pixel_unit_scales_docked_and_floating_module_borders() -> void:
	var visual := VisualThemeScript.new()
	var source := Theme.new()
	source.default_font = ThemeDB.fallback_font
	source.default_font_size = 16
	var base := Tokens.color(Tokens.SUNNY, &"panel_surface")
	var accent := Tokens.color(Tokens.SUNNY, &"accent_primary")

	var margins: Array[int] = []
	for unit in [1, 2, 3]:
		check_true(visual.refresh(source, base, accent, 0.3, unit), "视觉主题刷新应成功")
		var docked_box := visual.get_render_module_style(&"docked") as StyleBoxTexture
		var floating_box := visual.get_render_module_style(&"floating") as StyleBoxTexture
		check_true(docked_box != null and floating_box != null, "像素模式应返回纹理样式")
		var expected_margin := Tokens.tier_texture_margin(Tokens.TIER_M, unit)
		check_eq(int(docked_box.texture_margin_top), expected_margin, "停靠面板边距随 pixel_unit 变化")
		check_eq(int(floating_box.texture_margin_top), expected_margin, "浮动面板边距随 pixel_unit 变化")
		margins.append(int(docked_box.texture_margin_top))
	check_true(margins[0] < margins[1] and margins[1] < margins[2], "1/2/3px 档位应严格递增")


func test_gallery_fixed_feedback_banner_and_thumbnail_checker_backdrop() -> void:
	var tscn := (
		FileAccess
		. get_file_as_string("res://src/UI/ProjectGallery/ProjectGallery.tscn")
		. replace("\r\n", "\n")
	)
	check_has(
		tscn,
		'[node name="FeedbackBanner" type="Label" parent="Shell"]',
		"FeedbackBanner 应固定放在 Shell 下，不随 ProjectScroll 滚动消失",
	)
	var tex_sunny := GalleryCardScript._get_checker_texture(Tokens.SUNNY)
	var tex_dark := GalleryCardScript._get_checker_texture(Tokens.TWILIGHT)
	check_true(tex_sunny != null and tex_dark != null, "应为浅/暗主题生成有效棋盘格贴图")
	var img := tex_sunny.get_image()
	check_eq(img.get_width(), 16, "棋盘格贴图宽应为 16px")
	check_eq(img.get_height(), 16, "棋盘格贴图高应为 16px")
	check_true(
		not img.get_pixel(0, 0).is_equal_approx(img.get_pixel(8, 0)),
		"相邻 8x8 棋盘方格颜色应有可见区分度",
	)


func test_popup_clamping_and_ios_tileset_audio_guards() -> void:
	var r1 := BucketScript._clamp_popup_rect(
		Vector2(980.0, 740.0), Vector2i(226, 72), Vector2(1024.0, 768.0)
	)
	check_true(r1.position.x + r1.size.x <= 1024 - 8, "右侧边界弹窗应被钳制回视口安全区内")
	check_true(r1.position.y + r1.size.y <= 768 - 8, "底部边界弹窗应被钳制回视口安全区内")
	var r2 := BucketScript._clamp_popup_rect(
		Vector2(-20.0, -10.0), Vector2i(226, 72), Vector2(1024.0, 768.0)
	)
	check_eq(r2.position, Vector2i(8, 8), "左上溢出应钳制到 8px 安全边距")

	var pal_src := FileAccess.get_file_as_string("res://src/Palette/PalettePanel.gd").replace(
		"\r\n", "\n"
	)
	check_has(pal_src, "vp_size.x - popup_size.x - 8.0", "色块弹窗位置应做视口宽高钳制")

	var ref_edit_src := (
		FileAccess
		. get_file_as_string("res://src/UI/ReferenceImages/ReferenceEdit.gd")
		. replace("\r\n", "\n")
	)
	check_has(ref_edit_src, "confirm_remove_dialog.popup_centered_clamped()", "删除参考图确认应居中钳制")

	var tileset_src := (
		FileAccess
		. get_file_as_string("res://src/UI/Dialogs/export_tileset_confirmation_dialog.gd")
		. replace("\r\n", "\n")
	)
	check_has(tileset_src, 'if OS.get_name() == "iOS":', "Tileset 导出应对 iOS 分流")
	check_has(tileset_src, "ShareService.share_file(temp_path", "iOS 导出 Tileset 应走系统分享")

	var layer_prop_src := (
		FileAccess
		. get_file_as_string("res://src/UI/Timeline/LayerProperties.gd")
		. replace("\r\n", "\n")
	)
	check_has(layer_prop_src, 'if OS.get_name() == "iOS":', "音频图层导入在 iOS 下不应弹无效桌面 FileDialog")


func test_preview_touch_double_tap_and_code_defects_cleaned() -> void:
	var preview_src := (
		FileAccess
		. get_file_as_string("res://src/UI/CanvasPreviewContainer/CanvasPreviewContainer.gd")
		. replace("\r\n", "\n")
	)
	check_has(preview_src, "event.double_tap", "预览窗触控应识别 double_tap 定位")
	check_has(preview_src, "_focus_main_canvas_at_screen_position", "触控双击应复用主相机定位流程")

	var adapter_src := (
		FileAccess
		. get_file_as_string("res://src/InputAdapter/CanvasInputAdapter.gd")
		. replace("\r\n", "\n")
	)
	check_true(
		not adapter_src.contains("_cancel_active_tool()\n\t\t_cancel_active_tool(canvas)"),
		"应移除连续重复的 _cancel_active_tool 调用",
	)

	var base_tool_src := FileAccess.get_file_as_string("res://src/Tools/BaseTool.gd").replace(
		"\r\n", "\n"
	)
	check_true(
		not base_tool_src.contains(
			"_sync_checkbox_text_colors(checkbox)\n\t_sync_checkbox_text_colors(checkbox)"
		),
		"应移除重复的 _sync_checkbox_text_colors 调用",
	)

	var ref_img_src := (
		FileAccess
		. get_file_as_string("res://src/UI/Canvas/ReferenceImages.gd")
		. replace("\r\n", "\n")
	)
	check_true(not ref_img_src.contains('"%o"'), "ReferenceImages 序号不得再使用八进制 %o")
	check_has(ref_img_src, '"%d" % [idx]', "ReferenceImages 序号应使用十进制 %d")

	var tool_btn_src := (
		FileAccess
		. get_file_as_string("res://src/UI/ToolsPanel/ToolButtons.gd")
		. replace("\r\n", "\n")
	)
	check_has(
		tool_btn_src,
		"TouchModalGuardScript.is_occluded_for_control(button, event.position)",
		"ToolButtons 触控拦截应先通过 TouchModalGuard 遮挡校验",
	)

	# 避免未使用常量警告（引用下 PreviewScript）
	check_true(PreviewScript.IOS_PREVIEW_DOUBLE_TAP_MSEC > 0, "预览窗双击时间阈值有效")
