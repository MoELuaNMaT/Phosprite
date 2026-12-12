extends VBoxContainer

enum FamilyTapAction { SELECT, OPEN, CLOSE }

const Stage4 := preload("res://src/UI/DesignSystem/PhospriteStage4Chrome.gd")
const PhospriteTokens := preload("res://src/UI/DesignSystem/PhospriteTokens.gd")
const PhospriteQIcons := preload("res://src/UI/DesignSystem/PhospriteQIcons.gd")
const TouchModalGuardScript := preload("res://src/InputAdapter/TouchModalGuard.gd")
const LEGACY_TOOL_ICON_META := &"phosprite_legacy_tool_icon"
const LEGACY_TOOL_FILTER_META := &"phosprite_legacy_tool_filter"
const LEGACY_TOOL_MOD_META := &"phosprite_legacy_tool_mod"
const Q_ACTIVE_META := &"phosprite_q_icon_active"
const TOUCH_TAP_SLOP_PX := 12.0
const TOUCH_FILTER_META := &"phosprite_touch_mouse_filter"
const IOS_SELECTION_RECENT_SECTION := "preferences"
const IOS_SELECTION_RECENT_KEY := "ios_recent_selection_tool"
const IOS_SELECTION_DEFAULT := &"RectSelect"
const IOS_SELECTION_INSTALL_MAX_RETRIES := 8
const IOS_SELECTION_TOOLS := [
	&"ColorSelect",
	&"EllipseSelect",
	&"Lasso",
	&"MagicWand",
	&"PaintSelect",
	&"PolygonSelect",
	&"RectSelect",
]
const IOS_SHAPE_RECENT_SECTION := "preferences"
const IOS_SHAPE_RECENT_KEY := "ios_recent_shape_tool"
const IOS_SHAPE_DEFAULT := &"LineTool"
const IOS_SHAPE_INSTALL_MAX_RETRIES := 8
const IOS_SHAPE_TOOLS := [
	&"LineTool",
	&"CurveTool",
	&"RectangleTool",
	&"EllipseTool",
	&"IsometricBoxTool",
]
const IOS_TOOLBAR_REMOVED_TOOLS := [&"Text", &"Zoom", &"Pan", &"Shading"]
const IOS_TOOLBAR_REMOVAL_INSTALL_MAX_RETRIES := 8
const FAMILY_DISCLOSURE_INDICATOR_NAME := &"FamilyDisclosureIndicator"
const FAMILY_DISCLOSURE_INDICATOR_SIZE := 12.0
const FAMILY_DISCLOSURE_INDICATOR_MARGIN := 1.0
const FAMILY_LONG_PRESS_SECONDS := 0.35

var pen_inverted := false
## Direct-touch taps are resolved here instead of depending on touch-to-mouse emulation.
var _touch_tool_candidates: Dictionary = {}
var _touch_ui_mode := false
var _ios_selection_family_button: BaseButton
var _ios_selection_hidden_buttons: Node
var _ios_selection_menu: PopupMenu
var _ios_selection_recent_tool := IOS_SELECTION_DEFAULT
var _ios_selection_touch_generation := 0
var _ios_selection_install_retry_count := 0
var _ios_shape_family_button: BaseButton
var _ios_shape_hidden_buttons: Node
var _ios_shape_menu: PopupMenu
var _ios_shape_recent_tool := IOS_SHAPE_DEFAULT
var _ios_shape_install_retry_count := 0
var _ios_toolbar_removed_buttons: Node
var _ios_toolbar_removal_install_retry_count := 0


static func is_ios_selection_tool(tool_name: StringName) -> bool:
	return tool_name in IOS_SELECTION_TOOLS


static func normalize_ios_recent_selection_tool(value: Variant) -> StringName:
	var tool_name := StringName(str(value))
	return tool_name if is_ios_selection_tool(tool_name) else IOS_SELECTION_DEFAULT


static func is_ios_shape_tool(tool_name: StringName) -> bool:
	return tool_name in IOS_SHAPE_TOOLS


static func normalize_ios_recent_shape_tool(value: Variant) -> StringName:
	var tool_name := StringName(str(value))
	return tool_name if is_ios_shape_tool(tool_name) else IOS_SHAPE_DEFAULT


static func is_ios_toolbar_removed_tool(tool_name: StringName) -> bool:
	return tool_name in IOS_TOOLBAR_REMOVED_TOOLS


func _ready() -> void:
	Themes.theme_switched.connect(_refresh_stage4_tool_buttons)
	Global.pixel_ui_unit_changed.connect(_refresh_stage4_tool_buttons)
	Global.pixelorama_opened.connect(_refresh_stage4_tool_buttons)
	_refresh_stage4_tool_buttons.call_deferred()
	if OS.get_name() == "iOS":
		# Installation is transactional: until all seven runtime buttons exist, D1's normal
		# toolbar remains untouched. Once installed, the six child buttons are moved out of
		# the generic toolbar container so later availability refreshes cannot expose them.
		if not Global.pixelorama_opened.is_connected(_on_ios_pixelorama_opened):
			Global.pixelorama_opened.connect(_on_ios_pixelorama_opened)
		call_deferred("_install_ios_selection_family")
		call_deferred("_install_ios_shape_family")
		call_deferred("_install_ios_toolbar_removals")


