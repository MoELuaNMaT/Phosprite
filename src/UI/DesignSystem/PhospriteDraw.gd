class_name PhospriteDraw
extends RefCounted

## Pixel-aligned R4 swatch geometry. Color values remain unmodified.
## Use this from a CanvasItem._draw() callback (or draw-recording test double).
const Tokens := preload("res://src/UI/DesignSystem/PhospriteTokens.gd")
const SWATCH_INSET := 2


static func swatch_rect(control_size: Vector2) -> Rect2i:
	var measured := Vector2i(control_size.round())
	return Rect2i(
		SWATCH_INSET,
		SWATCH_INSET,
		maxi(0, measured.x - SWATCH_INSET * 2),
		maxi(0, measured.y - SWATCH_INSET * 2)
	)


static func draw_pixel_swatch_r4(
	item: Object,
	control_size: Vector2,
	fill_color: Color,
	mode: StringName,
	is_empty: bool,
	left_selected: bool,
	right_selected: bool
) -> void:
	var rect := swatch_rect(control_size)
	if rect.size.x < 8 or rect.size.y < 8:
		item.draw_rect(Rect2(Vector2.ZERO, control_size), fill_color)
		return
	if is_empty:
		# 平时隐藏全部空位，避免和已占用色块混淆
		return
	var unit := clampi(Global.pixel_ui_unit, 1, 3)
	var outline := Tokens.color(mode, &"outline_ink")
	var primary := Tokens.color(mode, &"accent_primary")
	if left_selected:
		_draw_silhouette(item, Rect2i(Vector2i.ZERO, Vector2i(control_size.round())), primary, unit)
	_draw_silhouette(item, rect, outline, unit)
	var inner := rect.grow(-unit)
	if inner.size.x < 2 or inner.size.y < 2:
		return
	# 内部填充直接使用规整矩形，避免对内框再次切角产生十字形拐角黒点
	if fill_color.a < 1.0:
		_draw_checker_rect(item, inner, mode)
	item.draw_rect(Rect2(inner), fill_color)
	if right_selected:
		# Secondary selection must not consume the reserved coral CTA color.
		var dot_size := maxi(5, mini(rect.size.x, rect.size.y) / 4)
		var dot := Rect2i(
			rect.end - Vector2i(dot_size + unit + 1, dot_size + unit + 1),
			Vector2i(dot_size, dot_size)
		)
		_draw_silhouette(item, dot, outline, 1)
		_draw_silhouette(item, dot.grow(-1), Tokens.color(mode, &"accent_soft"), 1)


static func draw_pixel_selection_outline(item: Object, size: Vector2, mode: StringName) -> void:
	var bounds := Rect2i(Vector2i.ZERO, Vector2i(size.round()))
	if bounds.size.x < 8 or bounds.size.y < 8:
		return
	var unit := clampi(Global.pixel_ui_unit, 1, 3)
	var accent := Tokens.color(mode, &"accent_primary")
	var cutoffs := Tokens.corner_cutoffs(Tokens.TIER_M, unit)
	var w := bounds.size.x
	var h := bounds.size.y
	var cap_rows := maxi(unit, cutoffs.size())
	var top_end := mini(h, cap_rows)
	var bottom_start := maxi(top_end, h - cap_rows)

	_draw_outline_cap_rows(item, 0, top_end, w, h, unit, cutoffs, accent)

	var mid_h := bottom_start - top_end
	if mid_h > 0:
		if w <= unit * 2:
			item.draw_rect(Rect2i(0, top_end, w, mid_h), accent)
		else:
			item.draw_rect(Rect2i(0, top_end, unit, mid_h), accent)
			item.draw_rect(Rect2i(w - unit, top_end, unit, mid_h), accent)

	_draw_outline_cap_rows(item, bottom_start, h, w, h, unit, cutoffs, accent)


