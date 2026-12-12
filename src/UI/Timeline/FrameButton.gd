extends Button

enum {
	PROPERTIES, REMOVE, CLONE, MOVE_LEFT, MOVE_RIGHT, NEW_TAG, IMPORT_TAG, REVERSE, CENTER, SELECT
}

const IOS_TOUCH_MOUSE_FILTER_META := &"phosprite_timeline_touch_mouse_filter"
const Stage4 := preload("res://src/UI/DesignSystem/PhospriteStage4Chrome.gd")

var frame := 0

@onready var popup_menu: PopupMenu = $PopupMenu
@onready var frame_properties := (
	Global.control.find_child("FrameProperties") as ConfirmationDialog
	if is_instance_valid(Global.control)
	else null
)
@onready var tag_properties := (
	Global.control.find_child("TagProperties") as ConfirmationDialog
	if is_instance_valid(Global.control)
	else null
)
@onready var append_tag_dialog := (
	Global.control.find_child("ImportTagDialog") as AcceptDialog
	if is_instance_valid(Global.control)
	else null
)


func _ready() -> void:
	if DisplayServer.is_touchscreen_available():
		mouse_filter = Control.MOUSE_FILTER_PASS
	if OS.get_name() == "iOS":
		# 触摸手势负责帧排序，iOS 菜单仅隐藏左右移动与导入标签，保留帧属性(时长)与新建标签。
		for item_id in [MOVE_LEFT, MOVE_RIGHT, IMPORT_TAG]:
			popup_menu.set_item_hidden(item_id, true)
		popup_menu.set_item_hidden(PROPERTIES, false)
		popup_menu.set_item_hidden(NEW_TAG, false)
		popup_menu.add_item(tr("Select"), SELECT)
		popup_menu.about_to_popup.connect(_sync_ios_new_tag_context)
	if not Global.cel_switched.is_connected(_on_cel_switched):
		Global.cel_switched.connect(_on_cel_switched)
	if is_instance_valid(Global.animation_timeline):
		custom_minimum_size.x = Global.animation_timeline.cel_size
	text = str(frame + 1)
	if frame >= 99:
		alignment = HORIZONTAL_ALIGNMENT_RIGHT
	pressed.connect(_button_pressed)
	mouse_entered.connect(_update_tooltip)
	if not Themes.theme_switched.is_connected(_refresh_stage4_visuals):
		Themes.theme_switched.connect(_refresh_stage4_visuals)
	if not Global.pixel_ui_unit_changed.is_connected(_refresh_stage4_visuals):
		Global.pixel_ui_unit_changed.connect(_refresh_stage4_visuals)
	_refresh_stage4_visuals()


func _exit_tree() -> void:
	if Global.cel_switched.is_connected(_on_cel_switched):
		Global.cel_switched.disconnect(_on_cel_switched)
	if Themes.theme_switched.is_connected(_refresh_stage4_visuals):
		Themes.theme_switched.disconnect(_refresh_stage4_visuals)
	if Global.pixel_ui_unit_changed.is_connected(_refresh_stage4_visuals):
		Global.pixel_ui_unit_changed.disconnect(_refresh_stage4_visuals)


func _on_cel_switched() -> void:
	if not is_inside_tree():
		return
	z_index = 1 if button_pressed else 0


func _refresh_stage4_visuals() -> void:
	if not is_inside_tree():
		return
	Stage4.style_button(self, Stage4.active_mode())


func _sync_ios_new_tag_context() -> void:
	var project: Project = Global.current_project
	if project == null:
		return
	# 单帧长按与多选帧长按均可直接编辑帧时长(Properties)和创建 Tag。
	popup_menu.set_item_hidden(PROPERTIES, false)
	popup_menu.set_item_hidden(NEW_TAG, false)


func _update_tooltip() -> void:
	var frame_class := (Global.current_project as Project).frames[frame]
	var duration := frame_class.duration
	var duration_sec := frame_class.get_duration_in_seconds((Global.current_project as Project).fps)
	var duration_str := str(duration_sec)
	if "." in duration_str:  # If its a decimal value
		duration_str = "%.2f" % duration_sec  # Up to 2 decimals
	tooltip_text = "%s: %sx (%s sec)" % [tr("Duration"), str(duration), duration_str]


