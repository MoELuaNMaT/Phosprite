extends RefCounted

## UI3 外观样式与交互辅助（不声明 class_name 以免脱离 --import 缓存失败）。

const Tokens := preload("res://src/UI/DesignSystem/PhospriteTokens.gd")

static var _panel_cache: Dictionary = {}
static var _slider_cache: Dictionary = {}


static func make_ui3_card_style(
	mode: StringName, fill_role: StringName, radius: int, with_shadow: bool
) -> StyleBoxFlat:
	var key := "%s:%s:%d:%s" % [mode, fill_role, radius, str(with_shadow)]
	if _panel_cache.has(key):
		return _panel_cache[key] as StyleBoxFlat
	var style := StyleBoxFlat.new()
	style.bg_color = Tokens.color(mode, fill_role)
	style.border_color = Tokens.color(mode, &"border_subtle")
	style.set_border_width_all(1)
	style.set_corner_radius_all(radius)
	if with_shadow:
		style.shadow_color = Color(0.10, 0.08, 0.18, 0.18 if mode == Tokens.SUNNY else 0.34)
		style.shadow_size = 2
		style.shadow_offset = Vector2(0, 2)
	_panel_cache[key] = style
	return style


static func make_ui3_header_style(mode: StringName) -> StyleBoxFlat:
	var key := "hdr:%s" % mode
	if _panel_cache.has(key):
		return _panel_cache[key] as StyleBoxFlat
	var style := StyleBoxFlat.new()
	style.bg_color = Tokens.color(mode, &"accent_soft")
	style.border_color = Tokens.color(mode, &"border_subtle")
	style.border_width_bottom = 1
	style.corner_radius_top_left = 5
	style.corner_radius_top_right = 5
	_panel_cache[key] = style
	return style


static func style_stage3_vslider(slider: VSlider, mode: StringName) -> void:
	if not is_instance_valid(slider) or mode == Tokens.LEGACY:
		return
	var cache_key := String(mode)
	var pack: Dictionary
	if _slider_cache.has(cache_key):
		pack = _slider_cache[cache_key] as Dictionary
	else:
		var track := StyleBoxFlat.new()
		track.bg_color = Tokens.color(mode, &"well_surface")
		track.border_color = Tokens.color(mode, &"border_subtle")
		track.set_border_width_all(1)
		track.set_corner_radius_all(3)
		track.content_margin_left = 3.0
		track.content_margin_right = 3.0

		var fill := StyleBoxFlat.new()
		fill.bg_color = Tokens.color(mode, &"accent_primary")
		fill.set_corner_radius_all(2)
		fill.content_margin_left = 3.0
		fill.content_margin_right = 3.0

		var grabber_img := Image.create(12, 10, false, Image.FORMAT_RGBA8)
		var border_col := (
			Tokens.color(mode, &"outline_ink")
			if mode == Tokens.SUNNY
			else Tokens.color(mode, &"text_primary")
		)
		var face_col := Tokens.color(mode, &"elevated_surface")
		var lip_col := Tokens.color(mode, &"topbar_shade")
		for y in range(10):
			for x in range(12):
				var is_corner := (x == 0 or x == 11) and (y == 0 or y == 9)
				if is_corner:
					grabber_img.set_pixel(x, y, Color(0, 0, 0, 0))
				elif x == 0 or x == 11 or y == 0 or y == 9:
					grabber_img.set_pixel(x, y, border_col)
				elif y == 8:
					grabber_img.set_pixel(x, y, lip_col)
				else:
					grabber_img.set_pixel(x, y, face_col)
		var grabber_tex := ImageTexture.create_from_image(grabber_img)
		pack = {"track": track, "fill": fill, "grabber": grabber_tex}
		_slider_cache[cache_key] = pack

	slider.add_theme_stylebox_override(&"slider", pack["track"] as StyleBoxFlat)
	slider.add_theme_stylebox_override(&"grabber_area", pack["fill"] as StyleBoxFlat)
	slider.add_theme_stylebox_override(&"grabber_area_highlight", pack["fill"] as StyleBoxFlat)
	slider.add_theme_icon_override(&"grabber", pack["grabber"] as Texture2D)
	slider.add_theme_icon_override(&"grabber_highlight", pack["grabber"] as Texture2D)


static func ensure_options_close_bar(content: Control, on_close: Callable) -> Control:
	if not is_instance_valid(content):
		return null
	var existing := content.get_node_or_null(^"UI3OptionsCloseBar") as HBoxContainer
	if is_instance_valid(existing):
		return existing
	var bar := HBoxContainer.new()
	bar.name = &"UI3OptionsCloseBar"
	bar.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	bar.custom_minimum_size = Vector2(0.0, 32.0)
	var spacer := Control.new()
	spacer.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	spacer.mouse_filter = Control.MOUSE_FILTER_IGNORE
	bar.add_child(spacer)
	var close_btn := Button.new()
	close_btn.name = &"UI3OptionsCloseButton"
	close_btn.text = "×"
	close_btn.tooltip_text = str(TranslationServer.translate("关闭配置栏"))
	close_btn.focus_mode = Control.FOCUS_NONE
	close_btn.mouse_default_cursor_shape = Control.CURSOR_POINTING_HAND
	close_btn.custom_minimum_size = Vector2(36.0, 32.0)
	close_btn.add_theme_font_size_override(
		&"font_size", Tokens.scaled_font_size(16, Global.font_size)
	)
	if on_close.is_valid():
		close_btn.pressed.connect(on_close)
	bar.add_child(close_btn)
	content.add_child(bar)
	content.move_child(bar, 0)
	return bar


static func update_scroller_overflow_hints(
	scroller: ScrollContainer, left_hint: Label, right_hint: Label
) -> void:
	if not is_instance_valid(scroller):
		return
	var h_bar := scroller.get_h_scroll_bar()
	var can_scroll := is_instance_valid(h_bar) and h_bar.max_value > scroller.size.x + 2.0
	if is_instance_valid(left_hint):
		left_hint.visible = can_scroll and scroller.scroll_horizontal > 2
	if is_instance_valid(right_hint):
		right_hint.visible = (
			can_scroll
			and float(scroller.scroll_horizontal) < h_bar.max_value - scroller.size.x - 2.0
		)


static func update_palette_header_hint(
	header: PanelContainer, label: Label, close_button: Button, pixel: bool, pinned: bool
) -> void:
	if not is_instance_valid(header):
		return
	header.visible = pixel
	if is_instance_valid(close_button):
		close_button.visible = pixel and pinned
	if is_instance_valid(label):
		if pinned:
			label.text = str(TranslationServer.translate("色盘 · 已钉住 📌"))
		else:
			label.text = str(TranslationServer.translate("色盘 · 拖出钉住"))


static func capture_palette_view_state(content: Control) -> Dictionary:
	var state: Dictionary = {}
	if not is_instance_valid(content):
		return state
	var scroll := content.find_child("ScrollContainer", true, false) as ScrollContainer
	if is_instance_valid(scroll):
		state["scroll_vertical"] = scroll.scroll_vertical
	var palette_select := content.find_child("PaletteSelect", true, false) as OptionButton
	if is_instance_valid(palette_select):
		state["selected_palette_index"] = palette_select.selected
	return state


static func restore_palette_view_state(content: Control, state: Dictionary) -> void:
	if not is_instance_valid(content) or state.is_empty():
		return
	var scroll := content.find_child("ScrollContainer", true, false) as ScrollContainer
	if is_instance_valid(scroll) and state.has("scroll_vertical"):
		scroll.scroll_vertical = maxi(int(state["scroll_vertical"]), 0)
