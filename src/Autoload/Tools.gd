# gdlint: ignore=max-public-methods
extends Node

signal tool_changed(tool_name: String, button: int)
signal color_changed(color_info: Dictionary, button: int)
@warning_ignore("unused_signal")
signal selected_tile_index_changed(tile_index: int)
signal config_changed(slot_idx: int, config: Dictionary)
@warning_ignore("unused_signal")
signal flip_rotated(flip_x: bool, flip_y: bool, transposed: bool)
signal options_reset
signal draw_options_changed
signal runtime_ready

enum Dynamics { NONE, PRESSURE, VELOCITY }

const XY_LINE := Vector2(-0.70710677, 0.70710677)
const X_MINUS_Y_LINE := Vector2(0.70710677, 0.70710677)
## Obsolete ad-hoc crash probe: clean the old marker without interpreting it.
const LEGACY_CURVE_ACTIVATION_TRACE_PATH := "user://curve_activation_phase.txt"
const OUTSIDE_DOCUMENT_TOOL_NAMES: Array[StringName] = [
	&"Crop",
	&"CropTool",
	&"Move",
	&"Pan",
	&"Zoom",
	&"Gradient",
	&"ShapeDrawer",
	&"RectangleTool",
	&"EllipseTool",
	&"LineTool",
	&"CurveTool",
	&"IsometricBoxTool",
]
const OUTSIDE_DOCUMENT_TOOL_SCRIPTS: PackedStringArray = [
	"/CropTool.gd",
	"/Move.gd",
	"/Pan.gd",
	"/Zoom.gd",
	"/Gradient.gd",
	"/BaseShapeDrawer.gd",
	"/LineTool.gd",
	"/CurveTool.gd",
	"/IsometricBoxTool.gd",
]

var active_multi_state_tools := 0:
	set(value):
		active_multi_state_tools = clamp(value, 0, 2)
var active_button := -1
var picking_color_for := MOUSE_BUTTON_LEFT
var horizontal_mirror := false
var vertical_mirror := false
var diagonal_xy_mirror := false
var diagonal_x_minus_y_mirror := false
var pixel_perfect := false
var alpha_locked := false
var prev_tool_names: Dictionary[int, String] = {
	MOUSE_BUTTON_LEFT: "",
	MOUSE_BUTTON_RIGHT: "",
}
var _last_assigned_tool_names: Dictionary[int, String] = {
	MOUSE_BUTTON_LEFT: "",
	MOUSE_BUTTON_RIGHT: "",
}

# Dynamics
var dynamics_enabled := false
var stabilizer_enabled := false
var stabilizer_value := 16
var dynamics_alpha := Dynamics.NONE
var dynamics_size := Dynamics.NONE
var pen_pressure := 1.0
var pen_pressure_min := 0.2
var pen_pressure_max := 0.8
var pressure_buf := [0, 0]  # past pressure value buffer
var pen_inverted := false
var mouse_velocity := 0.0
var mouse_velocity_min_thres := 0.2
var mouse_velocity_max_thres := 0.8
var mouse_velocity_max := 1000.0
var alpha_min := 0.1
var alpha_max := 1.0
var brush_size_max_increment := 4
var placing_tiles := false

