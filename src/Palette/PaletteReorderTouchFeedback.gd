class_name PaletteReorderTouchFeedback
extends Node

const AUTO_SCROLL_MIN_SPEED := 90.0
const AUTO_SCROLL_MAX_SPEED := 520.0
const AUTO_SCROLL_RAMP_PX := 72.0
const INNER_SCROLL_ZONE_PX := 28.0
const DELETE_ZONE_HEIGHT_PX := 44.0
const DELETE_ZONE_GAP_PX := 8.0
const PREVIEW_OPACITY := 0.88

var _tracked_touches: Dictionary = {}
var _active_touch := -1
var _managed_scroll := 0.0
var _preview: PaletteSwatch = null
var _source_swatch: PaletteSwatch = null
var _delete_zone: PanelContainer = null
var _delete_zone_label: Label = null
var _delete_zone_hovered := false

@onready var palette_grid := (
	get_parent().get_node_or_null("PaletteVBoxContainer/ScrollContainer/PaletteGrid") as PaletteGrid
)
@onready var scroll_container := (
	get_parent().get_node_or_null("PaletteVBoxContainer/ScrollContainer") as ScrollContainer
)


func _ready() -> void:
	_bind_palette_grid_signals()
	var ios := OS.get_name() == "iOS"
	set_process_input(ios)
	set_process(ios)


func _exit_tree() -> void:
	_unbind_palette_grid_signals()
	_tracked_touches.clear()
	_finish_reorder_feedback()


func _bind_palette_grid_signals() -> void:
	if not is_instance_valid(palette_grid):
		return
	if not palette_grid.visibility_changed.is_connected(_on_palette_grid_visibility_changed):
		palette_grid.visibility_changed.connect(_on_palette_grid_visibility_changed)
	if not palette_grid.touch_reorder_cancelled.is_connected(_on_palette_touch_reorder_cancelled):
		palette_grid.touch_reorder_cancelled.connect(_on_palette_touch_reorder_cancelled)


func _unbind_palette_grid_signals() -> void:
	if not is_instance_valid(palette_grid):
		return
	if palette_grid.visibility_changed.is_connected(_on_palette_grid_visibility_changed):
		palette_grid.visibility_changed.disconnect(_on_palette_grid_visibility_changed)
	if palette_grid.touch_reorder_cancelled.is_connected(_on_palette_touch_reorder_cancelled):
		palette_grid.touch_reorder_cancelled.disconnect(_on_palette_touch_reorder_cancelled)


func _on_palette_grid_visibility_changed() -> void:
	if not is_instance_valid(palette_grid) or not palette_grid.is_visible_in_tree():
		_tracked_touches.clear()
		_finish_reorder_feedback()


func _on_palette_touch_reorder_cancelled() -> void:
	_tracked_touches.clear()
	_finish_reorder_feedback()


func _input(event: InputEvent) -> void:
	if not is_instance_valid(palette_grid) or not palette_grid.is_visible_in_tree():
		_tracked_touches.clear()
		_finish_reorder_feedback()
		return
	if event is InputEventScreenTouch:
		_track_touch(event as InputEventScreenTouch)
	elif event is InputEventScreenDrag:
		_track_drag(event as InputEventScreenDrag)


func _process(delta: float) -> void:
	if not is_instance_valid(palette_grid) or not palette_grid.is_visible_in_tree():
		_tracked_touches.clear()
		_finish_reorder_feedback()
		return
	if _active_touch < 0:
		_try_begin_reorder_feedback()
	if _active_touch < 0:
		return
	if not _tracked_touches.has(_active_touch):
		_finish_reorder_feedback()
		return
	if not palette_grid._ios_touch_candidates.has(_active_touch):
		_finish_reorder_feedback()
		return
	var candidate: Dictionary = palette_grid._ios_touch_candidates[_active_touch]
	if not bool(candidate.get("reordering", false)):
		_finish_reorder_feedback()
		return
	var touch: Dictionary = _tracked_touches[_active_touch]
	var screen_position: Vector2 = touch.get("position", Vector2.ZERO)
	_update_preview_position(screen_position)
	_update_delete_zone_hover(screen_position)
	_update_managed_scroll(screen_position, delta)


