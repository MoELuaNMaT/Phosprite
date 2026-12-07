class_name WorkspaceModule
extends MarginContainer

## Runtime wrapper for workspace content.
##
## The module owns one content Control and exposes a single lifecycle for the
## layout system. Scene-backed modules instantiate their content; P2-G live
## migration can instead adopt an existing editor Control without rebuilding it.

signal lifecycle_changed(module_id: StringName, previous_state: int, new_state: int)

enum LifecycleState {
	CREATED,
	INITIALIZED,
	MOUNTED,
	ACTIVE,
	DISPOSED,
}

enum ResizeEdge {
	NONE = 0,
	LEFT = 1,
	RIGHT = 2,
	BOTTOM = 4,
	TOP = 8,
}

const INTERACTION_TARGET_SIZE := 36.0
const RESIZE_EDGE_HIT_SIZE := 18.0
const FLOATING_RESIZE_OUTER_HIT_SIZE := 14.0
const CORNER_RESIZE_HIT_SIZE := 30.0
const HEADERLESS_RESIZE_INNER_HIT_SIZE := 7.0
const HEADERLESS_RESIZE_OUTER_HIT_SIZE := 14.0
const TOP_RESIZE_EDGE_HIT_SIZE := 10.0
const MIN_HEADER_DRAG_WIDTH := 96.0
const TIMELINE_ID := &"animation_timeline"
const TIMELINE_RESIZE_GRIP_SIZE := Vector2(80.0, 24.0)
const TIMELINE_RESIZE_GRIP_LEFT_MARGIN := 8.0

var definition: WorkspaceModuleDefinition
var content: Control
var lifecycle_state := LifecycleState.CREATED

var _context: Dictionary = {}
var _host: Control
var _visual_theme: WorkspaceVisualTheme
var _visual_state: StringName = &"none"
var _content_is_external := false
var _content_collapsed := false
var _content_visible_before_collapse := true
var _minimum_size_before_collapse := Vector2.ZERO
var _vertical_size_flags_before_collapse := Control.SIZE_FILL
var _position_adjustment_enabled := true
var _header_accessory_layer: Node2D
var _header_accessory: Control
var _header_title_override := ""
var _header_subtitle := ""
var _header_chrome_visible := true
var _horizontal_content_padding_override := -1


func configure(module_definition: WorkspaceModuleDefinition) -> bool:
	if not _can_configure(module_definition) or module_definition.uses_external_content:
		return false
	var instance := module_definition.content_scene.instantiate()
	if not instance is Control:
		push_error(
			"Workspace module '%s' content root must inherit Control" % module_definition.module_id
		)
		instance.free()
		return false
	return _configure_content(module_definition, instance as Control, false)


func configure_existing(
	module_definition: WorkspaceModuleDefinition, existing_content: Control
) -> bool:
	if not _can_configure(module_definition):
		return false
	if not is_instance_valid(existing_content):
		return false
	return _configure_content(module_definition, existing_content, true)


func initialize(context: Dictionary = {}) -> bool:
	if definition == null or lifecycle_state != LifecycleState.CREATED:
		return false
	_context = context.duplicate(true)
	_set_lifecycle_state(LifecycleState.INITIALIZED)
	_notify_content(&"workspace_module_initialized", [self, _context])
	return true


func mount(host: Control) -> bool:
	if host == null or lifecycle_state != LifecycleState.INITIALIZED:
		return false
	if get_parent() != null:
		get_parent().remove_child(self)
	host.add_child(self)
	_host = host
	_set_lifecycle_state(LifecycleState.MOUNTED)
	_notify_content(&"workspace_module_mounted", [self, host])
	return true


func activate() -> bool:
	if lifecycle_state != LifecycleState.MOUNTED:
		return false
	_set_lifecycle_state(LifecycleState.ACTIVE)
	_notify_content(&"workspace_module_activated", [self])
	return true


func deactivate() -> bool:
	if lifecycle_state != LifecycleState.ACTIVE:
		return false
	_set_lifecycle_state(LifecycleState.MOUNTED)
	_notify_content(&"workspace_module_deactivated", [self])
	return true


