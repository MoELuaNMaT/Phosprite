class_name BaseTool
extends GridContainer

const SIDEBAR_CONTROL_WIDTH := 54.0
const SIDEBAR_VALUE_CONTROL_HEIGHT := 36.0
const MODE_BUTTON_MIN_WIDTH := SIDEBAR_CONTROL_WIDTH
const MODE_ICON_BUTTON_SIZE := 32.0
const COMPACT_OPTION_CONTROL_MIN_WIDTH := SIDEBAR_CONTROL_WIDTH
const COMPACT_OPTION_LABEL_HEIGHT := 20.0
const COMPACT_OPTION_ROW_HEIGHT := 28.0
const OPTION_LABEL_FONT_SIZE := 13
const OPTION_VALUE_FONT_SIZE := 11
const SUB_OPTION_LABEL_FONT_SIZE := 11
const SUB_OPTION_CONTROL_WIDTH := 46.0
const OPTION_DIVIDER_MARGIN_TOP := 4
const OPTION_DIVIDER_MARGIN_BOTTOM := 2
const OPTION_DIVIDER_MARGIN_X := 7
const OPTION_DIVIDER_META := &"_phosprite_option_divider"
const SUB_OPTION_PANEL_NAMES: Array[StringName] = [
	&"DitherSettings",
	&"HueShiftingOptions",
	&"ColorReplaceOptions",
	&"FillOptions",
	&"FillPattern",
	&"RatioContainer",
	&"TransformButtonsContainer",
]
const CHECKBOX_HIT_PAD_X := 14.0
const CHECKBOX_HIT_PAD_Y := 2.0
const INLINE_CHECKBOX_META := &"_phosprite_inline_checkbox"
const INLINE_CHECKBOX_MIN_HEIGHT := 32.0
const INLINE_CHECKBOX_FONT_SIZE := 12
const INLINE_CHECKBOX_HIT_PAD_X := 3.0
const INLINE_CHECKBOX_HIT_PAD_Y := 6.0
const OPTION_POPUP_GAP := 6.0
const OPTION_POPUP_PANEL_MAX_WIDTH := 420.0
const OPTION_POPUP_LAST_HIDE_FRAME_META := &"_phosprite_last_hide_frame"
const OPTION_POPUP_LAST_HIDE_MSEC_META := &"_phosprite_last_hide_msec"
const OPTION_POPUP_SUPPRESS_OPEN_META := &"_phosprite_suppress_open"
const OPTION_POPUP_BOUND_META := &"_phosprite_bound_popups"
const OPTION_POPUP_HOOKED_META := &"_phosprite_hide_hooked"

const PRECISION_TOOL_DRAG_SENSITIVITY := 0.25
const PRECISION_BRUSH_SIZE_DRAG_SENSITIVITY := 0.1

var is_moving := false
var is_syncing := false
var kname: String
var tool_slot: Tools.Slot = null
var cursor_text := ""
## The 3D node we are currently drawing on, if there is any.
var drawing_on_3d_node: MeshInstance3D
## Used for drawing on 3D models. The Array contains an Image and the index of the surface.
var materials_3d: Dictionary[BaseMaterial3D, Array]

var _cursor := Vector2i(Vector2.INF)
var _stabilizer_center := Vector2.ZERO
var _draw_cache: Array[Vector2i] = []  ## For storing already drawn pixels
@warning_ignore("unused_private_class_variable")
var _for_frame := 0  ## Cache for which frame

# Only use _spacing_mode and _spacing variables (the others are set automatically)
# The _spacing_mode and _spacing values are to be CHANGED only in the tool scripts (e.g Pencil.gd)
var _spacing_mode := false  ## Enables spacing (continuous gaps between two strokes)
var _spacing := Vector2i.ZERO  ## Spacing between two strokes
var _stroke_dimensions := Vector2i.ONE  ## 2D vector containing _brush_size from Draw.gd
var _spacing_offset := Vector2i.ZERO  ## The initial error between position and position.snapped()
var _horizontal_option_layout := false
var _compact_option_layout := false
var _horizontal_child_state: Dictionary = {}
var _horizontal_original_order: Array[Node] = []
var _horizontal_spacers: Dictionary = {}
var _compact_direct_grid_columns: Dictionary = {}
# UI3 styling must not reuse the horizontal layout's order or visibility watchers.
var _compact_child_state: Dictionary = {}
var _compact_original_columns := 1
var _compact_original_color_visible := true
var _stacked_option_layout_prepared := false
@onready var color_rect := $ColorRect as ColorRect


func _ready() -> void:
	kname = name.replace(" ", "_").to_lower()
	if tool_slot.name == "Left tool":
		color_rect.color = Global.left_tool_color
	else:
		color_rect.color = Global.right_tool_color
	$Label.text = tr(Tools.tools[name].display_name)
	# Runtime tools prepare their option labels before entering the scene tree.
	# Keep this fallback for scenes created outside Tools.set_tool().
	prepare_stacked_option_layout()
	if not Themes.theme_switched.is_connected(_refresh_option_theme_colors):
		Themes.theme_switched.connect(_refresh_option_theme_colors)
	_refresh_option_theme_colors()
	load_config()


func prepare_stacked_option_layout() -> void:
	if _stacked_option_layout_prepared:
		return
	_stacked_option_layout_prepared = true
	add_theme_constant_override(&"v_separation", 2)
	_apply_stacked_option_layout(self)
	_insert_option_group_dividers()


## 返回当前工具是否在配置面板中拥有任何可见可配置项（无配置项的工具不弹出空白设置窗）。
func has_tool_options() -> bool:
	var header := get_node_or_null(^"Label")
	var pending := get_children()
	while not pending.is_empty():
		var child: Node = pending.pop_back()
		if child is not Control or child == color_rect or child == header:
			continue
		var control := child as Control
		if control.visible:
			if control.has_meta(OPTION_DIVIDER_META):
				continue
			if control is ValueSliderV2 or control is not Container:
				return true
			pending.append_array(control.get_children())
	return false


## 声明 UI3 左侧快捷栏所需控件规格；返回空数组则隐藏快捷栏。
func get_ui3_quick_controls_spec() -> Array[Dictionary]:
	return []


func _apply_stacked_option_layout(root: Node) -> void:
	for child in root.get_children():
		if child is ValueSlider:
			_configure_sidebar_value_slider(child)
			_stack_value_slider(child)
			continue
		if child is ValueSliderV2:
			_configure_sidebar_vector_slider(child)
			continue
		if child is CheckBox:
			_stack_checkbox(child)
			continue
		if child is CheckButton:
			(child as CheckButton).focus_mode = Control.FOCUS_NONE
			continue
		if child is OptionButton:
			_configure_sidebar_option_button(child)
			continue
		if child is ColorPickerButton:
			_configure_sidebar_color_picker_button(child)
			continue
		if child is Label:
			_configure_sidebar_label(child)
			continue
		if child is Button:
			_configure_sidebar_button(child)
			continue
		if child is HBoxContainer:
			child.alignment = BoxContainer.ALIGNMENT_CENTER
			(child as Control).size_flags_horizontal = Control.SIZE_EXPAND_FILL
			_apply_stacked_option_layout(child)
			continue
		if child is VBoxContainer:
			var vbox := child as VBoxContainer
			vbox.size_flags_horizontal = Control.SIZE_EXPAND_FILL
			if vbox.name in SUB_OPTION_PANEL_NAMES:
				_configure_sub_option_panel(vbox)
			else:
				vbox.add_theme_constant_override(&"separation", 2)
			_apply_stacked_option_layout(vbox)
			continue
		if child is HFlowContainer:
			(child as HFlowContainer).alignment = FlowContainer.ALIGNMENT_CENTER
			(child as Control).size_flags_horizontal = Control.SIZE_EXPAND_FILL
			_apply_stacked_option_layout(child)
			continue
		if child is GridContainer:
			var grid := child as GridContainer
			grid.size_flags_horizontal = (
				Control.SIZE_SHRINK_CENTER if grid.columns > 1 else Control.SIZE_EXPAND_FILL
			)
			_apply_stacked_option_layout(child)
			continue
		if child is Popup:
			_disable_popup_button_focus(child)
			continue
		if child is Container:
			_apply_stacked_option_layout(child)


