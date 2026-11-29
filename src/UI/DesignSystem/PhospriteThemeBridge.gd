class_name PhospriteThemeBridge
extends RefCounted

## Global pixel-art Theme skinning for Sunny Cream & Twilight Berry.
## Replaces smooth vector StyleBoxFlat borders, checkboxes, sliders, popups,
## inputs, scrollbars and separators with integer-stepped pixel resources
## while keeping Godot's CJK font fallback cascade untouched.

const Tokens := preload("res://src/UI/DesignSystem/PhospriteTokens.gd")
const PixelStyle := preload("res://src/UI/DesignSystem/PhospritePixelStyle.gd")
const QIcons := preload("res://src/UI/DesignSystem/PhospriteQIcons.gd")
const Stage4 := preload("res://src/UI/DesignSystem/PhospriteStage4Chrome.gd")


static func is_touch_ui() -> bool:
	return OS.get_name() in ["iOS", "Android"]


static func apply_to_theme(
	theme: Theme, mode: StringName, pixel_unit := 2, touch_mode := is_touch_ui()
) -> void:
	if theme == null or mode == Tokens.LEGACY:
		return
	var u := clampi(pixel_unit, 1, 3)
	var ink := Tokens.color(mode, &"outline_ink")
	var shadow := Tokens.color(mode, &"pixel_shadow")
	var surface := Tokens.color(mode, &"panel_surface")
	var well := Tokens.color(mode, &"well_surface")
	var soft := Tokens.color(mode, &"accent_soft")
	var accent := Tokens.color(mode, &"accent_primary")
	var text := Tokens.color(mode, &"text_primary")
	var on_accent := Tokens.color(mode, &"text_on_accent")
	var muted := Tokens.color(mode, &"text_muted")

	var panel_l := PixelStyle.make_style(Tokens.TIER_L, surface, ink, shadow, true, u)
	var panel_m := PixelStyle.make_style(Tokens.TIER_M, surface, ink, shadow, false, u)
	var border_sub := Tokens.color(mode, &"border_subtle")
	var well_m := PixelStyle.make_style(Tokens.TIER_M, well, border_sub, shadow, false, 1)
	var focus_m := PixelStyle.make_style(Tokens.TIER_M, well, accent, shadow, false, u)
	var hover_s := PixelStyle.make_style(Tokens.TIER_S, soft, ink, shadow, false, u)
	var btn_normal := Stage4.button_style(mode, &"normal", touch_mode)
	var btn_hover := btn_normal if touch_mode else Stage4.button_style(mode, &"hover", false)
	var btn_pressed := Stage4.button_style(mode, &"pressed", touch_mode)
	var btn_disabled := Stage4.button_style(mode, &"disabled", touch_mode)
	var btn_focus := (
		StyleBoxEmpty.new() if touch_mode else Stage4.button_style(mode, &"focus", false)
	)

	# Keep unreplaced monochrome SVG/PNG icons crisp against Sunny Cream & Twilight Berry.
	theme.set_color(&"modulate_color", &"Icons", text)
	theme.set_color(&"font_color", &"Label", text)

	# 1. Buttons, MenuButtons, OptionButtons, CheckBoxes, CheckButtons
	for btype in [&"Button", &"MenuButton", &"OptionButton"]:
		theme.set_stylebox(&"normal", btype, btn_normal)
		theme.set_stylebox(&"hover", btype, btn_hover)
		theme.set_stylebox(&"pressed", btype, btn_pressed)
		theme.set_stylebox(&"hover_pressed", btype, btn_pressed)
		theme.set_stylebox(&"disabled", btype, btn_disabled)
		theme.set_stylebox(&"focus", btype, btn_focus)
		theme.set_color(&"font_color", btype, text)
		theme.set_color(&"font_hover_color", btype, text)
		theme.set_color(&"font_focus_color", btype, text)
		theme.set_color(&"font_pressed_color", btype, on_accent)
		theme.set_color(&"font_hover_pressed_color", btype, on_accent)
		theme.set_color(&"font_disabled_color", btype, muted)
		theme.set_color(&"icon_normal_color", btype, text)
		theme.set_color(&"icon_hover_color", btype, text)
		theme.set_color(&"icon_focus_color", btype, text)
		theme.set_color(&"icon_pressed_color", btype, on_accent)
		theme.set_color(&"icon_hover_pressed_color", btype, on_accent)
		theme.set_color(&"icon_disabled_color", btype, Color(muted, 0.55))

	var chevron := QIcons.compact_icon_1x(&"chevron_down")
	if chevron != null:
		theme.set_icon(&"arrow", &"OptionButton", chevron)
		theme.set_color(&"icon_normal_color", &"OptionButton", text)
		theme.set_color(&"icon_hover_color", &"OptionButton", text)
		theme.set_color(&"icon_focus_color", &"OptionButton", text)
		theme.set_color(&"icon_pressed_color", &"OptionButton", on_accent)
		theme.set_color(&"icon_hover_pressed_color", &"OptionButton", on_accent)

	# Pixel CheckBox & Radio icons (crisp integer squares, zero vector curves)
	var chk_border := Tokens.color(mode, &"checkbox_border")
	var chk_off := _make_pixel_checkbox(false, false, surface, accent, chk_border)
	var chk_on := _make_pixel_checkbox(true, false, surface, accent, accent.darkened(0.25))
	var rad_off := _make_pixel_checkbox(false, true, surface, accent, chk_border)
	var rad_on := _make_pixel_checkbox(true, true, surface, accent, accent.darkened(0.25))
	for ctype in [&"CheckBox", &"PopupMenu"]:
		theme.set_icon(&"unchecked", ctype, chk_off)
		theme.set_icon(&"checked", ctype, chk_on)
		theme.set_icon(&"unchecked_disabled", ctype, chk_off)
		theme.set_icon(&"checked_disabled", ctype, chk_on)
		theme.set_icon(&"radio_unchecked", ctype, rad_off)
		theme.set_icon(&"radio_checked", ctype, rad_on)
		theme.set_icon(&"radio_unchecked_disabled", ctype, rad_off)
		theme.set_icon(&"radio_checked_disabled", ctype, rad_on)
	var empty_chk := StyleBoxEmpty.new()
	for ctype in [&"CheckBox", &"CheckButton"]:
		for st in [&"normal", &"hover", &"pressed", &"hover_pressed", &"disabled", &"focus"]:
			theme.set_stylebox(st, ctype, empty_chk)
		theme.set_color(&"font_color", ctype, text)
		theme.set_color(&"font_hover_color", ctype, text)
		theme.set_color(&"font_pressed_color", ctype, text)
		theme.set_color(&"font_hover_pressed_color", ctype, text)
		theme.set_color(&"font_focus_color", ctype, text)
		theme.set_color(&"font_disabled_color", ctype, muted)
		theme.set_color(&"icon_normal_color", ctype, Color.WHITE)
		theme.set_color(&"icon_hover_color", ctype, Color.WHITE)
		theme.set_color(&"icon_pressed_color", ctype, Color.WHITE)
		theme.set_color(&"icon_hover_pressed_color", ctype, Color.WHITE)
		theme.set_color(&"icon_focus_color", ctype, Color.WHITE)

	# 2. Popups, Dialogs, Panels, Tooltips, Lists, Trees, Tabs
	for ptype in [&"PopupMenu", &"PopupPanel", &"AcceptDialog", &"TooltipPanel"]:
		theme.set_stylebox(&"panel", ptype, panel_l)
	theme.set_stylebox(&"hover", &"PopupMenu", hover_s)
	theme.set_color(&"font_color", &"PopupMenu", text)
	theme.set_color(&"font_hover_color", &"PopupMenu", text)
	theme.set_color(&"font_disabled_color", &"PopupMenu", muted)
	theme.set_color(&"font_accelerator_color", &"PopupMenu", muted)
	theme.set_color(&"font_separator_color", &"PopupMenu", muted)
	theme.set_color(&"font_color", &"TooltipLabel", text)

	_apply_list_and_tree_theme(theme, well_m, hover_s, soft, text, ink, touch_mode)

	# Inner layout containers (Panel / PanelContainer) must remain flat and borderless
	# so WorkspaceModule windows do not render nested double/triple black frames
	# and CanvasVisualPolicy / Themes can read surface bg_color cleanly.
	var flat_panel := StyleBoxFlat.new()
	flat_panel.bg_color = surface
	flat_panel.anti_aliasing = false
	flat_panel.content_margin_left = 2.0
	flat_panel.content_margin_top = 2.0
	flat_panel.content_margin_right = 2.0
	flat_panel.content_margin_bottom = 2.0
	for flat_type in [&"Panel", &"PanelContainer"]:
		theme.set_stylebox(&"panel", flat_type, flat_panel)

	for cpanel in [&"TabContainer", &"FoldableContainer"]:
		theme.set_stylebox(&"panel", cpanel, panel_m)

	var empty_focus := StyleBoxEmpty.new()
	for ttype in [&"TabBar", &"TabContainer"]:
		theme.set_stylebox(&"tab_selected", ttype, btn_pressed)
		theme.set_stylebox(&"tab_hovered", ttype, well_m if touch_mode else btn_hover)
		theme.set_stylebox(&"tab_unselected", ttype, well_m)
		theme.set_stylebox(&"tab_focus", ttype, empty_focus)
		theme.set_color(&"font_selected_color", ttype, on_accent)
		theme.set_color(&"font_hovered_color", ttype, text)
		theme.set_color(&"font_unselected_color", ttype, muted)

	# 3. LineEdit, TextEdit & ValueSlider
	for itype in [&"LineEdit", &"TextEdit"]:
		theme.set_stylebox(&"normal", itype, well_m)
		theme.set_stylebox(&"focus", itype, focus_m)
		theme.set_stylebox(&"read_only", itype, btn_disabled)
		theme.set_color(&"font_color", itype, text)
		theme.set_color(&"font_selected_color", itype, text)
		theme.set_color(&"selection_color", itype, Color(accent, 0.28))
		theme.set_color(&"caret_color", itype, text)
		theme.set_color(&"font_placeholder_color", itype, muted)
		theme.set_color(&"font_uneditable_color", itype, muted)
	theme.set_color(&"under_color", &"ValueSlider", well)
	theme.set_color(&"progress_color", &"ValueSlider", Color(accent, 0.28))

	# 4. Pixel Sliders & ScrollBars & Separators
	var track_s := PixelStyle.make_style(Tokens.TIER_S, well, ink, shadow, false, 1)
	var fill_s := PixelStyle.make_style(Tokens.TIER_S, accent, ink, shadow, false, 1)
	var grab_tex := _make_pixel_grabber(surface, ink)
	var grab_hi := _make_pixel_grabber(soft, ink)
	for stype in [&"HSlider", &"VSlider"]:
		theme.set_stylebox(&"slider", stype, track_s)
		theme.set_stylebox(&"grabber_area", stype, fill_s)
		theme.set_stylebox(&"grabber_area_highlight", stype, fill_s)
		theme.set_icon(&"grabber", stype, grab_tex)
		theme.set_icon(&"grabber_highlight", stype, grab_hi)

	for sbtype in [&"HScrollBar", &"VScrollBar"]:
		theme.set_stylebox(&"scroll", sbtype, track_s)
		theme.set_stylebox(&"grabber", sbtype, hover_s)
		theme.set_stylebox(&"grabber_highlight", sbtype, fill_s)
		theme.set_stylebox(&"grabber_pressed", sbtype, fill_s)

	var h_sep := StyleBoxFlat.new()
	h_sep.bg_color = Color(ink, 0.25)
	h_sep.content_margin_top = float(u)
	h_sep.anti_aliasing = false
	theme.set_stylebox(&"separator", &"HSeparator", h_sep)
	theme.set_stylebox(&"separator", &"PopupMenu", h_sep)

	var v_sep := StyleBoxFlat.new()
	v_sep.bg_color = Color(ink, 0.25)
	v_sep.content_margin_left = float(u)
	v_sep.anti_aliasing = false
	theme.set_stylebox(&"separator", &"VSeparator", v_sep)


