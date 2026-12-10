class_name CropRect
extends Node2D
## Draws the rectangle overlay for the crop tool
## Stores the shared settings between left and right crop tools

signal updated

enum Mode { MARGINS, POSITION_SIZE }
enum Handle {
	NONE,
	MOVE,
	TOP_LEFT,
	TOP,
	TOP_RIGHT,
	RIGHT,
	BOTTOM_RIGHT,
	BOTTOM,
	BOTTOM_LEFT,
	LEFT,
}

const BIG := 100000  ## Size of big rectangles used to darken background.
const DARKEN_COLOR := Color(0, 0, 0, 0.5)
const LINE_COLOR := Color.WHITE
const HANDLE_TOUCH_RADIUS_PX := 22.0
const HANDLE_CORNER_PX := 9.0
const HANDLE_EDGE_LENGTH_PX := 16.0
const HANDLE_EDGE_THICKNESS_PX := 5.0
const ACTIVE_HANDLE_COLOR := Color(0.32, 0.72, 1.0, 1.0)

var mode := Mode.MARGINS:
	set(value):
		mode = value
var locked_size := false
var rect := Rect2i(0, 0, 1, 1)
var has_pending_crop := false
var active_handle: Handle = Handle.NONE:
	set(value):
		if active_handle == value:
			return
		active_handle = value
		queue_redraw()

## How many crop tools are active (0-2), setter makes this visible if not 0
var tool_count := 0:
	set(value):
		var next_count := maxi(0, value)
		if tool_count == 0 and next_count > 0:
			reset()  # Reset once 1 tool becomes the crop tool
		elif next_count == 0:
			has_pending_crop = false
			active_handle = Handle.NONE
			_hide_confirm_bar()
		tool_count = next_count
		visible = tool_count > 0

var _confirm_bar: PanelContainer
var _size_badge_label: Label


func _ready() -> void:
	updated.connect(_on_crop_updated)
	if not Global.project_switched.is_connected(reset):
		Global.project_switched.connect(reset)
	if (
		is_instance_valid(Global.camera)
		and Global.camera.zoom_changed.is_connected(queue_redraw) == false
	):
		Global.camera.zoom_changed.connect(queue_redraw)
	mode = Global.config_cache.get_value("tools", "crop_mode", 0)
	locked_size = Global.config_cache.get_value("tools", "crop_locked_size", false)
	reset()


func _exit_tree() -> void:
	Global.config_cache.set_value("tools", "crop_mode", mode)
	Global.config_cache.set_value("tools", "crop_locked_size", locked_size)
	if is_instance_valid(_confirm_bar):
		_confirm_bar.queue_free()
	_confirm_bar = null
	_size_badge_label = null


func _process(_delta: float) -> void:
	if visible and has_pending_crop and is_instance_valid(_confirm_bar) and _confirm_bar.visible:
		_position_confirm_bar()


func _on_crop_updated() -> void:
	queue_redraw()
	_update_confirm_bar()


static func get_rect_handle_positions(target_rect: Rect2i) -> Dictionary:
	var left := float(target_rect.position.x)
	var top := float(target_rect.position.y)
	var right := float(target_rect.end.x)
	var bottom := float(target_rect.end.y)
	var mid_x := (left + right) * 0.5
	var mid_y := (top + bottom) * 0.5
	return {
		Handle.TOP_LEFT: Vector2(left, top),
		Handle.TOP: Vector2(mid_x, top),
		Handle.TOP_RIGHT: Vector2(right, top),
		Handle.RIGHT: Vector2(right, mid_y),
		Handle.BOTTOM_RIGHT: Vector2(right, bottom),
		Handle.BOTTOM: Vector2(mid_x, bottom),
		Handle.BOTTOM_LEFT: Vector2(left, bottom),
		Handle.LEFT: Vector2(left, mid_y),
	}


