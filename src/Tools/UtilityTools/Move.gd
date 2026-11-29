extends BaseTool

var _start_pos := Vector2i(Vector2.INF)
var _offset: Vector2i
var _snap_to_grid := false  ## Holding Ctrl while moving.
var _undo_data := {}
var _had_active_drag := false
var _started_selection_transform := false
var _pre_drag_preview_transform := Transform2D()
var _initial_cel_offsets: Dictionary = {}

@onready var selection_node := Global.canvas.selection if is_instance_valid(Global.canvas) else null


func _input(event: InputEvent) -> void:
	if _start_pos == Vector2i(Vector2.INF):
		return
	if event.is_action_pressed("transform_snap_grid"):
		_snap_to_grid = true
		_offset = _offset.snapped(Global.grids[0].grid_size)
	elif event.is_action_released("transform_snap_grid"):
		_snap_to_grid = false


func draw_start(pos: Vector2i) -> void:
	super.draw_start(pos)
	var project := Global.current_project
	if not _can_layer_be_moved(project.layers[project.current_layer]):
		return
	_start_pos = pos
	_offset = pos
	_had_active_drag = true
	_started_selection_transform = false
	_initial_cel_offsets.clear()
	_undo_data = _get_undo_data()
	var active_selection := _resolve_selection_node()
	if Tools.is_placing_tiles():
		# Clear selection if it it present (i tried moving the selection proview only but the)
		# code for it gets too complex so i chose to clear it instead
		if project.has_selection and is_instance_valid(active_selection):
			active_selection.clear_selection(true)
			project.selection_map_changed()
		for cel in _get_selected_draw_cels():
			if cel is not CelTileMap:
				continue
			var tilemap_cel := cel as CelTileMap
			tilemap_cel.prev_offset = tilemap_cel.offset
			_initial_cel_offsets[tilemap_cel] = tilemap_cel.offset
	else:
		for cel in _get_selected_draw_cels():
			if cel is CelTileMap:
				var tilemap_cel := cel as CelTileMap
				_initial_cel_offsets[tilemap_cel] = tilemap_cel.offset
		if (
			project.has_selection
			and is_instance_valid(active_selection)
			and is_instance_valid(active_selection.transformation_handles)
		):
			_started_selection_transform = (not (
				active_selection.transformation_handles.is_transforming()
			))
			if _started_selection_transform:
				active_selection.transformation_handles.begin_transform()
			_pre_drag_preview_transform = active_selection.transformation_handles.preview_transform
	if is_instance_valid(Global.canvas):
		Global.canvas.sprite_changed_this_frame = true
		if is_instance_valid(Global.canvas.measurements):
			Global.canvas.measurements.update_measurement(Global.MeasurementMode.MOVE)


func draw_move(pos: Vector2i) -> void:
	super.draw_move(pos)
	var project := Global.current_project
	if not _can_layer_be_moved(project.layers[project.current_layer]):
		return
	pos = _snap_position(pos)
	var active_selection := _resolve_selection_node()

	if Tools.is_placing_tiles():
		for cel in _get_selected_draw_cels():
			if cel is not CelTileMap:
				continue
			(cel as CelTileMap).change_offset(cel.offset + pos - _offset)
		if is_instance_valid(Global.canvas):
			Global.canvas.move_preview_location = pos - _start_pos
	else:
		if (
			project.has_selection
			and is_instance_valid(active_selection)
			and is_instance_valid(active_selection.transformation_handles)
		):
			active_selection.transformation_handles.move_transform(pos - _offset)
		elif is_instance_valid(Global.canvas):
			Global.canvas.move_preview_location = pos - _start_pos
	_offset = pos
	if is_instance_valid(Global.canvas):
		Global.canvas.sprite_changed_this_frame = true
		if is_instance_valid(Global.canvas.measurements):
			Global.canvas.measurements.update_measurement(Global.MeasurementMode.MOVE)


func draw_end(pos: Vector2i) -> void:
	var project := Global.current_project
	if not _can_layer_be_moved(project.layers[project.current_layer]):
		super.draw_end(pos)
		return
	if _start_pos != Vector2i(Vector2.INF):
		pos = _snap_position(pos)
		if not (project.has_selection and not Tools.is_placing_tiles()):
			var pixel_diff := pos - _start_pos
			for cel in _get_affected_cels():
				var image := cel.get_image()
				_move_image(image, pixel_diff)
				_move_image(image.indices_image, pixel_diff)
			_commit_undo("Draw")

	_reset_tool()
	super.draw_end(pos)


func cancel_tool() -> void:
	super()
	var project := Global.current_project
	for cel_key in _initial_cel_offsets:
		if is_instance_valid(cel_key) and cel_key is CelTileMap:
			var tilemap_cel := cel_key as CelTileMap
			var saved_offset: Vector2i = _initial_cel_offsets[cel_key]
			if tilemap_cel.offset != saved_offset:
				tilemap_cel.change_offset(saved_offset)
	if _initial_cel_offsets.is_empty() and project != null:
		for cel in _get_selected_draw_cels():
			if cel is CelTileMap:
				var tilemap_cel := cel as CelTileMap
				if tilemap_cel.offset != tilemap_cel.prev_offset:
					tilemap_cel.change_offset(tilemap_cel.prev_offset)

	var active_selection := _resolve_selection_node()
	if (
		_had_active_drag
		and project != null
		and is_instance_valid(active_selection)
		and is_instance_valid(active_selection.transformation_handles)
		and active_selection.transformation_handles.is_transforming()
	):
		if _started_selection_transform:
			active_selection.transform_content_cancel(project)
		else:
			active_selection.transformation_handles.preview_transform = _pre_drag_preview_transform
			active_selection.transformation_handles.queue_redraw()
			active_selection.queue_redraw()

	_reset_tool()
	if is_instance_valid(Global.canvas):
		if project != null:
			Global.canvas.update_selected_cels_textures(project)
		Global.canvas.queue_redraw()