func _button_pressed() -> void:
	if Input.is_action_just_released(&"left_mouse") or Input.is_action_just_released(&"ui_accept"):
		Global.transform_content_confirmed.emit()
		var prev_curr_frame := (Global.current_project as Project).current_frame
		if Input.is_action_pressed("shift"):
			var frame_diff_sign := signi(frame - prev_curr_frame)
			if frame_diff_sign == 0:
				frame_diff_sign = 1
			for i in range(prev_curr_frame, frame + frame_diff_sign, frame_diff_sign):
				for j in range(0, Global.current_project.layers.size()):
					var frame_layer := [i, j]
					if !Global.current_project.selected_cels.has(frame_layer):
						Global.current_project.selected_cels.append(frame_layer)
		elif Global.is_ctrl_or_cmd_pressed():
			for j in range(0, Global.current_project.layers.size()):
				var frame_layer := [frame, j]
				if !Global.current_project.selected_cels.has(frame_layer):
					Global.current_project.selected_cels.append(frame_layer)
		else:  # If the button is pressed without Shift or Control
			Global.current_project.selected_cels.clear()
			var frame_layer := [frame, (Global.current_project as Project).current_layer]
			if !Global.current_project.selected_cels.has(frame_layer):
				Global.current_project.selected_cels.append(frame_layer)

		Global.current_project.change_cel(frame, -1)

	elif Input.is_action_just_released("right_mouse"):
		if Global.current_project.frames.size() == 1:
			popup_menu.set_item_disabled(REMOVE, true)
			popup_menu.set_item_disabled(MOVE_LEFT, true)
			popup_menu.set_item_disabled(MOVE_RIGHT, true)
			popup_menu.set_item_disabled(REVERSE, true)
		else:
			popup_menu.set_item_disabled(REMOVE, false)
			if _get_frame_indices().size() > 1:
				popup_menu.set_item_disabled(REVERSE, false)
			else:
				popup_menu.set_item_disabled(REVERSE, true)
			if frame > 0:
				popup_menu.set_item_disabled(MOVE_LEFT, false)
			if frame < Global.current_project.frames.size() - 1:
				popup_menu.set_item_disabled(MOVE_RIGHT, false)
		popup_menu.popup_on_parent(Rect2(get_global_mouse_position(), Vector2.ONE))
		button_pressed = !button_pressed
	elif Input.is_action_just_released("middle_mouse"):
		button_pressed = !button_pressed
		Global.animation_timeline.delete_frames(_get_frame_indices())
	else:  # An example of this would be Space
		button_pressed = !button_pressed


func _on_PopupMenu_id_pressed(id: int) -> void:
	var indices := _get_frame_indices()
	match id:
		PROPERTIES:
			frame_properties.frame_indices = indices
			frame_properties.popup_centered_clamped()
			Global.dialog_open(true)
		REMOVE:
			Global.animation_timeline.delete_frames(indices)
		CLONE:
			Global.animation_timeline.copy_frames(indices)
		MOVE_LEFT:
			Global.animation_timeline.move_frames(frame, -1)
		MOVE_RIGHT:
			Global.animation_timeline.move_frames(frame, 1)
		NEW_TAG:
			var current_tag_id := (Global.current_project as Project).animation_tags.size()
			tag_properties.show_dialog(Rect2i(), current_tag_id, false, indices)
		IMPORT_TAG:
			append_tag_dialog.prepare_and_show(frame)
		REVERSE:
			Global.animation_timeline.reverse_frames(indices)
		CENTER:
			DrawingAlgos.center(indices)
		SELECT:
			if is_instance_valid(Global.animation_timeline):
				var manager := Global.animation_timeline.get_node_or_null(
					"TimelineTouchSelectionManager"
				)
				if is_instance_valid(manager) and manager.has_method(&"enter_frame_multiselect"):
					manager.call(&"enter_frame_multiselect", frame)


func _get_drag_data(_position: Vector2) -> Variant:
	if has_meta(IOS_TOUCH_MOUSE_FILTER_META):
		return null
	if DisplayServer.is_touchscreen_available() and not button_pressed:
		return null
	var button := Button.new()
	button.size = size
	button.theme = Global.control.theme
	button.text = text
	set_drag_preview(button)

	return _build_frame_drag_data()


func _build_frame_drag_data(
	modifier_swap_override = null, anchor_frame := -1, preserve_relative := false
) -> Array:
	var data: Array = ["Frame", _get_frame_indices()]
	if modifier_swap_override != null or preserve_relative:
		data.append(bool(modifier_swap_override) if modifier_swap_override != null else false)
	if preserve_relative:
		(
			data
			. append(
				{
					"anchor_frame": anchor_frame if anchor_frame >= 0 else frame,
					"preserve_relative": true,
				}
			)
		)
	return data


