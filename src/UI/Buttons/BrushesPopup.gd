class_name Brushes
extends Popup

signal brush_selected(brush)
signal brush_removed(brush)
# Keep the existing numeric values stable because brush type is persisted in tool config.
enum { PIXEL, CIRCLE, FILLED_CIRCLE, FILE, RANDOM_FILE, CUSTOM, HOLLOW_SQUARE }

const BrushShapes := preload("res://src/Tools/BrushShapeGenerator.gd")
const DEFAULT_ICON_SIZE := 9


class Brush:
	var type: int
	var image: Image
	var random := []
	var index: int


func _ready() -> void:
	_ensure_default_brushes_populated()
	if not about_to_popup.is_connected(_sync_category_visibility):
		about_to_popup.connect(_sync_category_visibility)
	_sync_category_visibility()


func _ensure_default_brushes_populated() -> void:
	var container := (
		get_node_or_null("Background/Brushes/Categories/DefaultBrushContainer") as GridContainer
	)
	if container == null:
		return
	container.columns = 4
	if container.get_child_count() > 0:
		return
	_add_default_brush(
		container,
		PIXEL,
		BrushShapes.Shape.FILLED_SQUARE,
		"Square brush",
	)
	_add_default_brush(
		container,
		HOLLOW_SQUARE,
		BrushShapes.Shape.HOLLOW_SQUARE,
		"Hollow square brush",
	)
	_add_default_brush(
		container,
		FILLED_CIRCLE,
		BrushShapes.Shape.FILLED_CIRCLE,
		"Filled circle brush",
	)
	_add_default_brush(
		container,
		CIRCLE,
		BrushShapes.Shape.HOLLOW_CIRCLE,
		"Hollow circle brush",
	)


static func is_ipad_brush_mode() -> bool:
	return OS.get_name() == "iOS" or Global.single_tool_mode


func _sync_category_visibility() -> void:
	var cats := get_node_or_null("Background/Brushes/Categories")
	if cats == null:
		return
	var hide_file_brushes := is_ipad_brush_mode()
	var default_container := cats.get_node_or_null("DefaultBrushContainer") as GridContainer
	var proj_container := cats.get_node_or_null("ProjectBrushContainer") as GridContainer
	var proj_label := cats.get_node_or_null("ProjectLabel") as Control
	var file_container := cats.get_node_or_null("FileBrushContainer") as GridContainer
	var file_label := cats.get_node_or_null("FileLabel") as Control
	var rand_container := cats.get_node_or_null("RandomFileBrushContainer") as GridContainer
	var rand_label := cats.get_node_or_null("RandomFileLabel") as Control
	var default_label := cats.get_node_or_null("Label") as Control
	var has_proj := proj_container != null and proj_container.get_child_count() > 0
	var has_file := (
		not hide_file_brushes and file_container != null and file_container.get_child_count() > 0
	)
	var has_rand := (
		not hide_file_brushes and rand_container != null and rand_container.get_child_count() > 0
	)
	if default_container != null:
		default_container.columns = 4
	if proj_container != null:
		proj_container.visible = has_proj
		proj_container.columns = 4
	if proj_label != null:
		proj_label.visible = has_proj
	if file_container != null:
		file_container.visible = has_file
	if file_label != null:
		file_label.visible = has_file
	if rand_container != null:
		rand_container.visible = has_rand
	if rand_label != null:
		rand_label.visible = has_rand
	if default_label != null:
		default_label.visible = has_proj or has_file or has_rand
	if not has_proj and not has_file and not has_rand:
		size = Vector2i(180, 56)