func _disable_popup_button_focus(node: Node) -> void:
	for child in node.get_children():
		if child is BaseButton:
			(child as BaseButton).focus_mode = Control.FOCUS_NONE
		_disable_popup_button_focus(child)


func _configure_sidebar_value_slider(slider: ValueSlider) -> void:
	slider.allow_text_input = false
	slider.prefix = _strip_option_colon(slider.prefix)
	slider.configure_tool_vertical_drag()
	slider.drag_sensitivity = _tool_drag_sensitivity(slider)
	slider.size_flags_horizontal = Control.SIZE_SHRINK_CENTER
	var target_width := (
		SUB_OPTION_CONTROL_WIDTH if _is_inside_sub_option_panel(slider) else SIDEBAR_CONTROL_WIDTH
	)
	slider.custom_minimum_size = Vector2(
		target_width, maxf(slider.custom_minimum_size.y, SIDEBAR_VALUE_CONTROL_HEIGHT)
	)


func _configure_sidebar_vector_slider(slider: ValueSliderV2) -> void:
	slider.grid_columns = 1
	var component_width := SIDEBAR_CONTROL_WIDTH
	if slider.show_ratio:
		slider.add_theme_constant_override(&"separation", 2)
		component_width = SIDEBAR_CONTROL_WIDTH - 18.0
	slider.slider_min_size = Vector2(component_width, SIDEBAR_VALUE_CONTROL_HEIGHT)
	slider.size_flags_horizontal = Control.SIZE_SHRINK_CENTER
	for component in slider.get_sliders():
		_configure_sidebar_value_slider(component)
		component.custom_minimum_size.x = component_width


func _configure_sidebar_option_button(option: OptionButton) -> void:
	option.focus_mode = Control.FOCUS_NONE
	option.fit_to_longest_item = false
	option.clip_text = true
	option.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
	option.alignment = HORIZONTAL_ALIGNMENT_CENTER
	option.icon_alignment = HORIZONTAL_ALIGNMENT_CENTER
	option.add_theme_font_size_override(&"font_size", OPTION_VALUE_FONT_SIZE)
	option.size_flags_horizontal = Control.SIZE_SHRINK_CENTER
	var target_width := (
		SUB_OPTION_CONTROL_WIDTH if _is_inside_sub_option_panel(option) else SIDEBAR_CONTROL_WIDTH
	)
	option.custom_minimum_size = Vector2(
		target_width, maxf(option.custom_minimum_size.y, maxf(COMPACT_OPTION_ROW_HEIGHT, 32.0))
	)
	var popup := option.get_popup()
	if is_instance_valid(popup):
		# 下拉弹层不受窄侧栏宽度的截断约束，展宽以确保完整显示中文短语。
		popup.min_size.x = maxi(popup.min_size.x, 168)
		if not popup.has_meta(&"_phosprite_wide_popup_hooked"):
			popup.set_meta(&"_phosprite_wide_popup_hooked", true)
			popup.about_to_popup.connect(
				func() -> void:
					if is_instance_valid(popup):
						popup.min_size.x = maxi(popup.min_size.x, 168)
						popup.size.x = maxi(popup.size.x, 168)
			)


func _configure_sidebar_color_picker_button(button: ColorPickerButton) -> void:
	button.focus_mode = Control.FOCUS_NONE
	button.size_flags_horizontal = Control.SIZE_SHRINK_CENTER
	var target_width := (
		SUB_OPTION_CONTROL_WIDTH if _is_inside_sub_option_panel(button) else SIDEBAR_CONTROL_WIDTH
	)
	button.custom_minimum_size = Vector2(target_width, maxf(button.custom_minimum_size.y, 32.0))


func _configure_sidebar_label(label: Label) -> void:
	label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	label.text = _strip_option_colon(label.text)
	# Text may describe a long tool name/setting; never widen the shared sidebar.
	label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	label.custom_minimum_size.x = 0.0
	var is_sub := _is_inside_sub_option_panel(label)
	label.add_theme_font_size_override(
		&"font_size", SUB_OPTION_LABEL_FONT_SIZE if is_sub else OPTION_LABEL_FONT_SIZE
	)
	if is_sub:
		var sub_color := _resolve_scheme_b_color(&"text_muted", Color(0.43, 0.41, 0.37, 1.0))
		label.add_theme_color_override(&"font_color", sub_color)
	label.size_flags_horizontal = Control.SIZE_EXPAND_FILL


func _is_inside_sub_option_panel(node: Node) -> bool:
	var parent := node.get_parent()
	while parent != null and parent != self:
		if parent.name in SUB_OPTION_PANEL_NAMES:
			return true
		parent = parent.get_parent()
	return false


func _resolve_scheme_b_color(token: StringName, fallback: Color) -> Color:
	var mode := PhospriteStage4Chrome.active_mode()
	if mode != PhospriteTokens.LEGACY:
		return PhospriteTokens.color(mode, token)
	return fallback


func _configure_sub_option_panel(panel: VBoxContainer) -> void:
	panel.add_theme_constant_override(&"separation", 4)
	var draw_cb := Callable(self, "_draw_sub_option_accent").bind(panel)
	if not panel.draw.is_connected(draw_cb):
		panel.draw.connect(draw_cb)


func _draw_sub_option_accent(panel: VBoxContainer) -> void:
	if not is_instance_valid(panel) or panel.size.y < 6.0:
		return
	var accent := _resolve_scheme_b_color(&"accent_primary", Color(0.91, 0.36, 0.25, 1.0))
	panel.draw_rect(Rect2(1.0, 2.0, 2.0, panel.size.y - 4.0), accent)


func _insert_option_group_dividers() -> void:
	_insert_dividers_in_container(self, true)
	var brush := get_node_or_null(^"Brush") as VBoxContainer
	if brush != null:
		_insert_dividers_in_container(brush, false)


func _insert_dividers_in_container(container: Container, is_root: bool) -> void:
	var header := get_node_or_null(^"Label") as Control
	var targets: Array[Control] = []
	var saw_first_group := false
	for child in container.get_children():
		if child is not Control:
			continue
		var control := child as Control
		if control == color_rect or control == header or control.has_meta(OPTION_DIVIDER_META):
			continue
		if control.name in SUB_OPTION_PANEL_NAMES:
			continue
		var is_inline_toggle := (
			is_root and control is CheckBox and bool(control.get_meta(INLINE_CHECKBOX_META, false))
		)
		if control is Label or is_inline_toggle:
			if saw_first_group:
				targets.append(control)
			else:
				saw_first_group = true
		elif is_root and not saw_first_group:
			saw_first_group = true
	for target in targets:
		_insert_divider_before(container, target)