var tools: Dictionary[String, Tool] = {
	"RectSelect":
	Tool.new(
		"RectSelect",
		"Rectangular Selection",
		"rectangle_select",
		"res://src/Tools/SelectionTools/RectSelect.tscn"
	),
	"EllipseSelect":
	Tool.new(
		"EllipseSelect",
		"Elliptical Selection",
		"ellipse_select",
		"res://src/Tools/SelectionTools/EllipseSelect.tscn"
	),
	"PolygonSelect":
	Tool.new(
		"PolygonSelect",
		"Polygonal Selection",
		"polygon_select",
		"res://src/Tools/SelectionTools/PolygonSelect.tscn",
		[],
		"Double-click to connect the last point to the starting point",
		[],
		"Tap to add vertices; double-tap to close the selection"
	),
	"ColorSelect":
	Tool.new(
		"ColorSelect",
		"Select By Color",
		"color_select",
		"res://src/Tools/SelectionTools/ColorSelect.tscn"
	),
	"MagicWand":
	Tool.new(
		"MagicWand", "Magic Wand", "magic_wand", "res://src/Tools/SelectionTools/MagicWand.tscn"
	),
	"Lasso":
	Tool.new(
		"Lasso", "Lasso / Free Select Tool", "lasso", "res://src/Tools/SelectionTools/Lasso.tscn"
	),
	"PaintSelect":
	Tool.new(
		"PaintSelect",
		"Select by Drawing",
		"paint_selection",
		"res://src/Tools/SelectionTools/PaintSelect.tscn"
	),
	"Crop":
	Tool.new(
		"Crop",
		"Crop",
		"crop",
		"res://src/Tools/UtilityTools/CropTool.tscn",
		[],
		"Resize the canvas"
	),
	"Move":
	Tool.new(
		"Move",
		"Move",
		"move",
		"res://src/Tools/UtilityTools/Move.tscn",
		[Global.LayerTypes.PIXEL, Global.LayerTypes.GROUP, Global.LayerTypes.TILEMAP]
	),
	"Zoom": Tool.new("Zoom", "Zoom", "zoom", "res://src/Tools/UtilityTools/Zoom.tscn"),
	"Pan": Tool.new("Pan", "Pan", "pan", "res://src/Tools/UtilityTools/Pan.tscn"),
	"Text":
	Tool.new(
		"Text",
		"Text",
		"text",
		"res://src/Tools/UtilityTools/Text.tscn",
		[Global.LayerTypes.PIXEL, Global.LayerTypes.TILEMAP],
		""
	),
	"ColorPicker":
	Tool.new(
		"ColorPicker",
		"Color Picker",
		"colorpicker",
		"res://src/Tools/UtilityTools/ColorPicker.tscn",
		[],
		"Select a color from a pixel of the sprite"
	),
	"Pencil":
	Tool.new(
		"Pencil",
		"Pencil",
		"pencil",
		"res://src/Tools/DesignTools/Pencil.tscn",
		[Global.LayerTypes.PIXEL, Global.LayerTypes.TILEMAP, Global.LayerTypes.THREE_D],
		"Hold %s to make a line",
		["draw_create_line"],
		"Drag to draw pixels"
	),
	"Eraser":
	Tool.new(
		"Eraser",
		"Eraser",
		"eraser",
		"res://src/Tools/DesignTools/Eraser.tscn",
		[Global.LayerTypes.PIXEL, Global.LayerTypes.TILEMAP],
		"Hold %s to make a line",
		["draw_create_line"],
		"Drag to erase pixels"
	),
	"Bucket":
	Tool.new(
		"Bucket",
		"Bucket",
		"fill",
		"res://src/Tools/DesignTools/Bucket.tscn",
		[Global.LayerTypes.PIXEL, Global.LayerTypes.TILEMAP]
	),
	"Gradient":
	Tool.new(
		"Gradient",
		"Gradient",
		"gradient",
		"res://src/Tools/DesignTools/Gradient.tscn",
		[Global.LayerTypes.PIXEL, Global.LayerTypes.TILEMAP]
	),
	"Shading":
	Tool.new(
		"Shading",
		"Shading Tool",
		"shading",
		"res://src/Tools/DesignTools/Shading.tscn",
		[Global.LayerTypes.PIXEL, Global.LayerTypes.TILEMAP]
	),
	"LineTool":
	(
		Tool
		. new(
			"LineTool",
			"Line Tool",
			"line",
			"res://src/Tools/DesignTools/LineTool.tscn",
			[Global.LayerTypes.PIXEL, Global.LayerTypes.TILEMAP],
			"""Hold %s to snap the angle of the line
Hold %s to center the shape on the click origin
Hold %s to displace the shape's origin""",
			["shape_perfect", "shape_center", "shape_displace"],
			"Drag to draw a line; use tool options for angle snap or drawing from center"
		)
	),
	"CurveTool":
	(
		Tool
		. new(
			"CurveTool",
			"Curve Tool",
			"curve",
			"res://src/Tools/DesignTools/CurveTool.tscn",
			[Global.LayerTypes.PIXEL, Global.LayerTypes.TILEMAP],
			"""Draws bezier curves
Press %s/%s to add new points
Double-click to finish drawing the curve
Press and drag to control the curvature
Press %s to remove the last added point""",
			["activate_left_tool", "activate_right_tool", "change_tool_mode"],
			"Draws bezier curves\nTap to add points, drag to adjust curvature, then tap Finish"
		)
	),
	"RectangleTool":
	(
		Tool
		. new(
			"RectangleTool",
			"Rectangle Tool",
			"rectangle",
			"res://src/Tools/DesignTools/RectangleTool.tscn",
			[Global.LayerTypes.PIXEL, Global.LayerTypes.TILEMAP],
			"""Hold %s to create a 1:1 shape
Hold %s to center the shape on the click origin
Hold %s to displace the shape's origin""",
			["shape_perfect", "shape_center", "shape_displace"],
			"Drag to draw a rectangle; hold still for 1 second to lock 1:1. Enable Draw from center in tool options."
		)
	),
	"EllipseTool":
	(
		Tool
		. new(
			"EllipseTool",
			"Ellipse Tool",
			"ellipse",
			"res://src/Tools/DesignTools/EllipseTool.tscn",
			[Global.LayerTypes.PIXEL, Global.LayerTypes.TILEMAP],
			"""Hold %s to create a 1:1 shape
Hold %s to center the shape on the click origin
Hold %s to displace the shape's origin""",
			["shape_perfect", "shape_center", "shape_displace"],
			"Drag to draw an ellipse; hold still for 1 second to lock 1:1. Enable Draw from center in tool options."
		)
	),
	"IsometricBoxTool":
	(
		Tool
		. new(
			"IsometricBoxTool",
			"Isometric Box Tool",
			"isometric_box",
			"res://src/Tools/DesignTools/IsometricBoxTool.tscn",
			[Global.LayerTypes.PIXEL, Global.LayerTypes.TILEMAP],
			"""Draws an isometric box
Press %s/%s to add a basis point
Hold %s to snap the angle of the basis point
Hold %s to displace the shape's origin
Press %s to edit the last added basis""",
			[
				"activate_left_tool",
				"activate_right_tool",
				"shape_perfect",
				"shape_displace",
				"change_tool_mode"
			],
			"Draws an isometric box\nTap to place basis points and drag to shape the box"
		)
	),
	"3DShapeEdit":
	Tool.new(
		"3DShapeEdit",
		"3D Shape Edit",
		"3dshapeedit",
		"res://src/Tools/3DTools/3DShapeEdit.tscn",
		[Global.LayerTypes.THREE_D]
	),
	"TilesPropertyPainter":
	Tool.new(
		"TilesPropertyPainter",
		"Tiles Property Painter",
		"tilespropertypainter",
		"res://src/Tools/UtilityTools/TilePropertyPainter.tscn",
		[Global.LayerTypes.TILEMAP]
	)
}

var _slots: Dictionary[MouseButton, Slot] = {}
var _panels: Dictionary[MouseButton, Control] = {}
var _curr_layer_type := Global.LayerTypes.PIXEL
var _left_tools_per_layer_type := {
	Global.LayerTypes.PIXEL: "Pencil",
	Global.LayerTypes.TILEMAP: "Pencil",
	Global.LayerTypes.THREE_D: "3DShapeEdit",
}
var _right_tools_per_layer_type := {
	Global.LayerTypes.PIXEL: "Eraser",
	Global.LayerTypes.TILEMAP: "Eraser",
	Global.LayerTypes.THREE_D: "Pan",
}
var _tool_buttons: Node
var _last_position := Vector2i(Vector2.INF)
var _active_last_document_position := Vector2i(Vector2.INF)
var _runtime_ready := false
var _editor_tools_initialized := false
var _tool_button_scene: PackedScene
var _script_cache: Dictionary = {}


