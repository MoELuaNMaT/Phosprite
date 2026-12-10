extends Node2D

var _fallback_texture: ImageTexture


func _draw() -> void:
	var project: Project = Global.current_project
	if project == null or project.frames.is_empty():
		return
	var frame_idx := clampi(project.current_frame, 0, project.frames.size() - 1)
	var frame := project.frames[frame_idx]
	var cel_to_draw := _find_first_drawable_cel(project, frame)
	# Placeholder so we can have a material here
	if (
		is_instance_valid(cel_to_draw)
		and is_instance_valid(cel_to_draw.image_texture)
		and cel_to_draw.image_texture.get_width() > 0
		and cel_to_draw.image_texture.get_height() > 0
	):
		draw_texture(cel_to_draw.image_texture, Vector2.ZERO)
	elif project.size.x > 0 and project.size.y > 0:
		draw_texture_rect(
			_get_fallback_texture(), Rect2(Vector2.ZERO, Vector2(project.size)), false
		)


func _find_first_drawable_cel(project: Project, frame: Frame) -> BaseCel:
	if frame == null or frame.cels.is_empty():
		return null
	if frame.has_method(&"find_first_drawable_cel"):
		return frame.call(&"find_first_drawable_cel") as BaseCel
	if project != null:
		return project.find_first_drawable_cel(frame)
	for cel in frame.cels:
		if cel != null and cel is not GroupCel and cel is not AudioCel:
			return cel
	return null


func _get_fallback_texture() -> ImageTexture:
	if not is_instance_valid(_fallback_texture):
		var empty_img := Image.create_empty(1, 1, false, Image.FORMAT_RGBA8)
		_fallback_texture = ImageTexture.create_from_image(empty_img)
	return _fallback_texture