func _insert_divider_before(container: Container, target: Control) -> void:
	var divider_name := StringName("%sGroupDivider" % target.name)
	if container.get_node_or_null(NodePath(divider_name)) != null:
		return
	var wrapper := MarginContainer.new()
	wrapper.name = divider_name
	wrapper.set_meta(OPTION_DIVIDER_META, true)
	wrapper.mouse_filter = Control.MOUSE_FILTER_IGNORE
	wrapper.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	wrapper.add_theme_constant_override(&"margin_top", OPTION_DIVIDER_MARGIN_TOP)
	wrapper.add_theme_constant_override(&"margin_bottom", OPTION_DIVIDER_MARGIN_BOTTOM)
	wrapper.add_theme_constant_override(&"margin_left", OPTION_DIVIDER_MARGIN_X)
	wrapper.add_theme_constant_override(&"margin_right", OPTION_DIVIDER_MARGIN_X)
	var line := ColorRect.new()
	line.mouse_filter = Control.MOUSE_FILTER_IGNORE
	line.custom_minimum_size = Vector2(0.0, 1.0)
	line.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	line.color = _resolve_scheme_b_color(&"border_subtle", Color(0.55, 0.52, 0.48, 0.45))
	wrapper.add_child(line)
	wrapper.visible = target.visible
	container.add_child(wrapper)
	container.move_child(wrapper, target.get_index())
	target.visibility_changed.connect(
		func():
			if is_instance_valid(wrapper):
				wrapper.visible = target.visible
	)


func _configure_sidebar_button(button: Button) -> void:
	button.focus_mode = Control.FOCUS_NONE
	# Keep embedded brush/pattern preview buttons centered at their exact 32x32 square size.
	if (
		button.text.is_empty()
		and button.icon == null
		and (
			button.get_node_or_null(^"Texture") is TextureRect
			or button.get_node_or_null(^"Texture2D") is TextureRect
		)
	):
		button.size_flags_horizontal = Control.SIZE_SHRINK_CENTER
		button.custom_minimum_size = Vector2(32.0, 32.0)
		return
	# Keep embedded TextureRect icon buttons (Transform, Confirm, Text style/align/AA)
	# centered without stretching or widening the narrow sidebar.
	if (
		button.text.is_empty()
		and button.icon == null
		and button.get_node_or_null(^"TextureRect") is TextureRect
	):
		button.size_flags_horizontal = Control.SIZE_SHRINK_CENTER
		var parent := button.get_parent()
		if parent is HBoxContainer or parent is GridContainer:
			button.custom_minimum_size = Vector2(24.0, maxf(button.custom_minimum_size.y, 24.0))
		else:
			button.custom_minimum_size = Vector2(32.0, 32.0)
		return
	# Icon-only mode buttons should not inherit the wide text-button minimum.
	# The shrink flag prevents VBox containers from stretching them horizontally.
	if button.button_group != null and button.icon != null and button.text.is_empty():
		button.size_flags_horizontal = Control.SIZE_SHRINK_CENTER
		button.custom_minimum_size = Vector2.ONE * MODE_ICON_BUTTON_SIZE
		button.clip_text = true
		return
	if button.button_group != null:
		button.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		button.alignment = HORIZONTAL_ALIGNMENT_CENTER
		button.clip_text = true
		button.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
		button.custom_minimum_size.x = minf(
			maxf(button.custom_minimum_size.x, MODE_BUTTON_MIN_WIDTH), SIDEBAR_CONTROL_WIDTH
		)
		if button.tooltip_text.is_empty() and not button.text.is_empty():
			button.tooltip_text = button.text
		return
	button.alignment = HORIZONTAL_ALIGNMENT_CENTER
	button.icon_alignment = HORIZONTAL_ALIGNMENT_CENTER
	button.size_flags_horizontal = (
		Control.SIZE_EXPAND_FILL if button.icon == null else Control.SIZE_SHRINK_CENTER
	)
	button.clip_text = true
	button.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
	var btn_font_size := 11 if button.icon == null and button.text.length() >= 4 else 12
	button.add_theme_font_size_override(&"font_size", btn_font_size)
	if button.icon != null and not button.text.is_empty():
		button.custom_minimum_size.x = SIDEBAR_CONTROL_WIDTH
	elif button.icon == null and not button.text.is_empty():
		button.custom_minimum_size = Vector2(0.0, maxf(button.custom_minimum_size.y, 26.0))


func _tool_drag_sensitivity(slider: ValueSlider) -> float:
	if String(name) in ["Pencil", "Eraser"]:
		if slider.name == &"BrushSize":
			return PRECISION_BRUSH_SIZE_DRAG_SENSITIVITY
		return PRECISION_TOOL_DRAG_SENSITIVITY
	return 1.0


func _stack_value_slider(slider: ValueSlider) -> void:
	if not _is_stacked_option_parent(slider.get_parent()):
		return
	var label_text := slider.prefix.strip_edges()
	if label_text.is_empty():
		return
	_insert_stacked_option_label(slider, label_text)
	slider.prefix = ""
	slider.size_flags_horizontal = Control.SIZE_SHRINK_CENTER
	slider.custom_minimum_size.x = (
		SUB_OPTION_CONTROL_WIDTH if _is_inside_sub_option_panel(slider) else SIDEBAR_CONTROL_WIDTH
	)


func _stack_checkbox(checkbox: CheckBox) -> void:
	checkbox.focus_mode = Control.FOCUS_NONE
	if bool(checkbox.get_meta(INLINE_CHECKBOX_META, false)):
		_configure_inline_checkbox(checkbox)
		return
	checkbox.add_theme_font_size_override(&"font_size", OPTION_LABEL_FONT_SIZE)
	_apply_checkbox_hit_padding(checkbox)
	if not _is_stacked_option_parent(checkbox.get_parent()):
		return
	var label_text := checkbox.text.strip_edges()
	if label_text.is_empty():
		return
	_insert_stacked_option_label(checkbox, label_text)
	checkbox.text = ""
	checkbox.size_flags_horizontal = Control.SIZE_SHRINK_CENTER
	checkbox.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	checkbox.custom_minimum_size = Vector2.ZERO


func _configure_inline_checkbox(checkbox: CheckBox) -> void:
	checkbox.focus_mode = Control.FOCUS_NONE
	checkbox.text = _format_option_label(checkbox.text)
	checkbox.alignment = HORIZONTAL_ALIGNMENT_LEFT
	checkbox.icon_alignment = HORIZONTAL_ALIGNMENT_LEFT
	checkbox.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	checkbox.clip_text = false
	checkbox.text_overrun_behavior = TextServer.OVERRUN_NO_TRIMMING
	checkbox.add_theme_font_size_override(&"font_size", INLINE_CHECKBOX_FONT_SIZE)
	checkbox.add_theme_constant_override(&"h_separation", 4)
	checkbox.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	checkbox.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	checkbox.custom_minimum_size = Vector2(
		SIDEBAR_CONTROL_WIDTH, maxf(checkbox.custom_minimum_size.y, INLINE_CHECKBOX_MIN_HEIGHT)
	)
	var hit_style := StyleBoxEmpty.new()
	hit_style.content_margin_left = INLINE_CHECKBOX_HIT_PAD_X
	hit_style.content_margin_right = INLINE_CHECKBOX_HIT_PAD_X
	hit_style.content_margin_top = INLINE_CHECKBOX_HIT_PAD_Y
	hit_style.content_margin_bottom = INLINE_CHECKBOX_HIT_PAD_Y
	for style_name: StringName in [
		&"normal", &"hover", &"pressed", &"hover_pressed", &"disabled", &"focus"
	]:
		checkbox.add_theme_stylebox_override(style_name, hit_style)
	_sync_checkbox_text_colors(checkbox)