func unmount() -> bool:
	if lifecycle_state == LifecycleState.ACTIVE:
		if not deactivate():
			return false
	if lifecycle_state != LifecycleState.MOUNTED:
		return false

	var previous_host := _host
	_notify_content(&"workspace_module_unmounting", [self, previous_host])
	if get_parent() != null:
		get_parent().remove_child(self)
	_host = null
	_set_lifecycle_state(LifecycleState.INITIALIZED)
	return true


func dispose() -> bool:
	if lifecycle_state == LifecycleState.DISPOSED:
		return false
	if lifecycle_state == LifecycleState.ACTIVE:
		deactivate()
	if lifecycle_state == LifecycleState.MOUNTED:
		unmount()
	_set_lifecycle_state(LifecycleState.DISPOSED)
	_notify_content(&"workspace_module_disposed", [self])
	_context.clear()
	_host = null
	_visual_theme = null
	return true


func release_external_content() -> Control:
	if not _content_is_external or not is_instance_valid(content):
		return null
	if _content_collapsed:
		set_content_collapsed(false)
	if lifecycle_state == LifecycleState.ACTIVE:
		deactivate()
	if lifecycle_state == LifecycleState.MOUNTED:
		unmount()
	if lifecycle_state != LifecycleState.INITIALIZED and lifecycle_state != LifecycleState.CREATED:
		return null
	var released := content
	if released.get_parent() == self:
		remove_child(released)
	content = null
	_content_is_external = false
	return released


func get_module_id() -> StringName:
	if definition == null:
		return &""
	return definition.module_id


func get_content() -> Control:
	return content


func set_header_chrome_visible(visible: bool) -> void:
	if _header_chrome_visible == visible:
		return
	_header_chrome_visible = visible
	if _visual_theme != null:
		apply_visual_theme(_visual_theme, _visual_state)
	update_minimum_size()
	queue_redraw()


func is_header_chrome_visible() -> bool:
	return _header_chrome_visible


func set_header_title_override(title: String) -> void:
	if _header_title_override == title:
		return
	_header_title_override = title
	queue_redraw()


func clear_header_title_override() -> void:
	set_header_title_override("")


func set_header_subtitle(subtitle: String) -> void:
	if _header_subtitle == subtitle:
		return
	_header_subtitle = subtitle
	queue_redraw()


func get_header_subtitle() -> String:
	return _header_subtitle


## Module identities stay in English; only rendered titles are localized.
func get_header_display_title() -> String:
	var title := _header_title_override
	if title.is_empty():
		if definition != null:
			title = definition.get_resolved_display_name()
		else:
			title = String(name)
	return tr(title)


func set_header_accessory(accessory: Control) -> bool:
	if not is_instance_valid(accessory) or is_instance_valid(_header_accessory):
		return false
	if accessory.get_parent() != null:
		accessory.get_parent().remove_child(accessory)
	_header_accessory_layer = Node2D.new()
	_header_accessory_layer.name = &"HeaderAccessoryLayer"
	add_child(_header_accessory_layer)
	_header_accessory_layer.add_child(accessory)
	_header_accessory = accessory
	# Node2D keeps this header overlay outside MarginContainer's layout,
	# but it also interrupts Control-to-Control theme inheritance. Reattach
	# the closest owning UI Theme so labels use the same iPad CJK fallback.
	_sync_header_accessory_theme()
	if not Themes.theme_switched.is_connected(_sync_header_accessory_theme):
		Themes.theme_switched.connect(_sync_header_accessory_theme)
	_layout_header_accessory()
	update_minimum_size()
	queue_redraw()
	return true


## Bridge the intentional Node2D overlay to its nearest themed Control.
## Copy the Theme reference, not the font, so buttons, labels and popups keep
## the same typography and visual resources as the rest of the editor.
func _sync_header_accessory_theme() -> void:
	if not is_instance_valid(_header_accessory):
		return
	var ancestor: Node = self
	while ancestor != null:
		if ancestor is Control:
			var inherited_theme := (ancestor as Control).theme
			if inherited_theme != null:
				if _header_accessory.theme != inherited_theme:
					_header_accessory.theme = inherited_theme
					_layout_header_accessory()
				return
		ancestor = ancestor.get_parent()