class Tool:
	var name := ""
	var display_name := ""
	var scene_path: String
	var scene: PackedScene
	var shortcut := ""
	var extra_hint := ""
	var extra_shortcuts: PackedStringArray = []
	var touch_extra_hint := ""
	var layer_types: PackedInt32Array = []
	var button_node: BaseButton
	var icon: Texture2D:
		get:
			if _icon == null and not name.is_empty():
				var icon_path := "res://assets/graphics/tools/%s.png" % name.to_lower()
				if ResourceLoader.exists(icon_path):
					_icon = load(icon_path)
			return _icon
		set(value):
			_icon = value
	var cursor_icon: Texture2D:
		get:
			if _cursor_icon == null and not name.is_empty():
				var cursor_path := "res://assets/graphics/tools/cursors/%s.png" % name.to_lower()
				if ResourceLoader.exists(cursor_path):
					_cursor_icon = load(cursor_path)
			return _cursor_icon
		set(value):
			_cursor_icon = value
	var _icon: Texture2D
	var _cursor_icon: Texture2D

	func _init(
		_name: String,
		_display_name: String,
		_shortcut: String,
		_scene_path: String,
		_layer_types: PackedInt32Array = [],
		_extra_hint := "",
		_extra_shortcuts: PackedStringArray = [],
		_touch_extra_hint := ""
	) -> void:
		name = _name
		display_name = _display_name
		shortcut = _shortcut
		scene_path = _scene_path
		layer_types = _layer_types
		extra_hint = _extra_hint
		extra_shortcuts = _extra_shortcuts
		touch_extra_hint = _touch_extra_hint

	func instantiate_scene() -> Node:
		if not is_instance_valid(scene):
			scene = load(scene_path)
		return scene.instantiate()

	func generate_hint_tooltip() -> String:
		if Global.single_tool_mode:
			var lines: PackedStringArray = [tr(display_name)]
			if InputMap.has_action("left_" + shortcut + "_tool"):
				var left_events := InputMap.action_get_events("left_" + shortcut + "_tool")
				if left_events.size() > 0:
					lines.append(tr("Shortcut: %s") % left_events[0].as_text())
			if not touch_extra_hint.is_empty():
				lines.append("")
				lines.append(tr(touch_extra_hint))
			elif extra_shortcuts.is_empty() and not extra_hint.is_empty():
				lines.append("")
				lines.append(tr(extra_hint))
			return "\n".join(lines)

		var hint := display_name
		var shortcuts := []
		var left_text := ""
		var right_text := ""
		if InputMap.has_action("left_" + shortcut + "_tool"):
			var left_list := InputMap.action_get_events("left_" + shortcut + "_tool")
			if left_list.size() > 0:
				shortcuts.append(left_list[0].as_text())
				left_text = "\n%s for left mouse button"
		if InputMap.has_action("right_" + shortcut + "_tool"):
			var right_list := InputMap.action_get_events("right_" + shortcut + "_tool")
			if right_list.size() > 0:
				shortcuts.append(right_list[0].as_text())
				right_text = "\n%s for right mouse button"

		if !shortcuts.is_empty():
			hint += "\n" + left_text + right_text

		if !extra_hint.is_empty():
			hint += "\n\n" + extra_hint

		for i in extra_shortcuts.size():
			var action: String = extra_shortcuts[i]
			var key_string := "None"
			var events := InputMap.action_get_events(action)
			if events.size() > 0:
				key_string = events[0].as_text()
			shortcuts.append(key_string)

		return tr(hint) if shortcuts.is_empty() else (tr(hint) % shortcuts)


class Slot:
	var name: String
	var kname: String
	var tool_node: Node = null
	var button: int
	var color: Color

	func _init(slot_name: String) -> void:
		name = slot_name
		kname = name.replace(" ", "_").to_lower()


func _ready() -> void:
	# The headless regression runner never loads Main.tscn, and BootScene has no
	# editor control yet, so skip UI wiring until the editor bundle binds.
	if Global.headless_test_mode or Global.defer_editor_boot or Global.control == null:
		return
	prepare_editor_tools_sync(Global.control)
	await finalize_editor_tools_async()


func prepare_editor_tools_sync(search_root: Node) -> void:
	if _editor_tools_initialized or search_root == null:
		return
	_editor_tools_initialized = true
	# An old marker can describe an in-progress *current* startup, not a crash.
	# Remove it before restoring saved tools; never display it as a fatal error.
	if OS.get_name() == "iOS" and FileAccess.file_exists(LEGACY_CURVE_ACTIVATION_TRACE_PATH):
		DirAccess.remove_absolute(LEGACY_CURVE_ACTIVATION_TRACE_PATH)
	if not options_reset.is_connected(reset_options):
		options_reset.connect(reset_options)
	if not Global.cel_switched.is_connected(_cel_switched):
		Global.cel_switched.connect(_cel_switched)
	if not Global.single_tool_mode_changed.is_connected(_on_single_tool_mode_changed):
		Global.single_tool_mode_changed.connect(_on_single_tool_mode_changed)
	_tool_buttons = search_root.find_child("ToolButtons", true, false)
	for t in tools:
		add_tool_button(tools[t])
		var tool_shortcut: String = tools[t].shortcut
		var left_tool_shortcut := "left_%s_tool" % tool_shortcut
		if InputMap.has_action(left_tool_shortcut):
			Keychain.actions[left_tool_shortcut] = Keychain.InputAction.new("", "Left")
		var right_tool_shortcut := "right_%s_tool" % tool_shortcut
		if InputMap.has_action(right_tool_shortcut):
			Keychain.actions[right_tool_shortcut] = Keychain.InputAction.new("", "Right")
		var quick_tool_shortcut := "quick_%s_tool" % tool_shortcut
		if InputMap.has_action(quick_tool_shortcut):
			Keychain.actions[quick_tool_shortcut] = Keychain.InputAction.new("", "Quick tools")

	_slots[MOUSE_BUTTON_LEFT] = Slot.new("Left tool")
	_slots[MOUSE_BUTTON_RIGHT] = Slot.new("Right tool")
	_panels[MOUSE_BUTTON_LEFT] = search_root.find_child("LeftPanelContainer", true, false)
	_panels[MOUSE_BUTTON_RIGHT] = search_root.find_child("RightPanelContainer", true, false)

	var default_left_tool: String = _left_tools_per_layer_type[0]
	var default_right_tool: String = _right_tools_per_layer_type[0]
	var tool_name: String = Global.config_cache.get_value(
		_slots[MOUSE_BUTTON_LEFT].kname, "tool", default_left_tool
	)
	if not tool_name in tools or not _is_tool_available(Global.LayerTypes.PIXEL, tools[tool_name]):
		tool_name = default_left_tool
	set_tool(tool_name, MOUSE_BUTTON_LEFT)
	tool_name = Global.config_cache.get_value(
		_slots[MOUSE_BUTTON_RIGHT].kname, "tool", default_right_tool
	)
	if not tool_name in tools or not _is_tool_available(Global.LayerTypes.PIXEL, tools[tool_name]):
		tool_name = default_right_tool
	set_tool(tool_name, MOUSE_BUTTON_RIGHT)
	update_tool_buttons()

	horizontal_mirror = Global.config_cache.get_value("tools", "horizontal_mirror", false)
	vertical_mirror = Global.config_cache.get_value("tools", "vertical_mirror", false)
	pixel_perfect = Global.config_cache.get_value("tools", "pixel_perfect", false)
	alpha_locked = Global.config_cache.get_value("tools", "alpha_locked", false)
	dynamics_enabled = Global.config_cache.get_value("tools", "dynamics_enabled", false)
	draw_options_changed.emit()


func finalize_editor_tools_async() -> void:
	if _runtime_ready or not _editor_tools_initialized:
		return
	# Await is necessary for the color picker nodes to update their color values
	await get_tree().process_frame
	var color_value: Color = Global.config_cache.get_value(
		_slots[MOUSE_BUTTON_LEFT].kname, "color", Color.BLACK
	)
	assign_color(color_value, MOUSE_BUTTON_LEFT, false)
	color_value = Global.config_cache.get_value(
		_slots[MOUSE_BUTTON_RIGHT].kname, "color", Color.WHITE
	)
	assign_color(color_value, MOUSE_BUTTON_RIGHT, false)
	update_tool_cursors()

	# Await is necessary to hide tools irrelevant to the current layer (That may have been
	# added by extensions), And to make sure projects loaded at startup have correct visible tools
	await get_tree().process_frame
	if Global.current_project != null and not Global.current_project.layers.is_empty():
		var layer = Global.current_project.layers[Global.current_project.current_layer]
		var layer_type := int(layer.get_layer_type())
		_show_relevant_tools(layer_type)
	_runtime_ready = true
	runtime_ready.emit()