static func hit_test_rect_handle(
	target_rect: Rect2i,
	canvas_pos: Vector2,
	zoom_x: float,
	allow_move := true,
	touch_radius_px := HANDLE_TOUCH_RADIUS_PX,
) -> Handle:
	var safe_zoom := maxf(absf(zoom_x), 0.0001)
	var rect_f := Rect2(target_rect)
	var inside_rect := rect_f.has_point(canvas_pos)
	var effective_radius_px := touch_radius_px
	if inside_rect and allow_move:
		var screen_min := minf(rect_f.size.x, rect_f.size.y) * safe_zoom
		if screen_min < touch_radius_px * 4.0:
			effective_radius_px = clampf(screen_min * 0.24, 3.0, touch_radius_px)
		var norm_x := (canvas_pos.x - rect_f.position.x) / maxf(rect_f.size.x, 1.0)
		var norm_y := (canvas_pos.y - rect_f.position.y) / maxf(rect_f.size.y, 1.0)
		if absf(norm_x - 0.5) <= 0.2 and absf(norm_y - 0.5) <= 0.2:
			return Handle.MOVE

	var positions := get_rect_handle_positions(target_rect)
	var ordered_handles: Array[Handle] = [
		Handle.TOP_LEFT,
		Handle.TOP_RIGHT,
		Handle.BOTTOM_RIGHT,
		Handle.BOTTOM_LEFT,
		Handle.TOP,
		Handle.RIGHT,
		Handle.BOTTOM,
		Handle.LEFT,
	]
	var best_handle: Handle = Handle.NONE
	var best_dist := INF
	for handle_id in ordered_handles:
		var pos: Vector2 = positions[handle_id]
		var dist_px := pos.distance_to(canvas_pos) * safe_zoom
		if dist_px <= effective_radius_px and dist_px < best_dist:
			best_dist = dist_px
			best_handle = handle_id
	if best_handle != Handle.NONE:
		return best_handle

	var edge_radius_px := effective_radius_px * 0.7
	var edge_candidates: Array[Array] = [
		[
			Handle.TOP,
			absf(canvas_pos.y - rect_f.position.y) * safe_zoom,
			canvas_pos.x >= rect_f.position.x and canvas_pos.x <= rect_f.end.x,
		],
		[
			Handle.BOTTOM,
			absf(canvas_pos.y - rect_f.end.y) * safe_zoom,
			canvas_pos.x >= rect_f.position.x and canvas_pos.x <= rect_f.end.x,
		],
		[
			Handle.LEFT,
			absf(canvas_pos.x - rect_f.position.x) * safe_zoom,
			canvas_pos.y >= rect_f.position.y and canvas_pos.y <= rect_f.end.y,
		],
		[
			Handle.RIGHT,
			absf(canvas_pos.x - rect_f.end.x) * safe_zoom,
			canvas_pos.y >= rect_f.position.y and canvas_pos.y <= rect_f.end.y,
		],
	]
	for item in edge_candidates:
		if bool(item[2]) and float(item[1]) <= edge_radius_px and float(item[1]) < best_dist:
			best_dist = float(item[1])
			best_handle = item[0] as Handle
	if best_handle != Handle.NONE:
		return best_handle

	if allow_move and inside_rect:
		return Handle.MOVE
	return Handle.NONE


static func apply_handle_drag(
	start_rect: Rect2i, handle: Handle, start_pos: Vector2i, current_pos: Vector2i
) -> Rect2i:
	var delta := current_pos - start_pos
	if handle == Handle.MOVE:
		return Rect2i(start_rect.position + delta, start_rect.size)
	var left := start_rect.position.x
	var top := start_rect.position.y
	var right := start_rect.end.x
	var bottom := start_rect.end.y
	if handle in [Handle.TOP_LEFT, Handle.LEFT, Handle.BOTTOM_LEFT]:
		left = mini(left + delta.x, right - 1)
	if handle in [Handle.TOP_RIGHT, Handle.RIGHT, Handle.BOTTOM_RIGHT]:
		right = maxi(right + delta.x, left + 1)
	if handle in [Handle.TOP_LEFT, Handle.TOP, Handle.TOP_RIGHT]:
		top = mini(top + delta.y, bottom - 1)
	if handle in [Handle.BOTTOM_LEFT, Handle.BOTTOM, Handle.BOTTOM_RIGHT]:
		bottom = maxi(bottom + delta.y, top + 1)
	return Rect2i(left, top, maxi(1, right - left), maxi(1, bottom - top))


