class_name Canvas
extends Node2D

const CURSOR_SPEED_RATE := 6.0
const TOUCH_TRANSFORM_HANDLE_ROUTER := preload(
	"res://src/InputAdapter/TouchTransformHandleRouter.gd"
)
const TOUCH_GUIDE_ROUTER := preload("res://src/InputAdapter/TouchGuideRouter.gd")

var current_pixel := Vector2.ZERO
var sprite_changed_this_frame := false:  ## For optimization purposes
	set(value):
		sprite_changed_this_frame = value
		if value:
			_selected_cels_dirty = true
var update_all_layers := false:
	set(value):
		update_all_layers = value
		if value:
			_selected_cels_dirty = true
## For optimization purposes. A kind of override to force include a layer during canvas update.
## Used in Undo/Redo for FX and visibility changes
var mandatory_update_layers := PackedInt32Array():
	set(value):
		mandatory_update_layers = value
		if not value.is_empty():
			_selected_cels_dirty = true
var project_changed := false:
	set(value):
		project_changed = value
		if value:
			_selected_cels_dirty = true
var move_preview_location := Vector2i.ZERO:
	set(value):
		if move_preview_location != value:
			move_preview_location = value
			_selected_cels_dirty = true
var layer_texture_array := Texture2DArray.new()
var layer_metadata_image := Image.new()
var layer_metadata_texture := ImageTexture.new()
var _input_adapter := CanvasInputAdapter.new()
var _adapter_pointer_mode := false
var _adapter_tool_preview_active := false
var _preview_only_layer_index := -1
var _preview_only_layer_owner_id := 0
var _is_drawing := false
var _selected_cels_dirty := true
var _last_layer_state_signature := 0
var _layer_upload_count := 0
var _uploaded_layer_images: Dictionary[int, Image] = {}
var _observed_frame_cels: Array[BaseCel] = []
var _observed_cel_callables: Array[Callable] = []

@onready var currently_visible_frame := $CurrentlyVisibleFrame as SubViewport
@onready var current_frame_drawer := $CurrentlyVisibleFrame/CurrentFrameDrawer as Node2D
@onready var tile_mode := $TileMode as Node2D
@onready var color_index := $ColorIndex as Node2D
@onready var selection := $Selection as SelectionNode
@onready var onion_past := $OnionPast as Node2D
@onready var onion_future := $OnionFuture as Node2D
@onready var crop_rect := $CropRect as CropRect
@onready var indicators := $Indicators as Node2D
@onready var previews := $Previews as Node2D
@onready var previews_sprite := $PreviewsSprite as Sprite2D
@onready var mouse_guide_container := $MouseGuideContainer as Node2D
@onready var gizmos_3d := $Gizmos3D as Node2D
@onready var measurements := $Measurements as Node2D
@onready var reference_image_container := $ReferenceImages as Node2D
@onready var tilemap_property_drawing := $TilemapPropertyDrawing as Node2D


func _ready() -> void:
	material.set_shader_parameter("layers", layer_texture_array)
	material.set_shader_parameter("metadata", layer_metadata_texture)
	Global.project_created.connect(camera_zoom)
	Global.project_about_to_switch.connect(_on_project_about_to_switch)
	Global.project_switched.connect(_on_project_switched)
	Global.cel_switched.connect(queue_redraw_all_layers)
	onion_past.type = onion_past.PAST
	onion_past.blue_red_color = Global.onion_skinning_past_color
	onion_future.type = onion_future.FUTURE
	onion_future.blue_red_color = Global.onion_skinning_future_color
	_input_adapter.initialize()
	if (
		_input_adapter.is_enabled()
		and not get_window().focus_exited.is_connected(_on_window_focus_exited)
	):
		get_window().focus_exited.connect(_on_window_focus_exited)
	await get_tree().process_frame
	_input_adapter.install_preferences_ui(get_tree().current_scene)
	camera_zoom()


func _exit_tree() -> void:
	_clear_observed_frame_cels()


func is_drawing() -> bool:
	return _is_drawing


func is_touch_adapter_enabled() -> bool:
	return _input_adapter != null and _input_adapter.is_enabled()


func mark_layers_dirty() -> void:
	_selected_cels_dirty = true


func is_selected_cels_dirty() -> bool:
	return _selected_cels_dirty


func get_layer_upload_count() -> int:
	return _layer_upload_count


func get_uploaded_layer_image(ordered_index: int) -> Image:
	return _uploaded_layer_images.get(ordered_index)