func _input(event: InputEvent) -> void:
	if event.is_action_pressed("swap_tools"):
		swap_tools()
	if event.is_action_released("swap_tools") and Global.reset_swap_on_shortcut_release:
		swap_tools()


func is_runtime_ready() -> bool:
	return _runtime_ready


## Syncs the other tool using the config of tool located at [param from_idx].[br]
## NOTE: For optimization, if there is already a ready made config available, then we will use that
## instead of re-calculating the config, else we have no choice but to re-generate it
func attempt_config_share(from_idx: int, config: Dictionary = {}) -> void:
	if not Global.share_options_between_tools and not Global.single_tool_mode:
		return
	if _slots.is_empty():
		return
	var from_slot: Slot = _slots.get(from_idx, null)
	if config.is_empty() and from_slot != null:
		var from_tool: Node = from_slot.tool_node
		if is_instance_valid(from_tool) and from_tool.has_method("get_config"):
			config = from_tool.get_config()
	var target_slot: Slot = _slots.get(MOUSE_BUTTON_LEFT, null)
	if from_idx == MOUSE_BUTTON_LEFT:
		target_slot = _slots.get(MOUSE_BUTTON_RIGHT, null)
	if target_slot != null and is_instance_valid(target_slot.tool_node):
		if (
			target_slot.tool_node.has_method("set_config")
			and target_slot.tool_node.has_method("update_config")
		):
			target_slot.tool_node.set("is_syncing", true)
			target_slot.tool_node.set_config(config)
			target_slot.tool_node.update_config()
			target_slot.tool_node.set("is_syncing", false)


func reset_options() -> void:
	default_color()
	var left_slot := get_tool(MOUSE_BUTTON_LEFT)
	if left_slot != null and is_instance_valid(left_slot.tool_node):
		assign_tool(left_slot.tool_node.name, MOUSE_BUTTON_LEFT, true)
	var right_slot := get_tool(MOUSE_BUTTON_RIGHT)
	if right_slot != null and is_instance_valid(right_slot.tool_node):
		assign_tool(right_slot.tool_node.name, MOUSE_BUTTON_RIGHT, true)


func add_tool_button(t: Tool, insert_pos := -1) -> void:
	if _tool_button_scene == null:
		_tool_button_scene = load("res://src/UI/ToolsPanel/ToolButton.tscn") as PackedScene
	var tool_button: BaseButton = _tool_button_scene.instantiate()
	tool_button.name = t.name
	tool_button.get_node("BackgroundLeft").modulate = Global.left_tool_color
	tool_button.get_node("BackgroundRight").modulate = Global.right_tool_color
	tool_button.get_node("ToolIcon").texture = t.icon
	tool_button.get_node("ToolIcon").modulate = Global.modulate_icon_color
	tool_button.tooltip_text = t.generate_hint_tooltip()
	t.button_node = tool_button
	_tool_buttons.add_child(tool_button)
	if insert_pos > -1:
		insert_pos = mini(insert_pos, _tool_buttons.get_child_count() - 1)
		_tool_buttons.move_child(tool_button, insert_pos)
	tool_button.pressed.connect(_tool_buttons._on_tool_pressed.bind(tool_button))


func remove_tool(t: Tool) -> void:
	t.button_node.queue_free()
	tools.erase(t.name)


func set_tool(tool_name: String, button: int) -> void:
	# To prevent any unintentional syncing, we will temporarily disconnect the signal
	if config_changed.is_connected(attempt_config_share):
		config_changed.disconnect(attempt_config_share)
	var slot: Slot = _slots[button]
	var panel: Node = _panels[button]
	var node: Node = tools[tool_name].instantiate_scene()
	var config_slot := MOUSE_BUTTON_LEFT if button == MOUSE_BUTTON_RIGHT else MOUSE_BUTTON_RIGHT
	if button == MOUSE_BUTTON_LEFT:  # As guides are only moved with left mouse
		if tool_name == "Pan":  # tool you want to give more access at guides
			Global.move_guides_on_canvas = true
		else:
			Global.move_guides_on_canvas = false
	node.name = tool_name
	node.tool_slot = slot
	slot.tool_node = node
	slot.button = button
	# Option labels insert/reorder children. Prepare them while the scene is
	# detached, not inside BaseTool._ready() during live editor startup.
	if node.has_method(&"prepare_stacked_option_layout"):
		node.call(&"prepare_stacked_option_layout")
	panel.add_child(slot.tool_node)

	if _curr_layer_type == Global.LayerTypes.GROUP:
		return
	if button == MOUSE_BUTTON_LEFT:
		_left_tools_per_layer_type[_curr_layer_type] = tool_name
	elif button == MOUSE_BUTTON_RIGHT:
		_right_tools_per_layer_type[_curr_layer_type] = tool_name

	# Wait for config to get loaded, then re-connect and sync
	var tree := get_tree()
	if tree == null:
		return
	await tree.process_frame
	if not is_inside_tree():
		return
	if not config_changed.is_connected(attempt_config_share):
		config_changed.connect(attempt_config_share)
	if not is_instance_valid(node) or _slots.get(button, null) != slot or slot.tool_node != node:
		return
	attempt_config_share(config_slot)  # Sync it with the other tool
	tool_changed.emit(tool_name, button)


func get_tool(button: int) -> Slot:
	return _slots[button]


func synchronize_tool_panel(button: int) -> bool:
	if not _slots.has(button) or not _panels.has(button):
		return false
	var slot: Slot = _slots[button]
	var panel := _panels[button]
	if slot == null or panel == null or not is_instance_valid(slot.tool_node):
		return false
	var base_tool_script := _cls("res://src/Tools/BaseTool.gd")
	for child in panel.get_children():
		if child == slot.tool_node or not is_instance_of(child, base_tool_script):
			continue
		var stale_tool: Control = child
		stale_tool.call(&"cancel_tool")
		panel.remove_child(stale_tool)
		stale_tool.queue_free()
	if slot.tool_node.get_parent() != panel:
		if slot.tool_node.get_parent() != null:
			slot.tool_node.get_parent().remove_child(slot.tool_node)
		panel.add_child(slot.tool_node)
	update_tool_buttons()
	update_tool_cursors()
	return true


