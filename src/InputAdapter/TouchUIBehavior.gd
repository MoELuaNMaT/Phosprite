class_name TouchUIBehavior
extends Node

## Central iPad GUI policy for touch-first interaction.
##
## Godot can append a Shortcut to a BaseButton tooltip even when tooltip_text
## is empty. Disable shortcut hints throughout the UI on every platform, while
## retaining descriptive desktop tooltips. On iOS, also prevent touch-to-mouse
## emulation from leaking sticky hover tooltips or button focus rings. A genuine
## mouse/trackpad restores descriptive hover semantics after touch has settled.

const TOOLTIP_META := &"phosprite_touch_original_tooltip"
const TOUCH_BIND_META := &"phosprite_touch_ui_bound"
const TOUCH_POINTER_GRACE_MSEC := 500
const LONG_PRESS_HINT_SECONDS := 0.45
const LONG_PRESS_HINT_SLOP_PX := 14.0
const HINT_CANVAS_LAYER := 110

var enabled := false
var _tree: SceneTree
var _ui_root: Node
var _touch_ui_mode := false
var _active_touches: Dictionary = {}
var _last_touch_event_msec := -1
var _bind_visit_count := 0
var _hint_generation := 0
var _hint_touch_id := -1
var _hint_origin := Vector2.ZERO
var _hint_layer: CanvasLayer
var _hint_panel: PanelContainer
var _hint_label: Label


func setup(scene_tree: SceneTree, ui_root: Node, force_enabled := false) -> bool:
	if scene_tree == null or ui_root == null or _tree != null:
		return false
	_tree = scene_tree
	_ui_root = ui_root
	enabled = force_enabled or OS.get_name() == "iOS"
	# Even desktop builds should not automatically append shortcut strings
	# to hover tooltips. The keyboard shortcuts themselves remain active.
	if not _tree.node_added.is_connected(_on_node_added):
		_tree.node_added.connect(_on_node_added)
	_bind_subtree(_ui_root)
	return true


func is_touch_ui_mode() -> bool:
	return _touch_ui_mode


func _exit_tree() -> void:
	if _tree != null and _tree.node_added.is_connected(_on_node_added):
		_tree.node_added.disconnect(_on_node_added)
	_tree = null
	_ui_root = null


static func is_touch_canceled(touch: InputEventScreenTouch) -> bool:
	return touch.canceled or (not touch.pressed and touch.position == Vector2(-1, -1))


func _input(event: InputEvent) -> void:
	if not enabled:
		return
	if event is InputEventScreenTouch:
		var touch := event as InputEventScreenTouch
		var touch_canceled := is_touch_canceled(touch)
		_last_touch_event_msec = Time.get_ticks_msec()
		if touch.pressed and not touch_canceled:
			_active_touches[touch.index] = true
		elif not touch.pressed and touch.position == Vector2(-1, -1):
			_active_touches.clear()
		else:
			_active_touches.erase(touch.index)
		_enter_touch_ui_mode()
		if touch.pressed and not touch_canceled and _active_touches.size() == 1:
			_arm_long_press_hint(touch.index, touch.position)
		else:
			_cancel_long_press_hint()
		call_deferred(&"_suppress_hovered_tooltip")
		if not touch.pressed or touch_canceled:
			call_deferred(&"_release_touch_button_focus")
		return
	if event is InputEventScreenDrag:
		var drag := event as InputEventScreenDrag
		_last_touch_event_msec = Time.get_ticks_msec()
		if (
			drag.index == _hint_touch_id
			and drag.position.distance_to(_hint_origin) > LONG_PRESS_HINT_SLOP_PX
		):
			_cancel_long_press_hint()
		return
	if event is InputEventMouseMotion or event is InputEventMouseButton:
		if should_restore_pointer_mode(
			event.device,
			not _active_touches.is_empty(),
			Time.get_ticks_msec(),
			_last_touch_event_msec
		):
			_restore_pointer_ui_mode()