func _resolve_selection_node() -> SelectionNode:
	if is_instance_valid(selection_node):
		return selection_node
	if is_instance_valid(Global.canvas) and is_instance_valid(Global.canvas.selection):
		selection_node = Global.canvas.selection
		return selection_node
	return null


func _reset_tool() -> void:
	_undo_data.clear()
	_initial_cel_offsets.clear()
	_had_active_drag = false
	_started_selection_transform = false
	_start_pos = Vector2i(Vector2.INF)
	_snap_to_grid = false
	if is_instance_valid(Global.canvas):
		Global.canvas.move_preview_location = Vector2i.ZERO
		Global.canvas.sprite_changed_this_frame = true
		if is_instance_valid(Global.canvas.measurements):
			Global.canvas.measurements.update_measurement(Global.MeasurementMode.NONE)


func _get_affected_cels() -> Array[BaseCel]:
	var cels: Array[BaseCel]
	var project := Global.current_project
	for cel_index in project.selected_cels:
		var frame := project.frames[cel_index[0]]
		var cel: BaseCel = frame.cels[cel_index[1]]
		var layer: BaseLayer = project.layers[cel_index[1]]
		if not _can_layer_be_moved(layer):
			continue
		if cel is PixelCel:
			if not cels.has(cel):
				cels.append(cel)
		elif cel is GroupCel:
			for child in layer.get_children(true):
				var child_cel := frame.cels[child.index]
				if not _can_layer_be_moved(child):
					continue
				if child_cel is PixelCel:
					if not cels.has(child_cel):
						cels.append(child_cel)
	return cels


func _move_image(image: Image, pixel_diff: Vector2i) -> void:
	var image_copy := Image.new()
	image_copy.copy_from(image)
	image.fill(Color(0, 0, 0, 0))
	image.blit_rect(image_copy, Rect2i(Vector2i.ZERO, image.get_size()), pixel_diff)


func _can_layer_be_moved(layer: BaseLayer) -> bool:
	if layer.can_layer_get_drawn():
		return true
	if layer is GroupLayer and layer.can_layer_be_modified():
		return true
	return false


func _snap_position(pos: Vector2) -> Vector2:
	if Input.is_action_pressed("transform_snap_axis"):
		var angle := pos.angle_to_point(_start_pos)
		if absf(angle) <= PI / 4 or absf(angle) >= 3 * PI / 4:
			pos.y = _start_pos.y
		else:
			pos.x = _start_pos.x
	if _snap_to_grid:  # Snap to grid
		var grid_size := Global.grids[0].grid_size
		pos = pos.snapped(grid_size)
		# The part below only corrects the offset for situations when there is no selection
		# Offsets when there is selection is controlled in _input() function
		if not Global.current_project.has_selection:
			var move_offset: Vector2 = _start_pos - (_start_pos / grid_size) * grid_size
			pos += move_offset

	return pos


func _commit_undo(action: String) -> void:
	var project := Global.current_project
	var used_tilesets := project.update_tilemaps(_undo_data, TileSetPanel.TileEditingMode.AUTO)
	var redo_data := _get_undo_data()
	var frame := -1
	var layer := -1
	if Global.animation_timeline.animation_timer.is_stopped() and project.selected_cels.size() == 1:
		frame = project.current_frame
		if project.get_current_cel() is not GroupCel:
			layer = project.current_layer

	project.undo_redo.create_action(action)
	var layers_to_update := PackedInt32Array()
	for l in Global.current_project.layers:
		if l is LayerTileMap:
			if l.tileset in used_tilesets:
				layers_to_update.append(l.index)
	project.deserialize_cel_undo_data(redo_data, _undo_data)
	# we may be on a different layer during undo/redo
	Global.current_project.undo_redo.add_do_property(
		Global.canvas, "mandatory_update_layers", layers_to_update
	)
	Global.current_project.undo_redo.add_undo_property(
		Global.canvas, "mandatory_update_layers", layers_to_update
	)
	if Tools.is_placing_tiles():
		for cel in _get_selected_draw_cels():
			if cel is not CelTileMap:
				continue
			project.undo_redo.add_do_method(cel.change_offset.bind(cel.offset))
			project.undo_redo.add_do_method(cel.re_order_tilemap)
			project.undo_redo.add_undo_method(cel.change_offset.bind(cel.prev_offset))
			project.undo_redo.add_undo_method(cel.re_order_tilemap)
	project.undo_redo.add_do_method(Global.undo_or_redo.bind(false, frame, layer))
	project.undo_redo.add_undo_method(Global.undo_or_redo.bind(true, frame, layer))
	project.undo_redo.commit_action()
	_undo_data.clear()


func _get_undo_data() -> Dictionary:
	var data := {}
	var project := Global.current_project
	var cels: Array[BaseCel] = []
	if Global.animation_timeline.animation_timer.is_stopped():
		for cel in _get_affected_cels():
			cels.append(cel)
	else:
		for frame in project.frames:
			var cel := frame.cels[project.current_layer]
			cels.append(cel)
	project.serialize_cel_undo_data(cels, data)
	return data
