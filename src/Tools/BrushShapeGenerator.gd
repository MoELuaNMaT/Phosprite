class_name BrushShapeGenerator
extends RefCounted

enum Shape {
	FILLED_SQUARE,
	HOLLOW_SQUARE,
	FILLED_CIRCLE,
	HOLLOW_CIRCLE,
}

const PREVIEW_SOURCE_LIMIT := 64
const PREVIEW_PADDING := 2
const PREVIEW_RETINA_SCALE := 2
const PREVIEW_BOX_LOGICAL_SIDE := 24
const PREVIEW_BOX_SIDE := PREVIEW_BOX_LOGICAL_SIDE * PREVIEW_RETINA_SCALE
const SMALL_BRUSH_RETINA_CELLS := {
	1: 12,
	2: 8,
	3: 7,
	4: 6,
}
const DEFAULT_RETINA_CELL := 5


static func get_points(shape: Shape, brush_size: int) -> Array[Vector2i]:
	var size := maxi(1, brush_size)
	match shape:
		Shape.FILLED_SQUARE:
			return _get_filled_square_points(size)
		Shape.HOLLOW_SQUARE:
			return _get_hollow_square_points(size)
		Shape.FILLED_CIRCLE:
			return _dedupe_points(
				DrawingAlgos.get_ellipse_points_filled(Vector2i.ZERO, Vector2i.ONE * size), size
			)
		Shape.HOLLOW_CIRCLE:
			return _dedupe_points(
				DrawingAlgos.get_ellipse_points(Vector2i.ZERO, Vector2i.ONE * size), size
			)
	return []


static func get_preview_retina_cell(stamp_size: int) -> int:
	var safe_stamp := maxi(1, stamp_size)
	return int(SMALL_BRUSH_RETINA_CELLS.get(safe_stamp, DEFAULT_RETINA_CELL))


static func get_preview_stamp_size(
	brush_size: int,
	inner_side_dp := float(PREVIEW_BOX_LOGICAL_SIDE),
) -> int:
	var inner_retina := maxi(8, int(roundf(inner_side_dp * float(PREVIEW_RETINA_SCALE))))
	var usable_retina := maxi(DEFAULT_RETINA_CELL, inner_retina - 2)
	var max_stamp := maxi(1, int(floorf(float(usable_retina) / float(DEFAULT_RETINA_CELL))))
	var candidate := clampi(maxi(1, brush_size), 1, max_stamp)
	while candidate > 1 and candidate * get_preview_retina_cell(candidate) > usable_retina:
		candidate -= 1
	return candidate


static func create_preview_image(
	shape: Shape, brush_size: int, color := Color.BLACK, source_limit := PREVIEW_SOURCE_LIMIT
) -> Image:
	var safe_limit := maxi(1, source_limit)
	var padding := mini(PREVIEW_PADDING, maxi(0, int((safe_limit - 1) / 2.0)))
	var stamp_limit := maxi(1, safe_limit - padding * 2)
	var stamp_size := mini(maxi(1, brush_size), stamp_limit)
	var preview_size := stamp_size + padding * 2
	var image := Image.create_empty(preview_size, preview_size, false, Image.FORMAT_RGBA8)
	image.fill(Color.WHITE)
	var offset := Vector2i.ONE * padding
	for point in get_points(shape, stamp_size):
		if point.x >= 0 and point.y >= 0 and point.x < stamp_size and point.y < stamp_size:
			image.set_pixelv(point + offset, color)
	return image


static func create_preview_box_image(
	shape: Shape,
	brush_size: int,
	box_side := PREVIEW_BOX_SIDE,
	color := Color.BLACK,
) -> Image:
	var safe_side := maxi(16, box_side)
	var inner_dp := float(safe_side) / float(PREVIEW_RETINA_SCALE)
	var stamp_size := get_preview_stamp_size(brush_size, inner_dp)
	var rcell := mini(get_preview_retina_cell(stamp_size), maxi(1, (safe_side - 2) / stamp_size))
	var glyph_side := stamp_size * rcell
	@warning_ignore("integer_division")
	var origin := Vector2i((safe_side - glyph_side) / 2, (safe_side - glyph_side) / 2)
	var pixel_rect_size := Vector2i(rcell, rcell)
	var image := Image.create_empty(safe_side, safe_side, false, Image.FORMAT_RGBA8)
	image.fill(Color.WHITE)
	for point in get_points(shape, stamp_size):
		image.fill_rect(Rect2i(origin + point * rcell, pixel_rect_size), color)
	return image


static func _dedupe_points(raw_points: Array[Vector2i], size: int) -> Array[Vector2i]:
	var unique: Array[Vector2i] = []
	var seen: Dictionary[Vector2i, bool] = {}
	for point in raw_points:
		if point.x < 0 or point.y < 0 or point.x >= size or point.y >= size:
			continue
		if not seen.has(point):
			seen[point] = true
			unique.append(point)
	return unique


static func _get_filled_square_points(size: int) -> Array[Vector2i]:
	var points: Array[Vector2i] = []
	for y in size:
		for x in size:
			points.append(Vector2i(x, y))
	return points


static func _get_hollow_square_points(size: int) -> Array[Vector2i]:
	if size <= 2:
		return _get_filled_square_points(size)
	var points: Array[Vector2i] = []
	for x in size:
		points.append(Vector2i(x, 0))
		points.append(Vector2i(x, size - 1))
	for y in range(1, size - 1):
		points.append(Vector2i(0, y))
		points.append(Vector2i(size - 1, y))
	return points


static func draw_preview_glyph(
	canvas: CanvasItem,
	canvas_size: Vector2,
	shape: Shape,
	brush_size: int,
	color := Color.BLACK,
	inset := 4.0,
) -> void:
	var safe_size := canvas_size
	if safe_size.x <= inset * 2.0 or safe_size.y <= inset * 2.0:
		safe_size = Vector2(32.0, 32.0)
	var inner_side := maxf(8.0, floorf(minf(safe_size.x, safe_size.y) - inset * 2.0))
	var stamp_size := get_preview_stamp_size(brush_size, inner_side)
	var rcell := get_preview_retina_cell(stamp_size)
	var scale_inv := 1.0 / float(PREVIEW_RETINA_SCALE)
	var cell := float(rcell) * scale_inv
	var glyph_retina := float(stamp_size * rcell)
	var origin := Vector2(
		floorf((safe_size.x * float(PREVIEW_RETINA_SCALE) - glyph_retina) * 0.5) * scale_inv,
		floorf((safe_size.y * float(PREVIEW_RETINA_SCALE) - glyph_retina) * 0.5) * scale_inv,
	)
	var pixel_size := Vector2(cell, cell)
	canvas.draw_rect(
		Rect2(inset, inset, safe_size.x - inset * 2.0, safe_size.y - inset * 2.0), Color.WHITE
	)
	for point in get_points(shape, stamp_size):
		canvas.draw_rect(Rect2(origin + Vector2(point) * cell, pixel_size), color)


static func draw_hud_stamp(
	canvas: CanvasItem,
	center: Vector2,
	shape: Shape,
	brush_size: int,
	fill: Color,
	outline: Color,
) -> void:
	var stamp_size := maxi(1, brush_size)
	var origin := Vector2(roundi(center.x - stamp_size * 0.5), roundi(center.y - stamp_size * 0.5))
	var points := get_points(shape, stamp_size)
	for point in points:
		canvas.draw_rect(Rect2(origin + Vector2(point), Vector2.ONE).grow(1.0), outline)
	for point in points:
		canvas.draw_rect(Rect2(origin + Vector2(point), Vector2.ONE), fill)
