class_name TouchGuideRouter
extends RefCounted

const MIN_ZOOM := 0.0001
const LINE_TOUCH_THICKNESS_PX := 16.0

static var _active_guide: Guide = null


static func clear_active() -> void:
	if is_instance_valid(_active_guide):
		_active_guide.has_focus = false
		_active_guide.queue_redraw()
	_active_guide = null
	if is_instance_valid(Global):
		Global.can_draw = true


static func handle_event(_canvas, viewport_position: Vector2, event: InputEvent) -> bool:
	if event is not InputEventMouseButton and event is not InputEventMouseMotion:
		return false
	var project: Project = Global.current_project
	if not is_instance_valid(project) or project.guides.is_empty():
		_active_guide = null
		return false
	var zoom_x: float = (
		maxf(absf(Global.camera.zoom.x), MIN_ZOOM) if is_instance_valid(Global.camera) else 1.0
	)

	if event is InputEventMouseButton:
		var mb := event as InputEventMouseButton
		if mb.button_index != MOUSE_BUTTON_LEFT:
			return false
		if mb.pressed:
			var picked := _pick_guide(project, viewport_position, zoom_x)
			if not is_instance_valid(picked):
				return false
			_active_guide = picked
			picked.begin_touch_drag()
			return true
		if is_instance_valid(_active_guide):
			var released_guide := _active_guide
			_active_guide = null
			var rel_local := (
				released_guide.get_global_transform_with_canvas().affine_inverse()
				* viewport_position
			)
			released_guide.update_touch_drag(rel_local)
			released_guide.end_touch_drag()
			return true
		return false

	if is_instance_valid(_active_guide):
		if not _active_guide.visible:
			clear_active()
			return false
		var local_pos := (
			_active_guide.get_global_transform_with_canvas().affine_inverse() * viewport_position
		)
		_active_guide.update_touch_drag(local_pos)
		return true
	return false


static func _pick_guide(project: Project, viewport_position: Vector2, zoom_x: float) -> Guide:
	var best_guide: Guide = null
	var best_dist_px := INF
	var project_rect := Rect2(Vector2.ZERO, Vector2(project.size))

	for g in project.guides:
		if not is_instance_valid(g) or not g.visible or g.points.size() < 2:
			continue
		var local_pos := g.get_global_transform_with_canvas().affine_inverse() * viewport_position
		var handle_dist_px := g.get_drag_handle_position().distance_to(local_pos) * zoom_x
		if handle_dist_px <= Guide.TOUCH_HANDLE_RADIUS_PX and handle_dist_px < best_dist_px:
			best_dist_px = handle_dist_px
			best_guide = g

	if is_instance_valid(best_guide):
		return best_guide

	var line_radius_local := LINE_TOUCH_THICKNESS_PX / zoom_x
	for g in project.guides:
		if not is_instance_valid(g) or not g.visible or g.points.size() < 2:
			continue
		var local_pos := g.get_global_transform_with_canvas().affine_inverse() * viewport_position
		var can_grab_line := not project_rect.has_point(local_pos) or Global.move_guides_on_canvas
		if can_grab_line and g.is_pos_over_line(local_pos, line_radius_local):
			return g
	return null