func popup_for_button(anchor_button: Control, fallback_container: Control = null) -> void:
	_ensure_default_brushes_populated()
	_sync_category_visibility()
	var cats := get_node_or_null("Background/Brushes/Categories")
	if cats == null:
		return
	var proj_container := cats.get_node_or_null("ProjectBrushContainer") as GridContainer
	var file_container := cats.get_node_or_null("FileBrushContainer") as GridContainer
	var rand_container := cats.get_node_or_null("RandomFileBrushContainer") as GridContainer
	var has_proj := proj_container != null and proj_container.visible
	var has_file := file_container != null and file_container.visible
	var has_rand := rand_container != null and rand_container.visible
	var anchor_rect := (
		anchor_button.get_global_rect() if is_instance_valid(anchor_button) else Rect2()
	)
	var pop_position := Vector2(anchor_rect.position.x, anchor_rect.end.y + 4.0)
	var pop_size := Vector2(180.0, 56.0)
	if has_file or has_rand:
		var size_x := (
			maxf(fallback_container.size.x, 180.0)
			if is_instance_valid(fallback_container)
			else 220.0
		)
		var size_y := (
			maxf(fallback_container.size.y * 0.6, 160.0)
			if is_instance_valid(fallback_container)
			else 240.0
		)
		var cols := maxi(1, int(size_x / 36.0) - 1)
		for child in cats.get_children():
			if child is GridContainer:
				child.columns = cols
		pop_size = Vector2(size_x, size_y)
	else:
		for child in cats.get_children():
			if child is GridContainer:
				child.columns = 4
		if has_proj:
			var proj_rows := int(ceil(float(proj_container.get_child_count()) / 4.0))
			pop_size = Vector2(180.0, clampf(116.0 + float(proj_rows) * 40.0, 156.0, 260.0))
		else:
			pop_size = Vector2(180.0, 56.0)
	var vp := get_tree().root if get_tree() != null else null
	if vp != null:
		var vp_rect := vp.get_visible_rect()
		pop_position.x = clampf(
			pop_position.x,
			vp_rect.position.x + 8.0,
			maxf(vp_rect.position.x + 8.0, vp_rect.end.x - pop_size.x - 8.0)
		)
		if pop_position.y + pop_size.y > vp_rect.end.y - 8.0:
			pop_position.y = maxf(
				vp_rect.position.y + 8.0, anchor_rect.position.y - pop_size.y - 4.0
			)
	popup_on_parent(Rect2i(Vector2i(pop_position.round()), Vector2i(pop_size.round())))


func _add_default_brush(
	container: Container, type: int, shape: BrushShapes.Shape, tooltip: String
) -> void:
	var image := BrushShapes.create_preview_image(shape, DEFAULT_ICON_SIZE)
	var button := Brushes.create_button(image)
	button.brush.type = type
	button.tooltip_text = tooltip
	var overlay := Control.new()
	overlay.name = &"BrushGlyphOverlay"
	overlay.mouse_filter = Control.MOUSE_FILTER_IGNORE
	overlay.z_index = 1
	overlay.draw.connect(
		func():
			BrushShapes.draw_preview_glyph(
				overlay, overlay.size, shape, DEFAULT_ICON_SIZE, Color.BLACK, 4.0
			)
	)
	overlay.resized.connect(overlay.queue_redraw)
	button.add_child(overlay)
	overlay.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	container.add_child(button)
	button.brush.index = button.get_index()
	if is_instance_valid(Global.brushes_popup):
		Global.brushes_popup._sync_category_visibility()


func select_brush(brush: Brush) -> void:
	brush_selected.emit(brush)
	hide()


static func get_default_brush() -> Brush:
	var brush := Brush.new()
	brush.type = PIXEL
	brush.index = 0
	return brush


static func create_button(image: Image) -> Node:
	var button_scene := load("res://src/UI/Buttons/BrushButton.tscn") as PackedScene
	var button: BaseButton = button_scene.instantiate()
	var tex := ImageTexture.create_from_image(image)
	button.get_node("BrushTexture").texture = tex
	button.mouse_default_cursor_shape = Control.CURSOR_POINTING_HAND
	return button


