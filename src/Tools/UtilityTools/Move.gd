extends BaseTool

var _start_pos := Vector2i(Vector2.INF)
var _offset: Vector2i
var _snap_to_grid := false  ## Holding Ctrl while moving.
var _undo_data := {}
var _had_active_drag := false
var _started_selection_transform := false
var _pre_drag_preview_transform := Transform2D()
var _initial_cel_offsets: Dictionary = {}
var _axis_snap_enabled := false
var _grid_snap_enabled := false
var _move_snap_bar: PanelContainer
var _axis_snap_button: Button
var _grid_snap_button: Button

@onready var selection_node := (
	(Global.canvas as Canvas).selection if is_instance_valid(Global.canvas as Canvas) else null
)


func has_tool_options() -> bool:
	return false


func _ready() -> void:
	super()
	if not visibility_changed.is_connected(_update_move_snap_bar):
		visibility_changed.connect(_update_move_snap_bar)
	_update_move_snap_bar()


func _exit_tree() -> void:
	_destroy_move_snap_bar()
	super()


func get_config() -> Dictionary:
	var config := super.get_config()
	config["axis_snap"] = _axis_snap_enabled
	config["grid_snap"] = _grid_snap_enabled
	return config


func set_config(config: Dictionary) -> void:
	super.set_config(config)
	_axis_snap_enabled = bool(config.get("axis_snap", _axis_snap_enabled))
	_grid_snap_enabled = bool(config.get("grid_snap", _grid_snap_enabled))


func update_config() -> void:
	super.update_config()
	if is_instance_valid(_axis_snap_button):
		_axis_snap_button.set_pressed_no_signal(_axis_snap_enabled)
	if is_instance_valid(_grid_snap_button):
		_grid_snap_button.set_pressed_no_signal(_grid_snap_enabled)


func is_tool_overlay_point(screen_point: Vector2) -> bool:
	return (
		is_instance_valid(_move_snap_bar)
		and _move_snap_bar.visible
		and _move_snap_bar.is_visible_in_tree()
		and is_instance_valid(Global.main_viewport)
		and _move_snap_bar.get_global_rect().has_point(
			Global.main_viewport.get_global_transform_with_canvas() * screen_point
		)
	)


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
	var project: Project = Global.current_project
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
	var project: Project = Global.current_project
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
	var project: Project = Global.current_project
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
	var project: Project = Global.current_project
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
	var project: Project = Global.current_project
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
	if _axis_snap_enabled or Input.is_action_pressed("transform_snap_axis"):
		var angle := pos.angle_to_point(_start_pos)
		if absf(angle) <= PI / 4 or absf(angle) >= 3 * PI / 4:
			pos.y = _start_pos.y
		else:
			pos.x = _start_pos.x
	if _grid_snap_enabled or _snap_to_grid:  # Snap to grid
		var grid_size := Global.grids[0].grid_size
		pos = pos.snapped(grid_size)
		# The part below only corrects the offset for situations when there is no selection
		# Offsets when there is selection is controlled in _input() function
		if not Global.current_project.has_selection:
			var move_offset: Vector2 = _start_pos - (_start_pos / grid_size) * grid_size
			pos += move_offset

	return pos


func _commit_undo(action: String) -> void:
	var project: Project = Global.current_project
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
	var project: Project = Global.current_project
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


func _ensure_move_snap_bar() -> void:
	if is_instance_valid(_move_snap_bar) and not _move_snap_bar.is_queued_for_deletion():
		return
	if not is_inside_tree() or not is_instance_valid(Global.control):
		return
	if not is_instance_valid(Global.main_viewport):
		return
	_move_snap_bar = PanelContainer.new()
	_move_snap_bar.name = &"MoveSnapBar"
	_move_snap_bar.mouse_filter = Control.MOUSE_FILTER_STOP
	_move_snap_bar.visible = false
	var style := StyleBoxFlat.new()
	style.bg_color = Color(0.11, 0.12, 0.15, 0.94)
	style.border_color = Color(1.0, 1.0, 1.0, 0.18)
	style.set_border_width_all(1)
	style.set_corner_radius_all(8)
	style.set_content_margin_all(5)
	_move_snap_bar.add_theme_stylebox_override(&"panel", style)
	_move_snap_bar.tree_entered.connect(_position_move_snap_bar)
	Global.control.add_child.call_deferred(_move_snap_bar)

	var row := HBoxContainer.new()
	row.add_theme_constant_override(&"separation", 6)
	_move_snap_bar.add_child(row)

	_axis_snap_button = Button.new()
	_axis_snap_button.text = tr("Axis Snap")
	_axis_snap_button.toggle_mode = true
	_axis_snap_button.button_pressed = _axis_snap_enabled
	_axis_snap_button.custom_minimum_size = Vector2(82.0, 44.0)
	_axis_snap_button.focus_mode = Control.FOCUS_NONE
	_axis_snap_button.mouse_filter = Control.MOUSE_FILTER_STOP
	_axis_snap_button.toggled.connect(
		func(on: bool) -> void:
			_axis_snap_enabled = on
			save_config()
	)
	row.add_child(_axis_snap_button)

	_grid_snap_button = Button.new()
	_grid_snap_button.text = tr("Grid Snap")
	_grid_snap_button.toggle_mode = true
	_grid_snap_button.button_pressed = _grid_snap_enabled
	_grid_snap_button.custom_minimum_size = Vector2(82.0, 44.0)
	_grid_snap_button.focus_mode = Control.FOCUS_NONE
	_grid_snap_button.mouse_filter = Control.MOUSE_FILTER_STOP
	_grid_snap_button.toggled.connect(
		func(on: bool) -> void:
			_grid_snap_enabled = on
			save_config()
	)
	row.add_child(_grid_snap_button)


func _update_move_snap_bar() -> void:
	if not is_inside_tree():
		return
	_ensure_move_snap_bar()
	if not is_instance_valid(_move_snap_bar):
		return
	update_config()
	if _move_snap_bar.is_inside_tree():
		_position_move_snap_bar()
	_move_snap_bar.show()


func _destroy_move_snap_bar() -> void:
	_axis_snap_button = null
	_grid_snap_button = null
	if is_instance_valid(_move_snap_bar):
		_move_snap_bar.queue_free()
	_move_snap_bar = null


func _position_move_snap_bar() -> void:
	if (
		not is_instance_valid(_move_snap_bar)
		or not is_instance_valid(Global.control)
		or not is_instance_valid(Global.main_viewport)
	):
		return
	var viewport_to_screen := Global.main_viewport.get_global_transform_with_canvas()
	var screen_to_root := Global.control.get_global_transform_with_canvas().affine_inverse()
	var viewport_to_root := screen_to_root * viewport_to_screen
	var top_left := viewport_to_root * Vector2.ZERO
	var bottom_right := viewport_to_root * Global.main_viewport.size
	var area := Rect2(top_left, bottom_right - top_left).abs()
	var bar_size := _move_snap_bar.get_combined_minimum_size()
	var pos := Vector2(
		area.position.x + (area.size.x - bar_size.x) * 0.5, area.end.y - bar_size.y - 16.0
	)
	pos.x = clampf(
		pos.x, area.position.x + 8.0, maxf(area.position.x + 8.0, area.end.x - bar_size.x - 8.0)
	)
	pos.y = clampf(
		pos.y, area.position.y + 8.0, maxf(area.position.y + 8.0, area.end.y - bar_size.y - 8.0)
	)
	_move_snap_bar.position = pos
