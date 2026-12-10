extends RefCounted

## Shared canvas color sampling used by the Color Picker tool and temporary touch picking.
## The target button is kept explicit so Primary/Secondary remain data-model choices rather
## than being coupled to any particular future touch gesture for switching them.

enum { TOP_COLOR, CURRENT_LAYER }


static func _resolve_indexed_palette_index(image_ext: ImageExtended, pos: Vector2i) -> int:
	if (
		not is_instance_valid(image_ext)
		or not image_ext.is_indexed
		or not is_instance_valid(image_ext.indices_image)
	):
		return -1
	if (
		pos.x < 0
		or pos.y < 0
		or pos.x >= image_ext.indices_image.get_width()
		or pos.y >= image_ext.indices_image.get_height()
	):
		return -1
	var raw_index := image_ext.indices_image.get_pixel(pos.x, pos.y).r8 - 1
	if raw_index < 0:
		return -1
	var active_palette: Palette = (
		image_ext.current_palette
		if is_instance_valid(image_ext.current_palette)
		else Palettes.current_palette
	)
	if is_instance_valid(active_palette):
		if (
			raw_index >= active_palette.colors_max
			or not active_palette.colors.has(raw_index)
			or active_palette.colors[raw_index] == null
		):
			return -1
		return raw_index
	if raw_index < image_ext.palette.size():
		return raw_index
	return -1


static func _resolve_indexed_swatch_color(
	image_ext: ImageExtended, fallback: Color, palette_index: int
) -> Color:
	if palette_index < 0 or not is_zero_approx(fallback.a):
		return fallback
	var active_palette: Palette = (
		image_ext.current_palette
		if is_instance_valid(image_ext.current_palette)
		else Palettes.current_palette
	)
	if is_instance_valid(active_palette) and active_palette.colors.has(palette_index):
		var swatch := active_palette.colors[palette_index]
		if swatch != null:
			return swatch.color
	if is_instance_valid(image_ext) and palette_index < image_ext.palette.size():
		return image_ext.palette[palette_index]
	return fallback


static func sample_color(pos: Vector2i, mode := TOP_COLOR) -> Dictionary:
	var project: Project = Global.current_project
	if project == null:
		return {}
	pos = project.tiles.get_canon_position(pos)
	if pos.x < 0 or pos.y < 0 or Tools.is_placing_tiles():
		return {}

	var current_cel := project.get_current_cel()
	if current_cel == null:
		return {}
	var current_cel_image := current_cel.get_image()
	if (
		current_cel_image == null
		or pos.x >= current_cel_image.get_width()
		or pos.y >= current_cel_image.get_height()
	):
		return {}

	var image := Image.new()
	image.copy_from(current_cel_image)

	var color := Color(0, 0, 0, 0)
	var palette_index := -1
	match mode:
		TOP_COLOR:
			var curr_frame := project.frames[project.current_frame]
			for layer in project.layers.size():
				var idx := (project.layers.size() - 1) - layer
				if project.layers[idx].is_visible_in_hierarchy():
					var cel := curr_frame.cels[idx]
					image = cel.get_image()
					if image == null or pos.x >= image.get_width() or pos.y >= image.get_height():
						continue
					color = image.get_pixelv(pos)
					if cel is PixelCel and cel.image.is_indexed:
						palette_index = _resolve_indexed_palette_index(cel.image, pos)
						color = _resolve_indexed_swatch_color(cel.image, color, palette_index)
					if not is_zero_approx(color.a):
						break
		CURRENT_LAYER:
			color = image.get_pixelv(pos)
			if current_cel is PixelCel and current_cel.image.is_indexed:
				palette_index = _resolve_indexed_palette_index(current_cel.image, pos)
				color = _resolve_indexed_swatch_color(current_cel.image, color, palette_index)
		_:
			return {}

	return {"color": color, "palette_index": palette_index}


static func pick_color(pos: Vector2i, target_button: int, mode := TOP_COLOR) -> bool:
	var project: Project = Global.current_project
	if project == null:
		return false
	pos = project.tiles.get_canon_position(pos)
	if pos.x < 0 or pos.y < 0:
		return false
	if Tools.is_placing_tiles():
		var cel := project.get_current_cel() as CelTileMap
		Tools.selected_tile_index_changed.emit(cel.get_cell_index_at_coords(pos))
		return true

	var sample := sample_color(pos, mode)
	if sample.is_empty():
		return false
	var color: Color = sample["color"]
	var palette_index := int(sample.get("palette_index", -1))
	Tools.assign_color(color, target_button, false, palette_index)
	return true