static func compute_relative_frame_shift(
	drop_frames: PackedInt32Array, anchor_frame: int, target_frame: int, frame_count: int
) -> Dictionary:
	if drop_frames.is_empty():
		return {"valid": false}
	var offset := target_frame - anchor_frame
	if offset == 0:
		return {"valid": false}
	var to_frames := PackedInt32Array()
	for f in drop_frames:
		var dst := f + offset
		if dst < 0 or dst >= frame_count:
			return {"valid": false}
		to_frames.append(dst)
	return {"valid": true, "offset": offset, "to_frames": to_frames}


func _drag_uses_modifier_swap(data: Array) -> bool:
	if data.size() >= 3:
		return bool(data[2])
	return Global.is_ctrl_or_cmd_pressed()


func _can_drop_data(pos: Vector2, data) -> bool:
	if typeof(data) != TYPE_ARRAY or data.size() < 2:
		Global.animation_timeline.drag_highlight.visible = false
		return false
	if data[0] != "Frame":
		Global.animation_timeline.drag_highlight.visible = false
		return false
	# Ensure that the target and its neighbors remain visible.
	Global.animation_timeline.frame_scroll_container.ensure_control_visible(self)
	var frame_container := get_parent()
	if pos.x > size.x / 2.0 and get_index() + 1 < frame_container.get_child_count():
		Global.animation_timeline.frame_scroll_container.ensure_control_visible(
			frame_container.get_child(get_index() + 1)
		)
	if pos.x < size.x / 2.0 and get_index() - 1 >= 0:
		Global.animation_timeline.frame_scroll_container.ensure_control_visible(
			frame_container.get_child(get_index() - 1)
		)

	var is_swapping := _drag_uses_modifier_swap(data)
	var drop_frames: PackedInt32Array = data[1]
	var rel_opts: Dictionary = data[3] if data.size() >= 4 and data[3] is Dictionary else {}
	if (
		bool(rel_opts.get("preserve_relative", false))
		and drop_frames.size() > 1
		and not is_swapping
	):
		var shift := compute_relative_frame_shift(
			drop_frames,
			int(rel_opts.get("anchor_frame", drop_frames[0] if drop_frames.size() > 0 else 0)),
			frame,
			(Global.current_project as Project).frames.size(),
		)
		if not bool(shift.get("valid", false)):
			Global.animation_timeline.drag_highlight.visible = false
			return false
		Global.animation_timeline.set_frames_highlight(
			drop_frames.duplicate(), int(shift["offset"])
		)
		Global.animation_timeline.drag_highlight.global_position = Vector2.ZERO
		Global.animation_timeline.drag_highlight.size = Vector2.ZERO
		Global.animation_timeline.drag_highlight.visible = true
		return true
	# Get offset
	var offset: int = 0
	if drop_frames.size() > 0:
		offset = frame - Array(drop_frames).min()
	# Can't move to same frame
	for drop_frame in drop_frames:
		var is_not_valid = (
			drop_frames.has(drop_frame + offset) if is_swapping else drop_frames.has(frame)
		)
		if is_not_valid:
			Global.animation_timeline.drag_highlight.visible = false
			return false
	var region: Rect2
	if is_swapping:  # Swap frames
		var copy_drop_frames := drop_frames.duplicate()  # to prevent overriting original array.
		Global.animation_timeline.set_frames_highlight(copy_drop_frames, offset)
	else:  # Move frames
		if pos.x < size.x / 2.0:
			region = _get_region_rect(-0.125, 0.125)
		else:
			region = _get_region_rect(0.875, 1.125)
	Global.animation_timeline.drag_highlight.global_position = region.position
	Global.animation_timeline.drag_highlight.size = region.size
	Global.animation_timeline.drag_highlight.visible = true
	return true


