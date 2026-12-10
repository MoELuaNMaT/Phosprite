extends Control

enum Drag { NONE, FROM, TO }

const Stage4 := preload("res://src/UI/DesignSystem/PhospriteStage4Chrome.gd")
const PhospriteTokens := preload("res://src/UI/DesignSystem/PhospriteTokens.gd")

static var _tag_empty_style: StyleBoxEmpty = null
static var _tag_hover_styles: Dictionary = {}

var tag: AnimationTag
var dragging_tag: AnimationTag
var dragged_initial := 0.0
var is_dragging := Drag.NONE

@onready var line_2d := $Line2D as Line2D
@onready var tag_properties := (
	Global.control.find_child("TagProperties") as ConfirmationDialog
	if is_instance_valid(Global.control)
	else null
)


func _enter_tree() -> void:
	if not Themes.theme_switched.is_connected(_apply_tag_chrome):
		Themes.theme_switched.connect(_apply_tag_chrome)


func _exit_tree() -> void:
	if Themes.theme_switched.is_connected(_apply_tag_chrome):
		Themes.theme_switched.disconnect(_apply_tag_chrome)


func _ready() -> void:
	if not is_instance_valid(tag):
		return
	$Button.text = tag.name
	$Button.text_overrun_behavior = TextServer.OVERRUN_NO_TRIMMING
	_apply_tag_chrome()
	update_position_and_size()


static func _get_tag_empty_style() -> StyleBoxEmpty:
	if _tag_empty_style == null:
		_tag_empty_style = StyleBoxEmpty.new()
		_tag_empty_style.content_margin_left = 1.0
		_tag_empty_style.content_margin_right = 1.0
		_tag_empty_style.content_margin_top = 0.0
		_tag_empty_style.content_margin_bottom = 0.0
	return _tag_empty_style


static func _get_tag_hover_style(mode: StringName) -> StyleBoxFlat:
	var cached := _tag_hover_styles.get(mode) as StyleBoxFlat
	if cached != null:
		return cached
	cached = StyleBoxFlat.new()
	cached.bg_color = Color(PhospriteTokens.color(mode, &"accent_soft"), 0.45)
	cached.corner_radius_top_left = 2
	cached.corner_radius_top_right = 2
	cached.corner_radius_bottom_right = 2
	cached.corner_radius_bottom_left = 2
	cached.content_margin_left = 1.0
	cached.content_margin_right = 1.0
	cached.content_margin_top = 0.0
	cached.content_margin_bottom = 0.0
	cached.anti_aliasing = false
	_tag_hover_styles[mode] = cached
	return cached


func _resolved_range_line_color() -> Color:
	var mode := Stage4.active_mode()
	if mode != PhospriteTokens.LEGACY:
		return PhospriteTokens.color(mode, &"accent_primary")
	return tag.color if is_instance_valid(tag) else Color("#E85D3F")


func _apply_tag_chrome() -> void:
	if not is_node_ready() or not is_instance_valid(line_2d):
		return
	var mode := Stage4.active_mode()
	var pixel := mode != PhospriteTokens.LEGACY
	var line_color := _resolved_range_line_color()
	line_2d.default_color = line_color
	line_2d.width = 2.0 if pixel else 1.0
	var btn := get_node_or_null(^"Button") as Button
	if btn != null and is_instance_valid(tag):
		btn.focus_mode = Control.FOCUS_NONE
		btn.modulate = Color.WHITE if pixel else tag.color
		var empty_sb := _get_tag_empty_style()
		for st in [&"normal", &"disabled", &"focus"]:
			btn.add_theme_stylebox_override(st, empty_sb)
		if pixel:
			var hover_sb := _get_tag_hover_style(mode)
			for st in [&"hover", &"pressed", &"hover_pressed"]:
				btn.add_theme_stylebox_override(st, hover_sb)
			btn.add_theme_font_size_override(&"font_size", maxi(12, Global.font_size - 4))
			for col_name in [
				&"font_color",
				&"font_hover_color",
				&"font_pressed_color",
				&"font_focus_color",
			]:
				btn.add_theme_color_override(col_name, line_color)
		else:
			for st in [&"hover", &"pressed", &"hover_pressed"]:
				if btn.has_theme_stylebox_override(st):
					btn.remove_theme_stylebox_override(st)
			if btn.has_theme_font_size_override(&"font_size"):
				btn.remove_theme_font_size_override(&"font_size")
			for col_name in [
				&"font_color",
				&"font_hover_color",
				&"font_pressed_color",
				&"font_focus_color",
			]:
				if btn.has_theme_color_override(col_name):
					btn.remove_theme_color_override(col_name)
		_refresh_label_geometry(dragging_tag if is_instance_valid(dragging_tag) else tag)