static func _draw_outline_cap_rows(
	item: Object,
	y_start: int,
	y_end: int,
	w: int,
	h: int,
	unit: int,
	cutoffs: PackedInt32Array,
	accent: Color
) -> void:
	var y := y_start
	while y < y_end:
		var cut := _cutoff(y, h, cutoffs)
		var span_w := w - cut * 2
		if span_w <= 0:
			y += 1
			continue
		var is_full_row := y < unit or y >= h - unit or span_w <= unit * 2
		var next_y := y + 1
		while next_y < y_end:
			var next_cut := _cutoff(next_y, h, cutoffs)
			var next_span_w := w - next_cut * 2
			var next_is_full := next_y < unit or next_y >= h - unit or next_span_w <= unit * 2
			if next_cut != cut or next_is_full != is_full_row:
				break
			next_y += 1
		var run_h := next_y - y
		if is_full_row:
			item.draw_rect(Rect2i(cut, y, span_w, run_h), accent)
		else:
			item.draw_rect(Rect2i(cut, y, unit, run_h), accent)
			item.draw_rect(Rect2i(w - cut - unit, y, unit, run_h), accent)
		y = next_y


static func _draw_silhouette(item: Object, rect: Rect2i, fill: Color, unit: int) -> void:
	if rect.size.x <= 0 or rect.size.y <= 0:
		return
	var cutoffs := Tokens.corner_cutoffs(Tokens.TIER_S, unit)
	var h := rect.size.y
	var k := cutoffs.size()
	var top_end := mini(h, k)
	var bottom_start := maxi(top_end, h - k)

	for y in range(0, top_end):
		var cut := _cutoff(y, h, cutoffs)
		var width := rect.size.x - cut * 2
		if width > 0:
			item.draw_rect(Rect2i(rect.position.x + cut, rect.position.y + y, width, 1), fill)

	var mid_h := bottom_start - top_end
	if mid_h > 0:
		item.draw_rect(Rect2i(rect.position.x, rect.position.y + top_end, rect.size.x, mid_h), fill)

	for y in range(bottom_start, h):
		var cut := _cutoff(y, h, cutoffs)
		var width := rect.size.x - cut * 2
		if width > 0:
			item.draw_rect(Rect2i(rect.position.x + cut, rect.position.y + y, width, 1), fill)


static func _draw_checker_rect(item: Object, rect: Rect2i, mode: StringName) -> void:
	var light := Tokens.color(mode, &"panel_surface")
	var dark := Tokens.color(mode, &"well_surface")
	var y := 0
	while y < rect.size.y:
		var row_h := mini(4, rect.size.y - y)
		var x := 0
		while x < rect.size.x:
			var col_w := mini(4, rect.size.x - x)
			var tile_color := light if (((x / 4) + (y / 4)) % 2 == 0) else dark
			item.draw_rect(
				Rect2i(rect.position.x + x, rect.position.y + y, col_w, row_h), tile_color
			)
			x += 4
		y += 4


static func _draw_checker(item: Object, rect: Rect2i, unit: int, mode: StringName) -> void:
	var light := Tokens.color(mode, &"panel_surface")
	var dark := Tokens.color(mode, &"well_surface")
	var cutoffs := Tokens.corner_cutoffs(Tokens.TIER_S, unit)
	for y in range(rect.size.y):
		var cut := _cutoff(y, rect.size.y, cutoffs)
		var left := rect.position.x + cut
		var right := rect.end.x - cut
		var x := left
		while x < right:
			var end_x := mini(right, (x / 4 + 1) * 4)
			var tile_color := light if ((x / 4 + y / 4) % 2 == 0) else dark
			item.draw_rect(Rect2i(x, rect.position.y + y, end_x - x, 1), tile_color)
			x = end_x


static func _cutoff(y: int, height: int, steps: PackedInt32Array) -> int:
	var distance := mini(y, height - 1 - y)
	return steps[distance] if distance >= 0 and distance < steps.size() else 0
