extends "res://tests/test_base.gd"

const CURRENT_FRAME_DRAWER_SCRIPT := preload("res://src/UI/Canvas/CurrentFrameDrawer.gd")
const CANVAS_PREVIEW_SCRIPT := preload("res://src/UI/Canvas/CanvasPreview.gd")
const REFERENCE_IMAGES_SCRIPT := preload("res://src/UI/Canvas/ReferenceImages.gd")
const POLYGON_SELECT_SCRIPT := preload("res://src/Tools/SelectionTools/PolygonSelect.gd")
const PAINT_SELECT_SCENE := preload("res://src/Tools/SelectionTools/PaintSelect.tscn")
const COLOR_SELECT_SCENE := preload("res://src/Tools/SelectionTools/ColorSelect.tscn")
const MAGIC_WAND_SCENE := preload("res://src/Tools/SelectionTools/MagicWand.tscn")
const POLYGON_SELECT_SCENE := preload("res://src/Tools/SelectionTools/PolygonSelect.tscn")
const RECT_SELECT_SCENE := preload("res://src/Tools/SelectionTools/RectSelect.tscn")
const CURVE_TOOL_SCRIPT := preload("res://src/Tools/DesignTools/CurveTool.gd")
const BUCKET_SCRIPT := preload("res://src/Tools/DesignTools/Bucket.gd")
const MOVE_SCRIPT := preload("res://src/Tools/UtilityTools/Move.gd")
const TEXT_SCRIPT := preload("res://src/Tools/UtilityTools/Text.gd")
const BLEND_LAYERS_SHADER := preload("res://src/Shaders/BlendLayers.gdshader")
const SHADER_IMAGE_EFFECT_SOURCE := "res://src/Classes/ShaderImageEffect.gd"
const PALETTE_INDEX_SHADERINC := "res://src/Shaders/FindPaletteColorIndex.gdshaderinc"


class EnabledTouchAdapter:
	extends CanvasInputAdapter

	func is_enabled() -> bool:
		return true


class SpyAlbedoTexture:
	extends Texture2D

	var current_image: Image

	func _init(initial: Image) -> void:
		current_image = initial

	func update(image: Image) -> void:
		current_image = image

	func _get_width() -> int:
		return current_image.get_width() if is_instance_valid(current_image) else 1

	func _get_height() -> int:
		return current_image.get_height() if is_instance_valid(current_image) else 1


class TouchSpyCanvas:
	extends Canvas

	var redraw_calls := 0
	var selected_textures_updates := 0
	var routed_tool_events: Array[InputEvent] = []

	func _ready() -> void:
		pass

	@warning_ignore("native_method_override")
	func queue_redraw() -> void:
		redraw_calls += 1

	func update_selected_cels_textures(project: Project = Global.current_project) -> void:
		selected_textures_updates += 1
		super.update_selected_cels_textures(project)

	func _handle_tool_event(_pixel: Vector2i, event: InputEvent) -> void:
		routed_tool_events.append(event)


func _create_transient_project(
	canvas_size: Vector2i, layer_count := 1, indexed := false
) -> Project:
	var project := Project.new([], "p1_canvas_tools_test", canvas_size, true)
	var frame := Frame.new()
	for i in layer_count:
		var layer := PixelLayer.new(project, "Layer %d" % i)
		layer.index = i
		project.layers.append(layer)
		var img := ImageExtended.create_custom(
			canvas_size.x, canvas_size.y, false, Image.FORMAT_RGBA8, indexed
		)
		frame.cels.append(PixelCel.new(img))
	project.frames.append(frame)
	project.current_frame = 0
	project.current_layer = 0
	project.selected_cels = [[0, 0]]
	project.order_layers()
	return project


func _dispose_project(project: Project) -> void:
	if project != null and is_instance_valid(project.undo_redo):
		project.undo_redo.free()


func _make_mouse_button_event(
	pos: Vector2, pressed: bool, device_id: int, synthetic := false
) -> InputEventMouseButton:
	var ev := InputEventMouseButton.new()
	ev.position = pos
	ev.global_position = pos
	ev.button_index = MOUSE_BUTTON_LEFT
	ev.pressed = pressed
	ev.device = device_id
	if synthetic:
		ev.set_meta(&"canvas_adapter_synthetic", true)
	return ev


func _make_mouse_motion_event(
	pos: Vector2, device_id: int, synthetic := false
) -> InputEventMouseMotion:
	var ev := InputEventMouseMotion.new()
	ev.position = pos
	ev.global_position = pos
	ev.device = device_id
	if synthetic:
		ev.set_meta(&"canvas_adapter_synthetic", true)
	return ev