func _refresh_stage4_tool_buttons() -> void:
	if not is_node_ready():
		return
	var mode := Stage4.active_mode()
	_refresh_ios_family_menu_icons()
	for child in get_children():
		if child is Button:
			var button := child as Button
			Stage4.style_button(button, mode)
			var icon_rect := button.get_node_or_null(^"ToolIcon") as TextureRect
			if icon_rect == null:
				continue
			if mode != PhospriteTokens.LEGACY:
				if not icon_rect.has_meta(LEGACY_TOOL_ICON_META):
					icon_rect.set_meta(LEGACY_TOOL_ICON_META, icon_rect.texture)
					icon_rect.set_meta(LEGACY_TOOL_FILTER_META, icon_rect.texture_filter)
					icon_rect.set_meta(LEGACY_TOOL_MOD_META, icon_rect.modulate)
					icon_rect.set_meta(&"phosprite_legacy_tool_exp", icon_rect.expand_mode)
					icon_rect.set_meta(&"phosprite_legacy_tool_str", icon_rect.stretch_mode)
				var q_tex := PhospriteQIcons.tool_icon_1x(StringName(button.name))
				if q_tex != null:
					icon_rect.set_meta(Q_ACTIVE_META, true)
					icon_rect.texture = q_tex
					icon_rect.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
					icon_rect.stretch_mode = TextureRect.STRETCH_KEEP_CENTERED
					icon_rect.modulate = Stage4.icon_tint_for_button(mode, button)
					icon_rect.texture_filter = CanvasItem.TEXTURE_FILTER_NEAREST
			elif icon_rect.has_meta(LEGACY_TOOL_ICON_META):
				icon_rect.texture = icon_rect.get_meta(LEGACY_TOOL_ICON_META) as Texture2D
				icon_rect.texture_filter = int(icon_rect.get_meta(LEGACY_TOOL_FILTER_META))
				icon_rect.modulate = icon_rect.get_meta(LEGACY_TOOL_MOD_META) as Color
				icon_rect.expand_mode = int(icon_rect.get_meta(&"phosprite_legacy_tool_exp"))
				icon_rect.stretch_mode = int(icon_rect.get_meta(&"phosprite_legacy_tool_str"))
				icon_rect.remove_meta(LEGACY_TOOL_ICON_META)
				icon_rect.remove_meta(LEGACY_TOOL_FILTER_META)
				icon_rect.remove_meta(LEGACY_TOOL_MOD_META)
				icon_rect.remove_meta(&"phosprite_legacy_tool_exp")
				icon_rect.remove_meta(&"phosprite_legacy_tool_str")
				icon_rect.remove_meta(Q_ACTIVE_META)
	Tools.update_tool_buttons()
	if OS.get_name() == "iOS":
		_sync_ios_selection_family_visual()
		_sync_ios_shape_family_visual()


func _input(event: InputEvent) -> void:
	if OS.get_name() == "iOS":
		if event is InputEventScreenTouch:
			if _handle_tool_touch(event as InputEventScreenTouch):
				get_viewport().set_input_as_handled()
			return
		if event is InputEventScreenDrag:
			if _handle_tool_drag(event as InputEventScreenDrag):
				get_viewport().set_input_as_handled()
			return

	if event is InputEventMouseMotion:
		# DEVICE_ID_EMULATION (-1) is the synthetic mouse stream produced by touch.
		# It must not restore a hover/tooltip immediately after a tool was tapped.
		if event.device != -1:
			_restore_pointer_tool_ui()
		pen_inverted = event.pen_inverted
		return
	if event is InputEventMouseButton and event.device != -1:
		_restore_pointer_tool_ui()


func _unhandled_input(event: InputEvent) -> void:
	if event is InputEventMouseMotion:
		pen_inverted = event.pen_inverted
		return
	if not Global.can_draw:
		return
	if get_viewport().gui_get_focus_owner() is LineEdit:
		return
	if get_tree().current_scene.is_writing_text:
		return
	var tool_activated := Tools.active_multi_state_tools > 0

	for tool_name in Tools.tools:
		var t: Tools.Tool = Tools.tools[tool_name]
		var tool_button := t.button_node
		var tool_visible := is_instance_valid(tool_button) and tool_button.visible
		if (
			OS.get_name() == "iOS"
			and is_ios_selection_tool(StringName(tool_name))
			and is_instance_valid(_ios_selection_family_button)
		):
			tool_visible = _ios_selection_family_button.visible
		elif (
			OS.get_name() == "iOS"
			and is_ios_shape_tool(StringName(tool_name))
			and is_instance_valid(_ios_shape_family_button)
		):
			tool_visible = _ios_shape_family_button.visible
		elif OS.get_name() == "iOS" and is_ios_toolbar_removed_tool(StringName(tool_name)):
			tool_visible = _is_tool_available_on_current_layer(t)
		if not tool_visible:
			continue

		var right_tool_shortcut := "right_" + t.shortcut + "_tool"
		if not Global.single_tool_mode and InputMap.has_action(right_tool_shortcut):
			if event.is_action_pressed(right_tool_shortcut, false, true):
				Tools.assign_tool(t.name, MOUSE_BUTTON_RIGHT)
				Tools.prev_tool_names[MOUSE_BUTTON_RIGHT] = ""
				return

		var left_tool_shortcut := "left_" + t.shortcut + "_tool"
		if InputMap.has_action(left_tool_shortcut):
			if event.is_action_pressed(left_tool_shortcut, false, true):
				Tools.assign_tool(t.name, MOUSE_BUTTON_LEFT)
				Tools.prev_tool_names[MOUSE_BUTTON_LEFT] = ""
				return

		var quick_tool_shortcut := "quick_" + t.shortcut + "_tool"
		if InputMap.has_action(quick_tool_shortcut) and not Tools.selection_tool_has_selection():
			if event.is_action_pressed(quick_tool_shortcut, false, true) and not tool_activated:
				Tools.quick_assign_tool(t.name, MOUSE_BUTTON_LEFT)
				Tools.quick_assign_tool(t.name, MOUSE_BUTTON_RIGHT)
				return
			if event.is_action_released(quick_tool_shortcut):
				Tools.quick_assign_tool_revert(MOUSE_BUTTON_RIGHT)
				Tools.quick_assign_tool_revert(MOUSE_BUTTON_LEFT)
				return