func _draw() -> void:
	_is_drawing = true
	var position_tmp := position
	var scale_tmp := scale
	if Global.mirror_view:
		position_tmp.x = position_tmp.x + Global.current_project.size.x
		scale_tmp.x = -1
	# If we just use the first cel and it happens to be a GroupCel
	# nothing will get drawn
	var cel_to_draw = Global.current_project.find_first_drawable_cel()
	draw_set_transform(position_tmp, rotation, scale_tmp)
	# Placeholder so we can have a material here
	if is_instance_valid(cel_to_draw) and is_instance_valid(cel_to_draw.image_texture):
		draw_texture(cel_to_draw.image_texture, Vector2.ZERO)
	draw_layers(project_changed)
	project_changed = false
	if Global.onion_skinning:
		refresh_onion()
	currently_visible_frame.size = Global.current_project.size
	current_frame_drawer.queue_redraw()
	tile_mode.queue_redraw()
	draw_set_transform(position, rotation, scale)
	color_index.queue_redraw()
	_is_drawing = false


func _input(event: InputEvent) -> void:
	if not event.has_meta(&"canvas_adapter_synthetic") and _input_adapter.handle_event(self, event):
		return
	if (
		(event is InputEventMouseMotion or event is InputEventMouseButton)
		and (
			selection.is_selection_menu_point(event.position)
			or (is_instance_valid(crop_rect) and crop_rect.is_crop_menu_point(event.position))
			or Tools.is_active_tool_overlay_point(event.position)
		)
	):
		return
	if (
		_input_adapter.is_enabled()
		and (event is InputEventMouseMotion or event is InputEventMouseButton)
		and event.device != -1
	):
		activate_legacy_pointer_preview()

	# Move the cursor with the keyboard (numpad keys by default)
	var mouse_movement := Input.get_vector(
		&"move_mouse_left", &"move_mouse_right", &"move_mouse_up", &"move_mouse_down"
	)
	# Don't process anything below if the input isn't a mouse event, a tool activation shortcut,
	# or the numpad keys that move the cursor.
	# This decreases CPU/GPU usage slightly.
	if event is not InputEventMouseMotion and event is not InputEventGesture:
		if (
			mouse_movement == Vector2.ZERO
			and not (
				event.is_action(&"activate_left_tool") or event.is_action(&"activate_right_tool")
			)
		):
			return
	if mouse_movement != Vector2.ZERO:
		var tmp_position := get_viewport().get_mouse_position()
		tmp_position += mouse_movement * CURSOR_SPEED_RATE
		get_viewport().warp_mouse(tmp_position)
	current_pixel = get_local_mouse_position()

	_handle_tool_event(Vector2i(current_pixel.floor()), event)


func handle_adapter_tool_event(viewport_position: Vector2, event: InputEvent) -> void:
	if event is InputEventMouse and not event.has_meta(&"canvas_adapter_synthetic"):
		event.set_meta(&"canvas_adapter_synthetic", true)
	if TOUCH_TRANSFORM_HANDLE_ROUTER.handle_event(self, viewport_position, event):
		return
	if TOUCH_GUIDE_ROUTER.handle_event(self, viewport_position, event):
		return
	var canvas_position := get_global_transform_with_canvas().affine_inverse() * viewport_position
	if event is InputEventMouse:
		var mouse_event := event as InputEventMouse
		mouse_event.position = viewport_position
		mouse_event.global_position = viewport_position
	current_pixel = canvas_position
	_handle_tool_event(Vector2i(canvas_position.floor()), event)


func set_adapter_tool_preview_active(active: bool) -> void:
	if not _input_adapter.is_enabled():
		return
	_adapter_pointer_mode = true
	_adapter_tool_preview_active = active
	if is_instance_valid(indicators):
		indicators.queue_redraw()


func activate_legacy_pointer_preview() -> void:
	if not _input_adapter.is_enabled():
		return
	_adapter_pointer_mode = false
	_adapter_tool_preview_active = false
	if is_instance_valid(indicators):
		indicators.queue_redraw()


func should_draw_tool_indicator() -> bool:
	return not _adapter_pointer_mode or _adapter_tool_preview_active


func _tool_preview_requested() -> bool:
	return not _adapter_pointer_mode or _adapter_tool_preview_active


func _handle_tool_event(pixel: Vector2i, event: InputEvent) -> void:
	sprite_changed_this_frame = false
	Tools.handle_draw(pixel, event)
	if is_instance_valid(indicators):
		indicators.queue_redraw()
	if is_instance_valid(previews):
		previews.queue_redraw()
	if sprite_changed_this_frame:
		queue_redraw()
		update_selected_cels_textures()