func _sync_checkbox_text_colors(checkbox: CheckBox) -> void:
	var mode := PhospriteStage4Chrome.active_mode()
	var keys: Array[StringName] = [
		&"font_color",
		&"font_hover_color",
		&"font_pressed_color",
		&"font_hover_pressed_color",
		&"font_focus_color",
	]
	if mode != PhospriteTokens.LEGACY:
		var ink := PhospriteTokens.color(mode, &"text_primary")
		for key in keys:
			checkbox.add_theme_color_override(key, ink)
		checkbox.add_theme_color_override(
			&"font_disabled_color", PhospriteTokens.color(mode, &"text_muted")
		)
	else:
		for key in keys:
			checkbox.remove_theme_color_override(key)
		checkbox.remove_theme_color_override(&"font_disabled_color")


func _refresh_option_theme_colors() -> void:
	_refresh_option_theme_colors_in(self)


func _refresh_option_theme_colors_in(node: Node) -> void:
	for child in node.get_children():
		if child is CheckBox:
			_sync_checkbox_text_colors(child as CheckBox)
		_refresh_option_theme_colors_in(child)


static func bind_option_popup_toggle(anchor: BaseButton, popup: Popup) -> void:
	if not is_instance_valid(anchor) or not is_instance_valid(popup):
		return
	if not bool(popup.get_meta(OPTION_POPUP_HOOKED_META, false)):
		popup.set_meta(OPTION_POPUP_HOOKED_META, true)
		popup.popup_hide.connect(
			func() -> void:
				if is_instance_valid(popup):
					popup.set_meta(OPTION_POPUP_LAST_HIDE_FRAME_META, Engine.get_process_frames())
					popup.set_meta(OPTION_POPUP_LAST_HIDE_MSEC_META, Time.get_ticks_msec())
		)
	var bound: Array = anchor.get_meta(OPTION_POPUP_BOUND_META, [])
	if popup in bound:
		return
	bound.append(popup)
	anchor.set_meta(OPTION_POPUP_BOUND_META, bound)
	anchor.button_down.connect(
		func() -> void:
			if not is_instance_valid(anchor) or not is_instance_valid(popup):
				return
			var hid_same_frame := (
				int(popup.get_meta(OPTION_POPUP_LAST_HIDE_FRAME_META, -99))
				== Engine.get_process_frames()
			)
			var hid_over_anchor := (
				(
					(
						Time.get_ticks_msec()
						- int(popup.get_meta(OPTION_POPUP_LAST_HIDE_MSEC_META, -9999))
					)
					<= 32
				)
				and anchor.get_global_rect().has_point(anchor.get_global_mouse_position())
			)
			if popup.visible or hid_same_frame or hid_over_anchor:
				anchor.set_meta(OPTION_POPUP_SUPPRESS_OPEN_META, true)
				if popup.visible:
					popup.hide()
	)
	anchor.button_up.connect(
		func() -> void:
			(
				(func() -> void:
					if is_instance_valid(anchor):
						anchor.set_meta(OPTION_POPUP_SUPPRESS_OPEN_META, false))
				. call_deferred()
			)
	)


static func should_close_or_suppress_option_popup(popup: Popup, anchor: BaseButton) -> bool:
	if not is_instance_valid(popup):
		return true
	if is_instance_valid(anchor) and bool(anchor.get_meta(OPTION_POPUP_SUPPRESS_OPEN_META, false)):
		anchor.set_meta(OPTION_POPUP_SUPPRESS_OPEN_META, false)
		return true
	if popup.visible:
		popup.hide()
		return true
	return false


static func compute_option_popup_rect(popup: Popup, anchor: Control) -> Rect2i:
	var content_min := (
		popup.get_contents_minimum_size() if is_instance_valid(popup) else Vector2.ZERO
	)
	var pop_size := (
		Vector2(popup.size).max(content_min) if is_instance_valid(popup) else Vector2(220, 120)
	)
	var anchor_rect := anchor.get_global_rect() if is_instance_valid(anchor) else Rect2()
	var panel_rect := anchor_rect
	var cur := anchor.get_parent() if is_instance_valid(anchor) else null
	while cur is Control:
		var ctrl := cur as Control
		var rect := ctrl.get_global_rect()
		if rect.size.x > OPTION_POPUP_PANEL_MAX_WIDTH:
			break
		if rect.size.x >= panel_rect.size.x:
			panel_rect = rect
		cur = cur.get_parent()
	var pos := Vector2(
		maxf(anchor_rect.end.x, panel_rect.end.x) + OPTION_POPUP_GAP, anchor_rect.position.y
	)
	var tree := anchor.get_tree() if is_instance_valid(anchor) else null
	var vp := tree.root if tree != null else null
	if vp != null:
		var vp_rect := vp.get_visible_rect()
		if vp_rect.size.x > 0.0 and vp_rect.size.y > 0.0:
			var right_limit := vp_rect.end.x - 8.0
			if pos.x + pop_size.x > right_limit:
				var left_x := (
					minf(anchor_rect.position.x, panel_rect.position.x)
					- pop_size.x
					- OPTION_POPUP_GAP
				)
				if left_x >= vp_rect.position.x + 8.0:
					pos.x = left_x
				else:
					pos.x = clampf(
						pos.x,
						vp_rect.position.x + 8.0,
						maxf(vp_rect.position.x + 8.0, right_limit - pop_size.x)
					)
			pos.y = clampf(
				pos.y,
				vp_rect.position.y + 8.0,
				maxf(vp_rect.position.y + 8.0, vp_rect.end.y - pop_size.y - 8.0)
			)
	return Rect2i(Vector2i(pos.round()), Vector2i(pop_size.round()))


static func toggle_option_popup_right(popup: Popup, anchor: BaseButton) -> void:
	if not is_instance_valid(popup) or not is_instance_valid(anchor):
		return
	bind_option_popup_toggle(anchor, popup)
	if should_close_or_suppress_option_popup(popup, anchor):
		return
	popup.popup_on_parent(compute_option_popup_rect(popup, anchor))


func _apply_checkbox_hit_padding(checkbox: CheckBox) -> void:
	var hit_style := StyleBoxEmpty.new()
	hit_style.content_margin_left = CHECKBOX_HIT_PAD_X
	hit_style.content_margin_right = CHECKBOX_HIT_PAD_X
	hit_style.content_margin_top = CHECKBOX_HIT_PAD_Y
	hit_style.content_margin_bottom = CHECKBOX_HIT_PAD_Y
	for style_name: StringName in [
		&"normal", &"hover", &"pressed", &"hover_pressed", &"disabled", &"focus"
	]:
		checkbox.add_theme_stylebox_override(style_name, hit_style)


func _on_stacked_checkbox_label_gui_input(event: InputEvent, checkbox: CheckBox) -> void:
	if not is_instance_valid(checkbox) or checkbox.disabled:
		return
	if event is InputEventScreenTouch:
		var touch := event as InputEventScreenTouch
		if touch.pressed and not touch.canceled:
			checkbox.button_pressed = not checkbox.button_pressed
			if get_viewport() != null:
				get_viewport().set_input_as_handled()
		return
	if event is InputEventMouseButton and event.device != InputEvent.DEVICE_ID_EMULATION:
		var mb := event as InputEventMouseButton
		if mb.button_index == MOUSE_BUTTON_LEFT and mb.pressed:
			checkbox.button_pressed = not checkbox.button_pressed
			if get_viewport() != null:
				get_viewport().set_input_as_handled()


func _is_stacked_option_parent(parent: Node) -> bool:
	return parent == self or parent is VBoxContainer