func get_header_accessory() -> Control:
	return _header_accessory if is_instance_valid(_header_accessory) else null


func get_header_accessory_rect() -> Rect2:
	if not is_instance_valid(_header_accessory):
		return Rect2()
	return Rect2(_header_accessory.position, _header_accessory.size)


func set_content_collapsed(collapsed: bool) -> void:
	if _content_collapsed == collapsed:
		return
	if collapsed:
		_minimum_size_before_collapse = custom_minimum_size
		_vertical_size_flags_before_collapse = size_flags_vertical
		size_flags_vertical = Control.SIZE_SHRINK_BEGIN
		if is_instance_valid(content):
			_content_visible_before_collapse = content.visible
			content.visible = false
		custom_minimum_size = Vector2(_minimum_size_before_collapse.x, get_header_height())
	else:
		custom_minimum_size = _minimum_size_before_collapse
		_minimum_size_before_collapse = Vector2.ZERO
		size_flags_vertical = _vertical_size_flags_before_collapse
		if is_instance_valid(content):
			content.visible = _content_visible_before_collapse
	_content_collapsed = collapsed
	if _visual_theme != null:
		apply_visual_theme(_visual_theme, _visual_state)
	update_minimum_size()
	queue_redraw()


func is_content_collapsed() -> bool:
	return _content_collapsed


func is_external_content() -> bool:
	return _content_is_external


func get_context() -> Dictionary:
	return _context.duplicate(true)


func get_host() -> Control:
	return _host


func get_lifecycle_state() -> int:
	return lifecycle_state


func get_constrained_size(requested_size: Vector2) -> Vector2:
	if definition == null:
		return requested_size
	return definition.get_constrained_size(requested_size)


## Narrow configuration windows can opt out of Workspace's normal side gutters.
func set_horizontal_content_padding_override(padding: int) -> void:
	if _horizontal_content_padding_override == padding:
		return
	_horizontal_content_padding_override = padding
	if _visual_theme != null:
		apply_visual_theme(_visual_theme, _visual_state)


func get_header_height() -> float:
	if not _header_chrome_visible:
		return 0.0
	var height := _visual_theme.HEADER_HEIGHT if _visual_theme != null else INTERACTION_TARGET_SIZE
	if _visual_theme != null and _visual_theme.default_font_size > 16:
		height = maxf(height, float(_visual_theme.default_font_size) + 12.0)
	if is_instance_valid(_header_accessory):
		height = maxf(height, _header_accessory.get_combined_minimum_size().y)
	return height


func get_timeline_resize_grip_rect() -> Rect2:
	if get_module_id() != TIMELINE_ID or _content_collapsed:
		return Rect2()
	if not _header_chrome_visible or size.x < TIMELINE_RESIZE_GRIP_SIZE.x:
		return Rect2()
	return Rect2(Vector2(TIMELINE_RESIZE_GRIP_LEFT_MARGIN, -20.0), TIMELINE_RESIZE_GRIP_SIZE)


func is_timeline_resize_grip_point(local_point: Vector2) -> bool:
	var rect := get_timeline_resize_grip_rect()
	return rect.has_area() and rect.has_point(local_point)


func _point_hits_interactive_control(root: Node, module_local_point: Vector2) -> bool:
	if root is Control:
		var ctrl := root as Control
		if not ctrl.visible:
			return false
		if ctrl is BaseButton or ctrl is LineEdit or ctrl is Range:
			var inv := get_global_transform_with_canvas().affine_inverse()
			var g_rect := ctrl.get_global_rect()
			var local_rect := Rect2(inv * g_rect.position, g_rect.size)
			if local_rect.has_point(module_local_point):
				return true
	for child in root.get_children():
		if _point_hits_interactive_control(child, module_local_point):
			return true
	return false


func is_timeline_header_resize_point(local_point: Vector2) -> bool:
	if get_module_id() != TIMELINE_ID or _content_collapsed or not _header_chrome_visible:
		return false
	if is_timeline_resize_grip_point(local_point):
		return true
	if (
		local_point.x < 0.0
		or local_point.x > size.x
		or local_point.y < 0.0
		or local_point.y > get_header_height()
	):
		return false
	if is_collapse_point(local_point):
		return false
	if is_instance_valid(_header_accessory) and get_header_accessory_rect().has_point(local_point):
		return not _point_hits_interactive_control(_header_accessory, local_point)
	return true