func queue_redraw_all_layers() -> void:
	project_changed = true
	_selected_cels_dirty = true
	var project: Project = Global.current_project
	var current_cel := project.get_current_cel()
	if current_cel is Cel3D:
		var layer_3d := project.layers[project.current_layer] as Layer3D
		layer_3d.animation_player.speed_scale = project.fps
		layer_3d.animation.length = project.frames.size()
		layer_3d.animation_player.seek(project.current_frame, true)
		current_cel.update_texture()
	else:
		queue_redraw()


func set_preview_only_layer(layer_index: int, owner: Object = null) -> void:
	var owner_id := owner.get_instance_id() if is_instance_valid(owner) else 0
	if _preview_only_layer_index == layer_index and _preview_only_layer_owner_id == owner_id:
		return
	_preview_only_layer_index = layer_index
	_preview_only_layer_owner_id = owner_id
	_selected_cels_dirty = true
	queue_redraw_all_layers()


func clear_preview_only_layer(owner: Object = null) -> void:
	if is_instance_valid(owner) and _preview_only_layer_owner_id != owner.get_instance_id():
		return
	if _preview_only_layer_index < 0:
		_preview_only_layer_owner_id = 0
		return
	_preview_only_layer_index = -1
	_preview_only_layer_owner_id = 0
	_selected_cels_dirty = true
	queue_redraw_all_layers()


func get_preview_only_layer() -> int:
	return _preview_only_layer_index


func camera_zoom(project: Project = Global.current_project) -> void:
	await get_tree().process_frame
	for camera: CanvasCamera in get_tree().get_nodes_in_group("CanvasCameras"):
		camera.fit_to_frame(project.size)
	Global.transparent_checker.update_rect()


func update_texture(
	layer_i: int, frame_i := -1, project: Project = Global.current_project, undo := false
) -> void:
	if frame_i == -1:
		frame_i = project.current_frame

	if frame_i < project.frames.size() and layer_i < project.layers.size():
		var current_cel := project.frames[frame_i].cels[layer_i]
		current_cel.update_texture(undo)
		# Needed so that changes happening to the non-selected layer(s) are also visible
		# e.g. when undoing/redoing, when applying image effects to the entire frame, etc
		if frame_i != project.current_frame:
			# Don't update if the cel is on a different frame (can happen with undo/redo)
			return
		_selected_cels_dirty = true
		var layer := project.layers[layer_i].get_blender_ancestor()
		var cel_image: Image
		if layer.is_blender():
			cel_image = layer.blend_children(
				project.frames[project.current_frame], Vector2i.ZERO, Global.display_layer_effects
			)
		else:
			if Global.display_layer_effects:
				cel_image = layer.display_effects(current_cel)
			else:
				cel_image = current_cel.get_image()
		if (
			cel_image.get_size()
			== Vector2i(layer_texture_array.get_width(), layer_texture_array.get_height())
		):
			var target_ordered := project.ordered_layers.find(layer.index)
			layer_texture_array.update_layer(cel_image, target_ordered)
			_uploaded_layer_images[target_ordered] = cel_image


func update_selected_cels_textures(project: Project = Global.current_project) -> void:
	_selected_cels_dirty = true
	for cel_index in project.selected_cels:
		var frame_index: int = cel_index[0]
		var layer_index: int = cel_index[1]
		if frame_index < project.frames.size() and layer_index < project.layers.size():
			var current_cel := project.frames[frame_index].cels[layer_index]
			current_cel.update_texture()


