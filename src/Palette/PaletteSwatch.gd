class_name PaletteSwatch
extends Control

signal pressed(mouse_button: int)
signal double_clicked(mouse_button: int, position: Vector2)
signal dropped(source_index: int, new_index: int)
signal dragged_outside(index: int)

const DEFAULT_COLOR := Color(0.0, 0.0, 0.0, 0.0)
const DRAG_OUTLINE_INSET_PX := 4
const DRAG_OUTLINE_DASH_PX := 3
const DRAG_OUTLINE_GAP_PX := 2
const Stage4 := preload("res://src/UI/DesignSystem/PhospriteStage4Chrome.gd")
const PixelDraw := preload("res://src/UI/DesignSystem/PhospriteDraw.gd")

var color := DEFAULT_COLOR:
	set(value):
		color = value
		queue_redraw()

var index := -1
var color_index := -1
var show_left_highlight := false
var show_right_highlight := false
var show_dragging_outline := false:
	set(value):
		if show_dragging_outline == value:
			return
		show_dragging_outline = value
		queue_redraw()
var empty := true:
	set(value):
		empty = value
		if empty:
			mouse_default_cursor_shape = Control.CURSOR_ARROW
			color = DEFAULT_COLOR
		else:
			mouse_default_cursor_shape = Control.CURSOR_POINTING_HAND

var is_expand_slot := false:
	set(value):
		if is_expand_slot == value:
			return
		is_expand_slot = value
		queue_redraw()
var _show_pending_empty_highlight := false
var _pending_preview_color := Color.TRANSPARENT
var _drag_active := false


func _init() -> void:
	color = DEFAULT_COLOR
	custom_minimum_size = Vector2(8, 8)
	size = Vector2(8, 8)
	mouse_filter = Control.MOUSE_FILTER_PASS
	mouse_default_cursor_shape = Control.CURSOR_POINTING_HAND
	gui_input.connect(_on_gui_input)


func _ready() -> void:
	var transparent_checker := TransparentChecker.new()
	transparent_checker.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	transparent_checker.show_behind_parent = true
	transparent_checker.visible = not is_equal_approx(color.a, 1.0)
	add_child(transparent_checker)
	_sync_transparency_checker()
	Themes.theme_switched.connect(_refresh_stage4_skin)
	Global.pixel_ui_unit_changed.connect(_refresh_stage4_skin)


func _notification(what: int) -> void:
	if what == NOTIFICATION_THEME_CHANGED:
		if empty:
			empty = true
		_sync_transparency_checker()
		queue_redraw()
	elif what == NOTIFICATION_DRAG_END and _drag_active:
		var palette_grid := get_parent() as Control
		var pointer_position := get_viewport().get_mouse_position()
		if (
			is_instance_valid(palette_grid)
			and not palette_grid.get_global_rect().has_point(pointer_position)
		):
			dragged_outside.emit(index)
		_drag_active = false


func set_swatch_color(new_color: Color) -> void:
	color = new_color
	_sync_transparency_checker()


func set_swatch_size(swatch_size: Vector2) -> void:
	custom_minimum_size = swatch_size
	size = swatch_size


func _draw() -> void:
	var mode := Stage4.active_mode()
	if mode != PhospriteTokens.LEGACY:
		PixelDraw.draw_pixel_swatch_r4(
			self, size, color, mode, empty, show_left_highlight, show_right_highlight
		)
	elif not empty:
		draw_rect(Rect2(Vector2.ZERO, size), color)
		_draw_legacy_selection()

	if _show_pending_empty_highlight and empty:
		_draw_pending_empty_preview()
	if show_dragging_outline and not empty:
		_draw_dragging_outline()
	if is_expand_slot:
		_draw_expand_plus()

	if Global.show_pixel_indices and not empty:
		_draw_color_index()