## Some platforms report a touch-generated mouse event as device 0 rather
## than DEVICE_ID_EMULATION. Treat nearby mouse events as ambiguous until
## the final touch is released and a short grace period has elapsed.
static func should_restore_pointer_mode(
	device_id: int, has_active_touch: bool, now_msec: int, last_touch_msec: int
) -> bool:
	if device_id == InputEvent.DEVICE_ID_EMULATION or has_active_touch:
		return false
	return last_touch_msec < 0 or now_msec - last_touch_msec > TOUCH_POINTER_GRACE_MSEC


func _enter_touch_ui_mode() -> void:
	if _touch_ui_mode:
		return
	_touch_ui_mode = true
	_suppress_subtree_tooltips(_ui_root)


func _restore_pointer_ui_mode() -> void:
	if not _touch_ui_mode:
		return
	_touch_ui_mode = false
	_restore_subtree_tooltips(_ui_root)


func get_bind_visit_count() -> int:
	return _bind_visit_count


func _on_node_added(node: Node) -> void:
	if not _is_in_ui_scope(node):
		return
	var control := node as Control
	if control != null:
		_bind_control(control)


func _bind_subtree(node: Node) -> void:
	if node == null:
		return
	var control := node as Control
	if control != null:
		_bind_control(control)
	for child in node.get_children():
		_bind_subtree(child)


func _bind_control(control: Control) -> void:
	_bind_visit_count += 1
	# BaseButton creates an additional tooltip for its Shortcut automatically.
	# This is distinct from Control.tooltip_text and must be disabled separately.
	if control is BaseButton:
		(control as BaseButton).shortcut_in_tooltip = false
	if not enabled:
		return
	if not control.has_meta(TOUCH_BIND_META):
		control.set_meta(TOUCH_BIND_META, true)
		control.mouse_entered.connect(_on_control_mouse_entered.bind(control))
	if _touch_ui_mode:
		_suppress_control_tooltip(control)


func _on_control_mouse_entered(control: Control) -> void:
	if enabled and _touch_ui_mode and is_instance_valid(control):
		_suppress_control_tooltip(control)


func _suppress_subtree_tooltips(node: Node) -> void:
	if node == null:
		return
	var control := node as Control
	if control != null:
		_suppress_control_tooltip(control)
	for child in node.get_children():
		_suppress_subtree_tooltips(child)


func _restore_subtree_tooltips(node: Node) -> void:
	if node == null:
		return
	var control := node as Control
	if control != null and control.has_meta(TOOLTIP_META):
		control.tooltip_text = str(control.get_meta(TOOLTIP_META, ""))
	for child in node.get_children():
		_restore_subtree_tooltips(child)


func _suppress_control_tooltip(control: Control) -> void:
	if not is_instance_valid(control) or control.tooltip_text.is_empty():
		return
	control.set_meta(TOOLTIP_META, control.tooltip_text)
	control.tooltip_text = ""


func _suppress_hovered_tooltip() -> void:
	if not enabled or not _touch_ui_mode:
		return
	var viewport := get_viewport()
	if viewport == null:
		return
	var hovered := viewport.gui_get_hovered_control()
	while is_instance_valid(hovered):
		_suppress_control_tooltip(hovered)
		hovered = hovered.get_parent_control()


func _release_touch_button_focus() -> void:
	if not enabled or not _touch_ui_mode:
		return
	var viewport := get_viewport()
	if viewport == null:
		return
	var focus_owner := viewport.gui_get_focus_owner()
	if focus_owner is BaseButton:
		(focus_owner as BaseButton).release_focus()


func _is_in_ui_scope(node: Node) -> bool:
	if node == null or not is_instance_valid(_ui_root):
		return false
	return node == _ui_root or _ui_root.is_ancestor_of(node)


static func get_touch_hint_for_control(control: Control) -> String:
	var cursor: Control = control
	while is_instance_valid(cursor):
		if cursor.has_meta(TOOLTIP_META):
			var preserved := str(cursor.get_meta(TOOLTIP_META, "")).strip_edges()
			if not preserved.is_empty():
				return preserved
		var live_tip := cursor.tooltip_text.strip_edges()
		if not live_tip.is_empty():
			return live_tip
		cursor = cursor.get_parent_control()
	return ""