func _handle_tool_touch(event: InputEventScreenTouch) -> bool:
	if not Global.can_draw or get_tree().current_scene.is_writing_text:
		return false
	if event.pressed:
		var button := _tool_button_at(event.position)
		if not is_instance_valid(button):
			return false
		if TouchModalGuardScript.is_occluded_for_control(button, event.position):
			return false
		_enter_touch_tool_ui()
		get_viewport().gui_cancel_drag()
		_ios_selection_touch_generation += 1
		var is_selection_family := _is_ios_selection_family_button(button)
		var is_shape_family := _is_ios_shape_family_button(button)
		var generation := _ios_selection_touch_generation
		_touch_tool_candidates[event.index] = {
			"tool_name": StringName(button.name),
			"origin": event.position,
			"cancelled": false,
			"selection_family": is_selection_family,
			"shape_family": is_shape_family,
			"long_press_opened": false,
			"menu_was_open":
			(
				(is_selection_family and _is_ios_family_menu_open(true))
				or (is_shape_family and _is_ios_family_menu_open(false))
			),
			"generation": generation,
		}
		if is_selection_family or is_shape_family:
			var timer := get_tree().create_timer(FAMILY_LONG_PRESS_SECONDS)
			timer.timeout.connect(
				_on_family_touch_long_press.bind(
					event.index, generation, is_selection_family, button
				)
			)
		return true

	if not _touch_tool_candidates.has(event.index):
		return false
	var candidate: Dictionary = _touch_tool_candidates[event.index]
	_touch_tool_candidates.erase(event.index)
	_enter_touch_tool_ui()
	get_viewport().gui_cancel_drag()
	if bool(candidate.get("cancelled", false)) or bool(candidate.get("long_press_opened", false)):
		return true
	if Vector2(candidate["origin"]).distance_to(event.position) > TOUCH_TAP_SLOP_PX:
		return true
	var released_over := _tool_button_at(event.position)
	if not is_instance_valid(released_over) or released_over.name != candidate["tool_name"]:
		return true

	# Do not mutate the active Tool Options tree while the ScreenTouch event is still
	# traversing the GUI. A single-column toolbar still exposes direct touch targets before
	# the old narrow toolbar, which made re-entrant tool replacement much easier to hit.
	# Commit the exact validated button after the current input dispatch finishes.
	call_deferred(
		"_commit_touch_tool_activation",
		StringName(candidate["tool_name"]),
		bool(candidate.get("selection_family", false)),
		bool(candidate.get("shape_family", false)),
		int(candidate.get("generation", -1)),
		bool(candidate.get("menu_was_open", false))
	)
	return true


func _handle_tool_drag(event: InputEventScreenDrag) -> bool:
	if not _touch_tool_candidates.has(event.index):
		return false
	_enter_touch_tool_ui()
	get_viewport().gui_cancel_drag()
	var candidate: Dictionary = _touch_tool_candidates[event.index]
	if Vector2(candidate["origin"]).distance_to(event.position) > TOUCH_TAP_SLOP_PX:
		# Keep ownership until release. Dropping the candidate here lets later synthetic
		# mouse motion escape into the legacy UI and exposes the selected-tool cursor icon.
		candidate["cancelled"] = true
		_touch_tool_candidates[event.index] = candidate
	return true


func _tool_button_at(screen_position: Vector2) -> BaseButton:
	var scroll_container := _get_tools_scroll_container()
	if (
		is_instance_valid(scroll_container)
		and not scroll_container.get_global_rect().has_point(screen_position)
	):
		return null
	for child in get_children():
		var button := child as BaseButton
		if (
			not is_instance_valid(button)
			or not button.is_visible_in_tree()
			or button.get_parent() != self
			or not Tools.tools.has(String(button.name))
		):
			continue
		var viewport_rect := button.get_global_rect()
		if is_instance_valid(scroll_container):
			viewport_rect = scroll_container.get_global_rect()
		if is_visible_tool_touch(button.get_global_rect(), viewport_rect, screen_position):
			return button
	return null


static func is_visible_tool_touch(
	button_rect: Rect2, viewport_rect: Rect2, screen_position: Vector2
) -> bool:
	var visible_rect := button_rect.intersection(viewport_rect)
	return visible_rect.has_area() and visible_rect.has_point(screen_position)


func _get_tools_scroll_container() -> ScrollContainer:
	var ancestor := get_parent()
	while ancestor != null:
		if ancestor is ScrollContainer:
			return ancestor as ScrollContainer
		ancestor = ancestor.get_parent()
	return null


func _commit_touch_tool_activation(
	tool_name: StringName,
	selection_family: bool,
	shape_family: bool,
	generation: int,
	menu_was_open: bool = false
) -> void:
	if generation != _ios_selection_touch_generation:
		return
	if selection_family:
		if not is_instance_valid(_ios_selection_family_button):
			return
		_apply_ios_family_tap(true, _ios_selection_family_button, menu_was_open)
		return
	if shape_family:
		if not is_instance_valid(_ios_shape_family_button):
			return
		_apply_ios_family_tap(false, _ios_shape_family_button, menu_was_open)
		return
	_hide_ios_family_menus()
	var key := String(tool_name)
	if not Tools.tools.has(key):
		return
	var tool: Tools.Tool = Tools.tools[key]
	var button := tool.button_node
	if (
		not is_instance_valid(button)
		or button.get_parent() != self
		or not button.is_visible_in_tree()
	):
		return
	Tools.assign_tool(key, MOUSE_BUTTON_LEFT)
	Tools.prev_tool_names[MOUSE_BUTTON_LEFT] = ""


func _set_touch_mouse_filter(control: Control, disabled: bool) -> void:
	if not control.has_meta(TOUCH_FILTER_META):
		control.set_meta(TOUCH_FILTER_META, control.mouse_filter)
	if disabled:
		control.mouse_filter = Control.MOUSE_FILTER_IGNORE
	else:
		control.mouse_filter = int(control.get_meta(TOUCH_FILTER_META, Control.MOUSE_FILTER_PASS))
	for child in control.get_children():
		if child is Control:
			_set_touch_mouse_filter(child as Control, disabled)