func test_p1_03_emulated_touch_mouse_blocked_in_siblings_while_synthetic_passes() -> void:
	var prev_project: Project = Global.current_project
	var prev_canvas: Canvas = Global.canvas
	var prev_can_draw := Global.can_draw
	var prev_has_left := Tools._slots.has(MOUSE_BUTTON_LEFT)
	var prev_left_slot: Variant = Tools._slots.get(MOUSE_BUTTON_LEFT)

	var project := _create_transient_project(Vector2i(32, 32))
	project.selection_map.select_rect(Rect2i(4, 4, 8, 8), true)
	project.has_selection = true
	Global.current_project = project

	var desktop_canvas := TouchSpyCanvas.new()
	check_true(
		not desktop_canvas.is_touch_adapter_enabled(),
		"desktop Canvas must report touch adapter disabled on non-iOS host",
	)

	var touch_canvas := TouchSpyCanvas.new()
	touch_canvas._input_adapter = EnabledTouchAdapter.new()
	check_true(
		touch_canvas.is_touch_adapter_enabled(),
		"Canvas.is_touch_adapter_enabled() must reflect active CanvasInputAdapter",
	)
	Global.canvas = touch_canvas

	var sel_tool := BaseSelectionTool.new()
	var left_slot := Tools.Slot.new("Left tool")
	left_slot.button = MOUSE_BUTTON_LEFT
	left_slot.tool_node = sel_tool
	Tools._slots[MOUSE_BUTTON_LEFT] = left_slot

	# 1. Canvas.handle_adapter_tool_event stamps canvas_adapter_synthetic meta.
	var adapter_press := _make_mouse_button_event(
		Vector2(6, 6), true, InputEvent.DEVICE_ID_EMULATION
	)
	touch_canvas.handle_adapter_tool_event(Vector2(6, 6), adapter_press)
	check_true(
		adapter_press.has_meta(&"canvas_adapter_synthetic"),
		"handle_adapter_tool_event must tag synthetic mouse events with canvas_adapter_synthetic",
	)

	# 2. TransformationHandles._input ignores raw DEVICE_ID_EMULATION, accepts synthetic.
	var selection_node := SelectionNode.new()
	var handles := TransformationHandles.new()
	touch_canvas.selection = selection_node
	selection_node.canvas = touch_canvas
	selection_node.transformation_handles = handles
	handles.selection_node = selection_node
	handles.canvas = touch_canvas
	tree.root.add_child(touch_canvas)
	touch_canvas.add_child(selection_node)
	selection_node.add_child(handles)

	var cropped_sel := SelectionMap.new()
	cropped_sel.copy_from(project.selection_map.get_region(Rect2i(4, 4, 8, 8)))
	handles.set_selection(cropped_sel, Rect2i(4, 4, 8, 8))
	var top_left_handle := handles.handles[1]
	handles.active_handle = top_left_handle

	handles._input(
		_make_mouse_button_event(Vector2(4, 4), false, InputEvent.DEVICE_ID_EMULATION, false)
	)
	check_eq(
		handles.active_handle,
		top_left_handle,
		"raw DEVICE_ID_EMULATION release must be ignored by TransformationHandles._input",
	)
	handles._input(
		_make_mouse_button_event(Vector2(4, 4), false, InputEvent.DEVICE_ID_EMULATION, true)
	)
	check_eq(
		handles.active_handle,
		null,
		"adapter synthetic release must be processed normally by TransformationHandles._input",
	)
	Global.can_draw = true

	# 3. ReferenceImages._input ignores raw DEVICE_ID_EMULATION.
	var ref_container := REFERENCE_IMAGES_SCRIPT.new()
	touch_canvas.add_child(ref_container)
	var ref_img := ReferenceImage.new()
	ref_img.project = project
	project.reference_images.append(ref_img)
	project.reference_index = 0
	ref_container._input(
		_make_mouse_button_event(Vector2(2, 2), true, InputEvent.DEVICE_ID_EMULATION, false)
	)
	check_true(
		not ref_container.lmb_held,
		"ReferenceImages._input must ignore raw DEVICE_ID_EMULATION mouse press",
	)
	project.reference_images.clear()
	project.reference_index = -1
	ref_img.free()

	# 4. Guide._input & SymmetryGuide._input ignore raw DEVICE_ID_EMULATION and ScreenDrag.
	var guide := Guide.new()
	guide.project = project
	guide.visible = true
	guide.has_focus = true
	guide.add_point(Vector2(-10, 5))
	guide.add_point(Vector2(40, 5))
	guide._input(_make_mouse_motion_event(Vector2(10, 20), InputEvent.DEVICE_ID_EMULATION, false))
	check_eq(
		guide.points[0].y,
		5.0,
		"Guide._input must ignore raw DEVICE_ID_EMULATION motion",
	)

	var sym_guide := SymmetryGuide.new()
	sym_guide.project = project
	sym_guide.type = Guide.Types.HORIZONTAL
	sym_guide.visible = true
	sym_guide.has_focus = false
	sym_guide.add_point(Vector2(-10, 8))
	sym_guide.add_point(Vector2(40, 8))
	var initial_sym_y := project.y_symmetry_point
	sym_guide._input(
		_make_mouse_motion_event(Vector2(10, 20), InputEvent.DEVICE_ID_EMULATION, false)
	)
	check_eq(
		project.y_symmetry_point,
		initial_sym_y,
		"SymmetryGuide._input must return before mutating symmetry_point on raw emulated mouse",
	)
	guide.free()
	sym_guide.free()

	# 5. PolygonSelect._input & CurveTool._input ignore raw DEVICE_ID_EMULATION, accept synthetic.
	var poly_tool := POLYGON_SELECT_SCRIPT.new()
	poly_tool.tool_slot = left_slot
	poly_tool._last_position = Vector2i(1, 1)
	touch_canvas.current_pixel = Vector2(14.2, 15.8)
	poly_tool._input(
		_make_mouse_motion_event(Vector2(14, 15), InputEvent.DEVICE_ID_EMULATION, false)
	)
	check_eq(
		poly_tool._last_position,
		Vector2i(1, 1),
		"PolygonSelect._input must ignore raw DEVICE_ID_EMULATION motion",
	)
	poly_tool._input(
		_make_mouse_motion_event(Vector2(14, 15), InputEvent.DEVICE_ID_EMULATION, true)
	)
	check_eq(
		poly_tool._last_position,
		Vector2i(14, 15),
		"PolygonSelect._input must accept adapter synthetic mouse motion",
	)

	var curve_tool := CURVE_TOOL_SCRIPT.new()
	curve_tool.tool_slot = left_slot
	curve_tool._drawing = true
	curve_tool._last_mouse_position = Vector2(2, 2)
	touch_canvas.current_pixel = Vector2(18.4, 19.6)
	curve_tool._input(
		_make_mouse_motion_event(Vector2(18, 19), InputEvent.DEVICE_ID_EMULATION, false)
	)
	check_eq(
		curve_tool._last_mouse_position,
		Vector2(2, 2),
		"CurveTool._input must ignore raw DEVICE_ID_EMULATION motion",
	)
	curve_tool._input(
		_make_mouse_motion_event(Vector2(18, 19), InputEvent.DEVICE_ID_EMULATION, true)
	)
	check_eq(
		curve_tool._last_mouse_position,
		Vector2(18, 19),
		"CurveTool._input must accept adapter synthetic mouse motion",
	)
	curve_tool._drawing = false

	if prev_has_left:
		Tools._slots[MOUSE_BUTTON_LEFT] = prev_left_slot
	else:
		Tools._slots.erase(MOUSE_BUTTON_LEFT)
	Global.can_draw = prev_can_draw
	Global.canvas = prev_canvas
	Global.current_project = prev_project
	poly_tool.free()
	curve_tool.free()
	sel_tool.free()
	desktop_canvas.free()
	touch_canvas.free()
	_dispose_project(project)