func _draw() -> void:
	# Darken the background by drawing big rectangles around it (top/bottomm/left/right):
	draw_rect(
		Rect2(rect.position.x - BIG, rect.position.y - BIG, BIG * 2 + rect.size.x, BIG),
		DARKEN_COLOR
	)
	draw_rect(Rect2(rect.position.x - BIG, rect.end.y, BIG * 2 + rect.size.x, BIG), DARKEN_COLOR)
	draw_rect(Rect2(rect.position.x - BIG, rect.position.y, BIG, rect.size.y), DARKEN_COLOR)
	draw_rect(Rect2(rect.end.x, rect.position.y, BIG, rect.size.y), DARKEN_COLOR)

	# Rect:
	draw_rect(rect, LINE_COLOR, false)

	# Horizontal rule of thirds lines:
	var third: float = rect.position.y + rect.size.y * 0.333
	draw_line(Vector2(rect.position.x, third), Vector2(rect.end.x, third), LINE_COLOR)
	third = rect.position.y + rect.size.y * 0.667
	draw_line(Vector2(rect.position.x, third), Vector2(rect.end.x, third), LINE_COLOR)

	# Vertical rule of thirds lines:
	third = rect.position.x + rect.size.x * 0.333
	draw_line(Vector2(third, rect.position.y), Vector2(third, rect.end.y), LINE_COLOR)
	third = rect.position.x + rect.size.x * 0.667
	draw_line(Vector2(third, rect.position.y), Vector2(third, rect.end.y), LINE_COLOR)

	_draw_crop_handles_and_dimensions()


func _draw_crop_handles_and_dimensions() -> void:
	var zoom_vec := (
		(Global.camera as CanvasCamera).zoom
		if is_instance_valid(Global.camera as CanvasCamera)
		else Vector2.ONE
	)
	var inv_zoom := Vector2(
		1.0 / maxf(absf(zoom_vec.x), 0.001), 1.0 / maxf(absf(zoom_vec.y), 0.001)
	)
	var positions := get_rect_handle_positions(rect)
	var corner_size := Vector2(HANDLE_CORNER_PX, HANDLE_CORNER_PX) * inv_zoom
	var border_pad := Vector2(2.0, 2.0) * inv_zoom
	for corner_id: Handle in [
		Handle.TOP_LEFT, Handle.TOP_RIGHT, Handle.BOTTOM_RIGHT, Handle.BOTTOM_LEFT
	]:
		var pos: Vector2 = positions[corner_id]
		var fill := ACTIVE_HANDLE_COLOR if active_handle == corner_id else Color.WHITE
		var outer := Rect2(pos - (corner_size + border_pad) * 0.5, corner_size + border_pad)
		var inner := Rect2(pos - corner_size * 0.5, corner_size)
		draw_rect(outer, Color(0.08, 0.09, 0.12, 0.92))
		draw_rect(inner, fill)

	for edge_id: Handle in [Handle.TOP, Handle.RIGHT, Handle.BOTTOM, Handle.LEFT]:
		var pos: Vector2 = positions[edge_id]
		var horizontal: bool = edge_id == Handle.TOP or edge_id == Handle.BOTTOM
		var bar_px := (
			Vector2(HANDLE_EDGE_LENGTH_PX, HANDLE_EDGE_THICKNESS_PX)
			if horizontal
			else Vector2(HANDLE_EDGE_THICKNESS_PX, HANDLE_EDGE_LENGTH_PX)
		)
		var bar_size := bar_px * inv_zoom
		var fill := ACTIVE_HANDLE_COLOR if active_handle == edge_id else Color.WHITE
		var outer := Rect2(pos - (bar_size + border_pad) * 0.5, bar_size + border_pad)
		var inner := Rect2(pos - bar_size * 0.5, bar_size)
		draw_rect(outer, Color(0.08, 0.09, 0.12, 0.92))
		draw_rect(inner, fill)

	var font: Font = Themes.get_font() if is_instance_valid(Themes) else null
	if font == null:
		font = ThemeDB.fallback_font
	if font == null:
		return
	var dim_text := "%d × %d" % [rect.size.x, rect.size.y]
	var font_size := 13
	var text_size := font.get_string_size(dim_text, HORIZONTAL_ALIGNMENT_LEFT, -1, font_size)
	var box_size := text_size + Vector2(14.0, 8.0)
	var label_offset := Vector2(4.0, -box_size.y - 6.0) * inv_zoom
	var label_origin := Vector2(rect.position) + label_offset
	draw_set_transform(label_origin, 0.0, inv_zoom)
	draw_rect(Rect2(Vector2.ZERO, box_size), Color(0.08, 0.09, 0.12, 0.88))
	draw_rect(Rect2(Vector2.ZERO, box_size), Color(1.0, 1.0, 1.0, 0.3), false, 1.0)
	draw_string(
		font,
		Vector2(7.0, box_size.y - 6.0),
		dim_text,
		HORIZONTAL_ALIGNMENT_LEFT,
		-1,
		font_size,
		Color.WHITE,
	)
	draw_set_transform(Vector2.ZERO, 0.0, Vector2.ONE)