func _draw_legacy_selection() -> void:
	if not empty:
		# Black border around swatches with a color
		draw_rect(Rect2(Vector2.ONE, size), Color.BLACK, false, 1)

	if show_left_highlight:
		# Display outer border highlight
		draw_rect(Rect2(Vector2.ONE, size), Color.WHITE, false, 1)
		draw_rect(Rect2(Vector2(2, 2), size - Vector2(2, 2)), Color.BLACK, false, 1)

	if show_right_highlight:
		# Display inner border highlight
		var margin := size / 4
		draw_rect(Rect2(margin, size - margin * 2), Color.BLACK, false, 1)
		draw_rect(
			Rect2(margin - Vector2.ONE, size - margin * 2 + Vector2(2, 2)), Color.WHITE, false, 1
		)


func _draw_color_index() -> void:
	if Global.show_pixel_indices:
		var text := str(color_index + 1)
		var font := Themes.get_font()
		var str_pos := Vector2(size.x / 2, size.y - 2)
		var text_color := Global.control.theme.get_color(&"font_color", &"Label")
		draw_string_outline(
			font,
			str_pos,
			text,
			HORIZONTAL_ALIGNMENT_RIGHT,
			-1,
			size.x / 2,
			1,
			text_color.inverted()
		)
		draw_string(font, str_pos, text, HORIZONTAL_ALIGNMENT_RIGHT, -1, size.x / 2, text_color)


func _refresh_stage4_skin() -> void:
	_sync_transparency_checker()
	queue_redraw()


func _sync_transparency_checker() -> void:
	if get_child_count() == 0:
		return
	get_child(0).visible = (
		not empty
		and Stage4.active_mode() == PhospriteTokens.LEGACY
		and not is_equal_approx(color.a, 1.0)
	)


func _draw_pending_empty_preview() -> void:
	var swatch_box := PixelDraw.swatch_rect(size)
	if swatch_box.size.x < 8 or swatch_box.size.y < 8:
		swatch_box = Rect2i(Vector2i.ZERO, Vector2i(size.round()))
	var unit := clampi(Global.pixel_ui_unit, 1, 3)
	var border_w := maxf(1.5, float(unit))
	var fill_inset := maxi(2, unit + 2)
	var inner := swatch_box.grow(-fill_inset)
	if inner.size.x >= 2 and inner.size.y >= 2:
		if _pending_preview_color.a < 1.0:
			var light := Color(0.88, 0.88, 0.88, 0.7)
			var dark := Color(0.62, 0.62, 0.62, 0.7)
			var y := 0
			while y < inner.size.y:
				var rh := mini(4, inner.size.y - y)
				var x := 0
				while x < inner.size.x:
					var cw := mini(4, inner.size.x - x)
					var tile_c := light if (((x / 4) + (y / 4)) % 2 == 0) else dark
					draw_rect(Rect2i(inner.position.x + x, inner.position.y + y, cw, rh), tile_c)
					x += 4
				y += 4
		draw_rect(Rect2(inner), _pending_preview_color)
	var stroke_col := _pending_preview_color
	if stroke_col.a < 0.25:
		stroke_col.a = 0.85
	var left := float(swatch_box.position.x) + border_w * 0.5
	var top := float(swatch_box.position.y) + border_w * 0.5
	var right := float(swatch_box.end.x) - border_w * 0.5
	var bottom := float(swatch_box.end.y) - border_w * 0.5
	if right <= left or bottom <= top:
		return
	var dash := 4
	var gap := 3
	var step := dash + gap
	for x in range(int(floorf(left)), int(ceilf(right)), step):
		var sx := maxf(left, float(x))
		var ex := minf(right, sx + float(dash))
		if ex > sx:
			draw_line(Vector2(sx, top), Vector2(ex, top), stroke_col, border_w)
			draw_line(Vector2(sx, bottom), Vector2(ex, bottom), stroke_col, border_w)
	for y in range(int(floorf(top)), int(ceilf(bottom)), step):
		var sy := maxf(top, float(y))
		var ey := minf(bottom, sy + float(dash))
		if ey > sy:
			draw_line(Vector2(left, sy), Vector2(left, ey), stroke_col, border_w)
			draw_line(Vector2(right, sy), Vector2(right, ey), stroke_col, border_w)


