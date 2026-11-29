class_name TouchModalGuard
extends RefCounted

## Unified occlusion guard for global `Node._input()` touch interceptors.
##
## Timeline and ColorPicker touch managers run inside `_input()`, before Godot's
## GUI control routing. Without checking active modal dialogs, Popups, top-level
## CanvasLayer overlays (e.g. ColorPicker's layer=100 numeric popup), or floating
## Workspace / UI3 panels, underlying controls intercept touches through overlays.

const HIGH_Z_OVERLAY_THRESHOLD := 100
const POPUP_GROUPS := [
	&"phosprite_color_options_popup",
	&"phosprite_ui3_palette_popup",
	&"phosprite_floating_overlay",
]


static func is_occluded_for_control(target: Control, screen_pos: Vector2) -> bool:
	if (
		not is_instance_valid(target)
		or not target.is_inside_tree()
		or not target.is_visible_in_tree()
	):
		return true
	var host_window := target.get_window()
	if not is_instance_valid(host_window):
		return true

	# 1. Embedded subwindows (AcceptDialog, ConfirmationDialog, PopupMenu, Popup, etc.)
	for subwin in host_window.get_embedded_subwindows():
		if not is_instance_valid(subwin) or not subwin.visible:
			continue
		if target == subwin or subwin.is_ancestor_of(target):
			continue
		if subwin.exclusive:
			return true
		var subwin_rect := Rect2(Vector2(subwin.position), Vector2(subwin.size))
		if subwin_rect.has_point(screen_pos):
			return true

	# Non-embedded exclusive child windows (when single_window_mode is disabled)
	for child in host_window.get_children():
		if child is Window:
			var win := child as Window
			if win.visible and win != target and not win.is_ancestor_of(target) and win.exclusive:
				return true

	# 2. Higher visible CanvasLayers in the same Window (e.g. layer=100 ColorOptionsLayer)
	var target_canvas_layer := _find_enclosing_canvas_layer(target)
	var target_layer_index := target_canvas_layer.layer if target_canvas_layer != null else 0
	if _has_occluding_canvas_layer(
		host_window, host_window, target, target_canvas_layer, target_layer_index, screen_pos
	):
		return true

	# 3. Registered popup/floating overlay groups (UI3 palette popup, color options popup, etc.)
	var tree := target.get_tree()
	if tree != null:
		for group_name: StringName in POPUP_GROUPS:
			for node in tree.get_nodes_in_group(group_name):
				var popup := node as Control
				if popup == null or not popup.is_visible_in_tree():
					continue
				if popup == target or popup.is_ancestor_of(target):
					continue
				var popup_cl := _find_enclosing_canvas_layer(popup)
				var popup_layer_idx := popup_cl.layer if popup_cl != null else 0
				if popup_layer_idx < target_layer_index:
					continue
				if _control_contains_screen_point(popup, screen_pos):
					return true

	# 4. Floating / Peek Workspace modules and high-z overlay siblings above target
	if _is_occluded_by_floating_or_overlay_panels(
		target, host_window, target_canvas_layer, screen_pos
	):
		return true

	return false


static func _find_enclosing_canvas_layer(node: Node) -> CanvasLayer:
	var cur := node.get_parent() if is_instance_valid(node) else null
	while cur != null and not (cur is Viewport):
		if cur is CanvasLayer:
			return cur as CanvasLayer
		cur = cur.get_parent()
	return null


static func _has_occluding_canvas_layer(
	node: Node,
	host_window: Window,
	target: Control,
	target_canvas_layer: CanvasLayer,
	target_layer_index: int,
	screen_pos: Vector2,
) -> bool:
	if not is_instance_valid(node):
		return false
	for child in node.get_children():
		if child is Viewport and child != host_window:
			continue
		if child is CanvasLayer:
			var canvas_layer := child as CanvasLayer
			if (
				canvas_layer.visible
				and canvas_layer != target_canvas_layer
				and canvas_layer.layer > target_layer_index
				and not canvas_layer.is_ancestor_of(target)
			):
				if _subtree_has_interactive_control_at(canvas_layer, screen_pos, target):
					return true
		if _has_occluding_canvas_layer(
			child, host_window, target, target_canvas_layer, target_layer_index, screen_pos
		):
			return true
	return false