static func _apply_list_and_tree_theme(
	theme: Theme,
	well_m: StyleBox,
	hover_s: StyleBox,
	soft: Color,
	text: Color,
	ink: Color,
	touch_mode: bool
) -> void:
	var empty := StyleBoxEmpty.new()
	var row_hover: StyleBox = empty
	if not touch_mode:
		var flat_hover := StyleBoxFlat.new()
		flat_hover.bg_color = Color(soft, 0.55)
		flat_hover.anti_aliasing = false
		flat_hover.content_margin_left = 4.0
		flat_hover.content_margin_right = 4.0
		flat_hover.content_margin_top = 2.0
		flat_hover.content_margin_bottom = 2.0
		row_hover = flat_hover
	for ltype in [&"ItemList", &"Tree"]:
		theme.set_stylebox(&"panel", ltype, well_m)
		theme.set_stylebox(&"focus", ltype, empty)
		theme.set_stylebox(&"cursor", ltype, empty)
		theme.set_stylebox(&"cursor_unfocused", ltype, empty)
		theme.set_stylebox(&"selected", ltype, hover_s)
		theme.set_stylebox(&"selected_focus", ltype, hover_s)
		theme.set_stylebox(&"hovered", ltype, row_hover)
		theme.set_stylebox(&"hovered_selected", ltype, hover_s)
		theme.set_stylebox(&"hovered_selected_focus", ltype, hover_s)
		theme.set_color(&"font_color", ltype, text)
		theme.set_color(&"font_hovered_color", ltype, text)
		theme.set_color(&"font_selected_color", ltype, text)
		theme.set_color(&"font_hovered_selected_color", ltype, text)
		theme.set_color(&"guide_color", ltype, Color(ink, 0.08))
	theme.set_color(&"title_button_color", &"Tree", text)
	theme.set_color(&"custom_button_font_highlight", &"Tree", text)