func assign_tool(tool_name: String, button: int, allow_refresh := false) -> void:
	if not tools.has(tool_name) or not _slots.has(button) or not _panels.has(button):
		return
	if Global.single_tool_mode and button == MOUSE_BUTTON_LEFT:
		assign_tool(tool_name, MOUSE_BUTTON_RIGHT, allow_refresh)
	var slot := _slots[button]
	var panel := _panels[button]

	if is_instance_valid(slot.tool_node):
		synchronize_tool_panel(button)
	if slot.tool_node != null:
		if slot.tool_node.name == tool_name and not allow_refresh:
			return
		if slot.tool_node.name != tool_name:
			_last_assigned_tool_names[button] = slot.tool_node.name
		# A touch can reach the palette before a previous canvas stroke has fully
		# released. Never destroy an active tool node and let _exit_tree() guess how
		# to finish it; cancel the active interaction explicitly first.
		if active_button != -1 and _slots.has(active_button):
			var active_slot: Slot = _slots[active_button]
			if is_instance_valid(active_slot.tool_node):
				active_slot.tool_node.cancel_tool()
			active_button = -1
			_active_last_document_position = Vector2i(Vector2.INF)
		panel.remove_child(slot.tool_node)
		slot.tool_node.queue_free()

	set_tool(tool_name, button)
	update_tool_buttons()
	update_tool_cursors()
	Global.config_cache.set_value(slot.kname, "tool", tool_name)


func quick_assign_tool(tool_name: String, button: int, allow_refresh := false) -> void:
	if prev_tool_names[button].is_empty():
		prev_tool_names[button] = get_tool(button).tool_node.name
	assign_tool(tool_name, button, allow_refresh)


func quick_assign_tool_revert(button: int, allow_refresh := false) -> void:
	if not prev_tool_names[button].is_empty():
		assign_tool(prev_tool_names[button], button, allow_refresh)
	prev_tool_names[button] = ""


func get_previous_tool_name(button: int) -> String:
	return _last_assigned_tool_names.get(button, "")


func revert_to_previous_tool(button: int) -> bool:
	var prev_name := get_previous_tool_name(button)
	if prev_name.is_empty() or not tools.has(prev_name) or not _slots.has(button):
		return false
	var slot := _slots[button]
	if is_instance_valid(slot.tool_node) and slot.tool_node.name == prev_name:
		return false
	assign_tool(prev_name, button)
	return true


func default_color() -> void:
	assign_color(Color.BLACK, MOUSE_BUTTON_LEFT)
	assign_color(Color.WHITE, MOUSE_BUTTON_RIGHT)


func swap_color() -> void:
	var left := _slots[MOUSE_BUTTON_LEFT].color
	var right := _slots[MOUSE_BUTTON_RIGHT].color
	assign_color(right, MOUSE_BUTTON_LEFT, false)
	assign_color(left, MOUSE_BUTTON_RIGHT, false)


func swap_tools() -> void:
	if MOUSE_BUTTON_LEFT and MOUSE_BUTTON_RIGHT in _slots.keys():
		var left_slot: Slot = _slots[MOUSE_BUTTON_LEFT]
		var right_slot: Slot = _slots[MOUSE_BUTTON_RIGHT]
		if left_slot.tool_node:
			if (
				left_slot.tool_node.has_method("get_config")
				and right_slot.tool_node.has_method("get_config")
				and left_slot.tool_node.has_method("set_config")
				and right_slot.tool_node.has_method("set_config")
				and left_slot.tool_node.has_method("update_config")
				and right_slot.tool_node.has_method("update_config")
			):
				var left_name := left_slot.tool_node.name
				var right_name := right_slot.tool_node.name
				var left_config: Dictionary = left_slot.tool_node.get_config()
				var right_config: Dictionary = right_slot.tool_node.get_config()
				# Now interchange tools
				assign_tool(left_name, MOUSE_BUTTON_RIGHT)
				assign_tool(right_name, MOUSE_BUTTON_LEFT)
				_slots[MOUSE_BUTTON_LEFT].tool_node.set_config(right_config)
				_slots[MOUSE_BUTTON_RIGHT].tool_node.set_config(left_config)
				_slots[MOUSE_BUTTON_LEFT].tool_node.update_config()
				_slots[MOUSE_BUTTON_RIGHT].tool_node.update_config()
				if Global.swap_color_on_tool_swap:
					Tools.swap_color()


func assign_color(color: Color, button: int, change_alpha := true, index: int = -1) -> void:
	var c: Color = _slots[button].color
	# This was requested by Issue #54 on GitHub
	if color.a == 0 and change_alpha:
		if color.r != c.r or color.g != c.g or color.b != c.b:
			color.a = 1
	_slots[button].color = color
	Global.config_cache.set_value(_slots[button].kname, "color", color)
	var color_info := {"color": color, "index": index}
	color_changed.emit(color_info, button)


func get_assigned_color(button: int) -> Color:
	if !_slots.has(button):  # Failsafe
		return Color(0, 0, 0, 0)
	return _slots[button].color


func get_mirrored_positions(
	pos: Vector2i, project = Global.current_project, offset := 0
) -> Array[Vector2i]:
	var positions: Array[Vector2i] = []
	if horizontal_mirror:
		var mirror_x := calculate_mirror_horizontal(pos, project, offset)
		positions.append(mirror_x)
		if vertical_mirror:
			positions.append(calculate_mirror_vertical(mirror_x, project, offset))
		else:
			if diagonal_xy_mirror:
				positions.append(calculate_mirror_diagonal(mirror_x, project))
			if diagonal_x_minus_y_mirror:
				positions.append(calculate_mirror_diagonal(mirror_x, project, true))
	if vertical_mirror:
		var mirror_y := calculate_mirror_vertical(pos, project, offset)
		positions.append(mirror_y)
		if diagonal_xy_mirror:
			positions.append(calculate_mirror_diagonal(mirror_y, project))
		if diagonal_x_minus_y_mirror:
			positions.append(calculate_mirror_diagonal(mirror_y, project, true))
	if diagonal_xy_mirror:
		var mirror_diagonal := calculate_mirror_diagonal(pos, project)
		positions.append(mirror_diagonal)
		if not horizontal_mirror and not vertical_mirror and diagonal_x_minus_y_mirror:
			positions.append(calculate_mirror_diagonal(mirror_diagonal, project, true))
	if diagonal_x_minus_y_mirror:
		positions.append(calculate_mirror_diagonal(pos, project, true))
	return positions


func calculate_mirror_horizontal(pos: Vector2i, project, offset := 0) -> Vector2i:
	return Vector2i(project.x_symmetry_point - pos.x + offset, pos.y)


func calculate_mirror_vertical(pos: Vector2i, project, offset := 0) -> Vector2i:
	return Vector2i(pos.x, project.y_symmetry_point - pos.y + offset)


func calculate_mirror_diagonal(pos: Vector2i, project, flipped := false) -> Vector2i:
	var symmetry_point: Vector2 = (
		project.x_minus_y_symmetry_point if flipped else project.xy_symmetry_point
	)
	var symmetry_line := X_MINUS_Y_LINE if flipped else XY_LINE
	var offset := Vector2(0.5, 0.5)
	var local_pos := Vector2(pos) + offset - symmetry_point
	var reflected := local_pos.reflect(symmetry_line)
	return (reflected + symmetry_point - offset).round()