func _enter_touch_tool_ui() -> void:
	_touch_ui_mode = true
	get_viewport().gui_cancel_drag()
	for child in get_children():
		var button := child as BaseButton
		if not is_instance_valid(button):
			continue
		# Keep synthetic mouse hit-testing disabled after touch. This removes both the
		# sticky hover state and delayed tooltip without changing global GUI emulation.
		button.tooltip_text = ""
		_set_touch_mouse_filter(button, true)
		button.release_focus()
		button.queue_redraw()
	# Pixelorama's custom tool cursor is the icon that otherwise appears to be dragged
	# out of the toolbar. Touching the tool palette must leave no pointer preview behind.
	if is_instance_valid(Global.canvas):
		Global.canvas.set_adapter_tool_preview_active(false)


func _restore_pointer_tool_ui() -> void:
	if not _touch_ui_mode:
		return
	_touch_ui_mode = false
	_touch_tool_candidates.clear()
	for child in get_children():
		var button := child as BaseButton
		if not is_instance_valid(button):
			continue
		_set_touch_mouse_filter(button, false)
		if Tools.tools.has(String(button.name)):
			button.tooltip_text = Tools.tools[String(button.name)].generate_hint_tooltip()
		button.queue_redraw()
	_sync_ios_selection_family_visual()
	_sync_ios_shape_family_visual()


func _is_tool_available_on_current_layer(tool: Tools.Tool) -> bool:
	if Global.current_project == null or Global.current_project.layers.is_empty():
		return true
	var layer := (Global.current_project as Project).layers[
		(Global.current_project as Project).current_layer
	]
	return tool.layer_types.is_empty() or layer.get_layer_type() in tool.layer_types


func _ensure_family_disclosure_indicator(button: BaseButton) -> void:
	if not is_instance_valid(button):
		return
	var existing := button.get_node_or_null(NodePath(String(FAMILY_DISCLOSURE_INDICATOR_NAME)))
	if existing is Control:
		(existing as Control).queue_redraw()
		return
	var indicator := Control.new()
	indicator.name = FAMILY_DISCLOSURE_INDICATOR_NAME
	indicator.mouse_filter = Control.MOUSE_FILTER_IGNORE
	indicator.focus_mode = Control.FOCUS_NONE
	indicator.z_index = 100
	indicator.anchor_left = 1.0
	indicator.anchor_top = 1.0
	indicator.anchor_right = 1.0
	indicator.anchor_bottom = 1.0
	indicator.offset_left = -(FAMILY_DISCLOSURE_INDICATOR_SIZE + FAMILY_DISCLOSURE_INDICATOR_MARGIN)
	indicator.offset_top = -(FAMILY_DISCLOSURE_INDICATOR_SIZE + FAMILY_DISCLOSURE_INDICATOR_MARGIN)
	indicator.offset_right = -FAMILY_DISCLOSURE_INDICATOR_MARGIN
	indicator.offset_bottom = -FAMILY_DISCLOSURE_INDICATOR_MARGIN
	indicator.draw.connect(_draw_family_disclosure_indicator.bind(indicator))
	button.add_child(indicator)
	indicator.queue_redraw()


func _draw_family_disclosure_indicator(indicator: Control) -> void:
	if not is_instance_valid(indicator):
		return
	var edge := indicator.size - Vector2.ONE
	var points := PackedVector2Array(
		[
			Vector2(1.0, edge.y),
			Vector2(edge.x, edge.y),
			Vector2(edge.x, 1.0),
		]
	)
	indicator.draw_colored_polygon(points, Color(1.0, 1.0, 1.0, 0.96))
	var outline := PackedVector2Array([points[0], points[1], points[2], points[0]])
	indicator.draw_polyline(outline, Color(0.0, 0.0, 0.0, 0.9), 1.0, false)


func _ios_selection_buttons_ready() -> bool:
	for tool_name in IOS_SELECTION_TOOLS:
		if not Tools.tools.has(String(tool_name)):
			return false
		var tool: Tools.Tool = Tools.tools[String(tool_name)]
		if not is_instance_valid(tool.button_node) or tool.button_node.get_parent() != self:
			return false
	return true


func _install_ios_selection_family() -> void:
	if OS.get_name() != "iOS":
		return
	if is_instance_valid(_ios_selection_family_button):
		_sync_ios_selection_family_visual()
		return
	if not _ios_selection_buttons_ready():
		if _ios_selection_install_retry_count < IOS_SELECTION_INSTALL_MAX_RETRIES:
			_ios_selection_install_retry_count += 1
			await get_tree().process_frame
			call_deferred("_install_ios_selection_family")
		return

	_ios_selection_install_retry_count = 0
	_ios_selection_family_button = Tools.tools[String(IOS_SELECTION_DEFAULT)].button_node
	_ensure_family_disclosure_indicator(_ios_selection_family_button)
	_ios_selection_recent_tool = normalize_ios_recent_selection_tool(
		Global.config_cache.get_value(
			IOS_SELECTION_RECENT_SECTION, IOS_SELECTION_RECENT_KEY, IOS_SELECTION_DEFAULT
		)
	)
	_detach_ios_selection_children()

	_ios_selection_menu = PopupMenu.new()
	_ios_selection_menu.name = "SelectionFamilyMenu"
	for index in IOS_SELECTION_TOOLS.size():
		var tool_name: StringName = IOS_SELECTION_TOOLS[index]
		var tool: Tools.Tool = Tools.tools[String(tool_name)]
		_ios_selection_menu.add_icon_item(tool.icon, tr(tool.display_name), index)
	_ios_selection_menu.id_pressed.connect(_on_ios_selection_menu_id_pressed)
	get_parent().add_child(_ios_selection_menu)

	if not Tools.tool_changed.is_connected(_on_ios_tool_changed):
		Tools.tool_changed.connect(_on_ios_tool_changed)
	if not Global.single_tool_mode_changed.is_connected(_on_ios_single_tool_mode_changed):
		Global.single_tool_mode_changed.connect(_on_ios_single_tool_mode_changed)
	if not Global.cel_switched.is_connected(_on_ios_cel_switched):
		Global.cel_switched.connect(_on_ios_cel_switched)
	_sync_ios_selection_family_visual()


