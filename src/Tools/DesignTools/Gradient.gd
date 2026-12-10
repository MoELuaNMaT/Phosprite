class_name GradientTool
extends BaseTool

enum Shape { LINEAR, RADIAL }
enum Repeat { NONE, REPEAT, MIRROR, TRUNCATE }
enum FillArea { AREA, COLORS, SELECTION }

# Material Design icon set (Apache-2.0); Bayer thumbnails reuse Phosprite resources.
const SHAPE_ICONS := [
	preload("res://assets/graphics/gradient-modes/gradient-horizontal.svg"),
	preload("res://assets/graphics/gradient-modes/radius.svg"),
]
const DITHER_NONE_ICON := preload("res://assets/graphics/gradient-modes/grid-off.svg")
const REPEAT_ICONS := [
	preload("res://assets/graphics/gradient-modes/repeat-off.svg"),
	preload("res://assets/graphics/gradient-modes/repeat.svg"),
	preload("res://assets/graphics/gradient-modes/mirror.svg"),
	preload("res://assets/graphics/gradient-modes/crop.svg"),
]
const FILL_AREA_ICONS := [
	preload("res://assets/graphics/gradient-modes/selection-search.svg"),
	preload("res://assets/graphics/gradient-modes/selection-multiple.svg"),
	preload("res://assets/graphics/gradient-modes/selection.svg"),
]
const SHAPE_NAMES := ["Linear", "Radial"]
const REPEAT_NAMES := ["None", "Repeat", "Mirror", "Truncate"]
const FILL_AREA_NAMES := ["Similar area", "Similar colors", "Whole selection"]

static var gradient_shader: Shader

var gradient_shader_inc := load("res://src/Shaders/Effects/Gradient.gdshaderinc")

var _shape := Shape.LINEAR
var _selected_dither_index := 0:
	set(value):
		_selected_dither_index = value
		if value > 0:
			_selected_dither_matrix = ShaderLoader.dither_matrices[value - 1]
var _selected_dither_matrix := ShaderLoader.dither_matrices[0]
var _repeat := Repeat.NONE
var _fill_area := FillArea.AREA
var _tolerance := 0.003

var _undo_data := {}
var _click_pos: Vector2
var _click_color: Color
var _offset := Vector2i.ZERO
var _drawing := false
var _displace_origin := false
var _selection_tex: ImageTexture

var _preview_gradient_texture := GradientTexture2D.new()

@onready var gradient_edit: GradientEditNode = $GradientPopup/PopupMargin/GradientEdit
@onready var gradient_preview_button: Button = $GradientPreviewButton
@onready var gradient_popup: PopupPanel = $GradientPopup
@onready var shape_option_button: Button = %ShapeOptionButton
@onready var dithering_option_button: Button = %DitheringOptionButton
@onready var repeat_option_button: Button = %RepeatOptionButton
@onready var fill_area_option_button: Button = %FillAreaOptions
@onready var mode_popup: PopupPanel = $ModePopup
@onready var mode_grid: GridContainer = $ModePopup/ModeMargin/ModeGrid


func get_ui3_quick_controls_spec() -> Array[Dictionary]:
	return [{&"kind": &"color_swatches"}]


func _init() -> void:
	if gradient_shader == null:
		gradient_shader = ShaderLoader.generate_texture_blit_shader(gradient_shader_inc)


func _ready() -> void:
	super()
	_preview_gradient_texture.width = 64
	_preview_gradient_texture.height = 64
	_preview_gradient_texture.fill_from = Vector2(0.0, 1.0)
	_preview_gradient_texture.fill_to = Vector2(1.0, 0.0)
	_refresh_gradient_preview()


func _refresh_gradient_preview() -> void:
	# Use the actual gradient resource, including its interpolation and alpha values.
	_preview_gradient_texture.gradient = gradient_edit.gradient
	gradient_preview_button.icon = _preview_gradient_texture
	gradient_preview_button.queue_redraw()


