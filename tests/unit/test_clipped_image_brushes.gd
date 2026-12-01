extends "res://tests/test_base.gd"


class StampPencil:
	extends "res://src/Tools/DesignTools/Pencil.gd"

	var target := ImageExtended.new()

	func _get_selected_draw_images() -> Array[ImageExtended]:
		return [target]


class StampEraser:
	extends "res://src/Tools/DesignTools/Eraser.gd"

	var positions: Array[Vector2i] = []

	func _set_pixel(pos: Vector2i, _ignore_mirroring := false) -> void:
		positions.append(pos)


func test_clipped_alpha_lock_uses_the_corresponding_canvas_pixel() -> void:
	var pencil := StampPencil.new()
	var image := Image.create_empty(3, 1, false, Image.FORMAT_RGBA8)
	image.set_pixel(0, 0, Color.BLACK)
	pencil.target.copy_from_custom(image)
	var brush := Image.create_empty(3, 1, false, Image.FORMAT_RGBA8)
	brush.fill(Color.RED)
	var previous_lock := Tools.alpha_locked
	Tools.alpha_locked = true
	pencil._drawer.color_op.strength = 1.0
	pencil._draw_brush_image(brush, Rect2i(1, 0, 2, 1), Vector2i.ZERO)
	Tools.alpha_locked = previous_lock
	check_eq(pencil.target.get_pixel(0, 0), Color.RED, "opaque edge pixel receives the stamp")
	check_eq(pencil.target.get_pixel(1, 0).a, 0.0, "transparent neighbor stays transparent")
	pencil.free()


func test_soft_eraser_only_visits_visible_part_of_stamp() -> void:
	var eraser := StampEraser.new()
	eraser._strength = 0.5
	var brush := Image.create_empty(3, 3, false, Image.FORMAT_RGBA8)
	brush.fill(Color.WHITE)
	eraser._draw_brush_image(brush, Rect2i(1, 1, 2, 2), Vector2i.ZERO)
	check_eq(
		eraser.positions,
		[Vector2i(0, 0), Vector2i(0, 1), Vector2i(1, 0), Vector2i(1, 1)],
		"clipped source pixels must never be forwarded to tile wrapping",
	)
	eraser.free()