func _detach_ios_selection_children() -> void:
	if not is_instance_valid(_ios_selection_hidden_buttons):
		_ios_selection_hidden_buttons = Node.new()
		_ios_selection_hidden_buttons.name = "IOSSelectionHiddenButtons"
		get_parent().add_child(_ios_selection_hidden_buttons)
	for tool_name in IOS_SELECTION_TOOLS:
		if tool_name == IOS_SELECTION_DEFAULT:
			continue
		var tool: Tools.Tool = Tools.tools[String(tool_name)]
		var button := tool.button_node
		if button.get_parent() == self:
			remove_child(button)
			_ios_selection_hidden_buttons.add_child(button)
		button.visible = false


func _ios_shape_buttons_ready() -> bool:
	for tool_name in IOS_SHAPE_TOOLS:
		if not Tools.tools.has(String(tool_name)):
			return false
		var tool: Tools.Tool = Tools.tools[String(tool_name)]
		if not is_instance_valid(tool.button_node) or tool.button_node.get_parent() != self:
			return false
	return true


func _install_ios_shape_family() -> void:
	if OS.get_name() != "iOS":
		return
	if is_instance_valid(_ios_shape_family_button):
		_sync_ios_shape_family_visual()
		return
	if not _ios_shape_buttons_ready():
		if _ios_shape_install_retry_count < IOS_SHAPE_INSTALL_MAX_RETRIES:
			_ios_shape_install_retry_count += 1
			await get_tree().process_frame
			call_deferred("_install_ios_shape_family")
		return

	_ios_shape_install_retry_count = 0
	_ios_shape_family_button = Tools.tools[String(IOS_SHAPE_DEFAULT)].button_node
	_ensure_family_disclosure_indicator(_ios_shape_family_button)
	_ios_shape_recent_tool = normalize_ios_recent_shape_tool(
		Global.config_cache.get_value(
			IOS_SHAPE_RECENT_SECTION, IOS_SHAPE_RECENT_KEY, IOS_SHAPE_DEFAULT
		)
	)
	_detach_ios_shape_children()

	_ios_shape_menu = PopupMenu.new()
	_ios_shape_menu.name = "ShapeFamilyMenu"
	for index in IOS_SHAPE_TOOLS.size():
		var tool_name: StringName = IOS_SHAPE_TOOLS[index]
		var tool: Tools.Tool = Tools.tools[String(tool_name)]
		_ios_shape_menu.add_icon_item(tool.icon, tr(tool.display_name), index)
	_ios_shape_menu.id_pressed.connect(_on_ios_shape_menu_id_pressed)
	get_parent().add_child(_ios_shape_menu)

	if not Tools.tool_changed.is_connected(_on_ios_tool_changed):
		Tools.tool_changed.connect(_on_ios_tool_changed)
	if not Global.single_tool_mode_changed.is_connected(_on_ios_single_tool_mode_changed):
		Global.single_tool_mode_changed.connect(_on_ios_single_tool_mode_changed)
	if not Global.cel_switched.is_connected(_on_ios_cel_switched):
		Global.cel_switched.connect(_on_ios_cel_switched)
	_sync_ios_shape_family_visual()


func _detach_ios_shape_children() -> void:
	if not is_instance_valid(_ios_shape_hidden_buttons):
		_ios_shape_hidden_buttons = Node.new()
		_ios_shape_hidden_buttons.name = "IOSShapeHiddenButtons"
		get_parent().add_child(_ios_shape_hidden_buttons)
	for tool_name in IOS_SHAPE_TOOLS:
		if tool_name == IOS_SHAPE_DEFAULT:
			continue
		var tool: Tools.Tool = Tools.tools[String(tool_name)]
		var button := tool.button_node
		if button.get_parent() == self:
			remove_child(button)
			_ios_shape_hidden_buttons.add_child(button)
			button.visible = false


func _ios_toolbar_removed_buttons_ready() -> bool:
	for tool_name in IOS_TOOLBAR_REMOVED_TOOLS:
		if not Tools.tools.has(String(tool_name)):
			return false
		var tool: Tools.Tool = Tools.tools[String(tool_name)]
		if not is_instance_valid(tool.button_node) or tool.button_node.get_parent() != self:
			return false
	return true


func _install_ios_toolbar_removals() -> void:
	if OS.get_name() != "iOS":
		return
	if is_instance_valid(_ios_toolbar_removed_buttons):
		return
	if not _ios_toolbar_removed_buttons_ready():
		if _ios_toolbar_removal_install_retry_count < IOS_TOOLBAR_REMOVAL_INSTALL_MAX_RETRIES:
			_ios_toolbar_removal_install_retry_count += 1
			await get_tree().process_frame
			call_deferred("_install_ios_toolbar_removals")
		return

	_ios_toolbar_removal_install_retry_count = 0
	_ios_toolbar_removed_buttons = Node.new()
	_ios_toolbar_removed_buttons.name = "IOSToolbarRemovedButtons"
	get_parent().add_child(_ios_toolbar_removed_buttons)
	for tool_name in IOS_TOOLBAR_REMOVED_TOOLS:
		var tool: Tools.Tool = Tools.tools[String(tool_name)]
		var button := tool.button_node
		remove_child(button)
		_ios_toolbar_removed_buttons.add_child(button)
		button.visible = false


func _is_ios_shape_family_button(button: BaseButton) -> bool:
	return is_instance_valid(_ios_shape_family_button) and button == _ios_shape_family_button


func _is_ios_selection_family_button(button: BaseButton) -> bool:
	return (
		is_instance_valid(_ios_selection_family_button) and button == _ios_selection_family_button
	)