func is_placing_tiles() -> bool:
	if Global.current_project.frames.size() == 0 or Global.current_project.layers.size() == 0:
		return false
	var current_cel = Global.current_project.get_current_cel()
	return current_cel != null and current_cel.get_class_name() == "CelTileMap" and placing_tiles


func selection_tool_has_selection() -> bool:
	if not Global.current_project.has_selection:
		return false
	for mouse_button in _slots:
		var slot := _slots[mouse_button]
		if _is_base_selection_tool(slot.tool_node):
			return true
	return false


func has_selection_tool() -> bool:
	return selection_tool_has_selection()


func get_closest_point_to_segment(
	pos: Vector2, distance: float, s1: Vector2, s2: Vector2
) -> Vector2:
	var test_line := (s2 - s1).rotated(deg_to_rad(90)).normalized()
	var from_a := pos - test_line * distance
	var from_b := pos + test_line * distance
	var closest_point := Vector2.INF
	if Geometry2D.segment_intersects_segment(from_a, from_b, s1, s2):
		closest_point = Geometry2D.get_closest_point_to_segment(pos, s1, s2)
	return closest_point


func snap_to_rectangular_grid_boundary(
	pos: Vector2, grid_size: Vector2i, grid_offset: Vector2, snapping_distance := 9999.0
) -> Vector2:
	## Get the closest grid intersection
	var grid_pos := (pos - grid_offset).snapped(grid_size)  # Get closest box without offset
	grid_pos += Vector2(grid_offset)  # apply offset
	## Get the point on boundary of grid box (that contains the intersection)
	var grid_point := _get_closest_point_to_grid(pos, snapping_distance, grid_pos)
	if grid_point != Vector2.INF:
		pos = grid_point.floor()
	return pos


func snap_to_rectangular_grid_center(
	pos: Vector2, grid_size: Vector2i, grid_offset: Vector2i, snapping_distance := 9999.0
) -> Vector2:
	var grid_center := pos.snapped(grid_size) + Vector2(grid_size / 2)

	# keeping grid_center as is would have been fine but this adds extra accuracy as to
	# which snap point (from the list below) is closest to mouse and occupy THAT point
	var t_l := grid_center + Vector2(-grid_size.x, -grid_size.y)
	var t_c := grid_center + Vector2(0, -grid_size.y)  # t_c is for "top centre" and so on...
	var t_r := grid_center + Vector2(grid_size.x, -grid_size.y)
	var m_l := grid_center + Vector2(-grid_size.x, 0)
	var m_c := grid_center
	var m_r := grid_center + Vector2(grid_size.x, 0)
	var b_l := grid_center + Vector2(-grid_size.x, grid_size.y)
	var b_c := grid_center + Vector2(0, grid_size.y)
	var b_r := grid_center + Vector2(grid_size.x, grid_size.y)
	var vec_arr: PackedVector2Array = [t_l, t_c, t_r, m_l, m_c, m_r, b_l, b_c, b_r]
	for vec in vec_arr:
		if vec.distance_to(pos) < grid_center.distance_to(pos):
			grid_center = vec

	grid_center += Vector2(grid_offset)
	if snapping_distance < 0:
		pos = grid_center.floor()
	else:
		if grid_center.distance_to(pos) <= snapping_distance:
			pos = grid_center.floor()
	return pos


func snap_to_guide(
	snap_to: Vector2, pos: Vector2, distance: float, s1: Vector2, s2: Vector2
) -> Vector2:
	var closest_point := Tools.get_closest_point_to_segment(pos, distance, s1, s2)
	if closest_point == Vector2.INF:  # Is not close to a guide
		return Vector2.INF
	# Snap to the closest guide
	if snap_to == Vector2.INF or (snap_to - pos).length() > (closest_point - pos).length():
		snap_to = closest_point

	return snap_to


func set_button_size(button_size: int) -> void:
	var size := Vector2(24, 24) if button_size == Global.ButtonSize.SMALL else Vector2(32, 32)
	if not is_instance_valid(_tool_buttons):
		await get_tree().process_frame
	for t in _tool_buttons.get_children():
		t.custom_minimum_size = size


func update_tool_buttons() -> void:
	if not is_instance_valid(_tool_buttons):
		return
	var mode := PhospriteStage4Chrome.active_mode()
	var use_pixel_pressed := mode != PhospriteTokens.LEGACY
	for child in _tool_buttons.get_children():
		var left_background: NinePatchRect = child.get_node("BackgroundLeft")
		var right_background: NinePatchRect = child.get_node("BackgroundRight")
		var is_left_tool := _slots[MOUSE_BUTTON_LEFT].tool_node.name == child.name
		var is_right_tool := _slots[MOUSE_BUTTON_RIGHT].tool_node.name == child.name
		if use_pixel_pressed and child is Button:
			var btn := child as Button
			var is_selected := is_left_tool or (not Global.single_tool_mode and is_right_tool)
			left_background.visible = false
			right_background.visible = false
			btn.toggle_mode = true
			btn.set_pressed_no_signal(is_selected)
			var icon_rect := btn.get_node_or_null(^"ToolIcon") as TextureRect
			if icon_rect != null:
				icon_rect.modulate = PhospriteStage4Chrome.icon_tint_for_button(mode, btn)
		else:
			if child is Button:
				var btn := child as Button
				btn.toggle_mode = false
				btn.set_pressed_no_signal(false)
			left_background.visible = is_left_tool
			if Global.single_tool_mode:
				right_background.visible = false
				left_background.anchor_right = 1.0
			else:
				right_background.visible = is_right_tool
				left_background.anchor_right = 0.5


func update_hint_tooltips() -> void:
	for tool_name in tools:
		var t: Tool = tools[tool_name]
		if is_instance_valid(t.button_node):
			t.button_node.tooltip_text = t.generate_hint_tooltip()


## Kept as a compatibility hook for extensions that called the old cursor-icon refresh.
## Phosprite no longer renders tool icons next to the canvas pointer.
func update_tool_cursors() -> void:
	return


func is_position_inside_document(position: Vector2i) -> bool:
	var project = Global.current_project
	if project == null:
		return false
	return Rect2i(Vector2i.ZERO, project.size).has_point(position)


func tool_allows_outside_document(button: int) -> bool:
	if not _slots.has(button):
		return false
	var slot: Slot = _slots[button]
	if not is_instance_valid(slot.tool_node):
		return false
	if _is_base_selection_tool(slot.tool_node):
		return true
	if StringName(slot.tool_node.name) in OUTSIDE_DOCUMENT_TOOL_NAMES:
		return true
	var script := slot.tool_node.get_script() as Script
	while script != null:
		var path := script.resource_path
		for suffix in OUTSIDE_DOCUMENT_TOOL_SCRIPTS:
			if path.ends_with(suffix):
				return true
		script = script.get_base_script()
	return false