func _arm_long_press_hint(touch_id: int, screen_pos: Vector2) -> void:
	_cancel_long_press_hint()
	var target := _find_hint_target_at(_ui_root, screen_pos)
	if not is_instance_valid(target):
		return
	var hint_text := get_touch_hint_for_control(target)
	if hint_text.is_empty():
		return
	_hint_touch_id = touch_id
	_hint_origin = screen_pos
	_hint_generation += 1
	var generation := _hint_generation
	if _tree == null:
		return
	var timer := _tree.create_timer(LONG_PRESS_HINT_SECONDS)
	timer.timeout.connect(_on_long_press_hint_timeout.bind(touch_id, generation, hint_text))


func _on_long_press_hint_timeout(touch_id: int, generation: int, hint_text: String) -> void:
	if generation != _hint_generation or _hint_touch_id != touch_id:
		return
	if not _active_touches.has(touch_id):
		return
	_show_touch_hint_pill(hint_text, _hint_origin)


func _cancel_long_press_hint() -> void:
	_hint_touch_id = -1
	_hint_generation += 1
	if is_instance_valid(_hint_layer):
		_hint_layer.visible = false


func _find_hint_target_at(root: Node, screen_pos: Vector2) -> Control:
	if not is_instance_valid(root):
		return null
	if root is SubViewport:
		return null
	if root is Control:
		var ctrl := root as Control
		if not ctrl.visible:
			return null
		if ctrl.get_global_rect().has_point(screen_pos):
			var children := ctrl.get_children()
			for idx in range(children.size() - 1, -1, -1):
				var deeper := _find_hint_target_at(children[idx], screen_pos)
				if is_instance_valid(deeper):
					return deeper
			if not get_touch_hint_for_control(ctrl).is_empty():
				return ctrl
		return null
	var root_children := root.get_children()
	for idx in range(root_children.size() - 1, -1, -1):
		var found := _find_hint_target_at(root_children[idx], screen_pos)
		if is_instance_valid(found):
			return found
	return null


func _show_touch_hint_pill(text: String, anchor_pos: Vector2) -> void:
	var viewport := get_viewport()
	if not is_instance_valid(viewport):
		return
	if not is_instance_valid(_hint_layer):
		_hint_layer = CanvasLayer.new()
		_hint_layer.name = &"TouchLongPressHintLayer"
		_hint_layer.layer = HINT_CANVAS_LAYER
		_hint_layer.visible = false
		add_child(_hint_layer)
		_hint_panel = PanelContainer.new()
		_hint_panel.mouse_filter = Control.MOUSE_FILTER_IGNORE
		var style := StyleBoxFlat.new()
		style.bg_color = Color(0.10, 0.11, 0.15, 0.94)
		style.border_color = Color(0.55, 0.78, 1.0, 0.85)
		style.set_border_width_all(1)
		style.set_corner_radius_all(8)
		style.content_margin_left = 10.0
		style.content_margin_right = 10.0
		style.content_margin_top = 6.0
		style.content_margin_bottom = 6.0
		_hint_panel.add_theme_stylebox_override(&"panel", style)
		_hint_layer.add_child(_hint_panel)
		_hint_label = Label.new()
		_hint_label.mouse_filter = Control.MOUSE_FILTER_IGNORE
		_hint_label.add_theme_font_size_override(&"font_size", 12)
		_hint_label.add_theme_color_override(&"font_color", Color.WHITE)
		_hint_panel.add_child(_hint_label)
	_hint_label.text = text
	_hint_panel.size = Vector2.ZERO
	var vp_size := viewport.get_visible_rect().size
	var pill_size := _hint_panel.get_combined_minimum_size()
	var x := clampf(anchor_pos.x - pill_size.x * 0.5, 8.0, maxf(8.0, vp_size.x - pill_size.x - 8.0))
	var y := anchor_pos.y - pill_size.y - 32.0
	if y < 8.0:
		y = minf(anchor_pos.y + 32.0, maxf(8.0, vp_size.y - pill_size.y - 8.0))
	_hint_panel.position = Vector2(x, y)
	_hint_layer.visible = true