## Folded family icons use the same tap contract in every iOS toolbar:
## first tap selects a tool, second tap opens its choices, next tap closes them.
## Resolve against the *active left slot*, not the last remembered family choice.
static func resolve_ios_family_tap(is_selected: bool, was_open: bool) -> FamilyTapAction:
	if not is_selected:
		return FamilyTapAction.SELECT
	return FamilyTapAction.CLOSE if was_open else FamilyTapAction.OPEN


func _is_ios_family_current(selection_family: bool) -> bool:
	if not Tools._slots.has(MOUSE_BUTTON_LEFT):
		return false
	var slot: Tools.Slot = Tools._slots[MOUSE_BUTTON_LEFT]
	if slot == null or not is_instance_valid(slot.tool_node):
		return false
	var name := StringName(slot.tool_node.name)
	return is_ios_selection_tool(name) if selection_family else is_ios_shape_tool(name)


func _is_ios_family_menu_open(selection_family: bool) -> bool:
	var menu := _ios_selection_menu if selection_family else _ios_shape_menu
	return is_instance_valid(menu) and menu.visible


func _hide_ios_family_menus() -> void:
	if is_instance_valid(_ios_selection_menu):
		_ios_selection_menu.hide()
	if is_instance_valid(_ios_shape_menu):
		_ios_shape_menu.hide()


func _apply_ios_family_tap(
	selection_family: bool, anchor: Control, menu_was_open: bool = false
) -> void:
	var action := resolve_ios_family_tap(
		_is_ios_family_current(selection_family),
		menu_was_open or _is_ios_family_menu_open(selection_family)
	)
	match action:
		FamilyTapAction.SELECT:
			_hide_ios_family_menus()
			if selection_family:
				_activate_ios_selection_tool(_ios_selection_recent_tool)
			else:
				_activate_ios_shape_tool(_ios_shape_recent_tool)
		FamilyTapAction.OPEN:
			_show_ios_family_menu(selection_family, anchor)
		FamilyTapAction.CLOSE:
			_hide_ios_family_menus()


## UI3 taskbar proxies call the same popup toggle with their own icon as anchor.
func toggle_ios_family_menu(selection_family: bool, anchor: Control) -> void:
	if not _is_ios_family_current(selection_family):
		return
	if _is_ios_family_menu_open(selection_family):
		_hide_ios_family_menus()
	else:
		_show_ios_family_menu(selection_family, anchor)


func _on_family_touch_long_press(
	touch_id: int, generation: int, selection_family: bool, anchor: BaseButton
) -> void:
	if not _touch_tool_candidates.has(touch_id):
		return
	var candidate: Dictionary = _touch_tool_candidates[touch_id]
	if (
		int(candidate.get("generation", -1)) != generation
		or bool(candidate.get("cancelled", false))
		or bool(candidate.get("long_press_opened", false))
	):
		return
	if not is_instance_valid(anchor):
		return
	candidate["long_press_opened"] = true
	_touch_tool_candidates[touch_id] = candidate
	_show_ios_family_menu(selection_family, anchor)


func _show_ios_family_menu(selection_family: bool, anchor: Control) -> void:
	if not is_instance_valid(anchor):
		return
	var menu := _ios_selection_menu if selection_family else _ios_shape_menu
	if not is_instance_valid(menu):
		return
	_hide_ios_family_menus()
	_refresh_ios_family_menu_icons()
	# Keep the chooser beside its own icon, including UI3's right-aligned taskbar.
	# Clamp the window inside the viewport instead of letting right-side menus clip.
	var rect := anchor.get_global_rect()
	var viewport_size := get_viewport().get_visible_rect().size
	var menu_size := menu.get_contents_minimum_size()
	menu.position = ios_family_menu_position(rect, menu_size, viewport_size)
	menu.popup()


static func ios_family_menu_position(
	anchor_rect: Rect2, content_size: Vector2, viewport_size: Vector2
) -> Vector2i:
	var width := maxf(content_size.x, 180.0)
	var height := maxf(content_size.y, 1.0)
	var x := anchor_rect.end.x + 4.0
	if x + width > viewport_size.x:
		x = anchor_rect.position.x - width - 4.0
	x = clampf(x, 0.0, maxf(0.0, viewport_size.x - width))
	var y := clampf(anchor_rect.position.y, 0.0, maxf(0.0, viewport_size.y - height))
	return Vector2i(x, y)


func _on_ios_shape_menu_id_pressed(id: int) -> void:
	if id < 0 or id >= IOS_SHAPE_TOOLS.size():
		return
	_activate_ios_shape_tool(IOS_SHAPE_TOOLS[id])


func _activate_ios_shape_tool(tool_name: StringName) -> void:
	var normalized := normalize_ios_recent_shape_tool(tool_name)
	_hide_ios_family_menus()
	_set_ios_shape_recent_tool(normalized)
	Tools.assign_tool(String(normalized), MOUSE_BUTTON_LEFT)
	Tools.prev_tool_names[MOUSE_BUTTON_LEFT] = ""
	_sync_ios_shape_family_visual()


func _set_ios_shape_recent_tool(tool_name: StringName) -> void:
	var normalized := normalize_ios_recent_shape_tool(tool_name)
	if _ios_shape_recent_tool == normalized:
		return
	_ios_shape_recent_tool = normalized
	Global.config_cache.set_value(
		IOS_SHAPE_RECENT_SECTION, IOS_SHAPE_RECENT_KEY, String(_ios_shape_recent_tool)
	)
	var error := Global.config_cache.save(Global.CONFIG_PATH)
	if error != OK:
		push_warning("Could not save recent Shape tool: %s" % error_string(error))


func _on_ios_selection_menu_id_pressed(id: int) -> void:
	if id < 0 or id >= IOS_SELECTION_TOOLS.size():
		return
	_activate_ios_selection_tool(IOS_SELECTION_TOOLS[id])