func _insert_stacked_option_label(control: Control, raw_text: String) -> void:
	var parent := control.get_parent()
	if parent == null:
		return
	var label := Label.new()
	label.name = StringName("%sOptionLabel" % control.name)
	label.text = _format_option_label(raw_text)
	label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	var is_sub := _is_inside_sub_option_panel(control)
	label.add_theme_font_size_override(
		&"font_size", SUB_OPTION_LABEL_FONT_SIZE if is_sub else OPTION_LABEL_FONT_SIZE
	)
	if is_sub:
		var sub_color := _resolve_scheme_b_color(&"text_muted", Color(0.43, 0.41, 0.37, 1.0))
		label.add_theme_color_override(&"font_color", sub_color)
	label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	label.custom_minimum_size.x = 0.0
	label.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	if control is CheckBox:
		label.custom_minimum_size.y = 0.0
		label.mouse_filter = Control.MOUSE_FILTER_STOP
		label.mouse_default_cursor_shape = Control.CURSOR_POINTING_HAND
		label.gui_input.connect(_on_stacked_checkbox_label_gui_input.bind(control as CheckBox))
	else:
		label.mouse_filter = Control.MOUSE_FILTER_IGNORE
	label.visible = control.visible
	parent.add_child(label)
	parent.move_child(label, control.get_index())
	control.visibility_changed.connect(
		func():
			if is_instance_valid(label):
				label.visible = control.visible
	)


func set_compact_option_layout(enabled: bool) -> void:
	if _compact_option_layout == enabled:
		return
	if enabled and _horizontal_option_layout:
		set_horizontal_option_layout(false)
	_compact_option_layout = enabled
	if enabled:
		_compact_original_columns = columns
		_compact_original_color_visible = color_rect.visible
		color_rect.visible = false
		_apply_compact_direct_grid_layout()
		_rebuild_compact_option_layout()
	else:
		_restore_compact_direct_grid_layout()
		_restore_compact_option_layout()


func is_compact_option_layout() -> bool:
	return _compact_option_layout


func set_horizontal_option_layout(enabled: bool) -> void:
	if _horizontal_option_layout == enabled:
		if enabled:
			_rebuild_horizontal_option_layout()
		return
	if enabled and _compact_option_layout:
		set_compact_option_layout(false)
	_horizontal_option_layout = enabled
	if enabled:
		_capture_horizontal_option_layout()
		_rebuild_horizontal_option_layout()
	else:
		_restore_vertical_option_layout(true)


func is_horizontal_option_layout() -> bool:
	return _horizontal_option_layout


func _capture_horizontal_option_layout() -> void:
	_horizontal_child_state.clear()
	_horizontal_original_order.clear()
	for child in get_children():
		if child is not Control:
			continue
		var control := child as Control
		_horizontal_original_order.append(control)
		var state := {
			"horizontal": control.size_flags_horizontal,
			"vertical": control.size_flags_vertical,
			"stretch_ratio": control.size_flags_stretch_ratio,
			"minimum": control.custom_minimum_size,
		}
		if control is Label:
			var label := control as Label
			state["horizontal_alignment"] = label.horizontal_alignment
			state["vertical_alignment"] = label.vertical_alignment
			state["autowrap_mode"] = label.autowrap_mode
			state["clip_text"] = label.clip_text
			state["text_overrun_behavior"] = label.text_overrun_behavior
		_horizontal_child_state[control] = state
		if control != color_rect and control != $Label:
			var callback := Callable(self, "_on_horizontal_child_visibility_changed")
			if not control.visibility_changed.is_connected(callback):
				control.visibility_changed.connect(callback)
	if is_instance_valid(color_rect):
		color_rect.visible = false
	columns = 1


func _restore_vertical_option_layout(restore_order: bool) -> void:
	for spacer in _horizontal_spacers.values():
		if is_instance_valid(spacer):
			spacer.queue_free()
	_horizontal_spacers.clear()
	columns = 1
	for child in _horizontal_original_order:
		if not is_instance_valid(child):
			continue
		if restore_order:
			move_child(child, get_child_count() - 1)
		var control := child as Control
		var state := _horizontal_child_state.get(control, {}) as Dictionary
		control.size_flags_horizontal = int(state.get("horizontal", Control.SIZE_FILL))
		control.size_flags_vertical = int(state.get("vertical", Control.SIZE_FILL))
		control.size_flags_stretch_ratio = float(state.get("stretch_ratio", 1.0))
		control.custom_minimum_size = state.get("minimum", control.custom_minimum_size)
		if control is Label:
			var label := control as Label
			label.horizontal_alignment = int(
				state.get("horizontal_alignment", HORIZONTAL_ALIGNMENT_LEFT)
			)
			label.vertical_alignment = int(state.get("vertical_alignment", VERTICAL_ALIGNMENT_TOP))
			label.autowrap_mode = int(state.get("autowrap_mode", TextServer.AUTOWRAP_OFF))
			label.clip_text = bool(state.get("clip_text", false))
			label.text_overrun_behavior = int(
				state.get("text_overrun_behavior", TextServer.OVERRUN_NO_TRIMMING)
			)
	if is_instance_valid(color_rect):
		color_rect.visible = true
	_horizontal_child_state.clear()
	_horizontal_original_order.clear()


func _on_horizontal_child_visibility_changed() -> void:
	if _horizontal_option_layout:
		_rebuild_horizontal_option_layout.call_deferred()


func _rebuild_horizontal_option_layout() -> void:
	if not _horizontal_option_layout:
		return
	var header := $Label as Control
	var candidates: Array[Control] = []
	for child in _horizontal_original_order:
		if not is_instance_valid(child) or child == color_rect or child == header:
			continue
		if child.has_meta(OPTION_DIVIDER_META):
			child.visible = false
			continue
		candidates.append(child as Control)

	var groups: Array[Dictionary] = []
	var index := 0
	while index < candidates.size():
		var node := candidates[index]
		if node is Label and index + 1 < candidates.size() and candidates[index + 1] is not Label:
			groups.append({"title": node, "control": candidates[index + 1]})
			index += 2
		else:
			groups.append({"title": null, "control": node})
			index += 1

	var active_groups: Array[Dictionary] = []
	for group in groups:
		var control := group["control"] as Control
		var title := group["title"] as Control
		if title != null:
			title.visible = control.visible
		if control.visible:
			active_groups.append(group)

	for spacer in _horizontal_spacers.values():
		if is_instance_valid(spacer):
			spacer.visible = false

	columns = maxi(1, active_groups.size())
	var first_row: Array[Control] = []
	var second_row: Array[Control] = []
	for group in active_groups:
		var control := group["control"] as Control
		var title := group["title"] as Control
		if title == null:
			var spacer := _horizontal_spacers.get(control) as Control
			if not is_instance_valid(spacer):
				spacer = Control.new()
				spacer.name = StringName("%sHorizontalTitleSpacer" % control.name)
				spacer.mouse_filter = Control.MOUSE_FILTER_IGNORE
				add_child(spacer)
				_horizontal_spacers[control] = spacer
			spacer.visible = true
			title = spacer
		title.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		title.size_flags_vertical = Control.SIZE_SHRINK_CENTER
		control.size_flags_horizontal = Control.SIZE_SHRINK_CENTER
		control.size_flags_vertical = Control.SIZE_SHRINK_BEGIN
		first_row.append(title)
		second_row.append(control)

	var position := 0
	for node in first_row:
		move_child(node, position)
		position += 1
	for node in second_row:
		move_child(node, position)
		position += 1


func _apply_compact_direct_grid_layout() -> void:
	for child in get_children():
		if child is not GridContainer:
			continue
		var grid := child as GridContainer
		if not _compact_direct_grid_columns.has(grid):
			_compact_direct_grid_columns[grid] = grid.columns
		grid.columns = 1