func _track_touch(event: InputEventScreenTouch) -> void:
	if not is_instance_valid(palette_grid) or not palette_grid.is_visible_in_tree():
		_tracked_touches.clear()
		_finish_reorder_feedback()
		return
	if event.canceled:
		_tracked_touches.erase(event.index)
		if event.index == _active_touch:
			_finish_reorder_feedback()
		return
	if event.pressed:
		var palette_index := palette_grid._ios_palette_index_at(event.position)
		if palette_index < 0 or not palette_grid._ios_palette_index_has_color(palette_index):
			return
		var initial_scroll := (
			float(scroll_container.scroll_vertical) if is_instance_valid(scroll_container) else 0.0
		)
		_tracked_touches[event.index] = {
			"position": event.position,
			"start_scroll": initial_scroll,
		}
		return
	_tracked_touches.erase(event.index)
	if event.index == _active_touch:
		_finish_reorder_feedback()


func _track_drag(event: InputEventScreenDrag) -> void:
	if not is_instance_valid(palette_grid) or not palette_grid.is_visible_in_tree():
		_tracked_touches.clear()
		_finish_reorder_feedback()
		return
	if not _tracked_touches.has(event.index):
		return
	var touch: Dictionary = _tracked_touches[event.index]
	touch["position"] = event.position
	_tracked_touches[event.index] = touch


func _try_begin_reorder_feedback() -> void:
	for touch_index in _tracked_touches:
		if not palette_grid._ios_touch_candidates.has(touch_index):
			continue
		var candidate: Dictionary = palette_grid._ios_touch_candidates[touch_index]
		if not bool(candidate.get("reordering", false)):
			continue
		_active_touch = int(touch_index)
		var touch: Dictionary = _tracked_touches[_active_touch]
		var fallback_scroll := (
			float(scroll_container.scroll_vertical) if is_instance_valid(scroll_container) else 0.0
		)
		_managed_scroll = float(touch.get("start_scroll", fallback_scroll))
		_create_preview(int(candidate.get("palette_index", -1)))
		_update_preview_position(touch.get("position", Vector2.ZERO))
		return


func _create_preview(palette_index: int) -> void:
	_clear_preview()
	var grid_index := palette_grid.convert_palette_index_to_grid_index(palette_index)
	if grid_index < 0 or grid_index >= palette_grid.swatches.size():
		return
	var source := palette_grid.swatches[grid_index]
	if not is_instance_valid(source) or source.empty:
		return
	_source_swatch = source
	_source_swatch.show_dragging_outline = true
	var preview := PaletteSwatch.new()
	preview.color_index = source.color_index
	preview.set_swatch_size(source.size)
	preview.set_swatch_color(source.color)
	preview.empty = false
	preview.show_left_highlight = false
	preview.show_right_highlight = false
	preview.show_dragging_outline = false
	preview.mouse_filter = Control.MOUSE_FILTER_IGNORE
	preview.modulate = Color(1.0, 1.0, 1.0, PREVIEW_OPACITY)
	preview.z_index = 4096
	get_tree().root.add_child(preview)
	_preview = preview
	_show_delete_zone()


func _update_preview_position(screen_position: Vector2) -> void:
	if not is_instance_valid(_preview):
		return
	_preview.global_position = screen_position - _preview.size * 0.5


static func compute_inner_edge_scroll_velocity(
	point_y: float, visible_rect: Rect2, zone_px := INNER_SCROLL_ZONE_PX
) -> float:
	if (
		visible_rect.size.y <= 0.0
		or point_y < visible_rect.position.y
		or point_y > visible_rect.end.y
	):
		return 0.0
	var zone := minf(zone_px, visible_rect.size.y * 0.25)
	if zone <= 0.0:
		return 0.0
	if point_y < visible_rect.position.y + zone:
		var strength := clampf((visible_rect.position.y + zone - point_y) / zone, 0.0, 1.0)
		return -lerpf(AUTO_SCROLL_MIN_SPEED, AUTO_SCROLL_MAX_SPEED, strength)
	if point_y > visible_rect.end.y - zone:
		var strength := clampf((point_y - (visible_rect.end.y - zone)) / zone, 0.0, 1.0)
		return lerpf(AUTO_SCROLL_MIN_SPEED, AUTO_SCROLL_MAX_SPEED, strength)
	return 0.0


static func compute_delete_zone_rect(palette_rect: Rect2, viewport_size: Vector2) -> Rect2:
	var max_w := maxf(140.0, viewport_size.x - 16.0)
	var zone_width := minf(maxf(140.0, palette_rect.size.x), max_w)
	var zone_size := Vector2(zone_width, DELETE_ZONE_HEIGHT_PX)
	var x := clampf(palette_rect.position.x, 8.0, maxf(8.0, viewport_size.x - zone_size.x - 8.0))
	var y := palette_rect.end.y + DELETE_ZONE_GAP_PX
	if y + zone_size.y > viewport_size.y - 8.0:
		y = palette_rect.position.y - zone_size.y - DELETE_ZONE_GAP_PX
	y = clampf(y, 8.0, maxf(8.0, viewport_size.y - zone_size.y - 8.0))
	return Rect2(Vector2(x, y), zone_size)