func test_p1_06_cancel_tool_rolls_back_indexed_tilemap_3d_and_move_states() -> void:
	var prev_project: Project = Global.current_project
	var prev_canvas: Canvas = Global.canvas
	var prev_palette := Palettes.current_palette
	var prev_placing_tiles := TileSetPanel.placing_tiles
	var prev_has_left := Tools._slots.has(MOUSE_BUTTON_LEFT)
	var prev_left_slot: Variant = Tools._slots.get(MOUSE_BUTTON_LEFT)

	var palette := Palette.new("p1_06_palette", 4, 1)
	var c0 := Color.html("#2255aa")
	var c1 := Color.html("#ee4433")
	palette.colors[0] = Palette.PaletteColor.new(c0, 0)
	palette.colors[1] = Palette.PaletteColor.new(c1, 1)
	Palettes.current_palette = palette

	var project := _create_transient_project(Vector2i(16, 16), 1, true)
	Global.current_project = project
	var pixel_cel := project.frames[0].cels[0] as PixelCel
	pixel_cel.image.select_palette("", false)
	pixel_cel.image.set_pixelv_custom(Vector2i(2, 2), c0)

	# Add a TileMap layer + cel to verify CelTileMap rollback as well.
	var tileset := TileSetCustom.new(Vector2i(8, 8))
	var tile_img := Image.create(8, 8, false, Image.FORMAT_RGBA8)
	tile_img.fill(c1)
	tileset.add_tile(tile_img, null)
	project.tilesets.append(tileset)
	var tile_layer := LayerTileMap.new(project, tileset, "TileLayer")
	tile_layer.index = 1
	project.layers.append(tile_layer)
	var tile_cel := tile_layer.new_empty_cel() as CelTileMap
	project.frames[0].cels.append(tile_cel)
	project.order_layers()

	var spy_canvas := TouchSpyCanvas.new()
	var selection_node := SelectionNode.new()
	var handles := TransformationHandles.new()
	spy_canvas.selection = selection_node
	selection_node.canvas = spy_canvas
	selection_node.transformation_handles = handles
	handles.selection_node = selection_node
	handles.canvas = spy_canvas
	Global.canvas = spy_canvas

	var slot := Tools.Slot.new("Left tool")
	slot.button = MOUSE_BUTTON_LEFT
	slot.color = c1
	Tools._slots[MOUSE_BUTTON_LEFT] = slot

	# 1. BaseDrawTool.cancel_tool() restores RGBA, indices_image, CelTileMap, and 3D materials.
	var draw_tool := BaseDrawTool.new()
	draw_tool.tool_slot = slot
	var undo_snap := {}
	project.serialize_cel_undo_data([pixel_cel, tile_cel], undo_snap)
	draw_tool._undo_data = undo_snap

	var orig_3d_img := Image.create(8, 8, false, Image.FORMAT_RGBA8)
	orig_3d_img.fill(Color.GREEN)
	var dirty_3d_img := Image.create(8, 8, false, Image.FORMAT_RGBA8)
	dirty_3d_img.fill(Color.RED)
	var spy_albedo := SpyAlbedoTexture.new(dirty_3d_img)
	var mat_3d := StandardMaterial3D.new()
	mat_3d.albedo_texture = spy_albedo
	draw_tool.materials_3d[mat_3d] = [orig_3d_img, 0]
	draw_tool._stroke_images = [pixel_cel.image]
	draw_tool._drawn_tiles[Vector2i(0, 0)] = true
	draw_tool._draw_line = true

	# Mutate indexed image & tilemap cel mid-stroke.
	pixel_cel.image.set_pixelv_custom(Vector2i(2, 2), c1)
	pixel_cel.image.set_pixelv_custom(Vector2i(5, 5), c1)
	tile_cel.get_cell_at(Vector2i(0, 0)).index = 1

	draw_tool.cancel_tool()
	check_true(
		pixel_cel.image.get_pixel(2, 2).is_equal_approx(c0),
		"BaseDraw.cancel_tool must restore original RGBA pixel",
	)
	check_eq(
		pixel_cel.image.indices_image.get_pixel(2, 2).r8,
		1,
		"BaseDraw.cancel_tool must restore original indices_image index (slot 0 -> r8=1)",
	)
	check_eq(
		pixel_cel.image.indices_image.get_pixel(5, 5).r8,
		0,
		"BaseDraw.cancel_tool must clear dirty indices_image pixel painted mid-stroke",
	)
	check_eq(
		tile_cel.get_cell_at(Vector2i(0, 0)).index,
		0,
		"BaseDraw.cancel_tool must roll back CelTileMap cell index via deserialize_undo_data",
	)
	check_true(
		spy_albedo.current_image.get_pixel(0, 0).is_equal_approx(Color.GREEN),
		"BaseDraw.cancel_tool must restore original 3D material albedo_texture",
	)
	check_true(
		(
			draw_tool._undo_data.is_empty()
			and draw_tool._stroke_images.is_empty()
			and draw_tool.materials_3d.is_empty()
			and draw_tool._drawn_tiles.is_empty()
			and not draw_tool._draw_line
		),
		"BaseDraw.cancel_tool must clear all transient stroke state",
	)
	check_true(
		spy_canvas.selected_textures_updates >= 1 and spy_canvas.is_selected_cels_dirty(),
		"BaseDraw.cancel_tool must refresh selected cel textures and mark canvas dirty",
	)

	# 2. Bucket.cancel_tool() & GradientTool.cancel_tool() roll back indexed & tilemap data.
	for tool_instance in [BUCKET_SCRIPT.new(), GradientTool.new()]:
		spy_canvas.selected_textures_updates = 0
		spy_canvas.redraw_calls = 0
		var snap := {}
		project.serialize_cel_undo_data([pixel_cel, tile_cel], snap)
		tool_instance._undo_data = snap
		pixel_cel.image.set_pixelv_custom(Vector2i(2, 2), c1)
		tile_cel.get_cell_at(Vector2i(0, 0)).index = 1
		tool_instance.cancel_tool()
		check_eq(
			pixel_cel.image.indices_image.get_pixel(2, 2).r8,
			1,
			"%s.cancel_tool must restore indices_image" % tool_instance.get_class(),
		)
		check_eq(
			tile_cel.get_cell_at(Vector2i(0, 0)).index,
			0,
			"%s.cancel_tool must restore CelTileMap cells" % tool_instance.get_class(),
		)
		check_true(
			spy_canvas.selected_textures_updates >= 1 and spy_canvas.is_selected_cels_dirty(),
			(
				"%s.cancel_tool must refresh canvas textures and mark canvas dirty"
				% tool_instance.get_class()
			),
		)
		tool_instance.free()

	# 3. Move.cancel_tool() restores CelTileMap offset and rolls back uncommitted selection move.
	var move_tool := MOVE_SCRIPT.new()
	move_tool.selection_node = selection_node
	project.current_layer = 1
	project.selected_cels = [[0, 1]]
	TileSetPanel.placing_tiles = true
	tile_cel.change_offset(Vector2i(4, 6))
	tile_cel.prev_offset = Vector2i(4, 6)
	move_tool._initial_cel_offsets[tile_cel] = Vector2i(4, 6)
	move_tool._had_active_drag = true
	tile_cel.change_offset(Vector2i(12, 14))
	spy_canvas.move_preview_location = Vector2i(8, 8)
	move_tool.cancel_tool()
	check_eq(
		tile_cel.offset,
		Vector2i(4, 6),
		"Move.cancel_tool must restore CelTileMap offset to pre-drag value",
	)
	check_eq(
		spy_canvas.move_preview_location,
		Vector2i.ZERO,
		"Move.cancel_tool must reset move_preview_location to zero",
	)

	TileSetPanel.placing_tiles = false
	project.current_layer = 0
	project.selected_cels = [[0, 0]]
	project.selection_map.select_rect(Rect2i(2, 2, 2, 2), true)
	project.has_selection = true
	var sel_crop := SelectionMap.new()
	sel_crop.copy_from(project.selection_map.get_region(Rect2i(2, 2, 2, 2)))
	handles.set_selection(sel_crop, Rect2i(2, 2, 2, 2))
	move_tool._had_active_drag = true
	move_tool._started_selection_transform = true
	handles.begin_transform(null, project)
	handles.move_transform(Vector2(5, 3))
	check_true(handles.is_transforming(), "selection transform started during Move drag")
	move_tool.cancel_tool()
	check_true(
		not handles.is_transforming(),
		"Move.cancel_tool must cancel uncommitted selection transform initiated by Move",
	)
	check_true(
		pixel_cel.image.get_pixel(2, 2).is_equal_approx(c0),
		"Move.cancel_tool must restore cut selection pixels back onto the cel",
	)

	TileSetPanel.placing_tiles = prev_placing_tiles
	if prev_has_left:
		Tools._slots[MOUSE_BUTTON_LEFT] = prev_left_slot
	else:
		Tools._slots.erase(MOUSE_BUTTON_LEFT)
	Palettes.current_palette = prev_palette
	Global.canvas = prev_canvas
	Global.current_project = prev_project
	move_tool.free()
	draw_tool.free()
	handles.free()
	selection_node.free()
	spy_canvas.free()
	_dispose_project(project)