func update_position_and_size(from_tag := tag) -> void:
	if not is_instance_valid(line_2d) or not is_instance_valid(from_tag):
		return
	if is_instance_valid(Global.animation_timeline):
		position = from_tag.get_position()
		custom_minimum_size.x = from_tag.get_minimum_size()
		size.x = custom_minimum_size.x
		var point_2 := line_2d.get_point_position(2)
		var point_3 := line_2d.get_point_position(3)
		point_2.x = custom_minimum_size.x
		point_3.x = custom_minimum_size.x
		line_2d.set_point_position(2, point_2)
		line_2d.set_point_position(3, point_3)
	_refresh_label_geometry(from_tag)
	_refresh_sibling_labels()


static func _resolve_control_tag_bounds(ctrl: Control) -> Vector2:
	var active_tag = ctrl.get("dragging_tag")
	if active_tag is not AnimationTag:
		active_tag = ctrl.get("tag")
	if active_tag is AnimationTag and is_instance_valid(Global.animation_timeline):
		var anim_tag := active_tag as AnimationTag
		return Vector2(anim_tag.get_position().x, float(anim_tag.get_minimum_size()))
	return Vector2(ctrl.position.x, ctrl.size.x)


func _refresh_sibling_labels() -> void:
	var parent_ctrl := get_parent() as Control
	if not is_instance_valid(parent_ctrl) or parent_ctrl.name != &"TagContainer":
		return
	for sibling in parent_ctrl.get_children():
		if sibling == self or not is_instance_valid(sibling) or sibling.is_queued_for_deletion():
			continue
		if sibling.has_method(&"_refresh_own_label_geometry"):
			sibling.call(&"_refresh_own_label_geometry")


func _refresh_own_label_geometry() -> void:
	var active_tag := dragging_tag if is_instance_valid(dragging_tag) else tag
	if is_instance_valid(active_tag):
		_refresh_label_geometry(active_tag)


func _refresh_label_geometry(active_tag: AnimationTag) -> void:
	var btn := get_node_or_null(^"Button") as Button
	if not is_instance_valid(btn) or not is_instance_valid(active_tag):
		return
	if btn.text != active_tag.name:
		btn.text = active_tag.name
	var font := btn.get_theme_font(&"font")
	var font_size := btn.get_theme_font_size(&"font_size")
	var text_w := (
		ceilf(font.get_string_size(btn.text, HORIZONTAL_ALIGNMENT_LEFT, -1, font_size).x)
		if font != null and font_size > 0 and not btn.text.is_empty()
		else 0.0
	)
	var normal_sb := btn.get_theme_stylebox(&"normal")
	var pad_w := normal_sb.get_minimum_size().x if normal_sb != null else 2.0
	var min_inner_w := maxf(4.0, size.x - 2.0)
	var natural_btn_w := maxf(min_inner_w, text_w + pad_w + 2.0)

	var self_left := position.x
	var self_right := position.x + size.x
	var self_mid := (self_left + self_right) * 0.5
	var avail_left := -INF
	var avail_right := INF
	var parent_ctrl := get_parent() as Control
	if is_instance_valid(parent_ctrl) and parent_ctrl.name == &"TagContainer":
		avail_left = 1.0
		var clip_ctrl := parent_ctrl.get_parent() as Control
		if is_instance_valid(clip_ctrl) and clip_ctrl.size.x > 0.0:
			avail_right = maxf(self_right, maxf(parent_ctrl.size.x, clip_ctrl.size.x) - 1.0)
		for sibling in parent_ctrl.get_children():
			if (
				sibling == self
				or not is_instance_valid(sibling)
				or sibling.is_queued_for_deletion()
			):
				continue
			var sib_ctrl := sibling as Control
			if sib_ctrl == null or not sib_ctrl.visible:
				continue
			var sib_bounds := _resolve_control_tag_bounds(sib_ctrl)
			var sib_left := sib_bounds.x
			var sib_right := sib_bounds.x + sib_bounds.y
			if sib_right <= self_left + 2.0:
				avail_left = maxf(avail_left, (sib_right + self_left) * 0.5 + 1.0)
			elif sib_left >= self_right - 2.0:
				avail_right = minf(avail_right, (self_right + sib_left) * 0.5 - 1.0)
		if is_finite(avail_right):
			avail_right = maxf(avail_left + 8.0, avail_right)
		if parent_ctrl.size.y > 0.0:
			var vis_h := clampf(parent_ctrl.size.y - position.y, 18.0, size.y)
			var half_self_h := size.y * 0.5
			btn.offset_top = 1.0 - half_self_h
			btn.offset_bottom = vis_h - half_self_h

	var avail_w := avail_right - avail_left
	var needs_clip := is_finite(avail_w) and natural_btn_w > avail_w
	var final_w := maxf(8.0, avail_w) if needs_clip else natural_btn_w
	btn.clip_text = needs_clip
	btn.text_overrun_behavior = TextServer.OVERRUN_NO_TRIMMING

	var box_left := self_mid - final_w * 0.5
	if is_finite(avail_left) and is_finite(avail_right) and avail_right >= avail_left:
		if final_w <= avail_w:
			box_left = clampf(box_left, avail_left, avail_right - final_w)
		else:
			box_left = avail_left
	elif is_finite(avail_left) and box_left < avail_left:
		box_left = avail_left
	elif is_finite(avail_right) and box_left + final_w > avail_right:
		box_left = avail_right - final_w
	var box_right := box_left + final_w
	btn.offset_left = roundf(box_left - self_mid)
	btn.offset_right = roundf(box_right - self_mid)