func is_point_in_delete_zone(screen_position: Vector2) -> bool:
	return (
		is_instance_valid(_delete_zone)
		and _delete_zone.visible
		and _delete_zone.get_global_rect().has_point(screen_position)
	)


func _build_delete_zone_style(hovered: bool) -> StyleBoxFlat:
	var style := StyleBoxFlat.new()
	style.bg_color = (Color(0.82, 0.16, 0.18, 0.98) if hovered else Color(0.55, 0.12, 0.14, 0.92))
	style.border_color = (Color(1.0, 0.55, 0.55, 1.0) if hovered else Color(0.95, 0.35, 0.35, 1.0))
	style.set_border_width_all(2)
	style.set_corner_radius_all(6)
	return style


func _show_delete_zone() -> void:
	_hide_delete_zone()
	var anchor_control: Control = (
		scroll_container if is_instance_valid(scroll_container) else palette_grid
	)
	if not is_instance_valid(anchor_control) or get_tree() == null:
		return
	var viewport_size := anchor_control.get_viewport().get_visible_rect().size
	var target_rect := compute_delete_zone_rect(anchor_control.get_global_rect(), viewport_size)
	_delete_zone = PanelContainer.new()
	_delete_zone.name = &"PaletteDeleteDropZone"
	_delete_zone.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_delete_zone.z_index = 4095
	_delete_zone.position = target_rect.position
	_delete_zone.size = target_rect.size
	_delete_zone.custom_minimum_size = target_rect.size
	_delete_zone.add_theme_stylebox_override(&"panel", _build_delete_zone_style(false))
	_delete_zone_label = Label.new()
	_delete_zone_label.text = tr("Drop here to delete")
	_delete_zone_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_delete_zone_label.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	_delete_zone_label.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_delete_zone_label.add_theme_color_override(&"font_color", Color.WHITE)
	_delete_zone.add_child(_delete_zone_label)
	_delete_zone_hovered = false
	get_tree().root.add_child(_delete_zone)


func _update_delete_zone_hover(screen_position: Vector2) -> void:
	var hovered := is_point_in_delete_zone(screen_position)
	if hovered == _delete_zone_hovered:
		return
	_delete_zone_hovered = hovered
	if is_instance_valid(_delete_zone):
		_delete_zone.add_theme_stylebox_override(&"panel", _build_delete_zone_style(hovered))
	if is_instance_valid(_delete_zone_label):
		_delete_zone_label.text = (
			tr("Release to delete") if hovered else tr("Drop here to delete")
		)
	if is_instance_valid(_preview):
		_preview.modulate = (
			Color(1.0, 0.65, 0.65, PREVIEW_OPACITY)
			if hovered
			else Color(1.0, 1.0, 1.0, PREVIEW_OPACITY)
		)


func _hide_delete_zone() -> void:
	_delete_zone_hovered = false
	_delete_zone_label = null
	if is_instance_valid(_delete_zone):
		_delete_zone.hide()
		_delete_zone.queue_free()
	_delete_zone = null


func _update_managed_scroll(screen_position: Vector2, delta: float) -> void:
	if not is_instance_valid(scroll_container):
		return
	var visible_rect := scroll_container.get_global_rect()
	var velocity := 0.0
	if visible_rect.has_point(screen_position):
		velocity = compute_inner_edge_scroll_velocity(screen_position.y, visible_rect)
	if is_zero_approx(velocity):
		# Reorder owns the gesture now. Hold the Palette still in the center or outside
		# the ScrollContainer (e.g. over the delete drop zone), scrolling only in inner edge zones.
		scroll_container.scroll_vertical = int(round(_managed_scroll))
		return
	_managed_scroll += velocity * delta
	var scroll_bar := scroll_container.get_v_scroll_bar()
	var max_scroll := maxf(0.0, scroll_bar.max_value - scroll_bar.page)
	_managed_scroll = clampf(_managed_scroll, 0.0, max_scroll)
	scroll_container.scroll_vertical = int(round(_managed_scroll))


func _finish_reorder_feedback() -> void:
	_active_touch = -1
	_clear_preview()


func _clear_preview() -> void:
	_hide_delete_zone()
	if is_instance_valid(_source_swatch):
		_source_swatch.show_dragging_outline = false
	_source_swatch = null
	if is_instance_valid(_preview):
		_preview.hide()
		_preview.queue_free()
	_preview = null