func test_p1_07_compact_selection_options_keep_tolerance_brush_and_polygon_cancel() -> void:
	var wand := MAGIC_WAND_SCENE.instantiate() as BaseSelectionTool
	wand.name = &"MagicWand"
	wand.prepare_stacked_option_layout()
	wand._create_selection_actions()
	wand._apply_compact_selection_options()
	check_true(
		wand.get_node("ToleranceSlider").visible,
		"MagicWand must keep ToleranceSlider visible in iOS compact options",
	)
	check_true(
		not wand.get_node("Position").visible,
		"MagicWand must keep transform sliders hidden in iOS compact options",
	)
	wand.free()

	var color_sel := COLOR_SELECT_SCENE.instantiate() as BaseSelectionTool
	color_sel.name = &"ColorSelect"
	color_sel.prepare_stacked_option_layout()
	color_sel._create_selection_actions()
	color_sel._apply_compact_selection_options()
	check_true(
		color_sel.get_node("ToleranceSlider").visible,
		"ColorSelect must keep ToleranceSlider visible in iOS compact options",
	)
	check_true(
		color_sel.get_node("ToleranceSliderOptionLabel").visible,
		"ColorSelect must keep ToleranceSliderOptionLabel visible in iOS compact options",
	)
	color_sel.free()

	var paint_sel := PAINT_SELECT_SCENE.instantiate() as BaseSelectionTool
	paint_sel.name = &"PaintSelect"
	paint_sel.prepare_stacked_option_layout()
	paint_sel._create_selection_actions()
	paint_sel._apply_compact_selection_options()
	check_true(
		paint_sel.get_node("DrawMode").visible and paint_sel.get_node("Brush").visible,
		"PaintSelect must keep DrawMode and Brush visible in PIXELS mode on iOS",
	)
	paint_sel.set("_draw_mode", 1)
	paint_sel._apply_compact_selection_options()
	check_true(
		paint_sel.get_node("DrawMode").visible and not paint_sel.get_node("Brush").visible,
		"PaintSelect in GRID_BOXES mode must keep DrawMode visible and Brush hidden",
	)
	paint_sel.free()

	var poly_sel := POLYGON_SELECT_SCENE.instantiate() as BaseSelectionTool
	poly_sel.name = &"PolygonSelect"
	var cancel_btn := Button.new()
	cancel_btn.name = "TouchCancelPolygon"
	poly_sel.add_child(cancel_btn)
	poly_sel.prepare_stacked_option_layout()
	poly_sel._create_selection_actions()
	poly_sel._ongoing_selection = false
	poly_sel._apply_compact_selection_options()
	check_true(
		not cancel_btn.visible,
		"PolygonSelect TouchCancelPolygon stays hidden when no polygon is ongoing",
	)
	poly_sel._ongoing_selection = true
	poly_sel._apply_compact_selection_options()
	check_true(
		cancel_btn.visible,
		"PolygonSelect TouchCancelPolygon must remain visible while _ongoing_selection is true",
	)
	poly_sel.free()

	var rect_sel := RECT_SELECT_SCENE.instantiate() as BaseSelectionTool
	rect_sel.name = &"RectSelect"
	rect_sel.prepare_stacked_option_layout()
	rect_sel._create_selection_actions()
	rect_sel._apply_compact_selection_options()
	check_true(
		rect_sel.get_node("ModeButtons").visible and rect_sel.get_node("SelectionActions").visible,
		"RectSelect keeps ModeButtons and SelectionActions visible",
	)
	check_true(
		not rect_sel.get_node("Position").visible and not rect_sel.get_node("Label").visible,
		"RectSelect hides duplicate Label and transform controls",
	)
	rect_sel.free()