static func _make_pixel_checkbox(
	checked: bool, radio: bool, surface: Color, accent: Color, ink: Color
) -> ImageTexture:
	var img := Image.create_empty(12, 12, false, Image.FORMAT_RGBA8)
	img.fill(Color.TRANSPARENT)
	var fill := accent if checked else surface
	for y in range(0, 12):
		for x in range(0, 12):
			var corner_dist := mini(x, 11 - x) + mini(y, 11 - y)
			if corner_dist < (3 if radio else 1):
				continue
			var is_border := x == 0 or x == 11 or y == 0 or y == 11 or (radio and corner_dist == 3)
			img.set_pixel(x, y, ink if is_border else fill)
	if checked:
		if radio:
			for y in range(5, 9):
				for x in range(5, 9):
					img.set_pixel(x, y, Color.WHITE)
		else:
			for pt in [
				Vector2i(3, 7),
				Vector2i(4, 8),
				Vector2i(5, 9),
				Vector2i(6, 8),
				Vector2i(7, 7),
				Vector2i(8, 6),
				Vector2i(9, 5),
				Vector2i(10, 4),
			]:
				img.set_pixel(pt.x, pt.y, Color.WHITE)
				img.set_pixel(pt.x, pt.y + 1, Color.WHITE)
	return ImageTexture.create_from_image(img)