func _on_gradient_preview_button_pressed() -> void:
	# Keep the editor within the main window on iPad and desktop.
	var viewport_size := get_viewport().get_visible_rect().size
	var popup_size := Vector2i(
		mini(460, maxi(1, roundi(viewport_size.x) - 16)),
		mini(180, maxi(1, roundi(viewport_size.y) - 16))
	)
	var button_rect := gradient_preview_button.get_global_rect()
	var popup_pos := Vector2i(button_rect.position)
	popup_pos.x += roundi(button_rect.size.x) + 8
	if popup_pos.x + popup_size.x > roundi(viewport_size.x) - 8:
		popup_pos.x = roundi(button_rect.position.x) - popup_size.x - 8
	popup_pos.x = clampi(popup_pos.x, 8, maxi(8, roundi(viewport_size.x) - popup_size.x - 8))
	popup_pos.y = clampi(popup_pos.y, 8, maxi(8, roundi(viewport_size.y) - popup_size.y - 8))
	gradient_popup.popup_on_parent(Rect2i(popup_pos, popup_size))


func _mode_icons(mode: String) -> Array:
	match mode:
		"shape":
			return SHAPE_ICONS
		"dither":
			var icons: Array = [DITHER_NONE_ICON]
			for matrix in ShaderLoader.dither_matrices:
				icons.append(matrix.texture)
			return icons
		"repeat":
			return REPEAT_ICONS
		"fill_area":
			return FILL_AREA_ICONS
	return []


func _mode_names(mode: String) -> Array:
	match mode:
		"shape":
			return SHAPE_NAMES
		"dither":
			var names: Array = ["None"]
			for matrix in ShaderLoader.dither_matrices:
				names.append(matrix.name)
			return names
		"repeat":
			return REPEAT_NAMES
		"fill_area":
			return FILL_AREA_NAMES
	return []


func _mode_index(mode: String) -> int:
	match mode:
		"shape":
			return _shape
		"dither":
			return _selected_dither_index
		"repeat":
			return _repeat
		"fill_area":
			return _fill_area
	return 0


func _set_mode_button(button: Button, mode: String) -> void:
	var icons := _mode_icons(mode)
	var names := _mode_names(mode)
	var index := clampi(_mode_index(mode), 0, icons.size() - 1)
	button.icon = icons[index]
	button.tooltip_text = tr(String(names[index]))
	button.expand_icon = mode == "dither" and index > 0
	button.texture_filter = (
		CanvasItem.TEXTURE_FILTER_NEAREST
		if mode == "dither" and index > 0
		else CanvasItem.TEXTURE_FILTER_PARENT_NODE
	)


func _show_mode_choices(mode: String, trigger: Button) -> void:
	# Build button contents, not a runtime reparent of tool option controls.
	for old_child in mode_grid.get_children():
		mode_grid.remove_child(old_child)
		old_child.queue_free()
	var icons := _mode_icons(mode)
	var names := _mode_names(mode)
	var count := icons.size()
	var columns_count := mini(2, count)
	mode_grid.columns = columns_count
	var choice_width := 126
	var choice_height := 42
	for index in count:
		var display_text := tr(String(names[index]))
		var choice := Button.new()
		choice.custom_minimum_size = Vector2(choice_width, choice_height)
		choice.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		choice.mouse_default_cursor_shape = Control.CURSOR_POINTING_HAND
		choice.icon = icons[index]
		choice.text = display_text
		choice.alignment = HORIZONTAL_ALIGNMENT_LEFT
		choice.icon_alignment = HORIZONTAL_ALIGNMENT_LEFT
		choice.clip_text = true
		choice.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
		choice.expand_icon = mode == "dither" and index > 0
		choice.texture_filter = (
			CanvasItem.TEXTURE_FILTER_NEAREST
			if mode == "dither" and index > 0
			else CanvasItem.TEXTURE_FILTER_PARENT_NODE
		)
		choice.tooltip_text = display_text
		choice.toggle_mode = true
		choice.button_pressed = index == _mode_index(mode)
		choice.pressed.connect(_on_mode_choice_selected.bind(mode, index))
		mode_grid.add_child(choice)
	var rows_count := ceili(float(count) / maxi(columns_count, 1))
	var requested_size := Vector2i(
		columns_count * choice_width + (columns_count - 1) * 6 + 20,
		rows_count * choice_height + (rows_count - 1) * 6 + 20
	)
	var viewport_size := get_viewport().get_visible_rect().size
	var popup_size := Vector2i(
		mini(requested_size.x, maxi(1, roundi(viewport_size.x) - 16)),
		mini(requested_size.y, maxi(1, roundi(viewport_size.y) - 16))
	)
	var button_rect := trigger.get_global_rect()
	var popup_pos := Vector2i(button_rect.position)
	popup_pos.x += roundi(button_rect.size.x) + 8
	if popup_pos.x + popup_size.x > roundi(viewport_size.x) - 8:
		popup_pos.x = roundi(button_rect.position.x) - popup_size.x - 8
	popup_pos.x = clampi(popup_pos.x, 8, maxi(8, roundi(viewport_size.x) - popup_size.x - 8))
	popup_pos.y = clampi(popup_pos.y, 8, maxi(8, roundi(viewport_size.y) - popup_size.y - 8))
	mode_popup.popup_on_parent(Rect2i(popup_pos, popup_size))