func _activate_ios_selection_tool(tool_name: StringName) -> void:
	var normalized := normalize_ios_recent_selection_tool(tool_name)
	_hide_ios_family_menus()
	_set_ios_selection_recent_tool(normalized)
	Tools.assign_tool(String(normalized), MOUSE_BUTTON_LEFT)
	Tools.prev_tool_names[MOUSE_BUTTON_LEFT] = ""
	_sync_ios_selection_family_visual()


func _set_ios_selection_recent_tool(tool_name: StringName) -> void:
	var normalized := normalize_ios_recent_selection_tool(tool_name)
	if _ios_selection_recent_tool == normalized:
		return
	_ios_selection_recent_tool = normalized
	Global.config_cache.set_value(
		IOS_SELECTION_RECENT_SECTION, IOS_SELECTION_RECENT_KEY, String(_ios_selection_recent_tool)
	)
	var error := Global.config_cache.save(Global.CONFIG_PATH)
	if error != OK:
		push_warning("Could not save recent Selection tool: %s" % error_string(error))


func _on_ios_tool_changed(tool_name: String, button: int) -> void:
	if OS.get_name() != "iOS":
		return
	if button == MOUSE_BUTTON_LEFT:
		_hide_ios_family_menus()
	var selection_name := StringName(tool_name)
	if button == MOUSE_BUTTON_LEFT and is_ios_selection_tool(selection_name):
		_set_ios_selection_recent_tool(selection_name)
	if button == MOUSE_BUTTON_LEFT and is_ios_shape_tool(selection_name):
		_set_ios_shape_recent_tool(selection_name)
	_sync_ios_selection_family_visual()
	_sync_ios_shape_family_visual()


func _on_ios_pixelorama_opened() -> void:
	# Covers startup orders where ToolButtons becomes ready before Tools creates all buttons.
	call_deferred("_install_ios_selection_family")
	call_deferred("_install_ios_shape_family")
	call_deferred("_install_ios_toolbar_removals")


func _on_ios_cel_switched() -> void:
	call_deferred("_sync_ios_selection_family_visual")
	call_deferred("_sync_ios_shape_family_visual")


func _on_ios_single_tool_mode_changed(_mode: bool) -> void:
	call_deferred("_sync_ios_selection_family_visual")
	call_deferred("_sync_ios_shape_family_visual")
	if not _touch_ui_mode:
		Tools.update_hint_tooltips()


func _sync_ios_selection_family_visual() -> void:
	if OS.get_name() != "iOS" or not is_instance_valid(_ios_selection_family_button):
		return
	for tool_name in IOS_SELECTION_TOOLS:
		if tool_name == IOS_SELECTION_DEFAULT:
			continue
		var tool: Tools.Tool = Tools.tools[String(tool_name)]
		if not is_instance_valid(tool.button_node):
			continue
		tool.button_node.visible = false
		var child_left := tool.button_node.get_node("BackgroundLeft") as NinePatchRect
		var child_right := tool.button_node.get_node("BackgroundRight") as NinePatchRect
		child_left.visible = false
		child_right.visible = false
	var recent_tool: Tools.Tool = Tools.tools[String(_ios_selection_recent_tool)]
	if not _touch_ui_mode:
		_ios_selection_family_button.tooltip_text = "Selection: %s" % tr(recent_tool.display_name)
	var left_name := StringName()
	var right_name := StringName()
	if (
		Tools._slots.has(MOUSE_BUTTON_LEFT)
		and is_instance_valid(Tools._slots[MOUSE_BUTTON_LEFT].tool_node)
	):
		left_name = StringName(Tools._slots[MOUSE_BUTTON_LEFT].tool_node.name)
	if (
		Tools._slots.has(MOUSE_BUTTON_RIGHT)
		and is_instance_valid(Tools._slots[MOUSE_BUTTON_RIGHT].tool_node)
	):
		right_name = StringName(Tools._slots[MOUSE_BUTTON_RIGHT].tool_node.name)
	var left_background := _ios_selection_family_button.get_node("BackgroundLeft") as NinePatchRect
	var right_background := (
		_ios_selection_family_button.get_node("BackgroundRight") as NinePatchRect
	)
	var is_sel_left := is_ios_selection_tool(left_name)
	var is_sel_right := is_ios_selection_tool(right_name)
	if Stage4.active_mode() != PhospriteTokens.LEGACY:
		left_background.visible = false
		right_background.visible = false
		_ios_selection_family_button.toggle_mode = true
		_ios_selection_family_button.set_pressed_no_signal(
			is_sel_left or (not Global.single_tool_mode and is_sel_right)
		)
	else:
		_ios_selection_family_button.toggle_mode = false
		_ios_selection_family_button.set_pressed_no_signal(false)
		left_background.visible = is_sel_left
		if Global.single_tool_mode:
			right_background.visible = false
			left_background.anchor_right = 1.0
		else:
			right_background.visible = is_sel_right
			left_background.anchor_right = 0.5
	_apply_family_button_icon(_ios_selection_family_button, _ios_selection_recent_tool, recent_tool)
	_ios_selection_family_button.queue_redraw()


