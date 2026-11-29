class_name AnimationTag
extends RefCounted
## A class for frame tag properties
##
## A tag indicates an animation of your sprite. Using several tags you can organize different
## animations of your sprite.[br]
## Here is an example of how a new tag may be created ([b]without[/b] any undo-redo functionality)
##[codeblock]
##func create_tag(tag_name: StringName, color: Color, from: int, to: int):
##    var tags_list = Global.current_project.animation_tags.duplicate()
##    var new_tag = AnimationTag.new(tag_name, color, from, to)
##    tags_list.append(new_tag)
##    # now make it the new animation_tags (so that the setter is called to update UI)
##    Global.current_project.animation_tags = tags_list
## [/codeblock]
## Here is an example of how a new tag may be created ([b]with[/b] undo-redo functionality)
## [codeblock]
##func create_tag(tag_name: StringName, color: Color, from: int, to: int):
##    var new_animation_tags: Array[AnimationTag] = []
##    # Loop through the tags to create new classes for them, so that they won't be the same
##    # as Global.current_project.animation_tags's classes. Needed for undo/redo to work properly.
##    for tag in Global.current_project.animation_tags:
##        new_animation_tags.append(tag.duplicate())
##
##    new_animation_tags.append(AnimationTag.new(tag_name, color, from, to))
##
##    # Handle Undo/Redo
##    Global.current_project.undo_redo.create_action("Adding a Tag")
##    Global.current_project.undo_redo.add_do_method(Global.general_redo)
##    Global.current_project.undo_redo.add_undo_method(Global.general_undo)
##    Global.current_project.undo_redo.add_do_property(
##        Global.current_project, "animation_tags", new_animation_tags
##    )
##    Global.current_project.undo_redo.add_undo_property(
##        Global.current_project, "animation_tags", Global.current_project.animation_tags
##    )
##    Global.current_project.undo_redo.commit_action()
## [/codeblock]

const CEL_SEPARATION := 0

var name: String  ## Name of tag
var color: Color  ## Color of tag
var from: int  ## First frame number in the tag (first frame in timeline is numbered 1)
var to: int  ## First frame number in the tag (first frame in timeline is numbered 1)
var user_data := ""  ## User defined data, set in the tag properties.


## Class Constructor (used as [code]AnimationTag.new(name, color, from, to)[/code])
func _init(_name: String, _color: Color, _from: int, _to: int) -> void:
	name = _name
	color = _color
	from = _from
	to = _to


func serialize() -> Dictionary:
	var dict := {"name": name, "color": color.to_html(), "from": from, "to": to}
	if not user_data.is_empty():
		dict["user_data"] = user_data
	return dict


func duplicate() -> AnimationTag:
	var new_tag := AnimationTag.new(name, color, from, to)
	new_tag.user_data = user_data
	return new_tag


func get_size() -> int:
	return to - from + 1


func has_frame(index: int) -> bool:
	return from <= (index + 1) and (index + 1) <= to


func frames_array() -> Array:
	return range(from - 1, to)


static func center_split_offset(frame_width: float) -> float:
	return clampf(roundf(frame_width * 0.15), 4.0, 12.0)


static func compute_span_for_frame_bounds(
	from_frame: int, to_frame: int, start_left: float, start_w: float, end_left: float, end_w: float
) -> Vector2:
	if to_frame <= from_frame:
		var single_mid := start_left + start_w * 0.5
		var half_w := maxf(4.0, roundf(start_w * 0.28))
		return Vector2(single_mid - half_w, maxf(4.0, half_w * 2.0))
	var start_mid := start_left + start_w * 0.5
	var end_mid := end_left + end_w * 0.5
	var left_x := start_mid + center_split_offset(start_w)
	var right_x := end_mid - center_split_offset(end_w)
	return Vector2(left_x, maxf(4.0, right_x - left_x))


static func frame_number_at_global_x(timeline: Node, screen_x: float) -> int:
	if not is_instance_valid(timeline):
		return -1
	var frame_hbox := timeline.get("frame_hbox") as HBoxContainer
	if not is_instance_valid(frame_hbox) or frame_hbox.get_child_count() <= 0:
		return -1
	var count := frame_hbox.get_child_count()
	var first_btn := frame_hbox.get_child(0) as Control
	if not is_instance_valid(first_btn) or first_btn.size.x <= 0.0:
		return -1
	if screen_x < first_btn.global_position.x:
		return 1
	for i in count:
		var btn := frame_hbox.get_child(i) as Control
		if not is_instance_valid(btn):
			continue
		if screen_x < btn.global_position.x + btn.size.x:
			return i + 1
	return count