func _on_mode_choice_selected(mode: String, index: int) -> void:
	mode_popup.hide()
	match mode:
		"shape":
			_on_shape_option_button_item_selected(index)
		"dither":
			_on_dithering_option_button_item_selected(index)
		"repeat":
			_on_repeat_option_button_item_selected(index)
		"fill_area":
			_on_fill_area_options_item_selected(index)


func _input(event: InputEvent) -> void:
	if _drawing:
		if event.is_action_pressed(&"shape_displace"):
			_displace_origin = true
			get_viewport().set_input_as_handled()
		elif event.is_action_released(&"shape_displace"):
			_displace_origin = false
			get_viewport().set_input_as_handled()


func get_config() -> Dictionary:
	return {
		"gradient": GradientEditNode.serialize_gradient(gradient_edit.gradient),
		"shape": _shape,
		"selected_dither_index": _selected_dither_index,
		"repeat": _repeat,
		"fill_area": _fill_area,
		"tolerance": _tolerance,
	}


func set_config(config: Dictionary) -> void:
	var gradient_dict = config.get("gradient")
	if gradient_dict:
		var gradient := GradientEditNode.deserialize_gradient(gradient_dict)
		gradient_edit.set_gradient(gradient)
	_shape = config.get("shape", _shape)
	_selected_dither_index = config.get("selected_dither_index", _selected_dither_index)
	_repeat = config.get("repeat", _repeat)
	_fill_area = config.get("fill_area", _fill_area)
	_tolerance = config.get("tolerance", _tolerance)


func update_config() -> void:
	_set_mode_button(shape_option_button, "shape")
	_set_mode_button(dithering_option_button, "dither")
	_set_mode_button(repeat_option_button, "repeat")
	_select_fill_area_optionbutton()
	%ToleranceSlider.value = _tolerance * 255.0


func draw_start(pos: Vector2i) -> void:
	pos = snap_position(pos)
	super(pos)
	Global.transform_content_confirmed.emit()
	_undo_data = _get_undo_data()
	var project: Project = Global.current_project
	if not project.layers[project.current_layer].can_layer_get_drawn():
		return
	if not project.can_pixel_get_drawn(pos):
		return
	_click_pos = pos
	var cel := project.get_current_cel()
	_click_color = cel.get_image().get_pixelv(pos)
	_offset = pos
	_drawing = true
	_selection_tex = ImageTexture.new()
	if project.has_selection:
		var selection := project.selection_map.return_cropped_copy(project, project.size)
		_selection_tex = ImageTexture.create_from_image(selection)
	if _fill_area == FillArea.AREA:
		var source_image := project.get_current_cel().get_image()
		var draw_mask := SelectionMap.new()
		draw_mask.copy_from(project.selection_map)
		draw_mask.clear()
		var flood_fill_object := FloodFillObject.new()
		flood_fill_object.tolerance = _tolerance
		flood_fill_object.flood_fill(
			pos, source_image, draw_mask, project, _select_segments.bind(project.selection_map)
		)
		_selection_tex = ImageTexture.create_from_image(draw_mask)
	apply_gradient(pos)
	Global.canvas.sprite_changed_this_frame = true


func draw_move(pos: Vector2i) -> void:
	pos = snap_position(pos)
	super(pos)
	if _drawing:
		if _displace_origin:
			_click_pos += Vector2(pos - _offset)
		apply_gradient(pos)
		_offset = pos
		Global.canvas.sprite_changed_this_frame = true


func draw_end(pos: Vector2i) -> void:
	pos = snap_position(pos)
	super(pos)
	apply_gradient(pos)
	commit_undo()
	_reset_tool()