func draw_layers(force_recreate := false) -> void:
	var project: Project = Global.current_project
	if project == null or project.frames.is_empty():
		return
	_sync_observed_frame_cels(project)
	var current_signature := _compute_layer_state_signature(project)
	if current_signature != _last_layer_state_signature:
		update_all_layers = true
		_selected_cels_dirty = true
	var recreate_texture_array := (
		layer_texture_array.get_layers() != project.layers.size()
		or layer_texture_array.get_width() != project.size.x
		or layer_texture_array.get_height() != project.size.y
		or force_recreate
	)
	if (
		not recreate_texture_array
		and not _selected_cels_dirty
		and not update_all_layers
		and mandatory_update_layers.is_empty()
	):
		return
	if recreate_texture_array:
		var textures: Array[Image] = []
		textures.resize(project.layers.size())
		# Nx4 texture, where N is the number of layers and the first row are the blend modes,
		# the second are the opacities, the third are the origins and the fourth are the
		# clipping mask booleans.
		# We are using RGH because RG8 causes the move tool preview to be imprecise and
		# not follow the pixel grid, and because RGF is not supported by all hardware
		# see https://github.com/Orama-Interactive/Pixelorama/issues/1546.
		if project.layers.size() > 0:
			layer_metadata_image = Image.create(project.layers.size(), 4, false, Image.FORMAT_RGH)
			for i in project.layers.size():
				var layer := project.layers[i]
				var ordered_index := project.ordered_layers.find(layer.index)
				var cel_image := Image.new()
				_update_texture_array_layer(project, layer, cel_image, false)
				textures[ordered_index] = cel_image
				# Store the origin
				if [project.current_frame, i] in project.selected_cels:
					var origin := (
						Vector2(move_preview_location).abs() / Vector2(cel_image.get_size())
					)
					layer_metadata_image.set_pixel(
						ordered_index, 2, Color(origin.x, origin.y, 0.0, 0.0)
					)
				else:
					layer_metadata_image.set_pixel(ordered_index, 2, Color())

			layer_texture_array.create_from_images(textures)
			_uploaded_layer_images.clear()
			for tex_idx in textures.size():
				_uploaded_layer_images[tex_idx] = textures[tex_idx]
			layer_metadata_texture.set_image(layer_metadata_image)
	else:  # Update the TextureArray
		if layer_texture_array.get_layers() > 0:
			for i in project.layers.size():
				var layer := project.layers[i]
				var is_selected_cel := [project.current_frame, i] in project.selected_cels
				if not update_all_layers:
					if not is_selected_cel:
						var include := false
						if i in mandatory_update_layers:
							include = true
						else:
							var parents := layer.get_ancestors()
							for parent in parents:
								if parent.blend_mode == BaseLayer.BlendModes.PASS_THROUGH:
									var test_array_parent := [project.current_frame, parent.index]
									if test_array_parent in project.selected_cels:
										include = true
						if not include:
							continue
				var ordered_index := project.ordered_layers.find(layer.index)
				var cel_image := Image.new()
				_update_texture_array_layer(project, layer, cel_image, true)
				var parent_layer := layer.get_blender_ancestor()
				if layer != parent_layer:
					_update_texture_array_layer(project, parent_layer, Image.new(), true)
				if is_selected_cel:
					var origin := (
						Vector2(move_preview_location).abs() / Vector2(cel_image.get_size())
					)
					layer_metadata_image.set_pixel(
						ordered_index, 2, Color(origin.x, origin.y, 0.0, 0.0)
					)
				else:
					layer_metadata_image.set_pixel(ordered_index, 2, Color())
			layer_metadata_texture.update(layer_metadata_image)

	if is_instance_valid(material):
		material.set_shader_parameter("origin_x_positive", move_preview_location.x > 0)
		material.set_shader_parameter("origin_y_positive", move_preview_location.y > 0)
	mandatory_update_layers = PackedInt32Array()
	update_all_layers = false
	_selected_cels_dirty = false
	_last_layer_state_signature = current_signature


func _update_texture_array_layer(
	project: Project, layer: BaseLayer, cel_image: Image, update_layer: bool
) -> void:
	_layer_upload_count += 1
	var ordered_index := project.ordered_layers.find(layer.index)
	var cel := project.frames[project.current_frame].cels[layer.index]
	var include := true
	if layer.is_blender():
		cel_image.copy_from(
			layer.blend_children(
				project.frames[project.current_frame],
				move_preview_location,
				Global.display_layer_effects
			)
		)
	else:
		if Global.display_layer_effects:
			cel_image.copy_from(layer.display_effects(cel))
		else:
			cel_image.copy_from(cel.get_image())
	if layer.is_blended_by_ancestor():
		include = false
	if update_layer:
		layer_texture_array.update_layer(cel_image, ordered_index)
		_uploaded_layer_images[ordered_index] = cel_image
	DrawingAlgos.set_layer_metadata_image(layer, cel, layer_metadata_image, ordered_index, include)
	_apply_preview_only_layer_metadata(layer, cel, ordered_index)


func _apply_preview_only_layer_metadata(layer: BaseLayer, cel: BaseCel, ordered_index: int) -> void:
	if _preview_only_layer_index < 0:
		return
	if layer.index != _preview_only_layer_index:
		layer_metadata_image.set_pixel(ordered_index, 1, Color())
		return
	var opacity := cel.get_final_opacity(layer)
	layer_metadata_image.set_pixel(ordered_index, 1, Color(opacity, 0.0, 0.0, 0.0))
	# A selected child layer must render on its own instead of being skipped by its
	# group/blender ancestor while the temporary picker preview is active.
	layer_metadata_image.set_pixel(ordered_index, 3, Color.BLACK)