func _draw_dragging_outline() -> void:
	var left := float(DRAG_OUTLINE_INSET_PX)
	var top := float(DRAG_OUTLINE_INSET_PX)
	var right := size.x - float(DRAG_OUTLINE_INSET_PX)
	var bottom := size.y - float(DRAG_OUTLINE_INSET_PX)
	if right <= left or bottom <= top:
		return
	var step := DRAG_OUTLINE_DASH_PX + DRAG_OUTLINE_GAP_PX
	for x in range(DRAG_OUTLINE_INSET_PX, int(right), step):
		var end_x := minf(float(x + DRAG_OUTLINE_DASH_PX), right)
		_draw_drag_dash(Vector2(float(x), top), Vector2(end_x, top))
		_draw_drag_dash(Vector2(float(x), bottom), Vector2(end_x, bottom))
	for y in range(DRAG_OUTLINE_INSET_PX, int(bottom), step):
		var end_y := minf(float(y + DRAG_OUTLINE_DASH_PX), bottom)
		_draw_drag_dash(Vector2(left, float(y)), Vector2(left, end_y))
		_draw_drag_dash(Vector2(right, float(y)), Vector2(right, end_y))


func _draw_expand_plus() -> void:
	var center := size * 0.5
	var arm := maxf(3.0, minf(size.x, size.y) * 0.24)
	var h_from := center + Vector2(-arm, 0.0)
	var h_to := center + Vector2(arm, 0.0)
	var v_from := center + Vector2(0.0, -arm)
	var v_to := center + Vector2(0.0, arm)
	draw_line(h_from, h_to, Color(0.0, 0.0, 0.0, 0.55), 3.0)
	draw_line(v_from, v_to, Color(0.0, 0.0, 0.0, 0.55), 3.0)
	draw_line(h_from, h_to, Color(0.92, 0.94, 0.98, 0.9), 1.5)
	draw_line(v_from, v_to, Color(0.92, 0.94, 0.98, 0.9), 1.5)


func _draw_drag_dash(from: Vector2, to: Vector2) -> void:
	# A dark underlay plus a white 1 px dash stays legible on both light and dark swatches.
	draw_line(from, to, Color.BLACK, 2.0)
	draw_line(from, to, Color.WHITE, 1.0)


func show_pending_empty_highlight(new_value: bool, preview_color := Color.TRANSPARENT) -> void:
	_show_pending_empty_highlight = new_value
	_pending_preview_color = preview_color if new_value else Color.TRANSPARENT
	queue_redraw()


## Enables drawing of highlights which indicate selected swatches
func show_selected_highlight(new_value: bool, mouse_button: int) -> void:
	if not empty:
		match mouse_button:
			MOUSE_BUTTON_LEFT:
				show_left_highlight = new_value
			MOUSE_BUTTON_RIGHT:
				show_right_highlight = new_value
		queue_redraw()


func _get_drag_data(_position: Vector2) -> Variant:
	if is_expand_slot:
		return null
	if (
		DisplayServer.is_touchscreen_available()
		and not (show_left_highlight or show_right_highlight)
	):
		return null
	if empty:
		return ["Swatch", null]
	var drag_icon: PaletteSwatch = duplicate()
	drag_icon.show_left_highlight = false
	drag_icon.show_right_highlight = false
	drag_icon.show_dragging_outline = false
	drag_icon._show_pending_empty_highlight = false
	drag_icon.empty = false
	_drag_active = true
	set_drag_preview(drag_icon)
	return ["Swatch", {source_index = index}]


func _can_drop_data(_position: Vector2, data) -> bool:
	if typeof(data) != TYPE_ARRAY:
		return false
	if data[0] != "Swatch":
		return false
	return true


func _drop_data(_position: Vector2, data) -> void:
	dropped.emit(data[1].source_index, index)


func _on_gui_input(event: InputEvent) -> void:
	if event is InputEventMouseButton:
		if not get_global_rect().has_point(event.global_position):
			return
		if event.double_click and not empty:
			double_clicked.emit(event.button_index, get_global_rect().position)
		if event.is_released():
			if event.button_index == MOUSE_BUTTON_LEFT or event.button_index == MOUSE_BUTTON_RIGHT:
				pressed.emit(event.button_index)
		elif event.is_pressed():
			if (
				DisplayServer.is_touchscreen_available()
				and (show_left_highlight or show_right_highlight)
			):
				accept_event()