func _on_button_pressed() -> void:
	var tag_id := (Global.current_project as Project).animation_tags.find(tag)
	tag_properties.show_dialog(Rect2i(), tag_id, true)


func _resize_tag(resize: Drag, value: int) -> void:
	var new_animation_tags: Array[AnimationTag] = []
	# Loop through the tags to create new classes for them, so that they won't be the same
	# as Global.current_project.animation_tags's classes. Needed for undo/redo to work properly.
	for frame_tag in Global.current_project.animation_tags:
		new_animation_tags.append(frame_tag.duplicate())

	var tag_id := (Global.current_project as Project).animation_tags.find(tag)
	# On iOS, one physical touch may also produce a mouse-emulation callback. The first resize
	# commit replaces animation_tags with duplicated resources, so a second callback from the old
	# Tag UI can hold a stale resource reference. Array.find() then returns -1; negative Array
	# indices are valid, so using it would resize an unrelated Tag at the end of the array.
	if tag_id < 0 or tag_id >= new_animation_tags.size():
		return
	if resize == Drag.FROM:
		if new_animation_tags[tag_id].from == value:
			return
		new_animation_tags[tag_id].from = value
	elif resize == Drag.TO:
		if new_animation_tags[tag_id].to == value:
			return
		new_animation_tags[tag_id].to = value
	else:
		return

	# Handle Undo/Redo
	Global.current_project.undo_redo.create_action("Resize Frame Tag")
	Global.current_project.undo_redo.add_do_method(Global.general_redo)
	Global.current_project.undo_redo.add_undo_method(Global.general_undo)
	Global.current_project.undo_redo.add_do_property(
		Global.current_project, &"animation_tags", new_animation_tags
	)
	Global.current_project.undo_redo.add_undo_property(
		Global.current_project, &"animation_tags", Global.current_project.animation_tags
	)
	Global.current_project.undo_redo.commit_action()


func _on_resize_from_gui_input(event: InputEvent) -> void:
	var cel_size: int = Global.animation_timeline.cel_size
	if cel_size <= 0:
		return
	if event is InputEventMouseButton:
		if event.pressed:
			is_dragging = Drag.FROM
			dragging_tag = tag.duplicate()
			dragged_initial = global_position.x
		else:
			if is_dragging != Drag.FROM or not is_instance_valid(dragging_tag):
				return
			_resize_tag(is_dragging, dragging_tag.from)
			is_dragging = Drag.NONE
			dragging_tag = null
	elif event is InputEventMouseMotion:
		if is_dragging == Drag.FROM:
			var hovered_frame := AnimationTag.frame_number_at_global_x(
				Global.animation_timeline, event.global_position.x
			)
			if hovered_frame > 0:
				dragging_tag.from = clampi(hovered_frame, 1, tag.to)
			else:
				var diff := roundi((event.global_position.x - dragged_initial) / float(cel_size))
				dragging_tag.from = clampi(tag.from + diff, 1, tag.to)
			update_position_and_size(dragging_tag)


func _on_resize_to_gui_input(event: InputEvent) -> void:
	var cel_size: int = Global.animation_timeline.cel_size
	if cel_size <= 0:
		return
	if event is InputEventMouseButton:
		if event.pressed:
			is_dragging = Drag.TO
			dragging_tag = tag.duplicate()
			dragged_initial = global_position.x + size.x
		else:
			if is_dragging != Drag.TO or not is_instance_valid(dragging_tag):
				return
			_resize_tag(is_dragging, dragging_tag.to)
			is_dragging = Drag.NONE
			dragging_tag = null
	elif event is InputEventMouseMotion:
		if is_dragging == Drag.TO:
			var hovered_frame := AnimationTag.frame_number_at_global_x(
				Global.animation_timeline, event.global_position.x
			)
			if hovered_frame > 0:
				dragging_tag.to = clampi(
					hovered_frame, tag.from, Global.current_project.frames.size()
				)
			else:
				var diff := roundi((event.global_position.x - dragged_initial) / float(cel_size))
				dragging_tag.to = clampi(
					tag.to + diff, tag.from, Global.current_project.frames.size()
				)
			update_position_and_size(dragging_tag)
