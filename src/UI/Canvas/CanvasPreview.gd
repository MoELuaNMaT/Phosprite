extends Node2D

enum Mode { TIMELINE, SPRITESHEET }
var mode := Mode.TIMELINE
## Use this material only when the animation of the canvas preview is playing
## This way we optimize drawing when the frame being shown is the same as the main canvas
var animation_material := material as ShaderMaterial
var h_frames := 1
var v_frames := 1
var start_sprite_sheet_frame := 1
var end_sprite_sheet_frame := 1
var frame_index := 0:
	set(value):
		frame_index = value
		if mode == Mode.SPRITESHEET:
			return
		if frame_index == Global.current_project.current_frame:  # Animation not playing
			if material != Global.canvas.material:
				material = Global.canvas.material
		else:  # The animation of the canvas preview is playing
			if material != animation_material:
				material = animation_material
var _fallback_texture: ImageTexture

@onready var animation_timer := $AnimationTimer as Timer
@onready var transparent_checker = get_parent().get_node("TransparentChecker") as ColorRect


func _enter_tree() -> void:
	if not Global.greyscale_view_changed.is_connected(_on_greyscale_view_changed):
		Global.greyscale_view_changed.connect(_on_greyscale_view_changed)
	# Reuse the active state if UI3 moved this node while it was disconnected.
	_on_greyscale_view_changed(Global.greyscale_view)


func _ready() -> void:
	Global.cel_switched.connect(_cel_switched)
	material = Global.canvas.material
	_on_greyscale_view_changed(Global.greyscale_view)


func _exit_tree() -> void:
	if Global.greyscale_view_changed.is_connected(_on_greyscale_view_changed):
		Global.greyscale_view_changed.disconnect(_on_greyscale_view_changed)


func _on_greyscale_view_changed(enabled: bool) -> void:
	if is_instance_valid(animation_material):
		animation_material.set_shader_parameter(&"greyscale_view", enabled)
	if material is ShaderMaterial:
		(material as ShaderMaterial).set_shader_parameter(&"greyscale_view", enabled)
	queue_redraw()


func _draw() -> void:
	var project: Project = Global.current_project
	if project == null or project.frames.is_empty():
		return
	match mode:
		Mode.TIMELINE:
			if frame_index >= project.frames.size() or frame_index < 0:
				frame_index = project.current_frame
			if is_instance_valid(animation_timer) and animation_timer.is_stopped():
				frame_index = project.current_frame
			var frame := project.frames[frame_index]
			if is_instance_valid(animation_timer):
				animation_timer.wait_time = frame.get_duration_in_seconds(project.fps)
			# If we just use the first cel and it happens to be a GroupCel
			# nothing will get drawn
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
			if material == animation_material:
				# Only use a unique material if the animation of the canvas preview is playing
				# Otherwise showing a different frame than the main canvas is impossible
				_draw_layers()
		Mode.SPRITESHEET:
			var cur_frame_idx := clampi(project.current_frame, 0, project.frames.size() - 1)
			var frame := project.frames[cur_frame_idx]
			var cel_to_draw := _find_first_drawable_cel(project, frame)
			var sheet_size := project.size
			if (
				is_instance_valid(cel_to_draw)
				and is_instance_valid(cel_to_draw.image_texture)
				and cel_to_draw.image_texture.get_width() > 0
				and cel_to_draw.image_texture.get_height() > 0
			):
				sheet_size = Vector2i(cel_to_draw.image_texture.get_size())
			var slices := _split_spritesheet_size(sheet_size, h_frames, v_frames)
			if slices.is_empty():
				return
			# Limit start and end
			if end_sprite_sheet_frame > slices.size():
				end_sprite_sheet_frame = slices.size()
			if start_sprite_sheet_frame < 0:
				start_sprite_sheet_frame = 0
			if frame_index >= end_sprite_sheet_frame:
				frame_index = start_sprite_sheet_frame - 1
			frame_index = clampi(frame_index, 0, slices.size() - 1)
			var src_rect := slices[frame_index]
			var rect := Rect2(Vector2.ZERO, src_rect.size)
			# Placeholder so we can have a material here
			if (
				is_instance_valid(cel_to_draw)
				and is_instance_valid(cel_to_draw.image_texture)
				and cel_to_draw.image_texture.get_width() > 0
				and cel_to_draw.image_texture.get_height() > 0
			):
				draw_texture_rect_region(cel_to_draw.image_texture, rect, src_rect)
			elif sheet_size.x > 0 and sheet_size.y > 0:
				draw_texture_rect(_get_fallback_texture(), rect, false)
			if is_instance_valid(transparent_checker):
				transparent_checker.fit_rect(rect)