func apply() -> void:
	DrawingAlgos.resize_canvas(rect.size.x, rect.size.y, -rect.position.x, -rect.position.y)
	reset()


func cancel_crop() -> void:
	reset()


func reset() -> void:
	if is_instance_valid(Global.current_project):
		rect.position = Vector2i.ZERO
		rect.size = Global.current_project.size
	has_pending_crop = false
	active_handle = Handle.NONE
	updated.emit()


func is_crop_menu_point(screen_point: Vector2) -> bool:
	return (
		is_instance_valid(_confirm_bar)
		and _confirm_bar.visible
		and _confirm_bar.is_visible_in_tree()
		and is_instance_valid(Global.main_viewport)
		and _confirm_bar.get_global_rect().has_point(
			Global.main_viewport.get_global_transform_with_canvas() * screen_point
		)
	)


func _ensure_confirm_bar() -> void:
	if is_instance_valid(_confirm_bar) and not _confirm_bar.is_queued_for_deletion():
		return
	if not is_inside_tree() or not is_instance_valid(Global.control):
		return
	if not is_instance_valid(Global.main_viewport):
		return
	_confirm_bar = PanelContainer.new()
	_confirm_bar.name = &"CropConfirmBar"
	_confirm_bar.mouse_filter = Control.MOUSE_FILTER_STOP
	_confirm_bar.visible = false
	var style := StyleBoxFlat.new()
	style.bg_color = Color(0.11, 0.12, 0.15, 0.96)
	style.border_color = Color(1.0, 1.0, 1.0, 0.18)
	style.set_border_width_all(1)
	style.set_corner_radius_all(8)
	style.set_content_margin_all(6)
	_confirm_bar.add_theme_stylebox_override(&"panel", style)
	_confirm_bar.tree_entered.connect(_position_confirm_bar)
	Global.control.add_child.call_deferred(_confirm_bar)

	var row := HBoxContainer.new()
	row.add_theme_constant_override(&"separation", 6)
	_confirm_bar.add_child(row)

	_size_badge_label = Label.new()
	_size_badge_label.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	_size_badge_label.custom_minimum_size = Vector2(72.0, 44.0)
	_size_badge_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	row.add_child(_size_badge_label)

	var apply_btn := Button.new()
	apply_btn.text = tr("Apply")
	apply_btn.custom_minimum_size = Vector2(68.0, 44.0)
	apply_btn.focus_mode = Control.FOCUS_NONE
	apply_btn.mouse_filter = Control.MOUSE_FILTER_STOP
	var apply_style := StyleBoxFlat.new()
	apply_style.bg_color = Color(0.16, 0.52, 0.86, 1.0)
	apply_style.set_corner_radius_all(6)
	apply_btn.add_theme_stylebox_override(&"normal", apply_style)
	apply_btn.pressed.connect(apply)
	row.add_child(apply_btn)

	var reset_btn := Button.new()
	reset_btn.text = tr("Reset")
	reset_btn.custom_minimum_size = Vector2(60.0, 44.0)
	reset_btn.focus_mode = Control.FOCUS_NONE
	reset_btn.mouse_filter = Control.MOUSE_FILTER_STOP
	reset_btn.pressed.connect(reset)
	row.add_child(reset_btn)

	var cancel_btn := Button.new()
	cancel_btn.text = tr("Cancel")
	cancel_btn.custom_minimum_size = Vector2(64.0, 44.0)
	cancel_btn.focus_mode = Control.FOCUS_NONE
	cancel_btn.mouse_filter = Control.MOUSE_FILTER_STOP
	cancel_btn.pressed.connect(cancel_crop)
	row.add_child(cancel_btn)