func set_position_adjustment_enabled(enabled: bool) -> void:
	if _position_adjustment_enabled == enabled:
		return
	_position_adjustment_enabled = enabled
	_layout_header_accessory()
	queue_redraw()


func is_position_adjustment_enabled() -> bool:
	return _position_adjustment_enabled


func get_visual_rect() -> Rect2:
	var visual_height := get_header_height() if _content_collapsed else size.y
	return Rect2(Vector2.ZERO, Vector2(size.x, visual_height))


func _has_point(point: Vector2) -> bool:
	return get_visual_rect().has_point(point)


func is_header_drag_point(local_point: Vector2) -> bool:
	if not _header_chrome_visible or not _position_adjustment_enabled:
		return false
	if local_point.y < 0.0 or local_point.y > get_header_height():
		return false
	if get_header_accessory_rect().has_point(local_point):
		return false
	return not is_collapse_point(local_point) and not is_float_point(local_point)


func is_collapse_point(local_point: Vector2) -> bool:
	if not _header_chrome_visible or definition == null or not definition.can_collapse:
		return false
	return (
		Rect2(
			Vector2(maxf(0.0, size.x - INTERACTION_TARGET_SIZE), 0.0),
			Vector2(INTERACTION_TARGET_SIZE, get_header_height())
		)
		. has_point(local_point)
	)


func is_float_point(local_point: Vector2) -> bool:
	if (
		not _header_chrome_visible
		or not _position_adjustment_enabled
		or definition == null
		or not definition.can_float
		or _visual_state != &"docked"
		or _content_collapsed
	):
		return false
	var left := maxf(0.0, size.x - INTERACTION_TARGET_SIZE * 2.0)
	return (
		Rect2(Vector2(left, 0.0), Vector2(INTERACTION_TARGET_SIZE, get_header_height()))
		. has_point(local_point)
	)


func get_resize_edges(local_point: Vector2) -> int:
	if _visual_state != &"floating" or _content_collapsed:
		return ResizeEdge.NONE
	# Floating panels move exclusively via their top header bar and resize
	# via the bottom-left and bottom-right corner handles, preventing downward
	# header drags from accidentally triggering a top-edge resize.
	var outer := (
		FLOATING_RESIZE_OUTER_HIT_SIZE
		if _header_chrome_visible
		else HEADERLESS_RESIZE_OUTER_HIT_SIZE
	)
	var header_floor := get_header_height() + 1.0 if _header_chrome_visible else 0.0
	var min_y := maxf(header_floor, size.y - CORNER_RESIZE_HIT_SIZE)
	var handle_height := size.y + outer - min_y
	var horz_unlocked := definition == null or not definition.is_horizontal_resize_locked()

	var right_min_x := maxf(size.x * 0.5, size.x - CORNER_RESIZE_HIT_SIZE)
	var right_handle := Rect2(
		Vector2(right_min_x, min_y),
		Vector2(size.x + outer - right_min_x, handle_height),
	)
	if right_handle.has_point(local_point):
		return (ResizeEdge.RIGHT | ResizeEdge.BOTTOM) if horz_unlocked else ResizeEdge.BOTTOM

	var left_max_x := minf(size.x * 0.5, CORNER_RESIZE_HIT_SIZE)
	var left_handle := Rect2(
		Vector2(-outer, min_y),
		Vector2(left_max_x + outer, handle_height),
	)
	if left_handle.has_point(local_point):
		return (ResizeEdge.LEFT | ResizeEdge.BOTTOM) if horz_unlocked else ResizeEdge.BOTTOM

	return ResizeEdge.NONE


func is_resize_point(local_point: Vector2) -> bool:
	return get_resize_edges(local_point) != ResizeEdge.NONE


