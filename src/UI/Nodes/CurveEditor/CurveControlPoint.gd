# Code taken and modified from Material Maker, licensed under MIT
# gdlint: ignore=max-line-length
# https://github.com/RodZill4/material-maker/blob/master/material_maker/widgets/curve_edit/control_point.gd
class_name CurveEditControlPoint
extends Control

signal moved(index: int)
signal removed(index: int)
signal selected_changed(index: int)

const HIT_SIZE := Vector2(24, 24)
const OFFSET := Vector2(12, 12)
const SLOPE_CENTER := Vector2(3, 3)
const DRAG_OUTSIDE_DELETE_MARGIN_PX := 28.0

var moving := false
var selected := false:
	set(value):
		if selected == value:
			return
		selected = value
		queue_redraw()
var can_delete := false

var min_x: float
var max_x: float
var min_y: float
var max_y: float
var left_slope: CurveEditTangentPoint
var right_slope: CurveEditTangentPoint
var _drag_will_delete := false
var _raw_drag_center := Vector2.ZERO

@onready var parent := get_parent() as Control
@onready var grandparent := parent.get_parent() as CurveEdit


func _ready() -> void:
	gui_input.connect(_on_gui_input)
	custom_minimum_size = HIT_SIZE
	size = HIT_SIZE
	left_slope = CurveEditTangentPoint.new()
	right_slope = CurveEditTangentPoint.new()
	add_child(left_slope)
	add_child(right_slope)


func _draw() -> void:
	var color := Color.GRAY
	var current_scene := get_tree().current_scene
	if current_scene is Control:
		var current_theme := (current_scene as Control).theme
		color = current_theme.get_color("font_color", "Label")
	for c: CurveEditTangentPoint in get_children():
		if c.visible:
			draw_line(OFFSET, c.position + SLOPE_CENTER, color)
	var point_color := Color(0.95, 0.25, 0.25, 1.0) if _drag_will_delete else color
	var box := Rect2(OFFSET - Vector2(5.0, 5.0), Vector2(10.0, 10.0))
	draw_rect(box, point_color)
	if selected or _drag_will_delete:
		var ring_color := (
			Color(1.0, 0.55, 0.55, 1.0) if _drag_will_delete else Color(0.32, 0.72, 1.0, 1.0)
		)
		draw_rect(
			Rect2(box.position - Vector2(2.0, 2.0), box.size + Vector2(4.0, 4.0)),
			ring_color,
			false,
			1.5
		)


func initialize(curve: Curve, index: int) -> void:
	if not is_instance_valid(parent):
		await ready
	position = grandparent.transform_point(curve.get_point_position(index)) - OFFSET
	var left_tangent := curve.get_point_left_tangent(index)
	var right_tangent := curve.get_point_right_tangent(index)
	if left_tangent != INF:
		left_slope.position = (
			OFFSET
			- SLOPE_CENTER
			+ left_slope.distance * (parent.size * Vector2(1.0, -left_tangent)).normalized()
		)
	if right_tangent != INF:
		right_slope.position = (
			OFFSET
			- SLOPE_CENTER
			+ right_slope.distance * (parent.size * Vector2(1.0, -right_tangent)).normalized()
		)


func set_control_point_visibility(left: bool, new_visible: bool) -> void:
	if not is_instance_valid(left_slope):
		await ready
	if left:
		left_slope.visible = new_visible
	else:
		right_slope.visible = new_visible


func set_constraint(new_min_x: float, new_max_x: float, new_min_y: float, new_max_y: float) -> void:
	min_x = new_min_x
	max_x = new_max_x
	min_y = new_min_y
	max_y = new_max_y


static func is_dragged_outside_delete_bounds(
	center_pos: Vector2, editor_size: Vector2, margin_px := DRAG_OUTSIDE_DELETE_MARGIN_PX
) -> bool:
	return (
		center_pos.x < -margin_px
		or center_pos.x > editor_size.x + margin_px
		or center_pos.y < -margin_px
		or center_pos.y > editor_size.y + margin_px
	)


func _on_gui_input(event: InputEvent) -> void:
	if event is InputEventMouseButton:
		if event.button_index == MOUSE_BUTTON_LEFT:
			if event.pressed:
				moving = true
				_drag_will_delete = false
				_raw_drag_center = position + OFFSET
				selected_changed.emit(get_index())
			else:
				var should_delete := can_delete and _drag_will_delete
				moving = false
				_drag_will_delete = false
				if should_delete:
					removed.emit(get_index())
				else:
					grandparent.update_controls()
		elif event.button_index == MOUSE_BUTTON_RIGHT and event.pressed:
			removed.emit(get_index())
	elif moving and event is InputEventMouseMotion:
		_raw_drag_center += event.relative
		if can_delete and is_instance_valid(parent):
			_drag_will_delete = is_dragged_outside_delete_bounds(_raw_drag_center, parent.size)
			queue_redraw()
		if _drag_will_delete:
			return
		position += event.relative
		if position.x < min_x:
			position.x = min_x
		elif position.x > max_x:
			position.x = max_x
		if position.y < min_y:
			position.y = min_y
		elif position.y > max_y:
			position.y = max_y
		moved.emit(get_index())


func update_tangents() -> void:
	queue_redraw()
	moved.emit(get_index())