func _hide_confirm_bar() -> void:
	if is_instance_valid(_confirm_bar):
		_confirm_bar.hide()


func _update_confirm_bar() -> void:
	if not visible or not has_pending_crop:
		_hide_confirm_bar()
		return
	_ensure_confirm_bar()
	if not is_instance_valid(_confirm_bar):
		return
	if is_instance_valid(_size_badge_label):
		_size_badge_label.text = "%d × %d" % [rect.size.x, rect.size.y]
	if _confirm_bar.is_inside_tree():
		_position_confirm_bar()
	_confirm_bar.show()


func _position_confirm_bar() -> void:
	if (
		not is_instance_valid(_confirm_bar)
		or not is_instance_valid(Global.canvas)
		or not is_instance_valid(Global.main_viewport)
		or not is_instance_valid(Global.control)
	):
		return
	var canvas_to_viewport := (Global.canvas as Canvas).get_global_transform_with_canvas()
	var viewport_to_screen := Global.main_viewport.get_global_transform_with_canvas()
	var screen_to_root := Global.control.get_global_transform_with_canvas().affine_inverse()
	var viewport_to_root := screen_to_root * viewport_to_screen
	var anchor := Vector2(float(rect.position.x + rect.end.x) * 0.5, float(rect.end.y))
	var root_anchor := viewport_to_root * (canvas_to_viewport * anchor)
	var top_left := viewport_to_root * Vector2.ZERO
	var bottom_right := viewport_to_root * Global.main_viewport.size
	var area := Rect2(top_left, bottom_right - top_left).abs()
	var bar_size := _confirm_bar.get_combined_minimum_size()
	var point := Vector2(root_anchor.x - bar_size.x * 0.5, root_anchor.y + 12.0)
	if point.y + bar_size.y > area.end.y - 8.0:
		var top_anchor := (
			viewport_to_root
			* (
				canvas_to_viewport
				* Vector2(float(rect.position.x + rect.end.x) * 0.5, float(rect.position.y))
			)
		)
		point.y = top_anchor.y - bar_size.y - 12.0
	point.x = clampf(
		point.x, area.position.x + 8.0, maxf(area.position.x + 8.0, area.end.x - bar_size.x - 8.0)
	)
	point.y = clampf(
		point.y, area.position.y + 8.0, maxf(area.position.y + 8.0, area.end.y - bar_size.y - 8.0)
	)
	_confirm_bar.position = point