func can_start_tool_at(position: Vector2i, button: int) -> bool:
	if not _slots.has(button) or not is_instance_valid(_slots[button].tool_node):
		return false
	return is_position_inside_document(position) or tool_allows_outside_document(button)


func should_show_tool_at(position: Vector2i, button: int) -> bool:
	return can_start_tool_at(position, button)


func draw_indicator() -> void:
	var position := Vector2i(Global.canvas.current_pixel.floor())
	if (
		Global.right_square_indicator_visible
		and not Global.single_tool_mode
		and should_show_tool_at(position, MOUSE_BUTTON_RIGHT)
	):
		_slots[MOUSE_BUTTON_RIGHT].tool_node.draw_indicator(false)
	if Global.left_square_indicator_visible and should_show_tool_at(position, MOUSE_BUTTON_LEFT):
		_slots[MOUSE_BUTTON_LEFT].tool_node.draw_indicator(true)


func draw_preview() -> void:
	var position := Vector2i(Global.canvas.current_pixel.floor())
	if should_show_tool_at(position, MOUSE_BUTTON_LEFT):
		_slots[MOUSE_BUTTON_LEFT].tool_node.draw_preview()
	if should_show_tool_at(position, MOUSE_BUTTON_RIGHT):
		_slots[MOUSE_BUTTON_RIGHT].tool_node.draw_preview()


func handle_draw(position: Vector2i, event: InputEvent) -> void:
	if not Global.can_draw:
		return

	var draw_pos := position
	if Global.mirror_view:
		draw_pos.x = Global.current_project.size.x - position.x - 1
	var inside_document := is_position_inside_document(position)
	if event is InputEventGesture:
		if active_button == MOUSE_BUTTON_LEFT:
			_slots[active_button].tool_node.cancel_tool()
			active_button = -1
			_active_last_document_position = Vector2i(Vector2.INF)
		elif active_button == MOUSE_BUTTON_RIGHT:
			_slots[active_button].tool_node.cancel_tool()
			active_button = -1
			_active_last_document_position = Vector2i(Vector2.INF)
	if Input.is_action_pressed(&"change_layer_automatically", true):
		if event.is_action(&"activate_left_tool"):
			if not _is_base_selection_tool(_slots[MOUSE_BUTTON_LEFT].tool_node):
				change_layer_automatically(draw_pos)
				return
		elif event.is_action(&"activate_right_tool"):
			if not _is_base_selection_tool(_slots[MOUSE_BUTTON_RIGHT].tool_node):
				change_layer_automatically(draw_pos)
				return

	if (
		event.is_action_pressed(&"activate_left_tool")
		and active_button == -1
		and not pen_inverted
		and can_start_tool_at(position, MOUSE_BUTTON_LEFT)
	):
		active_button = MOUSE_BUTTON_LEFT
		_prepare_stroke_start(position, draw_pos)
		_slots[active_button].tool_node.draw_start(draw_pos)
	elif event.is_action_released(&"activate_left_tool") and active_button == MOUSE_BUTTON_LEFT:
		var end_pos := draw_pos
		if not tool_allows_outside_document(active_button) and not inside_document:
			end_pos = _active_last_document_position
		_slots[active_button].tool_node.draw_end(end_pos)
		active_button = -1
		_active_last_document_position = Vector2i(Vector2.INF)
	elif (
		(
			event.is_action_pressed(&"activate_right_tool")
			and active_button == -1
			and not pen_inverted
			and can_start_tool_at(position, MOUSE_BUTTON_RIGHT)
		)
		or (
			event.is_action_pressed(&"activate_left_tool")
			and active_button == -1
			and pen_inverted
			and can_start_tool_at(position, MOUSE_BUTTON_RIGHT)
		)
	):
		active_button = MOUSE_BUTTON_RIGHT
		_prepare_stroke_start(position, draw_pos)
		_slots[active_button].tool_node.draw_start(draw_pos)
	elif (
		(event.is_action_released(&"activate_right_tool") and active_button == MOUSE_BUTTON_RIGHT)
		or event.is_action_released(&"activate_left_tool") and active_button == MOUSE_BUTTON_RIGHT
	):
		var end_pos := draw_pos
		if not tool_allows_outside_document(active_button) and not inside_document:
			end_pos = _active_last_document_position
		_slots[active_button].tool_node.draw_end(end_pos)
		active_button = -1
		_active_last_document_position = Vector2i(Vector2.INF)

	if event is InputEventMouseMotion:
		pen_pressure = event.pressure
		# Workaround https://github.com/godotengine/godot/issues/53033#issuecomment-930409407
		# If a pressure value of 1 is encountered, "correct" the value by
		# extrapolating from the delta of the past two values. This will
		# correct the jumping to 1 error while also allowing values that
		# are "supposed" to be 1.
		if pen_pressure == 1 && pressure_buf[0] != 0:
			pen_pressure = minf(1, pressure_buf[0] + pressure_buf[0] - pressure_buf[1])
		pressure_buf.pop_back()
		pressure_buf.push_front(pen_pressure)
		pen_pressure = remap(pen_pressure, pen_pressure_min, pen_pressure_max, 0.0, 1.0)
		pen_pressure = clampf(pen_pressure, 0.0, 1.0)

		pen_inverted = event.pen_inverted
		mouse_velocity = event.velocity.length() / mouse_velocity_max
		mouse_velocity = remap(
			mouse_velocity, mouse_velocity_min_thres, mouse_velocity_max_thres, 0.0, 1.0
		)
		mouse_velocity = clampf(mouse_velocity, 0.0, 1.0)
		if (
			not dynamics_enabled
			or (dynamics_alpha != Dynamics.PRESSURE and dynamics_size != Dynamics.PRESSURE)
		):
			pen_pressure = 1.0
		if (
			not dynamics_enabled
			or (dynamics_alpha != Dynamics.VELOCITY and dynamics_size != Dynamics.VELOCITY)
		):
			mouse_velocity = 1.0
		if active_button == -1:  # there is no meaning of velocity without an active tool
			mouse_velocity = 0.0
		if not position == _last_position:
			_last_position = position
			if should_show_tool_at(position, MOUSE_BUTTON_LEFT):
				_slots[MOUSE_BUTTON_LEFT].tool_node.cursor_move(position)
			if should_show_tool_at(position, MOUSE_BUTTON_RIGHT):
				_slots[MOUSE_BUTTON_RIGHT].tool_node.cursor_move(position)
			if active_button != -1:
				if tool_allows_outside_document(active_button) or inside_document:
					_active_last_document_position = draw_pos
					_slots[active_button].tool_node.draw_move(draw_pos)
				else:
					# Ordinary tools stop at the last valid document point while outside
					# the image, retaining active_button ownership until physical release
					# or cancellation so re-entering the document resumes the same stroke.
					pass

	var project = Global.current_project
	var text := "[%s×%s]" % [project.size.x, project.size.y]
	text += "    %s, %s" % [position.x, position.y]
	if not _slots[MOUSE_BUTTON_LEFT].tool_node.cursor_text.is_empty():
		text += "    %s" % _slots[MOUSE_BUTTON_LEFT].tool_node.cursor_text
	if not _slots[MOUSE_BUTTON_RIGHT].tool_node.cursor_text.is_empty():
		text += "    %s" % _slots[MOUSE_BUTTON_RIGHT].tool_node.cursor_text
	Global.on_cursor_position_text_changed.emit(text)