func cancel_tool() -> void:
	super()
	var has_tilemap_undo := false
	for data in _undo_data:
		if data is CelTileMap and _undo_data[data] is Dictionary:
			has_tilemap_undo = true
			break
	if has_tilemap_undo:
		var temp_undo_redo := UndoRedo.new()
		temp_undo_redo.create_action("Cancel Tool")
		for data in _undo_data:
			if data is CelTileMap and _undo_data[data] is Dictionary:
				(data as CelTileMap).deserialize_undo_data(_undo_data[data], temp_undo_redo, true)
		temp_undo_redo.commit_action(false)
		temp_undo_redo.undo()
		temp_undo_redo.free()

	_restore_image_data()
	_undo_data.clear()
	_selection_tex = null
	_reset_tool()
	if is_instance_valid(Global.canvas):
		Global.canvas.sprite_changed_this_frame = true
		if Global.current_project != null:
			Global.canvas.update_selected_cels_textures()
		Global.canvas.queue_redraw()


func _restore_image_data() -> void:
	for data in _undo_data:
		if data is not Image or _undo_data[data] is not Dictionary:
			continue
		var entry: Dictionary = _undo_data[data]
		if entry.has("data"):
			var img_w := int(entry.get("width", data.get_width()))
			var img_h := int(entry.get("height", data.get_height()))
			var img_mipmaps := bool(entry.get("mipmaps", data.has_mipmaps()))
			data.set_data(img_w, img_h, img_mipmaps, data.get_format(), entry["data"])
		if data is ImageExtended and data.is_indexed and is_instance_valid(data.indices_image):
			_restore_indexed_image_data(data, entry)


func _restore_indexed_image_data(image_ext: ImageExtended, entry: Dictionary) -> void:
	var idx_img := image_ext.indices_image
	if entry.has("indices_data"):
		var idx_payload = entry["indices_data"]
		if idx_payload is Dictionary and idx_payload.has("data"):
			var iw := int(idx_payload.get("width", idx_img.get_width()))
			var ih := int(idx_payload.get("height", idx_img.get_height()))
			var im := bool(idx_payload.get("mipmaps", idx_img.has_mipmaps()))
			idx_img.set_data(iw, ih, im, idx_img.get_format(), idx_payload["data"])
		elif idx_payload is PackedByteArray:
			idx_img.set_data(
				idx_img.get_width(),
				idx_img.get_height(),
				idx_img.has_mipmaps(),
				idx_img.get_format(),
				idx_payload
			)
	elif _undo_data.has(idx_img) and _undo_data[idx_img] is Dictionary:
		var idx_entry: Dictionary = _undo_data[idx_img]
		if idx_entry.has("data"):
			var iw := int(idx_entry.get("width", idx_img.get_width()))
			var ih := int(idx_entry.get("height", idx_img.get_height()))
			var im := bool(idx_entry.get("mipmaps", idx_img.has_mipmaps()))
			idx_img.set_data(iw, ih, im, idx_img.get_format(), idx_entry["data"])


func _reset_tool() -> void:
	_click_pos = Vector2.ZERO
	_drawing = false
	_displace_origin = false


func apply_gradient(pos: Vector2) -> void:
	var project: Project = Global.current_project
	var angle := rad_to_deg(-pos.angle_to_point(_click_pos))
	var pivot := _click_pos / Vector2(project.size)
	var radius := pos - _click_pos
	if Input.is_action_pressed("shape_perfect"):
		angle = snappedf(angle, 22.5)
		var square_size := maxi(absi(radius.x), absi(radius.y))
		radius = Vector2i(square_size, square_size)
	radius /= Vector2(project.size)
	var use_color_masking := _fill_area != FillArea.SELECTION
	var params := {
		"gradient_texture": gradient_edit.texture,
		"gradient_texture_no_interpolation": gradient_edit.get_gradient_texture_no_interpolation(),
		"gradient_offset_texture": gradient_edit.get_gradient_offsets_texture(),
		"use_dithering": _selected_dither_index > 0,
		"selection": _selection_tex,
		"shape": _shape,
		"repeat": _repeat,
		"size": pos.distance_to(_click_pos) / project.size.x,
		"angle": angle,
		"pivot": pivot,
		"center": _click_pos / Vector2(project.size),
		"radius": radius,
		"dither_texture": _selected_dither_matrix.texture,
		"use_color_masking": use_color_masking,
		"color_mask": _click_color,
		"tolerance": _tolerance
	}
	_restore_image_data()
	var images := _get_selected_draw_images()
	for image in images:
		var gen := ShaderImageEffect.new()
		gen.generate_image(image, gradient_shader, params, project.size)