func _restore_compact_direct_grid_layout() -> void:
	for raw_grid: Variant in _compact_direct_grid_columns:
		var grid := raw_grid as GridContainer
		if is_instance_valid(grid):
			grid.columns = int(_compact_direct_grid_columns[raw_grid])
	_compact_direct_grid_columns.clear()


func _rebuild_compact_option_layout() -> void:
	if not _compact_option_layout:
		return
	# Every tool scene already has a single-column root. Apply each style once.
	# Never move children or attach visibility observers to a live tool.
	columns = 1
	var header := $Label as Control
	for child in get_children():
		if child is not Control or child == color_rect or child == header:
			continue
		var control := child as Control
		if control.has_meta(OPTION_DIVIDER_META):
			continue
		if not _compact_child_state.has(control):
			var state := {
				"horizontal": control.size_flags_horizontal,
				"vertical": control.size_flags_vertical,
				"stretch_ratio": control.size_flags_stretch_ratio,
				"minimum": control.custom_minimum_size,
			}
			if control is Label:
				var label := control as Label
				state["horizontal_alignment"] = label.horizontal_alignment
				state["vertical_alignment"] = label.vertical_alignment
				state["autowrap_mode"] = label.autowrap_mode
				state["clip_text"] = label.clip_text
				state["text_overrun_behavior"] = label.text_overrun_behavior
			_compact_child_state[control] = state
		var original := _compact_child_state[control] as Dictionary
		var minimum := original["minimum"] as Vector2
		if control is Label:
			var label := control as Label
			label.custom_minimum_size = Vector2(0.0, maxf(minimum.y, COMPACT_OPTION_LABEL_HEIGHT))
			label.size_flags_horizontal = Control.SIZE_EXPAND_FILL
			label.size_flags_vertical = Control.SIZE_SHRINK_CENTER
			label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
			label.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
			label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
			label.clip_text = false
			label.text_overrun_behavior = TextServer.OVERRUN_NO_TRIMMING
		elif control is CheckBox:
			if bool(control.get_meta(INLINE_CHECKBOX_META, false)):
				control.custom_minimum_size = Vector2(
					COMPACT_OPTION_CONTROL_MIN_WIDTH, maxf(minimum.y, INLINE_CHECKBOX_MIN_HEIGHT)
				)
				control.size_flags_horizontal = Control.SIZE_EXPAND_FILL
				control.size_flags_vertical = Control.SIZE_SHRINK_CENTER
			else:
				control.custom_minimum_size = Vector2.ZERO
				control.size_flags_horizontal = Control.SIZE_SHRINK_CENTER
				control.size_flags_vertical = Control.SIZE_SHRINK_CENTER
		else:
			# UI3 shares UI1/UI4's 54px control footprint. Legacy tool scenes may
			# request wider minima, which must not stretch the compact column.
			control.custom_minimum_size = Vector2(
				COMPACT_OPTION_CONTROL_MIN_WIDTH, maxf(minimum.y, COMPACT_OPTION_ROW_HEIGHT)
			)
			control.size_flags_horizontal = Control.SIZE_EXPAND_FILL
			control.size_flags_vertical = Control.SIZE_SHRINK_CENTER


func _restore_compact_option_layout() -> void:
	for raw_control: Variant in _compact_child_state:
		var control := raw_control as Control
		if not is_instance_valid(control):
			continue
		var state := _compact_child_state[raw_control] as Dictionary
		control.size_flags_horizontal = int(state["horizontal"])
		control.size_flags_vertical = int(state["vertical"])
		control.size_flags_stretch_ratio = float(state["stretch_ratio"])
		control.custom_minimum_size = state["minimum"] as Vector2
		if control is Label:
			var label := control as Label
			label.horizontal_alignment = int(state["horizontal_alignment"])
			label.vertical_alignment = int(state["vertical_alignment"])
			label.autowrap_mode = int(state["autowrap_mode"])
			label.clip_text = bool(state["clip_text"])
			label.text_overrun_behavior = int(state["text_overrun_behavior"])
	_compact_child_state.clear()
	columns = _compact_original_columns
	if is_instance_valid(color_rect):
		color_rect.visible = _compact_original_color_visible


func _format_option_label(raw_text: String) -> String:
	return _strip_option_colon(raw_text)


func _strip_option_colon(raw_text: String) -> String:
	var label_text := raw_text.strip_edges()
	if label_text.length() > 1 and (label_text.ends_with(":") or label_text.ends_with("：")):
		return label_text.left(-1)
	return label_text


func save_config() -> void:
	var config := get_config()
	Global.config_cache.set_value(tool_slot.kname, kname, config)
	if not is_syncing:  # If the tool isn't busy syncing with another tool.
		Tools.config_changed.emit(tool_slot.button, config)


func load_config() -> void:
	var value = Global.config_cache.get_value(tool_slot.kname, kname, {})
	set_config(value)
	update_config()


func get_config() -> Dictionary:
	return {}


func set_config(_config: Dictionary) -> void:
	pass


func update_config() -> void:
	pass


func draw_start(pos: Vector2i) -> void:
	_stabilizer_center = pos
	_draw_cache = []
	is_moving = true
	Global.current_project.can_undo = false
	_spacing_offset = _get_spacing_offset(pos)


func draw_move(pos: Vector2i) -> void:
	# This can happen if the user switches between tools with a shortcut
	# while using another tool
	if !is_moving:
		draw_start(pos)


func draw_end(_pos: Vector2i) -> void:
	is_moving = false
	_draw_cache = []
	var project: Project = Global.current_project
	project.can_undo = true


## Manages conversion of global palettes into local if a drawable tool is used.
func manage_undo_redo_palettes() -> void:
	var palette_in_focus := Palettes.current_palette
	if not is_instance_valid(palette_in_focus):
		return
	var palette_has_color := Palettes.current_palette.has_theme_color(tool_slot.color)
	if not palette_in_focus.is_project_palette and Global.global_palettes_readonly:
		# Make a project copy of the palette if it has (or about to have) the color
		# and is still global (in readonly mode).
		if palette_has_color or Palettes.auto_add_colors:
			palette_in_focus = palette_in_focus.duplicate()
			Palettes.undo_redo_add_palette(palette_in_focus, false)
	if Palettes.auto_add_colors and not palette_has_color:
		# Get an estimate of where the color will end up (used for undo).
		if not palette_in_focus.is_project_palette:  # Read-only mode disabled.
			palette_in_focus.add_color(tool_slot.color, 0)
			Global.palette_panel_updated.emit()
		else:
			var index := 0
			var color_max: int = palette_in_focus.colors_max
			# If palette is full, automatically increase the palette height.
			if palette_in_focus.is_full():
				color_max = palette_in_focus.width * (palette_in_focus.height + 1)
			for i in range(0, color_max):
				if not palette_in_focus.colors.has(i):
					index = i
					break
			var undo_redo := (Global.current_project as Project).undo_redo
			undo_redo.add_do_method(palette_in_focus.add_color.bind(tool_slot.color, 0))
			undo_redo.add_undo_method(palette_in_focus.remove_color.bind(index))
			undo_redo.add_do_method(func(): Global.palette_panel_updated.emit())
			undo_redo.add_undo_method(func(): Global.palette_panel_updated.emit())


func cancel_tool() -> void:
	is_moving = false
	_draw_cache = []
	Global.current_project.can_undo = true


func get_cell_position(pos: Vector2i) -> Vector2i:
	var tile_pos := Vector2i.ZERO
	if Global.current_project.get_current_cel() is not CelTileMap:
		return tile_pos
	var cel := (Global.current_project as Project).get_current_cel() as CelTileMap
	tile_pos = cel.get_cell_position(pos)
	return tile_pos