func test_p1_08_selection_curve_text_and_shader_logic_fixes() -> void:
	var prev_project: Project = Global.current_project
	var prev_canvas: Canvas = Global.canvas
	var prev_palette := Palettes.current_palette

	var project := _create_transient_project(Vector2i(32, 32))
	Global.current_project = project

	# 1. ColorSelect & PaintSelect super.set_config / super.update_config + HOLLOW_SQUARE + dedup.
	var color_sel := COLOR_SELECT_SCENE.instantiate()
	color_sel.set_config({"mode_selected": BaseSelectionTool.Mode.SUBTRACT, "tolerance": 0.2})
	color_sel.update_config()
	check_eq(
		color_sel._mode_selected,
		BaseSelectionTool.Mode.SUBTRACT,
		"ColorSelect.set_config must forward mode_selected to BaseSelectionTool",
	)
	check_eq(
		color_sel.get_node("Modes").selected,
		BaseSelectionTool.Mode.SUBTRACT,
		"ColorSelect.update_config must refresh inherited selection mode controls",
	)
	color_sel.free()

	var paint_sel := PAINT_SELECT_SCENE.instantiate()
	(
		paint_sel
		. set_config(
			{
				"mode_selected": BaseSelectionTool.Mode.INTERSECT,
				"brush_type": Brushes.HOLLOW_SQUARE,
				"brush_size": 4,
			}
		)
	)
	paint_sel.update_config()
	check_eq(
		paint_sel._mode_selected,
		BaseSelectionTool.Mode.INTERSECT,
		"PaintSelect.set_config must forward mode_selected to BaseSelectionTool",
	)
	var hollow_pts: Array[Vector2i] = paint_sel._draw_tool(Vector2i(10, 10))
	check_eq(
		hollow_pts.size(),
		12,
		"PaintSelect._draw_tool with 4x4 HOLLOW_SQUARE must produce 12 perimeter points",
	)
	check_true(
		not hollow_pts.has(Vector2i(9, 9)) and not hollow_pts.has(Vector2i(10, 10)),
		"PaintSelect 4x4 HOLLOW_SQUARE interior pixels must stay unselected",
	)
	var hollow_ind: BitMap = paint_sel._create_brush_indicator()
	check_eq(
		hollow_ind.get_size(),
		Vector2i(4, 4),
		"PaintSelect._create_brush_indicator must size HOLLOW_SQUARE bitmap to brush_size",
	)
	check_eq(
		hollow_ind.get_true_bit_count(),
		12,
		"PaintSelect._create_brush_indicator must set only hollow perimeter bits",
	)

	# Custom image brush deduplication at canvas_pt = pos + Vector2i(x, y) & _cache_grid_points.
	var stamp_img := Image.create(2, 2, false, Image.FORMAT_RGBA8)
	stamp_img.fill(Color.WHITE)
	paint_sel._brush.type = Brushes.CUSTOM
	paint_sel._brush_image = stamp_img
	paint_sel._indicator = paint_sel._create_image_indicator(stamp_img)
	paint_sel._draw_points.assign([Vector2i(0, 0)])
	var brush_pts: Array[Vector2i] = paint_sel._compute_draw_tool_brush(Vector2i(10, 10))
	check_eq(
		brush_pts.size(),
		4,
		"_compute_draw_tool_brush must deduplicate against canvas_pt, not local (x, y)",
	)
	paint_sel._draw_points.append_array(brush_pts)
	var repeat_pts: Array[Vector2i] = paint_sel._compute_draw_tool_brush(Vector2i(10, 10))
	check_eq(
		repeat_pts.size(),
		0,
		"stamping custom brush twice at same position must produce zero duplicate points",
	)

	paint_sel._draw_points.clear()
	paint_sel._cache_grid_points.clear()
	var first_grid: Array[Vector2i] = paint_sel._compute_draw_tool_grid(Vector2i(1, 1))
	var second_grid: Array[Vector2i] = paint_sel._compute_draw_tool_grid(Vector2i(1, 1))
	check_true(first_grid.size() > 0, "first grid box query returns grid cells")
	check_eq(
		second_grid.size(),
		0,
		"_compute_draw_tool_grid must cache visited grid centers in _cache_grid_points",
	)
	paint_sel.free()

	# 2. CurveTool._is_hovering_first_position subpixel floor & touch slop tolerance.
	var touch_canvas := TouchSpyCanvas.new()
	touch_canvas._input_adapter = EnabledTouchAdapter.new()
	touch_canvas._input_adapter._content_touch_id = 0
	Global.canvas = touch_canvas
	tree.root.add_child(touch_canvas)

	var curve_tool := CURVE_TOOL_SCRIPT.new()
	curve_tool._curve.add_point(Vector2(10, 12) + Vector2(0.5, 0.5))
	curve_tool._curve.add_point(Vector2(20, 12) + Vector2(0.5, 0.5))
	touch_canvas._input_adapter._content_touch_id = -1
	check_true(
		curve_tool._is_hovering_first_position(Vector2(10, 12)),
		"CurveTool._is_hovering_first_position must match floored first point (10.5, 12.5)",
	)
	check_true(
		not curve_tool._is_hovering_first_position(Vector2(12, 12)),
		"desktop CurveTool must not close when 2 pixels away from first point",
	)
	touch_canvas._input_adapter._content_touch_id = 0
	check_true(
		curve_tool._is_hovering_first_position(Vector2(12, 12)),
		"touch CurveTool must allow closing within screen touch slop of first point",
	)
	curve_tool.free()

	# 3. Text.draw_move canvas-local Rect2 & Text.cancel_tool cleanup.
	touch_canvas.position = Vector2(400, 300)
	var text_tool := TEXT_SCRIPT.new()
	var edit := TextToolEdit.new()
	touch_canvas.add_child(edit)
	edit.position = Vector2(10, 20)
	edit.size = Vector2(50, 20)
	text_tool.text_edit = edit
	text_tool._offset = Vector2i(20, 25)
	text_tool.draw_move(Vector2i(25, 30))
	check_eq(
		edit.position,
		Vector2(10, 20),
		"Text.draw_move inside canvas-local Rect2 must not drag text_edit",
	)
	text_tool._offset = Vector2i(100, 100)
	text_tool.draw_move(Vector2i(110, 105))
	check_eq(
		edit.position,
		Vector2(20, 25),
		"Text.draw_move outside canvas-local Rect2 must translate text_edit by local delta",
	)
	edit.text = "Uncommitted"
	text_tool.cancel_tool()
	check_eq(
		text_tool.text_edit,
		null,
		"Text.cancel_tool must clear uncommitted text_edit without baking pixels",
	)
	check_true(
		edit.is_queued_for_deletion(),
		"Text.cancel_tool must queue_free uncommitted TextToolEdit",
	)
	text_tool.free()

	# 4. ShaderImageEffect Transform2D & FindPaletteColorIndex bounds + transparent slot skip.
	var shader_fx_src := FileAccess.get_file_as_string(SHADER_IMAGE_EFFECT_SOURCE)
	check_has(
		shader_fx_src,
		"RenderingServer.viewport_set_canvas_transform(vp, canvas, Transform2D())",
		"ShaderImageEffect must pass Transform2D() to viewport_set_canvas_transform",
	)
	var shaderinc_src := FileAccess.get_file_as_string(PALETTE_INDEX_SHADERINC)
	check_has(
		shaderinc_src,
		"for (int i = 0; i < n_of_colors; i++)",
		"FindPaletteColorIndex must iterate strictly below n_of_colors",
	)

	var passthrough_shader := Shader.new()
	passthrough_shader.code = """
shader_type canvas_item;
render_mode unshaded;
void fragment() {
	COLOR = texture(TEXTURE, UV);
}
"""
	var fx_img := Image.create(4, 4, false, Image.FORMAT_RGBA8)
	fx_img.fill(Color.TRANSPARENT)
	fx_img.set_pixel(1, 2, Color.RED)
	var fx_gen := ShaderImageEffect.new()
	fx_gen.generate_image(fx_img, passthrough_shader, {}, Vector2i(4, 4), false)
	check_true(
		fx_img.get_pixel(1, 2).is_equal_approx(Color.RED),
		"canvas_item shader with Transform2D() must preserve exact pixel coordinates",
	)

	# Palette with empty transparent slots 0 & 1 and opaque blue at slot 2.
	var sparse_palette := Palette.new("p1_08_sparse", 4, 1)
	var blue_swatch := Color(0.1, 0.2, 0.9, 1.0)
	sparse_palette.colors[2] = Palette.PaletteColor.new(blue_swatch, 2)
	Palettes.current_palette = sparse_palette
	var indexed_img := ImageExtended.create_custom(2, 2, false, Image.FORMAT_RGBA8, true)
	indexed_img.select_palette("", false)
	# Semi-transparent pixel is Euclidean-closer to vec4(0) than to opaque blue,
	# yet color.a > 0.0 must skip empty slots 0, 1, 3 and pick slot 2!
	indexed_img.set_pixel(0, 0, Color(0.05, 0.1, 0.8, 0.25))
	indexed_img.convert_rgb_to_indexed()
	check_eq(
		indexed_img.indices_image.get_pixel(0, 0).r8 - 1,
		2,
		"FindPaletteColorIndex must skip transparent empty palette slots when color.a > 0.0",
	)

	Palettes.current_palette = prev_palette
	Global.canvas = prev_canvas
	Global.current_project = prev_project
	touch_canvas.free()
	_dispose_project(project)