func commit_undo() -> void:
	var project: Project = Global.current_project
	var tile_editing_mode := TileSetPanel.tile_editing_mode
	if TileSetPanel.placing_tiles:
		tile_editing_mode = TileSetPanel.TileEditingMode.STACK
	var used_tilesets := project.update_tilemaps(_undo_data, tile_editing_mode)
	var redo_data := _get_undo_data()
	var frame := -1
	var layer := -1
	if Global.animation_timeline.animation_timer.is_stopped() and project.selected_cels.size() == 1:
		frame = project.current_frame
		layer = project.current_layer

	project.undo_redo.create_action("Draw")
	manage_undo_redo_palettes()
	var layers_to_update := PackedInt32Array()
	for l in Global.current_project.layers:
		if l is LayerTileMap:
			if l.tileset in used_tilesets:
				layers_to_update.append(l.index)
	project.deserialize_cel_undo_data(redo_data, _undo_data)
	# We may be on a different layer during undo/redo.
	project.undo_redo.add_do_property(Global.canvas, &"mandatory_update_layers", layers_to_update)
	project.undo_redo.add_undo_property(Global.canvas, &"mandatory_update_layers", layers_to_update)
	project.undo_redo.add_do_method(Global.undo_or_redo.bind(false, frame, layer))
	project.undo_redo.add_undo_method(Global.undo_or_redo.bind(true, frame, layer))
	project.undo_redo.commit_action()
	_undo_data.clear()


func _get_undo_data() -> Dictionary:
	var data := {}
	if Global.animation_timeline.animation_timer.is_stopped():
		Global.current_project.serialize_cel_undo_data(_get_selected_draw_cels(), data)
	else:
		var cels: Array[BaseCel]
		for frame in (Global.current_project as Project).frames:
			var cel := frame.cels[(Global.current_project as Project).current_layer]
			if not cel is PixelCel:
				continue
			cels.append(cel)
		Global.current_project.serialize_cel_undo_data(cels, data)
	return data


func _select_fill_area_optionbutton() -> void:
	_set_mode_button(fill_area_option_button, "fill_area")
	%ToleranceLabel.visible = (_fill_area != FillArea.SELECTION)
	%ToleranceSlider.visible = (_fill_area != FillArea.SELECTION)


## Used when the fill area is set to similar area.
func _select_segments(
	mask: SelectionMap, segments: Array[FloodFillObject.Segment], selection_map: SelectionMap
) -> void:
	var map_is_invisible := selection_map.is_invisible()
	for c in segments.size():
		var p := segments[c]
		for px in range(p.left_position, p.right_position + 1):
			# We don't have to check again whether the point being processed is within the bounds
			_set_bit(Vector2i(px, p.y), mask, selection_map, map_is_invisible)


## Used when the fill area is set to similar area.
func _set_bit(
	p: Vector2i, mask: SelectionMap, selection_map: SelectionMap, map_is_invisible: bool
) -> void:
	if map_is_invisible or selection_map.is_pixel_selected(p):
		mask.select_pixel(p, true)


func _on_gradient_edit_updated(_gradient: Gradient, _cc: bool) -> void:
	_refresh_gradient_preview()
	update_config()
	save_config()


func _on_shape_icon_pressed() -> void:
	_show_mode_choices("shape", shape_option_button)


func _on_dither_icon_pressed() -> void:
	_show_mode_choices("dither", dithering_option_button)


func _on_repeat_icon_pressed() -> void:
	_show_mode_choices("repeat", repeat_option_button)


func _on_fill_area_icon_pressed() -> void:
	_show_mode_choices("fill_area", fill_area_option_button)


func _on_shape_option_button_item_selected(index: Shape) -> void:
	_shape = index
	update_config()
	save_config()


func _on_repeat_option_button_item_selected(index: Repeat) -> void:
	_repeat = index
	update_config()
	save_config()


func _on_dithering_option_button_item_selected(index: int) -> void:
	_selected_dither_index = index
	update_config()
	save_config()


func _on_fill_area_options_item_selected(index: FillArea) -> void:
	_fill_area = index
	update_config()
	save_config()


func _on_tolerance_slider_value_changed(value: float) -> void:
	_tolerance = value / 255.0
	update_config()
	save_config()