func apply_visual_theme(workspace_theme: WorkspaceVisualTheme, state: StringName) -> void:
	_visual_theme = workspace_theme
	_visual_state = state
	if _visual_theme == null:
		_remove_visual_margins()
		queue_redraw()
		return
	var padding := int(_visual_theme.CONTENT_PADDING)
	var horizontal_padding := (
		_horizontal_content_padding_override
		if _horizontal_content_padding_override >= 0
		else padding
	)
	if state == &"collapsed" and _content_collapsed:
		add_theme_constant_override(&"margin_left", 0)
		add_theme_constant_override(&"margin_top", int(get_header_height()))
		add_theme_constant_override(&"margin_right", 0)
		add_theme_constant_override(&"margin_bottom", 0)
	elif state == &"bottom_bar":
		add_theme_constant_override(&"margin_left", 0)
		add_theme_constant_override(&"margin_top", int(get_header_height()))
		add_theme_constant_override(&"margin_right", 0)
		add_theme_constant_override(&"margin_bottom", 0)
	else:
		var bottom_margin := padding
		if state == &"floating":
			bottom_margin = maxi(padding, int(INTERACTION_TARGET_SIZE))
		add_theme_constant_override(&"margin_left", horizontal_padding)
		add_theme_constant_override(
			&"margin_top", int(get_header_height() + _visual_theme.CONTENT_PADDING)
		)
		add_theme_constant_override(&"margin_right", horizontal_padding)
		add_theme_constant_override(&"margin_bottom", bottom_margin)
	_layout_header_accessory()
	queue_redraw()


func get_visual_state() -> StringName:
	return _visual_state


func _draw() -> void:
	if _visual_theme == null:
		return
	# Pilot pixel chrome is opt-in. The drawing layer changes, not the module's
	# touch/resize geometry or its existing content.
	var module_style := _visual_theme.get_render_module_style(_visual_state)
	var header_style := _visual_theme.get_render_header_style(_visual_state)
	if module_style != null:
		draw_style_box(module_style, get_visual_rect())
	if not _header_chrome_visible:
		_draw_resize_affordance()
		return
	var header_height := get_header_height()
	var header_rect := Rect2(0.0, 0.0, size.x, header_height)
	if header_style != null:
		draw_style_box(header_style, header_rect)
	var separator_width := (
		float(_visual_theme.pixel_unit) if _visual_theme.pixel_mode != &"legacy" else 1.0
	)
	draw_line(
		Vector2(0.0, header_height),
		Vector2(size.x, header_height),
		_visual_theme.border_color,
		separator_width
	)
	var title := get_header_display_title()
	var baseline := header_height * 0.5 + _visual_theme.default_font_size * 0.35
	var header_actions_width := _get_header_actions_width()
	var header_accessory_width := (
		_header_accessory.size.x if is_instance_valid(_header_accessory) else 0.0
	)
	var accessory_gap := _visual_theme.CONTENT_PADDING if header_accessory_width > 0.0 else 0.0
	var title_width := maxf(
		0.0,
		(
			size.x
			- (_visual_theme.CONTENT_PADDING + 1.0) * 2.0
			- header_actions_width
			- header_accessory_width
			- accessory_gap
		)
	)
	var grip_offset := 0.0
	if _visual_theme.pixel_mode != &"legacy" and _position_adjustment_enabled:
		var u := maxi(2, _visual_theme.pixel_unit)
		var gx := roundi(_visual_theme.CONTENT_PADDING + 2.0)
		var gy := roundi(header_height * 0.5 - float(u * 2.5))
		for r in range(3):
			for c in range(2):
				draw_rect(
					Rect2(gx + c * (u + 2), gy + r * (u + 2), u, u), _visual_theme.border_color
				)
		grip_offset = float(u * 2 + 8)
	var title_x := _visual_theme.CONTENT_PADDING + 1.0 + grip_offset
	var available_title_w := maxf(0.0, title_width - grip_offset)
	draw_string(
		_visual_theme.default_font,
		Vector2(title_x, baseline),
		title,
		HORIZONTAL_ALIGNMENT_LEFT,
		available_title_w,
		_visual_theme.default_font_size,
		_visual_theme.text_color
	)
	if not _header_subtitle.is_empty() and available_title_w > 0.0:
		var title_drawn_w := minf(
			available_title_w,
			(
				_visual_theme
				. default_font
				. get_string_size(
					title, HORIZONTAL_ALIGNMENT_LEFT, -1, _visual_theme.default_font_size
				)
				. x
			)
		)
		var sub_gap := 8.0
		var sub_width := available_title_w - title_drawn_w - sub_gap
		if sub_width > 12.0:
			var sub_font_size := maxi(10, _visual_theme.default_font_size - 1)
			var sub_baseline := header_height * 0.5 + sub_font_size * 0.35
			draw_string(
				_visual_theme.default_font,
				Vector2(title_x + title_drawn_w + sub_gap, sub_baseline),
				_header_subtitle,
				HORIZONTAL_ALIGNMENT_LEFT,
				sub_width,
				sub_font_size,
				_visual_theme.muted_text_color
			)
	_draw_float_affordance()
	_draw_collapse_affordance()
	_draw_resize_affordance()
	_draw_timeline_resize_grip()