func test_p1_09_current_frame_drawer_and_canvas_preview_group_fallback_and_metadata() -> void:
	var prev_project: Project = Global.current_project
	var prev_display_fx := Global.display_layer_effects
	Global.display_layer_effects = false

	# Project where layer 0 is a GroupLayer (GroupCel has empty 0x0 image_texture),
	# layer 1 is a child PixelLayer inside GroupLayer (NORMAL blend -> blended by ancestor),
	# and layer 2 is a top PixelLayer with z_index = -5 so ordered_layers reorders it!
	var project := Project.new([], "p1_09_preview", Vector2i(16, 12), true)
	var group_layer := GroupLayer.new(project, "Group")
	group_layer.index = 0
	group_layer.blend_mode = BaseLayer.BlendModes.NORMAL
	var child_layer := PixelLayer.new(project, "Child")
	child_layer.index = 1
	child_layer.parent = group_layer
	var top_layer := PixelLayer.new(project, "Top")
	top_layer.index = 2
	top_layer.blend_mode = BaseLayer.BlendModes.MULTIPLY
	project.layers.assign([group_layer, child_layer, top_layer])

	var frame := Frame.new()
	var group_cel := GroupCel.new()
	var child_img := ImageExtended.create_custom(16, 12, false, Image.FORMAT_RGBA8, false)
	child_img.fill(Color.RED)
	var child_cel := PixelCel.new(child_img)
	var top_img := ImageExtended.create_custom(16, 12, false, Image.FORMAT_RGBA8, false)
	top_img.fill(Color.BLUE)
	var top_cel := PixelCel.new(top_img)
	top_cel.z_index = -5
	frame.cels.assign([group_cel, child_cel, top_cel])
	project.frames.append(frame)
	project.current_frame = 0
	project.current_layer = 2
	project.selected_cels = [[0, 2]]
	project.order_layers()
	Global.current_project = project

	#ordered_layers puts top_layer (index 2, z_index=-5) at ordered_index 0!
	check_eq(project.ordered_layers[0], 2, "z_index puts layer 2 at ordered_index 0")

	var drawer := CURRENT_FRAME_DRAWER_SCRIPT.new()
	check_eq(
		drawer._find_first_drawable_cel(project, frame),
		child_cel,
		"CurrentFrameDrawer must skip GroupCel at cels[0] and find first drawable PixelCel",
	)
	tree.root.add_child(drawer)

	var preview := CANVAS_PREVIEW_SCRIPT.new()
	var preview_mat := ShaderMaterial.new()
	preview_mat.shader = BLEND_LAYERS_SHADER
	preview.material = preview_mat
	preview.animation_material = preview_mat
	preview.mode = CANVAS_PREVIEW_SCRIPT.Mode.SPRITESHEET
	preview.h_frames = 2
	preview.v_frames = 2
	tree.root.add_child(preview)
	drawer.queue_redraw()
	preview.queue_redraw()
	await tree.process_frame

	preview._draw_layers()
	var meta_tex := preview_mat.get_shader_parameter("metadata") as ImageTexture
	check_true(is_instance_valid(meta_tex), "CanvasPreview._draw_layers sets metadata texture")
	var meta_img := meta_tex.get_image()
	check_eq(
		meta_img.get_format(),
		Image.FORMAT_RGH,
		"CanvasPreview metadata_image must use Image.FORMAT_RGH matching Canvas.gd",
	)
	# ordered_index 0 corresponds to layer 2 (MULTIPLY), NOT layer 0!
	var mode_at_zero := floori(meta_img.get_pixel(0, 0).r * 255.0)
	check_eq(
		mode_at_zero,
		int(BaseLayer.BlendModes.MULTIPLY),
		"metadata column 0 must store ordered_layers[0] (MULTIPLY) rather than raw index i",
	)
	# child_layer (layer 1) is at ordered_index 2 and is blended by group_layer -> opacity 0!
	var child_ordered_idx := project.ordered_layers.find(1)
	check_almost_eq(
		meta_img.get_pixel(child_ordered_idx, 1).r,
		0.0,
		0.001,
		"child layer blended by GroupLayer must have include=false (opacity 0 in metadata)",
	)

	# All-GroupCel project and empty-cels frame must fall back to project.size without crashing.
	var group_only_project := Project.new([], "p1_09_groups_only", Vector2i(20, 10), true)
	var only_group := GroupLayer.new(group_only_project, "OnlyGroup")
	only_group.index = 0
	group_only_project.layers.append(only_group)
	var group_only_frame := Frame.new([GroupCel.new()])
	group_only_project.frames.append(group_only_frame)
	group_only_project.order_layers()
	Global.current_project = group_only_project

	check_eq(
		drawer._find_first_drawable_cel(group_only_project, group_only_frame),
		null,
		"all-GroupCel frame returns null drawable cel cleanly",
	)
	var empty_frame := Frame.new()
	check_eq(
		preview._find_first_drawable_cel(group_only_project, empty_frame),
		null,
		"empty Frame.cels returns null without indexing cels[0]",
	)
	drawer.queue_redraw()
	preview.queue_redraw()
	await tree.process_frame

	Global.display_layer_effects = prev_display_fx
	Global.current_project = prev_project
	drawer.free()
	preview.free()
	_dispose_project(group_only_project)
	_dispose_project(project)