static func add_file_brush(images: Array, hint := "") -> void:
	if is_ipad_brush_mode():
		return
	var button := create_button(images[0])
	button.brush.type = FILE if images.size() == 1 else RANDOM_FILE
	button.brush.image = images[0]
	button.brush.random = images
	button.tooltip_text = hint
	var container
	if button.brush.type == RANDOM_FILE:
		container = Global.brushes_popup.get_node(
			"Background/Brushes/Categories/RandomFileBrushContainer"
		)
	else:
		container = Global.brushes_popup.get_node(
			"Background/Brushes/Categories/FileBrushContainer"
		)
	container.add_child(button)
	button.brush.index = button.get_index()


static func add_project_brush(image: Image, hint := "") -> void:
	var button := create_button(image)
	button.brush.type = CUSTOM
	button.brush.image = image
	button.tooltip_text = hint
	var container = Global.brushes_popup.get_node(
		"Background/Brushes/Categories/ProjectBrushContainer"
	)
	container.add_child(button)
	button.brush.index = button.get_index()
	container.visible = true
	Global.brushes_popup.get_node("Background/Brushes/Categories/ProjectLabel").visible = true


static func clear_project_brush() -> void:
	var container = Global.brushes_popup.get_node(
		"Background/Brushes/Categories/ProjectBrushContainer"
	)
	for child in container.get_children():
		container.remove_child(child)
		child.queue_free()
		Global.brushes_popup.brush_removed.emit(child.brush)


func get_brush(type: int, index: int) -> Brush:
	var container = get_node("Background/Brushes/Categories/DefaultBrushContainer")
	if type in [PIXEL, CIRCLE, FILLED_CIRCLE, HOLLOW_SQUARE]:
		for child in container.get_children():
			if child.brush.type == type:
				return child.brush
		return Brushes.get_default_brush()

	if is_ipad_brush_mode() and type in [FILE, RANDOM_FILE]:
		return get_brush(PIXEL, 0)
	match type:
		CUSTOM:
			container = get_node("Background/Brushes/Categories/ProjectBrushContainer")
		FILE:
			container = get_node("Background/Brushes/Categories/FileBrushContainer")
		RANDOM_FILE:
			container = get_node("Background/Brushes/Categories/RandomFileBrushContainer")

	var brush := Brushes.get_default_brush()
	if index < container.get_child_count():
		brush = container.get_child(index).brush
	return brush


func remove_brush(brush_button: Node) -> void:
	brush_removed.emit(brush_button.brush)

	var project: Project = Global.current_project
	var undo_brushes: Array = project.brushes.duplicate()
	project.brushes.erase(brush_button.brush.image)

	if project.brushes.size() == 0:
		var container = Global.brushes_popup.get_node(
			"Background/Brushes/Categories/ProjectBrushContainer"
		)
		container.visible = false
		Global.brushes_popup.get_node("Background/Brushes/Categories/ProjectLabel").visible = false

	project.undo_redo.create_action("Delete Custom Brush")
	project.undo_redo.add_do_property(project, "brushes", project.brushes)
	project.undo_redo.add_undo_property(project, "brushes", undo_brushes)
	project.undo_redo.add_do_method(redo_custom_brush.bind(brush_button))
	project.undo_redo.add_undo_method(undo_custom_brush.bind(brush_button))
	project.undo_redo.add_undo_reference(brush_button)
	project.undo_redo.commit_action()


func undo_custom_brush(brush_button: BaseButton = null) -> void:
	Global.general_undo()
	var action_name := (Global.current_project as Project).undo_redo.get_current_action_name()
	if action_name == "Delete Custom Brush":
		$Background/Brushes/Categories/ProjectBrushContainer.add_child(brush_button)
		$Background/Brushes/Categories/ProjectBrushContainer.move_child(
			brush_button, brush_button.brush.index
		)
		brush_button.get_node("DeleteButton").visible = false


func redo_custom_brush(brush_button: BaseButton = null) -> void:
	Global.general_redo()
	var action_name := (Global.current_project as Project).undo_redo.get_current_action_name()
	if action_name == "Delete Custom Brush":
		$Background/Brushes/Categories/ProjectBrushContainer.remove_child(brush_button)