func cursor_move(pos: Vector2i) -> void:
	_cursor = pos
	if _spacing_mode and is_moving:
		_cursor = get_spacing_position(pos)


func get_spacing_position(pos: Vector2i) -> Vector2i:
	# spacing_factor is the distance the mouse needs to get snapped by in order
	# to keep a space "_spacing" between two strokes of dimensions "_stroke_dimensions"
	var spacing_factor := _stroke_dimensions + _spacing
	var snap_pos := Vector2(pos.snapped(spacing_factor) + _spacing_offset)

	# keeping snap_pos as is would have been fine but this adds extra accuracy as to
	# which snap point (from the list below) is closest to mouse and occupy THAT point
	var t_l := snap_pos + Vector2(-spacing_factor.x, -spacing_factor.y)
	var t_c := snap_pos + Vector2(0, -spacing_factor.y)  # t_c is for "top centre" and so on...
	var t_r := snap_pos + Vector2(spacing_factor.x, -spacing_factor.y)
	var m_l := snap_pos + Vector2(-spacing_factor.x, 0)
	var m_c := snap_pos
	var m_r := snap_pos + Vector2(spacing_factor.x, 0)
	var b_l := snap_pos + Vector2(-spacing_factor.x, spacing_factor.y)
	var b_c := snap_pos + Vector2(0, spacing_factor.y)
	var b_r := snap_pos + Vector2(spacing_factor.x, spacing_factor.y)
	var vec_arr: PackedVector2Array = [t_l, t_c, t_r, m_l, m_c, m_r, b_l, b_c, b_r]
	for vec in vec_arr:
		if vec.distance_to(pos) < snap_pos.distance_to(pos):
			snap_pos = vec

	return Vector2i(snap_pos)


func _get_spacing_offset(pos: Vector2i) -> Vector2i:
	var spacing_factor := _stroke_dimensions + _spacing  # spacing_factor is explained above
	# since we just started drawing, the "position" is our intended location so the error
	# (_spacing_offset) is measured by subtracting both quantities
	return pos - pos.snapped(spacing_factor)


func draw_indicator(left: bool) -> void:
	var rect := Rect2(_cursor, Vector2.ONE)
	var color := Global.left_tool_color if left else Global.right_tool_color
	Global.canvas.indicators.draw_rect(rect, color, false)


func draw_preview() -> void:
	pass


func snap_position(pos: Vector2) -> Vector2:
	var snapping_distance := Global.snapping_distance / (Global.camera as CanvasCamera).zoom.x
	if Global.snap_to_rectangular_grid_boundary:
		pos = Tools.snap_to_rectangular_grid_boundary(
			pos, Global.grids[0].grid_size, Global.grids[0].grid_offset, snapping_distance
		)

	if Global.snap_to_rectangular_grid_center:
		pos = Tools.snap_to_rectangular_grid_center(
			pos, Global.grids[0].grid_size, Global.grids[0].grid_offset, snapping_distance
		)

	var snap_to := Vector2.INF
	if Global.snap_to_guides:
		for guide in Global.current_project.guides:
			if guide is SymmetryGuide:
				continue
			var s1: Vector2 = guide.points[0]
			var s2: Vector2 = guide.points[1]
			var snap := Tools.snap_to_guide(snap_to, pos, snapping_distance, s1, s2)
			if snap == Vector2.INF:
				continue
			snap_to = snap

	if Global.snap_to_perspective_guides:
		for point in Global.current_project.vanishing_points:
			if not (point.has("pos_x") and point.has("pos_y")):  # Sanity check
				continue
			for i in point.lines.size():
				if point.lines[i].has("angle") and point.lines[i].has("length"):  # Sanity check
					var angle := deg_to_rad(point.lines[i].angle)
					var length: float = point.lines[i].length
					var start := Vector2(point.pos_x, point.pos_y)
					var s1 := start
					var s2 := s1 + Vector2(length * cos(angle), length * sin(angle))
					var snap := Tools.snap_to_guide(snap_to, pos, snapping_distance, s1, s2)
					if snap == Vector2.INF:
						continue
					snap_to = snap
	if snap_to != Vector2.INF:
		pos = snap_to.floor()

	return pos


## Returns an array that mirrors each point of the [param array].
## An optional [param callable] can be passed, which gets called for each type of symmetry.
func mirror_array(array: Array[Vector2i], callable := func(_array): pass) -> Array[Vector2i]:
	var new_array: Array[Vector2i] = []
	var project: Project = Global.current_project
	if Tools.horizontal_mirror and Tools.vertical_mirror:
		var hv_array: Array[Vector2i] = []
		for point in array:
			var mirror_x := Tools.calculate_mirror_horizontal(point, project)
			hv_array.append(Tools.calculate_mirror_vertical(mirror_x, project))
		if callable.is_valid():
			callable.call(hv_array)
		new_array += hv_array
	if Tools.horizontal_mirror:
		var h_array: Array[Vector2i] = []
		for point in array:
			h_array.append(Tools.calculate_mirror_horizontal(point, project))
		if callable.is_valid():
			callable.call(h_array)
		new_array += h_array
	if Tools.vertical_mirror:
		var v_array: Array[Vector2i] = []
		for point in array:
			v_array.append(Tools.calculate_mirror_vertical(point, project))
		if callable.is_valid():
			callable.call(v_array)
		new_array += v_array

	return new_array


func get_3d_node_at_pos(pos: Vector2i, camera: Camera3D, max_distance := 100.0) -> Array:
	var scenario := camera.get_world_3d().scenario
	var ray_from := camera.project_ray_origin(pos)
	var ray_dir := camera.project_ray_normal(pos)
	var ray_to := ray_from + ray_dir * max_distance
	var intersecting_objects := RenderingServer.instances_cull_ray(ray_from, ray_to, scenario)
	for obj in intersecting_objects:
		var intersect_node := instance_from_id(obj)
		if intersect_node is not Node3D:
			continue
		# Convert ray into the node’s local space
		var to_local := (intersect_node as Node3D).global_transform.affine_inverse()
		var local_from := to_local * ray_from
		var local_to := to_local * ray_to
		if not intersect_node is MeshInstance3D:
			continue
		var mesh_instance := intersect_node as MeshInstance3D
		var mesh := mesh_instance.mesh
		if mesh == null:
			continue
		var closest_dist := INF
		var best_hit := {}
		var best_surface := -1
		for surface_idx in range(mesh.get_surface_count()):
			var surface := mesh.surface_get_arrays(surface_idx)
			if surface.is_empty():
				continue

			var vertices: PackedVector3Array = []
			if surface[Mesh.ARRAY_VERTEX]:
				vertices = surface[Mesh.ARRAY_VERTEX]
			var indices: PackedInt32Array = []
			if surface[Mesh.ARRAY_INDEX]:
				indices = surface[Mesh.ARRAY_INDEX]

			if indices.is_empty():
				# non-indexed: vertices are already triangles
				for i in range(0, vertices.size(), 3):
					var hit = Geometry3D.ray_intersects_triangle(
						local_from,
						local_to - local_from,
						vertices[i],
						vertices[i + 1],
						vertices[i + 2]
					)
					if hit:
						var d := local_from.distance_to(hit)
						if d < closest_dist:
							closest_dist = d
							@warning_ignore("integer_division")
							best_hit = {"position": hit, "face_index": i / 3}
							best_surface = surface_idx
			else:
				for i in range(0, indices.size(), 3):
					var v0 := vertices[indices[i]]
					var v1 := vertices[indices[i + 1]]
					var v2 := vertices[indices[i + 2]]
					var hit = Geometry3D.ray_intersects_triangle(
						local_from, local_to - local_from, v0, v1, v2
					)
					if hit:
						var d := local_from.distance_to(hit)
						if d < closest_dist:
							closest_dist = d
							@warning_ignore("integer_division")
							best_hit = {"position": hit, "face_index": i / 3}
							best_surface = surface_idx

		if best_surface == -1:
			return []
		return [intersect_node, best_hit, best_surface]
	return []