func test_p1_21_canvas_dirty_tracking_skips_zoom_pan_and_refreshes_all_mutations() -> void:
	var prev_project: Project = Global.current_project
	var prev_display_fx := Global.display_layer_effects
	Global.display_layer_effects = true

	var project := _create_transient_project(Vector2i(8, 8), 2, false)
	Global.current_project = project
	var cel0 := project.frames[0].cels[0] as PixelCel
	cel0.image.set_pixel(3, 3, Color.RED)

	var canvas := Canvas.new()
	var mat := ShaderMaterial.new()
	mat.shader = BLEND_LAYERS_SHADER
	canvas.material = mat

	# 1. Initial recreate uploads both layers and clears _selected_cels_dirty.
	canvas.draw_layers(true)
	check_eq(canvas.get_layer_upload_count(), 2, "initial draw_layers(true) uploads 2 layers")
	check_true(
		not canvas.is_selected_cels_dirty(),
		"_selected_cels_dirty is cleared after draw_layers completes",
	)

	# 2. Pure zoom/pan / marching ants redraws with no pixel/offset/metadata changes do 0 uploads.
	for _step in 5:
		canvas.draw_layers(false)
	check_eq(
		canvas.get_layer_upload_count(),
		2,
		"repeated draw_layers(false) without dirty changes must perform zero image copies/uploads",
	)

	# 3. Real stroke sets sprite_changed_this_frame = true (even if later reset to false before draw).
	cel0.image.set_pixel(4, 3, Color.GREEN)
	canvas.sprite_changed_this_frame = true
	canvas.sprite_changed_this_frame = false
	check_true(
		canvas.is_selected_cels_dirty(),
		"setting sprite_changed_this_frame = true latches _selected_cels_dirty until draw_layers",
	)
	canvas.draw_layers(false)
	check_eq(
		canvas.get_layer_upload_count(),
		3,
		"dirty selected cel uploads only the selected layer (1 upload)",
	)
	var ordered_zero := project.ordered_layers.find(0)
	var uploaded_img: Image = canvas.get_uploaded_layer_image(ordered_zero)
	check_true(
		uploaded_img.get_pixel(4, 3).is_equal_approx(Color.GREEN),
		"uploaded Texture2DArray layer must immediately reflect newly drawn pixel",
	)

	# 4. Move preview offset marks dirty once, then stays clean while stationary.
	canvas.move_preview_location = Vector2i(2, 1)
	check_true(canvas.is_selected_cels_dirty(), "changing move_preview_location marks canvas dirty")
	canvas.draw_layers(false)
	var uploads_after_move := canvas.get_layer_upload_count()
	check_true(uploads_after_move > 3, "move_preview_location change updates layer metadata")
	canvas.draw_layers(false)
	check_eq(
		canvas.get_layer_upload_count(),
		uploads_after_move,
		"stationary move_preview_location performs zero redundant uploads",
	)
	canvas.move_preview_location = Vector2i.ZERO
	canvas.draw_layers(false)

	# 5. Layer Auto Outline & Layer blend/opacity changes mark dirty via signature immediately.
	var before_outline_uploads := canvas.get_layer_upload_count()
	project.layers[0].auto_outline_enabled = true
	project.layers[0].auto_outline_color = Color.BLACK
	canvas.draw_layers(false)
	check_eq(
		canvas.get_layer_upload_count(),
		before_outline_uploads + 2,
		"enabling Auto Outline must immediately re-upload all layers",
	)
	var outlined_img: Image = canvas.get_uploaded_layer_image(ordered_zero)
	check_true(
		outlined_img.get_pixel(2, 3).is_equal_approx(Color.BLACK),
		"Auto Outline neighbor pixel must immediately appear in layer_texture_array",
	)

	var before_blend_uploads := canvas.get_layer_upload_count()
	project.layers[1].blend_mode = BaseLayer.BlendModes.ADD
	canvas.draw_layers(false)
	check_eq(
		canvas.get_layer_upload_count(),
		before_blend_uploads + 2,
		"changing layer blend_mode must immediately refresh layer metadata and textures",
	)

	Global.display_layer_effects = prev_display_fx
	Global.current_project = prev_project
	canvas.free()
	_dispose_project(project)