func _sync_observed_frame_cels(project: Project) -> void:
	if project == null or project.frames.is_empty():
		_clear_observed_frame_cels()
		return
	var frame_idx := clampi(project.current_frame, 0, project.frames.size() - 1)
	var current_cels := project.frames[frame_idx].cels
	if _observed_frame_cels.size() == current_cels.size():
		var same_cels := true
		for i in current_cels.size():
			if _observed_frame_cels[i] != current_cels[i]:
				same_cels = false
				break
		if same_cels:
			return
	_clear_observed_frame_cels()
	for i in current_cels.size():
		var cel := current_cels[i]
		if not is_instance_valid(cel):
			continue
		var cb := _on_observed_cel_texture_changed.bind(i)
		cel.texture_changed.connect(cb)
		_observed_frame_cels.append(cel)
		_observed_cel_callables.append(cb)


func _clear_observed_frame_cels() -> void:
	for i in _observed_frame_cels.size():
		var cel := _observed_frame_cels[i]
		var cb := _observed_cel_callables[i]
		if is_instance_valid(cel) and cel.texture_changed.is_connected(cb):
			cel.texture_changed.disconnect(cb)
	_observed_frame_cels.clear()
	_observed_cel_callables.clear()


func _on_observed_cel_texture_changed(layer_index: int) -> void:
	_selected_cels_dirty = true
	var project: Project = Global.current_project
	if project != null and [project.current_frame, layer_index] not in project.selected_cels:
		if layer_index not in mandatory_update_layers:
			var updated := mandatory_update_layers.duplicate()
			updated.append(layer_index)
			mandatory_update_layers = updated


func _compute_layer_state_signature(project: Project) -> int:
	if project == null or project.frames.is_empty() or project.layers.is_empty():
		return 0
	var frame_idx := clampi(project.current_frame, 0, project.frames.size() - 1)
	var frame := project.frames[frame_idx]
	var state: Array = [
		project.get_instance_id(),
		frame_idx,
		project.size,
		project.ordered_layers,
		Global.display_layer_effects,
		_preview_only_layer_index,
	]
	var has_indexed_cel := false
	for i in project.layers.size():
		var layer := project.layers[i]
		var cel: BaseCel = frame.cels[i] if i < frame.cels.size() else null
		if cel is PixelCel and (cel as PixelCel).image.is_indexed:
			has_indexed_cel = true
		var parent_idx := layer.parent.index if is_instance_valid(layer.parent) else -1
		var fx_state: Array = []
		for effect in layer.effects:
			if effect == null:
				continue
			var shader_id := (
				effect.shader.get_rid().get_id() if is_instance_valid(effect.shader) else 0
			)
			(
				fx_state
				. append(
					[
						effect.enabled,
						shader_id,
						effect.params.hash(),
						effect.animated_params.hash(),
					]
				)
			)
		(
			state
			. append(
				[
					layer.visible,
					layer.get_opacity(frame_idx),
					layer.blend_mode,
					layer.clipping_mask,
					parent_idx,
					layer.effects_enabled,
					layer.auto_outline_enabled,
					layer.auto_outline_color,
					layer.auto_outline_width,
					layer.auto_outline_diagonals,
					cel.opacity if cel != null else 0.0,
					cel.z_index if cel != null else 0,
					fx_state,
				]
			)
		)
	if has_indexed_cel and is_instance_valid(Palettes.current_palette):
		state.append(Palettes.current_palette.colors.hash())
	return state.hash()


func refresh_onion() -> void:
	onion_past.queue_redraw()
	onion_future.queue_redraw()


func _on_project_about_to_switch() -> void:
	_clear_observed_frame_cels()
	var project: Project = Global.current_project
	if project.resized.is_connected(camera_zoom):
		project.resized.disconnect(camera_zoom)
	_preview_only_layer_index = -1
	_preview_only_layer_owner_id = 0


func _on_project_switched() -> void:
	_selected_cels_dirty = true
	_last_layer_state_signature = 0
	var project: Project = Global.current_project
	if not project.resized.is_connected(camera_zoom):
		project.resized.connect(camera_zoom.bind(project))


func _on_window_focus_exited() -> void:
	_input_adapter.reset(self)