## Returns [code]true[/code] if [member alpha_locked] is [code]true[/code]
## and the [param image]'s pixel at [param position] is transparent.
func check_alpha_lock(image: Image, position: Vector2i) -> bool:
	return alpha_locked and is_zero_approx(image.get_pixelv(position).a)


func get_alpha_dynamic(strength := 1.0) -> float:
	if not dynamics_enabled:
		return strength
	if dynamics_alpha == Dynamics.PRESSURE:
		strength *= lerpf(alpha_min, alpha_max, pen_pressure)
	elif dynamics_alpha == Dynamics.VELOCITY:
		strength *= lerpf(alpha_min, alpha_max, mouse_velocity)
	return strength


func change_layer_automatically(pos: Vector2i) -> void:
	var project = Global.current_project
	pos = project.tiles.get_canon_position(pos)
	if pos.x < 0 or pos.y < 0:
		return
	var image := Image.new()
	image.copy_from(project.get_current_cel().get_image())
	if pos.x > image.get_width() - 1 or pos.y > image.get_height() - 1:
		return

	var curr_frame = project.frames[project.current_frame]
	for layer in project.layers.size():
		var layer_index := int((project.layers.size() - 1) - layer)
		if project.layers[layer_index].is_visible_in_hierarchy():
			image = curr_frame.cels[layer_index].get_image()
			var color := image.get_pixelv(pos)
			if not is_zero_approx(color.a):
				# Change layer.
				project.selected_cels.clear()
				var frame_layer := [project.current_frame, layer_index]
				if !project.selected_cels.has(frame_layer):
					project.selected_cels.append(frame_layer)

				project.change_cel(-1, layer_index)
				break


func _get_closest_point_to_grid(pos: Vector2, distance: float, grid_pos: Vector2) -> Vector2:
	# If the cursor is close to the start/origin of a grid cell, snap to that
	var snap_distance := distance * Vector2.ONE
	var closest_point := Vector2.INF
	var rect := Rect2()
	rect.position = pos - (snap_distance / 4.0)
	rect.end = pos + (snap_distance / 4.0)
	if rect.has_point(grid_pos):
		closest_point = grid_pos
		return closest_point
	# If the cursor is far from the grid cell origin but still close to a grid line
	# Look for a point close to a horizontal grid line
	var grid_start_hor := Vector2(0, grid_pos.y)
	var grid_end_hor := Vector2(Global.current_project.size.x, grid_pos.y)
	var closest_point_hor := get_closest_point_to_segment(
		pos, distance, grid_start_hor, grid_end_hor
	)
	# Look for a point close to a vertical grid line
	var grid_start_ver := Vector2(grid_pos.x, 0)
	var grid_end_ver := Vector2(grid_pos.x, Global.current_project.size.y)
	var closest_point_ver := get_closest_point_to_segment(
		pos, distance, grid_start_ver, grid_end_ver
	)
	# Snap to the closest point to the closest grid line
	var horizontal_distance := (closest_point_hor - pos).length()
	var vertical_distance := (closest_point_ver - pos).length()
	if horizontal_distance < vertical_distance:
		closest_point = closest_point_hor
	elif horizontal_distance > vertical_distance:
		closest_point = closest_point_ver
	elif horizontal_distance == vertical_distance and closest_point_hor != Vector2.INF:
		closest_point = grid_pos
	return closest_point


func _prepare_stroke_start(position: Vector2i, draw_pos: Vector2i) -> void:
	# Button/touch press events carry no pressure or velocity payload. Reset stale
	# lift-off dynamics so single taps and stroke-start pixels never inherit
	# near-zero pressure/velocity from the end of a previous stroke.
	pressure_buf = [0, 0]
	pen_pressure = 1.0
	mouse_velocity = 1.0
	_last_position = position
	_active_last_document_position = draw_pos


func _cel_switched() -> void:
	var layer = Global.current_project.layers[Global.current_project.current_layer]
	var layer_type := int(layer.get_layer_type())
	# Do not make any changes when its the same type of layer, or an audio layer
	if layer_type == _curr_layer_type or layer_type in [Global.LayerTypes.AUDIO]:
		return
	quick_assign_tool_revert(MOUSE_BUTTON_RIGHT)
	quick_assign_tool_revert(MOUSE_BUTTON_LEFT)
	_show_relevant_tools(layer_type)


func _show_relevant_tools(layer_type: Global.LayerTypes) -> void:
	# Hide tools that are not available in the current layer type
	var fallback_available_tool: StringName
	for button in _tool_buttons.get_children():
		var tool_name: String = button.name
		var t: Tool = tools[tool_name]
		var can_show_tool := _is_tool_available(layer_type, t)
		if can_show_tool:
			fallback_available_tool = tool_name
		button.visible = can_show_tool

	# Assign new tools if the layer type has changed
	_curr_layer_type = layer_type
	var new_tool_name: String = _left_tools_per_layer_type.get(layer_type, fallback_available_tool)
	assign_tool(new_tool_name, MOUSE_BUTTON_LEFT)

	new_tool_name = _right_tools_per_layer_type.get(layer_type, fallback_available_tool)
	assign_tool(new_tool_name, MOUSE_BUTTON_RIGHT)


func _is_tool_available(layer_type: int, t: Tool) -> bool:
	return t.layer_types.is_empty() or layer_type in t.layer_types


func _on_single_tool_mode_changed(mode: bool) -> void:
	if mode:
		var left_slot := get_tool(MOUSE_BUTTON_LEFT)
		if left_slot != null and is_instance_valid(left_slot.tool_node):
			assign_tool(left_slot.tool_node.name, MOUSE_BUTTON_RIGHT, true)
	else:
		update_tool_buttons()
	update_hint_tooltips()


func is_active_tool_overlay_point(screen_point: Vector2) -> bool:
	for slot in _slots.values():
		var tool_node = slot.tool_node
		if (
			is_instance_valid(tool_node)
			and tool_node.has_method(&"is_tool_overlay_point")
			and bool(tool_node.call(&"is_tool_overlay_point", screen_point))
		):
			return true
	return false


func _cls(path: String) -> Script:
	if not _script_cache.has(path):
		_script_cache[path] = load(path)
	return _script_cache[path] as Script


func _is_base_selection_tool(node: Node) -> bool:
	return (
		is_instance_valid(node)
		and is_instance_of(node, _cls("res://src/Tools/BaseSelectionTool.gd"))
	)