# Inspired from
# https://github.com/BastiaanOlij/drawable-textures-demo/blob/master/main.gd
func get_3d_node_uvs(pos: Vector2i, camera: Camera3D, max_distance := 100.0) -> Array:
	var intersect_data := get_3d_node_at_pos(pos, camera, max_distance)
	if intersect_data.is_empty():
		return []
	var object := intersect_data[0] as MeshInstance3D
	var intersect_result := intersect_data[1] as Dictionary
	var surface_index := intersect_data[2] as int
	var faces: PackedVector3Array
	var uvs: PackedVector2Array
	var surface := object.mesh.surface_get_arrays(surface_index)
	var vertices: PackedVector3Array = surface[Mesh.ARRAY_VERTEX]
	var tex_uvs: PackedVector2Array
	if surface[Mesh.ARRAY_TEX_UV] == null:
		for v in vertices:
			tex_uvs.append(Vector2(v.x, v.z))  # XZ projection fallback
	else:
		tex_uvs = surface[Mesh.ARRAY_TEX_UV]
	if surface[Mesh.ARRAY_INDEX] != null:
		var indices: PackedInt32Array = surface[Mesh.ARRAY_INDEX]
		var index_count := indices.size()
		uvs.resize(index_count)
		faces.resize(index_count)
		for index in range(index_count):
			var vertex_idx := indices[index]
			uvs[index] = tex_uvs[vertex_idx]
			faces[index] = vertices[vertex_idx]
	else:
		var index_count := vertices.size()
		uvs.resize(index_count)
		faces.resize(index_count)
		for index in range(index_count):
			uvs[index] = tex_uvs[index]
			faces[index] = vertices[index]

	var index: int = intersect_result.face_index * 3
	var f: Vector3 = intersect_result.position
	if index + 2 >= faces.size():
		return []
	var p1 := faces[index]
	var p2 := faces[index + 1]
	var p3 := faces[index + 2]

	# calculate vectors from point f to vertices p1, p2 and p3:
	var f1 := p1 - f
	var f2 := p2 - f
	var f3 := p3 - f

	# calculate the areas and factors (order of parameters doesn't matter):
	var a: float = (p1 - p2).cross(p1 - p3).length()  # main triangle area a
	var a1: float = f2.cross(f3).length() / a  # p1's triangle area / a
	var a2: float = f3.cross(f1).length() / a  # p2's triangle area / a
	var a3: float = f1.cross(f2).length() / a  # p3's triangle area / a

	# find the uv corresponding to point f (uv1/uv2/uv3 are associated to p1/p2/p3):
	var uv: Vector2 = uvs[index] * a1 + uvs[index + 1] * a2 + uvs[index + 2] * a3

	return [object, uv, surface_index]


func _get_stabilized_position(normal_pos: Vector2) -> Vector2:
	if not Tools.dynamics_enabled or not Tools.stabilizer_enabled:
		return normal_pos
	var difference := normal_pos - _stabilizer_center
	var distance := difference.length() / Tools.stabilizer_value
	var angle := difference.angle()
	var pos := _stabilizer_center + Vector2(distance, distance) * Vector2.from_angle(angle)
	_stabilizer_center = pos
	return pos


func _get_draw_rect() -> Rect2i:
	if Global.current_project.has_selection:
		return Global.current_project.selection_map.get_used_rect()
	else:
		return Rect2i(Vector2i.ZERO, Global.current_project.size)


func _get_draw_image() -> ImageExtended:
	return Global.current_project.get_current_cel().get_image()


func _get_selected_draw_cels(include_all_layers := true) -> Array[BaseCel]:
	var cels: Array[BaseCel]
	var project: Project = Global.current_project
	for cel_index in project.selected_cels:
		if not include_all_layers:
			var layer := project.layers[cel_index[1]]
			if not layer.can_layer_get_drawn():
				continue
		var cel: BaseCel = project.frames[cel_index[0]].cels[cel_index[1]]
		if not cel is PixelCel:
			continue
		cels.append(cel)
	return cels


func _get_selected_draw_images() -> Array[ImageExtended]:
	var images: Array[ImageExtended] = []
	if not materials_3d.is_empty():
		for mat in materials_3d:
			if is_instance_valid(mat.albedo_texture):
				var temp_image := mat.albedo_texture.get_image()
				var image := ImageExtended.new()
				image.copy_from_custom(temp_image)
				images.append(image)
		return images
	var project: Project = Global.current_project
	for cel_index in project.selected_cels:
		var cel: BaseCel = project.frames[cel_index[0]].cels[cel_index[1]]
		if not cel is PixelCel:
			continue
		if project.layers[cel_index[1]].can_layer_get_drawn():
			images.append(cel.get_image())
	return images


func _flip_rect(rect: Rect2, rect_size: Vector2, horiz: bool, vert: bool) -> Rect2:
	var result := rect
	if horiz:
		result.position.x = rect_size.x - rect.end.x
		result.end.x = rect_size.x - rect.position.x
	if vert:
		result.position.y = rect_size.y - rect.end.y
		result.end.y = rect_size.y - rect.position.y
	return result.abs()


func _create_polylines(bitmap: BitMap) -> Array:
	var lines := []
	var bitmap_size := bitmap.get_size()
	for y in bitmap_size.y:
		for x in bitmap_size.x:
			var p := Vector2i(x, y)
			if not bitmap.get_bitv(p):
				continue
			if x <= 0 or not bitmap.get_bitv(p - Vector2i(1, 0)):
				_add_polylines_segment(lines, p, p + Vector2i(0, 1))
			if y <= 0 or not bitmap.get_bitv(p - Vector2i(0, 1)):
				_add_polylines_segment(lines, p, p + Vector2i(1, 0))
			if x + 1 >= bitmap_size.x or not bitmap.get_bitv(p + Vector2i(1, 0)):
				_add_polylines_segment(lines, p + Vector2i(1, 0), p + Vector2i(1, 1))
			if y + 1 >= bitmap_size.y or not bitmap.get_bitv(p + Vector2i(0, 1)):
				_add_polylines_segment(lines, p + Vector2i(0, 1), p + Vector2i(1, 1))
	return lines


func _fill_bitmap_with_points(points: Array[Vector2i], bitmap_size: Vector2i) -> BitMap:
	var bitmap := BitMap.new()
	bitmap.create(bitmap_size)

	for point in points:
		if point.x < 0 or point.y < 0 or point.x >= bitmap_size.x or point.y >= bitmap_size.y:
			continue
		bitmap.set_bitv(point, 1)

	return bitmap


func _add_polylines_segment(lines: Array, start: Vector2i, end: Vector2i) -> void:
	for line in lines:
		if line[0] == start:
			line.insert(0, end)
			return
		if line[0] == end:
			line.insert(0, start)
			return
		if line[line.size() - 1] == start:
			line.append(end)
			return
		if line[line.size() - 1] == end:
			line.append(start)
			return
	lines.append([start, end])


func _exit_tree() -> void:
	if is_moving:
		draw_end(Global.canvas.current_pixel.floor())
	Global.canvas.previews_sprite.texture = null
	Global.canvas.indicators.queue_redraw()