func _sync_ios_shape_family_visual() -> void:
	if OS.get_name() != "iOS" or not is_instance_valid(_ios_shape_family_button):
		return
	for tool_name in IOS_SHAPE_TOOLS:
		if tool_name == IOS_SHAPE_DEFAULT:
			continue
		var tool: Tools.Tool = Tools.tools[String(tool_name)]
		if not is_instance_valid(tool.button_node):
			continue
		tool.button_node.visible = false
		var child_left := tool.button_node.get_node("BackgroundLeft") as NinePatchRect
		var child_right := tool.button_node.get_node("BackgroundRight") as NinePatchRect
		child_left.visible = false
		child_right.visible = false
	var recent_tool: Tools.Tool = Tools.tools[String(_ios_shape_recent_tool)]
	if not _touch_ui_mode:
		_ios_shape_family_button.tooltip_text = "Shapes: %s" % tr(recent_tool.display_name)
	var left_name := StringName()
	var right_name := StringName()
	if (
		Tools._slots.has(MOUSE_BUTTON_LEFT)
		and is_instance_valid(Tools._slots[MOUSE_BUTTON_LEFT].tool_node)
	):
		left_name = StringName(Tools._slots[MOUSE_BUTTON_LEFT].tool_node.name)
	if (
		Tools._slots.has(MOUSE_BUTTON_RIGHT)
		and is_instance_valid(Tools._slots[MOUSE_BUTTON_RIGHT].tool_node)
	):
		right_name = StringName(Tools._slots[MOUSE_BUTTON_RIGHT].tool_node.name)
	var left_background := _ios_shape_family_button.get_node("BackgroundLeft") as NinePatchRect
	var right_background := _ios_shape_family_button.get_node("BackgroundRight") as NinePatchRect
	var is_shape_left := is_ios_shape_tool(left_name)
	var is_shape_right := is_ios_shape_tool(right_name)
	if Stage4.active_mode() != PhospriteTokens.LEGACY:
		left_background.visible = false
		right_background.visible = false
		_ios_shape_family_button.toggle_mode = true
		_ios_shape_family_button.set_pressed_no_signal(
			is_shape_left or (not Global.single_tool_mode and is_shape_right)
		)
	else:
		_ios_shape_family_button.toggle_mode = false
		_ios_shape_family_button.set_pressed_no_signal(false)
		left_background.visible = is_shape_left
		if Global.single_tool_mode:
			right_background.visible = false
			left_background.anchor_right = 1.0
		else:
			right_background.visible = is_shape_right
			left_background.anchor_right = 0.5
	_apply_family_button_icon(_ios_shape_family_button, _ios_shape_recent_tool, recent_tool)
	_ios_shape_family_button.queue_redraw()


func _on_tool_pressed(tool_pressed: BaseButton) -> void:
	var button := MOUSE_BUTTON_LEFT
	if not Global.single_tool_mode:
		button = (
			MOUSE_BUTTON_RIGHT
			if (
				Input.is_action_just_released("right_mouse")
				or (pen_inverted and Input.is_action_just_released("left_mouse"))
			)
			else button
		)
	if button in [MOUSE_BUTTON_LEFT, MOUSE_BUTTON_RIGHT]:
		var tool_name := String(tool_pressed.name)
		if OS.get_name() == "iOS" and _is_ios_selection_family_button(tool_pressed):
			if button == MOUSE_BUTTON_LEFT:
				_apply_ios_family_tap(true, tool_pressed)
				return
			tool_name = String(_ios_selection_recent_tool)
		elif OS.get_name() == "iOS" and _is_ios_shape_family_button(tool_pressed):
			if button == MOUSE_BUTTON_LEFT:
				_apply_ios_family_tap(false, tool_pressed)
				return
			tool_name = String(_ios_shape_recent_tool)
		_hide_ios_family_menus()
		Tools.assign_tool(tool_name, button)


func _adaptive_icon_color(mode: StringName) -> Color:
	if mode == PhospriteTokens.SUNNY:
		return PhospriteTokens.color(mode, &"outline_ink")
	if mode == PhospriteTokens.TWILIGHT:
		return PhospriteTokens.color(mode, &"text_primary")
	return Color.WHITE


func _apply_family_button_icon(button: BaseButton, tool_name: StringName, tool: Tools.Tool) -> void:
	if not is_instance_valid(button):
		return
	var icon_rect := button.get_node_or_null(^"ToolIcon") as TextureRect
	if icon_rect == null:
		return
	var mode := Stage4.active_mode()
	var alpha := 0.5 if button.disabled else 1.0
	if mode != PhospriteTokens.LEGACY:
		var q_tex := PhospriteQIcons.tool_icon_1x(tool_name)
		if q_tex != null:
			icon_rect.set_meta(Q_ACTIVE_META, true)
			icon_rect.texture = q_tex
			icon_rect.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
			icon_rect.stretch_mode = TextureRect.STRETCH_KEEP_CENTERED
			icon_rect.texture_filter = CanvasItem.TEXTURE_FILTER_NEAREST
			var tint := Stage4.icon_tint_for_button(mode, button)
			icon_rect.modulate = Color(tint.r, tint.g, tint.b, alpha)
			return
		var ink := _adaptive_icon_color(mode)
		icon_rect.texture = tool.icon
		icon_rect.modulate = Color(ink.r, ink.g, ink.b, alpha)
		return
	icon_rect.texture = tool.icon
	icon_rect.modulate = Color(1.0, 1.0, 1.0, alpha)


func _refresh_ios_family_menu_icons() -> void:
	var mode := Stage4.active_mode()
	var pairs := [
		{"menu": _ios_selection_menu, "tools": IOS_SELECTION_TOOLS},
		{"menu": _ios_shape_menu, "tools": IOS_SHAPE_TOOLS},
	]
	for pair in pairs:
		var menu := pair["menu"] as PopupMenu
		if not is_instance_valid(menu):
			continue
		var tool_list: Array = pair["tools"]
		for index in range(mini(tool_list.size(), menu.item_count)):
			var tool_name: StringName = tool_list[index]
			if not Tools.tools.has(String(tool_name)):
				continue
			var tool: Tools.Tool = Tools.tools[String(tool_name)]
			if mode != PhospriteTokens.LEGACY:
				var q_tex := PhospriteQIcons.tool_icon_1x(tool_name)
				if q_tex != null:
					menu.set_item_icon(index, q_tex)
					menu.set_item_icon_modulate(index, PhospriteTokens.color(mode, &"text_primary"))
				else:
					menu.set_item_icon(index, tool.icon)
					menu.set_item_icon_modulate(index, _adaptive_icon_color(mode))
			else:
				menu.set_item_icon(index, tool.icon)
				menu.set_item_icon_modulate(index, Color.WHITE)