func _draw_layers() -> void:
	var project: Project = Global.current_project
	if project == null or project.frames.is_empty() or project.layers.is_empty():
		return
	var safe_frame_idx := clampi(frame_index, 0, project.frames.size() - 1)
	var current_frame := project.frames[safe_frame_idx]
	var current_cels := current_frame.cels
	var valid_layers: Array[int] = []
	for i in project.ordered_layers:
		if i >= 0 and i < project.layers.size() and i < current_cels.size():
			valid_layers.append(i)
	if valid_layers.is_empty():
		return
	var textures: Array[Image] = []
	# Nx4 texture, where N is the number of layers and the first row are the blend modes,
	# the second are the opacities, the third are the origins and the fourth are the
	# clipping mask booleans.
	var metadata_image := Image.create(valid_layers.size(), 4, false, Image.FORMAT_RGH)
	var ordered_index := 0
	# Draw current frame layers
	for i in valid_layers:
		var cel := current_cels[i]
		var layer := project.layers[i]
		var cel_image: Image
		if layer.is_blender():
			cel_image = layer.blend_children(
				current_frame, Vector2i.ZERO, Global.display_layer_effects
			)
		else:
			if Global.display_layer_effects:
				cel_image = layer.display_effects(cel)
			else:
				cel_image = cel.get_image()
		if not is_instance_valid(cel_image) or cel_image.is_empty():
			continue
		textures.append(cel_image)
		var include := not layer.is_blended_by_ancestor()
		DrawingAlgos.set_layer_metadata_image(layer, cel, metadata_image, ordered_index, include)
		ordered_index += 1
	if textures.is_empty():
		return
	if ordered_index < metadata_image.get_width():
		metadata_image.crop(ordered_index, 4)
	var texture_array := Texture2DArray.new()
	texture_array.create_from_images(textures)
	if is_instance_valid(material):
		material.set_shader_parameter("layers", texture_array)
		material.set_shader_parameter("metadata", ImageTexture.create_from_image(metadata_image))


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


func _on_AnimationTimer_timeout() -> void:
	match mode:
		Mode.TIMELINE:
			var project: Project = Global.current_project
			var first_frame := 0
			var last_frame := project.frames.size() - 1

			if Global.play_only_tags:
				for tag in project.animation_tags:
					if project.current_frame + 1 >= tag.from && project.current_frame + 1 <= tag.to:
						first_frame = tag.from - 1
						last_frame = mini(project.frames.size() - 1, tag.to - 1)

			if frame_index < last_frame:
				frame_index += 1
			else:
				frame_index = first_frame
			var frame := project.frames[frame_index]
			animation_timer.wait_time = frame.get_duration_in_seconds(project.fps)

		Mode.SPRITESHEET:
			frame_index += 1
			animation_timer.wait_time = 1.0 / Global.current_project.fps
	animation_timer.set_one_shot(true)
	animation_timer.start()
	queue_redraw()


func _cel_switched() -> void:
	queue_redraw()


func _split_spritesheet(image: Image, horiz: int, vert: int) -> Array[Rect2]:
	var sheet_size := (
		image.get_size() if is_instance_valid(image) else (Global.current_project as Project).size
	)
	return _split_spritesheet_size(sheet_size, horiz, vert)


func _split_spritesheet_size(sheet_size: Vector2i, horiz: int, vert: int) -> Array[Rect2]:
	var result: Array[Rect2] = []
	if sheet_size.x <= 0 or sheet_size.y <= 0:
		return result
	horiz = clampi(horiz, 1, sheet_size.x)
	vert = clampi(vert, 1, sheet_size.y)
	@warning_ignore("integer_division")
	var frame_width := sheet_size.x / horiz
	@warning_ignore("integer_division")
	var frame_height := sheet_size.y / vert
	for yy in range(vert):
		for xx in range(horiz):
			result.append(Rect2(frame_width * xx, frame_height * yy, frame_width, frame_height))
	return result