func _draw_timeline_resize_grip() -> void:
	var grip := get_timeline_resize_grip_rect()
	if not grip.has_area() or _visual_theme == null:
		return
	var inner := grip.grow(-3.0)
	draw_rect(inner, _visual_theme.border_color.darkened(0.35), false, 1.0)
	var center := grip.get_center()
	for line_y in [-3.0, 1.0, 5.0]:
		draw_line(
			center + Vector2(-15.0, line_y),
			center + Vector2(15.0, line_y),
			_visual_theme.muted_text_color,
			1.4
		)


func _get_header_actions_width() -> float:
	var width := 0.0
	if definition != null and definition.can_collapse:
		width += INTERACTION_TARGET_SIZE
	if (
		_position_adjustment_enabled
		and definition != null
		and definition.can_float
		and _visual_state == &"docked"
		and not _content_collapsed
	):
		width += INTERACTION_TARGET_SIZE
	return width


func _layout_header_accessory() -> void:
	if not is_instance_valid(_header_accessory):
		return
	var padding := _visual_theme.CONTENT_PADDING if _visual_theme != null else 4.0
	var right_edge := maxf(0.0, size.x - _get_header_actions_width() - padding)
	var drag_reserve := minf(MIN_HEADER_DRAG_WIDTH, maxf(48.0, right_edge * 0.4))
	var available_width := maxf(0.0, right_edge - drag_reserve - padding)
	if _header_accessory.has_method(&"set_available_width"):
		_header_accessory.call(&"set_available_width", available_width)
	var accessory_size := _header_accessory.get_combined_minimum_size()
	accessory_size.x = minf(accessory_size.x, available_width)
	_header_accessory.size = accessory_size
	_header_accessory.position = Vector2(
		maxf(drag_reserve, right_edge - accessory_size.x),
		maxf(0.0, (get_header_height() - accessory_size.y) * 0.5)
	)


func _notification(what: int) -> void:
	if what == NOTIFICATION_RESIZED:
		_layout_header_accessory()
		queue_redraw()
	elif what == NOTIFICATION_THEME_CHANGED:
		# Changes to the root Theme do not cross HeaderAccessoryLayer (Node2D).
		_sync_header_accessory_theme()
	elif what == NOTIFICATION_TRANSLATION_CHANGED:
		_layout_header_accessory()
		queue_redraw()


func _draw_float_affordance() -> void:
	if (
		not _position_adjustment_enabled
		or definition == null
		or not definition.can_float
		or _visual_theme == null
		or _visual_state != &"docked"
		or _content_collapsed
	):
		return
	var center := Vector2(size.x - INTERACTION_TARGET_SIZE * 1.5, get_header_height() * 0.5)
	var rect_size := Vector2(9.0, 7.0)
	var rect := Rect2(center - rect_size * 0.5 + Vector2(-1.5, 1.5), rect_size)
	draw_rect(rect, _visual_theme.muted_text_color, false, 1.2)
	draw_line(
		center + Vector2(-1.0, -1.0),
		center + Vector2(4.0, -6.0),
		_visual_theme.muted_text_color,
		1.2
	)
	draw_line(
		center + Vector2(4.0, -6.0),
		center + Vector2(4.0, -2.0),
		_visual_theme.muted_text_color,
		1.2
	)
	draw_line(
		center + Vector2(4.0, -6.0),
		center + Vector2(0.0, -6.0),
		_visual_theme.muted_text_color,
		1.2
	)