func _frame_span_metrics() -> Vector2:
	var timeline := Global.animation_timeline
	var cel_w: int = timeline.cel_size if is_instance_valid(timeline) else 36
	var frame_hbox := (
		timeline.get("frame_hbox") as HBoxContainer if is_instance_valid(timeline) else null
	)
	if is_instance_valid(frame_hbox):
		var from_idx := from - 1
		var to_idx := to - 1
		if from_idx >= 0 and to_idx >= from_idx and to_idx < frame_hbox.get_child_count():
			var start_btn := frame_hbox.get_child(from_idx) as Control
			var end_btn := frame_hbox.get_child(to_idx) as Control
			var min_btn_w := maxf(1.0, float(mini(cel_w, 22)))
			var layout_ready := (
				is_instance_valid(start_btn)
				and is_instance_valid(end_btn)
				and start_btn.size.x >= min_btn_w
				and end_btn.size.x >= min_btn_w
				and (from_idx == 0 or start_btn.position.x > 0.0)
				and (to_idx == from_idx or end_btn.position.x > start_btn.position.x)
			)
			if layout_ready:
				return compute_span_for_frame_bounds(
					from,
					to,
					start_btn.position.x,
					start_btn.size.x,
					end_btn.position.x,
					end_btn.size.x
				)
	var tag_base_size := float(cel_w + CEL_SEPARATION)
	var f_w := float(cel_w)
	return compute_span_for_frame_bounds(
		from, to, float(from - 1) * tag_base_size, f_w, float(to - 1) * tag_base_size, f_w
	)


func get_position() -> Vector2:
	return Vector2(_frame_span_metrics().x, 1.0)


func get_minimum_size() -> int:
	return roundi(_frame_span_metrics().y)


static func _resolve_frame_clip_control(frame_hbox: Control, frame_scroll: Control) -> Control:
	if is_instance_valid(frame_hbox):
		var header_margin := frame_hbox.get_parent() as Control
		if is_instance_valid(header_margin):
			var header_clip := header_margin.get_parent() as Control
			if is_instance_valid(header_clip):
				return header_clip
	return frame_scroll


static func sync_tag_scroll_alignment(
	tag_scroll: ScrollContainer,
	tag_spacer: Control,
	tag_container: Control,
	frame_hbox: Control,
	frame_scroll: Control,
	frame_scroll_bar: HScrollBar
) -> void:
	if not is_instance_valid(tag_scroll) or not is_instance_valid(frame_hbox):
		return
	var scroll_x := frame_scroll_bar.value if is_instance_valid(frame_scroll_bar) else 0.0
	var unscrolled_frame_x := frame_hbox.global_position.x + scroll_x
	var clip_control := _resolve_frame_clip_control(frame_hbox, frame_scroll)
	var clip_left_global_x := (
		clip_control.global_position.x
		if (is_instance_valid(clip_control) and clip_control.size.x > 0.0)
		else unscrolled_frame_x
	)
	var spacer_w := maxf(0.0, clip_left_global_x - tag_scroll.global_position.x)
	if is_instance_valid(tag_spacer):
		tag_spacer.custom_minimum_size.x = spacer_w
	var hbox := tag_scroll.get_child(0) as Control if tag_scroll.get_child_count() > 0 else null
	var tag_parent := (
		tag_container.get_parent() as Control if is_instance_valid(tag_container) else null
	)
	var span_w := maxf(frame_hbox.size.x, frame_hbox.get_combined_minimum_size().x)
	var row_h := maxf(tag_scroll.size.y, tag_scroll.custom_minimum_size.y)
	if is_instance_valid(tag_parent) and tag_parent != hbox:
		var clip_w := (
			clip_control.size.x
			if (is_instance_valid(clip_control) and clip_control.size.x > 0.0)
			else maxf(0.0, tag_scroll.size.x - spacer_w)
		)
		if is_instance_valid(hbox):
			hbox.custom_minimum_size.x = spacer_w + clip_w
		tag_scroll.scroll_horizontal = 0
		tag_parent.position = Vector2(spacer_w, 0.0)
		tag_parent.size = Vector2(clip_w, row_h)
		var expected_clip_global_x := tag_scroll.global_position.x + spacer_w
		tag_container.custom_minimum_size = Vector2(span_w, tag_container.custom_minimum_size.y)
		tag_container.position = Vector2(frame_hbox.global_position.x - expected_clip_global_x, 0.0)
		tag_container.size = Vector2(span_w, row_h)
	else:
		if is_instance_valid(tag_container):
			tag_container.custom_minimum_size = Vector2(span_w, tag_container.custom_minimum_size.y)
		var frame_view_w := frame_scroll.size.x if is_instance_valid(frame_scroll) else 0.0
		var extra_right := maxf(0.0, tag_scroll.size.x - spacer_w - frame_view_w)
		if is_instance_valid(hbox):
			hbox.custom_minimum_size.x = spacer_w + span_w + extra_right
		tag_scroll.scroll_horizontal = roundi(scroll_x)
	if is_instance_valid(tag_container):
		for tag_c: Control in tag_container.get_children():
			if tag_c.has_method(&"update_position_and_size"):
				tag_c.call(&"update_position_and_size")


static func sync_timeline_tag_scroll(timeline: Node) -> void:
	if not is_instance_valid(timeline):
		return
	sync_tag_scroll_alignment(
		timeline.get("tag_scroll_container") as ScrollContainer,
		timeline.get("tag_spacer") as Control,
		timeline.get("tag_container") as Control,
		timeline.get("frame_hbox") as Control,
		timeline.get("frame_scroll_container") as Control,
		timeline.get("frame_scroll_bar") as HScrollBar,
	)