func _drop_data(pos: Vector2, data) -> void:
	var drop_frames: PackedInt32Array = data[1]
	var project: Project = Global.current_project
	var rel_opts: Dictionary = data[3] if data.size() >= 4 and data[3] is Dictionary else {}
	var is_swapping := _drag_uses_modifier_swap(data)
	var preserve_relative := (
		bool(rel_opts.get("preserve_relative", false))
		and drop_frames.size() > 1
		and not is_swapping
	)
	var rel_shift := {}
	if preserve_relative:
		rel_shift = compute_relative_frame_shift(
			drop_frames,
			int(rel_opts.get("anchor_frame", drop_frames[0])),
			frame,
			project.frames.size(),
		)
		if not bool(rel_shift.get("valid", false)):
			return
	var old_selected := project.selected_cels.duplicate(true)
	project.undo_redo.create_action("Change Frame Order")
	if is_swapping:  # Swap frames
		var swap_frame_positions := []
		# Get offset
		var offset: int = 0
		if drop_frames.size() > 0:
			offset = frame - Array(drop_frames).min()
		for drop_frame in drop_frames:
			var drop_point: int = drop_frame + offset
			# If Swapping is done with currently non-existing frames, ignore those
			if drop_point < 0 or drop_point >= project.frames.size():
				continue
			swap_frame_positions.append([drop_point, project.current_layer])
			project.undo_redo.add_do_method(project.swap_frame.bind(drop_point, drop_frame))
			project.undo_redo.add_undo_method(project.swap_frame.bind(drop_point, drop_frame))
		project.undo_redo.add_do_property(project, "selected_cels", swap_frame_positions)
	else:  # Move frames
		var to_frames: PackedInt32Array
		if preserve_relative:
			to_frames = rel_shift["to_frames"]
		else:
			var to_frame: int
			if pos.x < size.x / 2.0:
				to_frame = frame
			else:
				to_frame = frame + 1
			for drop_frame in drop_frames:
				if drop_frame < frame:
					to_frame -= 1
			to_frames = PackedInt32Array(range(to_frame, to_frame + drop_frames.size()))
		if drop_frames != to_frames:
			# Code to RECALCULATE tags due to frame movement
			var new_animation_tags := project.animation_tags.duplicate()
			# Loop through the tags to create new classes for them, so that they won't be the same
			# as Global.current_project.animation_tags's classes.
			# Needed for undo/redo to work properly.
			for i in new_animation_tags.size():
				new_animation_tags[i] = new_animation_tags[i].duplicate()
			for tag: AnimationTag in new_animation_tags:
				if tag.from - 1 in drop_frames:  # check if the calculation is needed
					# move tag if all it's frames are moved
					if tag.frames_array().all(func(element): return element in drop_frames):
						tag.from += to_frames[0] - drop_frames[0]
						tag.to += to_frames[0] - drop_frames[0]
						continue
				var new_from := tag.from
				var new_to := tag.to
				for i in drop_frames:  # calculation of new tag positions (frames are taken away)
					if tag.has_frame(i):
						new_to -= 1
					elif i < tag.to - 1:
						new_from -= 1
						new_to -= 1
				tag.from = new_from
				tag.to = new_to
				# calculation of new tag positions (frames are added back)
				for i in to_frames:
					if tag.has_frame(i) or i == tag.to:
						tag.to += 1
					elif i < tag.from - 1:
						tag.from += 1
						tag.to += 1
			project.undo_redo.add_do_property(project, "animation_tags", new_animation_tags)
			project.undo_redo.add_undo_property(project, "animation_tags", project.animation_tags)
		project.undo_redo.add_do_method(project.move_frames.bind(drop_frames, to_frames))
		project.undo_redo.add_undo_method(project.move_frames.bind(to_frames, drop_frames))
		if preserve_relative:
			var offset := int(rel_shift["offset"])
			var shifted_selected := []
			for cel_idx in old_selected:
				shifted_selected.append([int(cel_idx[0]) + offset, int(cel_idx[1])])
			project.undo_redo.add_do_property(project, "selected_cels", shifted_selected)
			project.undo_redo.add_undo_property(project, "selected_cels", old_selected)

	if project.current_frame in drop_frames:
		project.undo_redo.add_do_method(project.change_cel.bind(frame))
	else:
		project.undo_redo.add_do_method(project.change_cel.bind(project.current_frame))
	project.undo_redo.add_undo_method(project.change_cel.bind(project.current_frame))
	project.undo_redo.add_undo_method(Global.undo_or_redo.bind(true))
	project.undo_redo.add_do_method(Global.undo_or_redo.bind(false))
	project.undo_redo.commit_action()


func _get_region_rect(x_begin: float, x_end: float) -> Rect2:
	var rect := get_global_rect()
	rect.position.x += rect.size.x * x_begin
	rect.size.x *= x_end - x_begin
	return rect


func _get_frame_indices() -> PackedInt32Array:
	var indices := []
	for cel in Global.current_project.selected_cels:
		var f: int = cel[0]
		if not f in indices:
			indices.append(f)
	indices.sort()
	if not frame in indices:
		indices = [frame]
	return indices