static func _make_pixel_grabber(surface: Color, ink: Color) -> ImageTexture:
	var img := Image.create_empty(16, 16, false, Image.FORMAT_RGBA8)
	img.fill(Color.TRANSPARENT)
	for y in range(1, 15):
		for x in range(1, 15):
			if (x == 1 or x == 14) and (y == 1 or y == 14):
				continue
			var edge := x <= 2 or x >= 13 or y <= 2 or y >= 13
			img.set_pixel(x, y, ink if edge else surface)
	img.set_pixel(4, 4, Color.WHITE)
	img.set_pixel(5, 4, Color.WHITE)
	return ImageTexture.create_from_image(img)


static func make_large_pixel_checkbox(
	checked: bool, surface: Color, accent: Color, ink: Color, size_px := 22
) -> ImageTexture:
	var side := maxi(size_px, 16)
	var img := Image.create_empty(side, side, false, Image.FORMAT_RGBA8)
	img.fill(Color.TRANSPARENT)
	var fill := accent if checked else surface
	var border_color := accent.darkened(0.25) if checked else ink
	for y in range(side):
		for x in range(side):
			var corner_dist := mini(x, side - 1 - x) + mini(y, side - 1 - y)
			if corner_dist < 2:
				continue
			var is_border := x <= 1 or x >= side - 2 or y <= 1 or y >= side - 2 or corner_dist == 2
			img.set_pixel(x, y, border_color if is_border else fill)
	if checked:
		var mid_x := int(round(side * 0.42))
		var bottom_y := int(round(side * 0.72))
		var left_x := int(round(side * 0.23))
		var right_x := int(round(side * 0.77))
		for x in range(left_x, mid_x + 1):
			var y := bottom_y - (mid_x - x)
			for dy in range(-1, 2):
				if y + dy >= 2 and y + dy < side - 2:
					img.set_pixel(x, y + dy, Color.WHITE)
		for x in range(mid_x, right_x + 1):
			var y := bottom_y - (x - mid_x)
			for dy in range(-1, 2):
				if y + dy >= 2 and y + dy < side - 2:
					img.set_pixel(x, y + dy, Color.WHITE)
	return ImageTexture.create_from_image(img)


static func apply_large_checkbox_to_popup(popup: PopupMenu, mode: StringName) -> void:
	if not is_instance_valid(popup):
		return
	var surface := (
		Tokens.color(mode, &"elevated_surface")
		if mode != Tokens.LEGACY
		else Color(0.22, 0.22, 0.24, 1.0)
	)
	var accent := (
		Tokens.color(mode, &"accent_primary")
		if mode != Tokens.LEGACY
		else Color(0.91, 0.36, 0.25, 1.0)
	)
	var border := (
		Tokens.color(mode, &"checkbox_border")
		if mode != Tokens.LEGACY
		else Color(0.75, 0.75, 0.78, 1.0)
	)
	var chk_off := make_large_pixel_checkbox(false, surface, accent, border, 22)
	var chk_on := make_large_pixel_checkbox(true, surface, accent, border, 22)
	popup.add_theme_icon_override(&"unchecked", chk_off)
	popup.add_theme_icon_override(&"checked", chk_on)
	popup.add_theme_icon_override(&"unchecked_disabled", chk_off)
	popup.add_theme_icon_override(&"checked_disabled", chk_on)
	popup.add_theme_constant_override(&"h_separation", 8)
	popup.add_theme_constant_override(&"v_separation", 8)


static func find_popup_menu_items_control(node: Node) -> Control:
	for child in node.get_children(true):
		if child.get_class() == "PopupMenuItems" and child is Control:
			return child as Control
		var found := find_popup_menu_items_control(child)
		if is_instance_valid(found):
			return found
	return null