static func _is_occluded_by_floating_or_overlay_panels(
	target: Control,
	host_window: Window,
	target_canvas_layer: CanvasLayer,
	screen_pos: Vector2,
) -> bool:
	var target_eff_z := _effective_z_index(target)
	var branch: Node = target
	var ancestor: Node = target.get_parent()
	while ancestor != null:
		var peek_layer := ancestor.get_node_or_null(^"WorkspacePeekLayer") as Control
		if is_instance_valid(peek_layer) and peek_layer.visible:
			if _workspace_layer_occludes_target(peek_layer, target, screen_pos):
				return true
		var floating_layer := ancestor.get_node_or_null(^"WorkspaceFloatingLayer") as Control
		if is_instance_valid(floating_layer) and floating_layer.visible:
			var target_in_peek := (
				is_instance_valid(peek_layer) and peek_layer.is_ancestor_of(target)
			)
			if (
				not target_in_peek
				and _workspace_layer_occludes_target(floating_layer, target, screen_pos)
			):
				return true

		for sib in ancestor.get_children():
			if sib == branch or not (sib is Control):
				continue
			var sib_ctrl := sib as Control
			if not sib_ctrl.visible or sib_ctrl.is_ancestor_of(target):
				continue
			if sib_ctrl == peek_layer or sib_ctrl == floating_layer:
				continue
			var sib_z := _effective_z_index(sib_ctrl)
			var draws_above := sib_z > target_eff_z and sib_z >= HIGH_Z_OVERLAY_THRESHOLD
			if (
				not draws_above
				and sib_z == target_eff_z
				and sib_z >= HIGH_Z_OVERLAY_THRESHOLD
				and sib_ctrl.get_index() > branch.get_index()
			):
				draws_above = true
			if draws_above and _subtree_has_interactive_control_at(sib_ctrl, screen_pos, target):
				return true

		if ancestor == host_window or ancestor == target_canvas_layer:
			break
		branch = ancestor
		ancestor = ancestor.get_parent()
	return false


static func _workspace_layer_occludes_target(
	layer_root: Control, target: Control, screen_pos: Vector2
) -> bool:
	if layer_root == target:
		return false
	var target_module: Control = null
	if layer_root.is_ancestor_of(target):
		for child in layer_root.get_children():
			if child == target or child.is_ancestor_of(target):
				target_module = child as Control
				break
	for child in layer_root.get_children():
		var mod := child as Control
		if mod == null or not mod.visible or mod == target_module or mod.is_ancestor_of(target):
			continue
		if target_module != null:
			var mod_z := _effective_z_index(mod)
			var tgt_z := _effective_z_index(target_module)
			if mod_z < tgt_z or (mod_z == tgt_z and mod.get_index() <= target_module.get_index()):
				continue
		if _subtree_has_interactive_control_at(mod, screen_pos, target):
			return true
	return false


static func _subtree_has_interactive_control_at(
	root_node: Node, screen_pos: Vector2, target: Control
) -> bool:
	if root_node is Control:
		var ctrl := root_node as Control
		if not ctrl.visible or ctrl == target or ctrl.is_ancestor_of(target):
			return false
		var contains := _control_contains_screen_point(ctrl, screen_pos)
		if ctrl.mouse_filter != Control.MOUSE_FILTER_IGNORE and contains:
			return true
		if ctrl.clip_contents and not contains:
			return false
	for child in root_node.get_children():
		if child is Viewport or child is CanvasLayer:
			continue
		if _subtree_has_interactive_control_at(child, screen_pos, target):
			return true
	return false


static func _control_contains_screen_point(control: Control, screen_pos: Vector2) -> bool:
	if not is_instance_valid(control) or not control.is_visible_in_tree():
		return false
	if control.size.x <= 0.0 or control.size.y <= 0.0:
		return false
	var local_pos := control.get_global_transform_with_canvas().affine_inverse() * screen_pos
	return Rect2(Vector2.ZERO, control.size).has_point(local_pos)


static func _effective_z_index(item: CanvasItem) -> int:
	var total := 0
	var cur: Node = item
	while cur is CanvasItem:
		var ci := cur as CanvasItem
		total += ci.z_index
		if not ci.z_as_relative:
			break
		cur = ci.get_parent()
	return total