func _draw_collapse_affordance() -> void:
	if definition == null or not definition.can_collapse or _visual_theme == null:
		return
	var center := Vector2(size.x - INTERACTION_TARGET_SIZE * 0.5, get_header_height() * 0.5)
	if _visual_theme.pixel_mode != &"legacy":
		var cx := roundi(center.x)
		var cy := roundi(center.y)
		if _content_collapsed:
			draw_rect(Rect2(cx - 2, cy - 4, 2, 8), _visual_theme.border_color)
			draw_rect(Rect2(cx, cy - 2, 2, 4), _visual_theme.border_color)
			draw_rect(Rect2(cx + 2, cy - 1, 2, 2), _visual_theme.border_color)
		else:
			draw_rect(Rect2(cx - 4, cy - 2, 8, 2), _visual_theme.border_color)
			draw_rect(Rect2(cx - 2, cy, 4, 2), _visual_theme.border_color)
			draw_rect(Rect2(cx - 1, cy + 2, 2, 2), _visual_theme.border_color)
		return
	var half := 4.0
	var direction := -1.0 if _content_collapsed else 1.0
	draw_line(
		center + Vector2(-half, 0.0),
		center + Vector2(0.0, half * direction),
		_visual_theme.muted_text_color,
		1.5
	)
	draw_line(
		center + Vector2(0.0, half * direction),
		center + Vector2(half, 0.0),
		_visual_theme.muted_text_color,
		1.5
	)


func _draw_resize_affordance() -> void:
	if _visual_state != &"floating" or _visual_theme == null or _content_collapsed:
		return
	if _visual_theme.pixel_mode != &"legacy":
		var rx := roundi(size.x) - 6
		var ry := roundi(size.y) - 6
		for step in [Vector2i(0, 0), Vector2i(-4, 0), Vector2i(0, -4)]:
			draw_rect(Rect2(rx + step.x, ry + step.y, 2, 2), _visual_theme.border_color)
		var lx := 4
		for step in [Vector2i(0, 0), Vector2i(4, 0), Vector2i(0, -4)]:
			draw_rect(Rect2(lx + step.x, ry + step.y, 2, 2), _visual_theme.border_color)
		return
	var right_corner := size - Vector2(6.0, 6.0)
	var left_corner := Vector2(6.0, size.y - 6.0)
	for offset in [0.0, 5.0, 10.0]:
		draw_line(
			right_corner - Vector2(offset, 0.0),
			right_corner - Vector2(0.0, offset),
			_visual_theme.muted_text_color,
			1.0
		)
		draw_line(
			left_corner + Vector2(offset, 0.0),
			left_corner - Vector2(0.0, offset),
			_visual_theme.muted_text_color,
			1.0
		)


func _can_configure(module_definition: WorkspaceModuleDefinition) -> bool:
	if definition != null or lifecycle_state != LifecycleState.CREATED:
		return false
	if module_definition == null:
		return false
	var validation_errors := module_definition.get_validation_errors()
	if not validation_errors.is_empty():
		push_error("Invalid workspace module definition: %s" % "; ".join(validation_errors))
		return false
	return true


func _configure_content(
	module_definition: WorkspaceModuleDefinition, instance: Control, is_external: bool
) -> bool:
	definition = module_definition
	content = instance
	_content_is_external = is_external
	if content.get_parent() != null:
		content.get_parent().remove_child(content)
	name = module_definition.get_resolved_display_name()
	custom_minimum_size = module_definition.minimum_size
	size = module_definition.get_constrained_preferred_size()
	add_child(content)
	return true


func _remove_visual_margins() -> void:
	for constant_name in [&"margin_left", &"margin_top", &"margin_right", &"margin_bottom"]:
		remove_theme_constant_override(constant_name)


func _notify_content(method: StringName, arguments: Array) -> void:
	if is_instance_valid(content) and content.has_method(method):
		content.callv(method, arguments)


func _set_lifecycle_state(new_state: int) -> void:
	if lifecycle_state == new_state:
		return
	var previous_state := lifecycle_state
	lifecycle_state = new_state
	lifecycle_changed.emit(get_module_id(), previous_state, lifecycle_state)
