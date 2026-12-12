extends Button

enum MenuOptions { PROPERTIES, PLAY_AUDIO, SELECT_PIXELS, DELETE, LINK, UNLINK, CLONE_CEL, SELECT }

const IOS_TOUCH_MOUSE_FILTER_META := &"phosprite_timeline_touch_mouse_filter"
const Stage4 := preload("res://src/UI/DesignSystem/PhospriteStage4Chrome.gd")

var frame := 0
var layer := 0
var cel: BaseCel

var _is_guide_stylebox := false
var _bound_project: Project
var _bound_audio_layer: AudioLayer

@onready var popup_menu: PopupMenu = $PopupMenu
@onready var ui_color_rect: ColorRect = $UIColorRect
@onready var linked_rect: ColorRect = $Linked
@onready var cel_texture: TextureRect = $CelTexture
@onready var transparent_checker: ColorRect = $CelTexture/TransparentChecker
@onready var z_index_indicator: TextureRect = $ZIndexIndicator
@onready var properties: AcceptDialog = (
	Global.control.find_child("CelProperties") if is_instance_valid(Global.control) else null
)


func _ready() -> void:
	if DisplayServer.is_touchscreen_available():
		mouse_filter = Control.MOUSE_FILTER_PASS
	if not Global.cel_switched.is_connected(cel_switched):
		Global.cel_switched.connect(cel_switched)
	if not Themes.theme_switched.is_connected(_on_theme_or_unit_changed):
		Themes.theme_switched.connect(_on_theme_or_unit_changed)
	if not Global.pixel_ui_unit_changed.is_connected(_on_theme_or_unit_changed):
		Global.pixel_ui_unit_changed.connect(_on_theme_or_unit_changed)
	_bound_project = Global.current_project
	cel = Global.current_project.frames[frame].cels[layer]
	button_setup()
	_dim_checker()
	if not cel.texture_changed.is_connected(_dim_checker):
		cel.texture_changed.connect(_dim_checker)
	z_index_indicator.visible = cel.z_index != 0
	ui_color_rect.color = cel.ui_color
	if not cel.z_index_changed.is_connected(_on_cel_z_index_changed):
		cel.z_index_changed.connect(_on_cel_z_index_changed)
	if not cel.ui_color_changed.is_connected(_on_cel_ui_color_changed):
		cel.ui_color_changed.connect(_on_cel_ui_color_changed)
	for selected in Global.current_project.selected_cels:
		if selected[1] == layer and selected[0] == frame:
			button_pressed = true
	var properties_label := tr("Cel Properties") if OS.get_name() == "iOS" else tr("Properties")
	popup_menu.add_item(properties_label, MenuOptions.PROPERTIES)
	if cel is AudioCel:
		popup_menu.add_item("Play audio here", MenuOptions.PLAY_AUDIO)
		_is_playing_audio()
		if not Global.cel_switched.is_connected(_is_playing_audio):
			Global.cel_switched.connect(_is_playing_audio)
		if not Themes.theme_switched.is_connected(_is_playing_audio):
			Themes.theme_switched.connect(_is_playing_audio)
		if (
			is_instance_valid(_bound_project)
			and not _bound_project.fps_changed.is_connected(_is_playing_audio)
		):
			_bound_project.fps_changed.connect(_is_playing_audio)
		var audio_layer := (Global.current_project as Project).layers[layer] as AudioLayer
		_bound_audio_layer = audio_layer
		if is_instance_valid(audio_layer):
			if not audio_layer.audio_changed.is_connected(_is_playing_audio):
				audio_layer.audio_changed.connect(_is_playing_audio)
			if not audio_layer.playback_frame_changed.is_connected(_is_playing_audio):
				audio_layer.playback_frame_changed.connect(_is_playing_audio)
	else:
		popup_menu.add_item("Select pixels", MenuOptions.SELECT_PIXELS)
	if cel is PixelCel:
		popup_menu.add_item("Delete", MenuOptions.DELETE)
		popup_menu.add_item("Link cels to", MenuOptions.LINK)
		popup_menu.add_item("Unlink cels", MenuOptions.UNLINK)
		_set_menu_shortcut(&"clone_cel", popup_menu, "Clone Cel", MenuOptions.CLONE_CEL, true)
	elif cel is GroupCel:
		transparent_checker.visible = false
	if cel is PixelCel:
		popup_menu.about_to_popup.connect(_sync_link_actions_visibility)
	if OS.get_name() == "iOS":
		popup_menu.add_item(tr("Select"), MenuOptions.SELECT)


func _exit_tree() -> void:
	if Global.cel_switched.is_connected(cel_switched):
		Global.cel_switched.disconnect(cel_switched)
	if Global.cel_switched.is_connected(_is_playing_audio):
		Global.cel_switched.disconnect(_is_playing_audio)
	if Themes.theme_switched.is_connected(_on_theme_or_unit_changed):
		Themes.theme_switched.disconnect(_on_theme_or_unit_changed)
	if Themes.theme_switched.is_connected(_is_playing_audio):
		Themes.theme_switched.disconnect(_is_playing_audio)
	if Global.pixel_ui_unit_changed.is_connected(_on_theme_or_unit_changed):
		Global.pixel_ui_unit_changed.disconnect(_on_theme_or_unit_changed)
	if is_instance_valid(cel):
		if cel.texture_changed.is_connected(_dim_checker):
			cel.texture_changed.disconnect(_dim_checker)
		if cel.z_index_changed.is_connected(_on_cel_z_index_changed):
			cel.z_index_changed.disconnect(_on_cel_z_index_changed)
		if cel.ui_color_changed.is_connected(_on_cel_ui_color_changed):
			cel.ui_color_changed.disconnect(_on_cel_ui_color_changed)
	if (
		is_instance_valid(_bound_project)
		and _bound_project.fps_changed.is_connected(_is_playing_audio)
	):
		_bound_project.fps_changed.disconnect(_is_playing_audio)
	if is_instance_valid(_bound_audio_layer):
		if _bound_audio_layer.audio_changed.is_connected(_is_playing_audio):
			_bound_audio_layer.audio_changed.disconnect(_is_playing_audio)
		if _bound_audio_layer.playback_frame_changed.is_connected(_is_playing_audio):
			_bound_audio_layer.playback_frame_changed.disconnect(_is_playing_audio)
	_bound_project = null
	_bound_audio_layer = null


func _on_theme_or_unit_changed() -> void:
	cel_switched(true)


func _on_cel_z_index_changed() -> void:
	if (
		not is_inside_tree()
		or not is_instance_valid(cel)
		or not is_instance_valid(z_index_indicator)
	):
		return
	z_index_indicator.visible = cel.z_index != 0


func _on_cel_ui_color_changed() -> void:
	if not is_inside_tree() or not is_instance_valid(cel) or not is_instance_valid(ui_color_rect):
		return
	ui_color_rect.color = cel.ui_color


func _sync_link_actions_visibility() -> void:
	if OS.get_name() != "iOS" or not cel is PixelCel:
		return
	var project: Project = Global.current_project
	var selected_frames := {}
	if project != null:
		for selected_cel in project.selected_cels:
			if int(selected_cel[1]) == layer:
				selected_frames[int(selected_cel[0])] = true
	var multi_selected := (
		project != null
		and project.selected_cels.has([frame, layer])
		and selected_frames.size() >= 2
	)
	popup_menu.set_item_hidden(popup_menu.get_item_index(MenuOptions.LINK), not multi_selected)
	popup_menu.set_item_hidden(popup_menu.get_item_index(MenuOptions.UNLINK), not multi_selected)


func _unhandled_input(event: InputEvent) -> void:
	if (
		Global.current_project != null
		and event.is_pressed()
		and [frame, layer] in Global.current_project.selected_cels
	):
		popup_menu.activate_item_by_event(event)


func _set_menu_shortcut(
	action: StringName,
	menu: PopupMenu,
	label: String,
	id: int,
	echo := false,
) -> void:
	var menu_shortcut := Shortcut.new()
	var event := InputEventAction.new()
	event.action = action
	menu_shortcut.events.append(event)
	menu.add_shortcut(menu_shortcut, id, false, echo)
	menu.set_item_text(menu.get_item_index(id), label)


func _notification(what: int) -> void:
	if (
		what == NOTIFICATION_TRANSLATION_CHANGED
		and Global.current_project != null
		and layer < Global.current_project.layers.size()
	):
		tooltip_text = (
			tr("Frame: %s, Layer: %s") % [frame + 1, Global.current_project.layers[layer].name]
		)


func cel_switched(force_stylebox_change := false) -> void:
	if not is_inside_tree() or Global.current_project == null:
		return
	z_index = 1 if button_pressed else 0
	var current_theme := (
		Global.control.theme if is_instance_valid(Global.control) else ThemeDB.get_default_theme()
	)
	var is_guide := false
	for selected in Global.current_project.selected_cels:
		if selected[1] == layer or selected[0] == frame:
			is_guide = true
			break
	var pixel_mode := Stage4.active_mode()
	if pixel_mode != PhospriteTokens.LEGACY:
		Stage4.style_button(self, pixel_mode, is_guide)
		return
	Stage4.restore_button(self)
	if is_guide:
		if not _is_guide_stylebox or force_stylebox_change:
			var guide_stylebox := current_theme.get_stylebox("guide", "CelButton")
			add_theme_stylebox_override("normal", guide_stylebox)
			_is_guide_stylebox = true
	else:
		if _is_guide_stylebox or force_stylebox_change:
			var normal_stylebox := current_theme.get_stylebox("normal", "CelButton")
			add_theme_stylebox_override("normal", normal_stylebox)
			_is_guide_stylebox = false


func button_setup() -> void:
	if is_instance_valid(Global.animation_timeline):
		custom_minimum_size.x = Global.animation_timeline.cel_size
		custom_minimum_size.y = Global.animation_timeline.cel_size

	var base_layer := (Global.current_project as Project).layers[layer]
	tooltip_text = tr("Frame: %s, Layer: %s") % [frame + 1, base_layer.name]
	if cel is not AudioCel:
		cel_texture.texture = cel.image_texture
	if is_instance_valid(linked_rect):
		linked_rect.visible = cel.link_set != null
		if cel.link_set != null:
			linked_rect.color.h = cel.link_set["hue"]


func _on_CelButton_pressed() -> void:
	var project: Project = Global.current_project
	if Input.is_action_just_released(&"left_mouse") or Input.is_action_just_released(&"ui_accept"):
		Global.transform_content_confirmed.emit()
		var change_cel := true
		if Input.is_action_pressed("shift"):
			var prev_curr_frame := project.current_frame
			var prev_curr_layer := project.current_layer
			var frame_diff_sign := signi(frame - prev_curr_frame)
			if frame_diff_sign == 0:
				frame_diff_sign = 1
			var layer_diff_sign := signi(layer - prev_curr_layer)
			if layer_diff_sign == 0:
				layer_diff_sign = 1
			for i in range(prev_curr_frame, frame + frame_diff_sign, frame_diff_sign):
				for j in range(prev_curr_layer, layer + layer_diff_sign, layer_diff_sign):
					var frame_layer := [i, j]
					if !project.selected_cels.has(frame_layer):
						project.selected_cels.append(frame_layer)
		elif Global.is_ctrl_or_cmd_pressed():
			var frame_layer := [frame, layer]
			if project.selected_cels.has(frame_layer):
				if project.selected_cels.size() > 1:
					project.selected_cels.erase(frame_layer)
					change_cel = false
			else:
				project.selected_cels.append(frame_layer)
		else:  # If the button is pressed without Shift or Control
			project.selected_cels.clear()
			var frame_layer := [frame, layer]
			if !project.selected_cels.has(frame_layer):
				project.selected_cels.append(frame_layer)

		if change_cel:
			project.change_cel(frame, layer)
		else:
			project.change_cel(project.selected_cels[0][0], project.selected_cels[0][1])
			release_focus()

	elif Input.is_action_just_released("right_mouse"):
		popup_menu.popup_on_parent(Rect2(get_global_mouse_position(), Vector2.ONE))
		button_pressed = !button_pressed
	elif Input.is_action_just_released("middle_mouse"):
		button_pressed = !button_pressed
		_delete_cel_content()
	else:  # An example of this would be Space
		button_pressed = !button_pressed


func _on_PopupMenu_id_pressed(id: int) -> void:
	var project: Project = Global.current_project
	var layer_class := project.layers[layer]
	match id:
		MenuOptions.PROPERTIES:
			properties.cel_indices = _get_cel_indices()
			properties.popup_centered_clamped()
		MenuOptions.PLAY_AUDIO:
			if layer_class is AudioLayer:
				layer_class.playback_frame = frame
		MenuOptions.SELECT_PIXELS:
			Global.canvas.selection.select_cel_pixels(layer_class, project.frames[frame])
		MenuOptions.DELETE:
			_delete_cel_content()

		MenuOptions.LINK, MenuOptions.UNLINK:
			if id == MenuOptions.UNLINK:
				project.undo_redo.create_action("Unlink Cel")
				var selected_cels := _get_cel_indices(true)
				if not selected_cels.has([frame, layer]):
					selected_cels.append([frame, layer])  # Include this cel with the selected ones
				for cel_index in selected_cels:
					if layer != cel_index[1]:  # Skip selected cels not on the same layer
						continue
					var s_cel := project.frames[cel_index[0]].cels[cel_index[1]]
					if s_cel.link_set == null:  # Skip cels that aren't linked
						continue
					project.undo_redo.add_do_method(
						project.layers[layer].link_cel.bind(s_cel, null)
					)
					project.undo_redo.add_undo_method(
						project.layers[layer].link_cel.bind(s_cel, s_cel.link_set)
					)
					if s_cel.link_set.size() > 1:  # Skip copying content if not linked to another
						var new_texture := ImageTexture.create_from_image(s_cel.get_image())
						project.undo_redo.add_do_method(
							s_cel.set_content.bind(s_cel.copy_content(), new_texture)
						)
						project.undo_redo.add_undo_method(
							s_cel.set_content.bind(s_cel.get_content(), s_cel.image_texture)
						)

			elif id == MenuOptions.LINK:
				project.undo_redo.create_action("Link Cel")
				var link_set: Dictionary = {} if cel.link_set == null else cel.link_set
				if cel.link_set == null:
					project.undo_redo.add_do_method(
						project.layers[layer].link_cel.bind(cel, link_set)
					)
					project.undo_redo.add_undo_method(
						project.layers[layer].link_cel.bind(cel, null)
					)

				for cel_index in project.selected_cels:
					if layer != cel_index[1]:  # Skip selected cels not on the same layer
						continue
					var s_cel := project.frames[cel_index[0]].cels[cel_index[1]]
					if cel == s_cel:  # Don't need to link cel to itself
						continue
					if s_cel.link_set == link_set:  # Skip cels that were already linked
						continue
					project.undo_redo.add_do_method(
						project.layers[layer].link_cel.bind(s_cel, link_set)
					)
					project.undo_redo.add_undo_method(
						project.layers[layer].link_cel.bind(s_cel, s_cel.link_set)
					)
					project.undo_redo.add_do_method(
						s_cel.set_content.bind(cel.get_content(), cel.image_texture)
					)
					project.undo_redo.add_undo_method(
						s_cel.set_content.bind(s_cel.get_content(), s_cel.image_texture)
					)

			# Remove and add a new cel button to update appearance (can't use button_setup
			# because there is no guarantee that it will be the exact same cel button instance)
			# May be able to use button_setup with a lambda to find correct cel button in Godot 4
			for f in project.frames.size():
				project.undo_redo.add_do_method(
					Global.animation_timeline.project_cel_removed.bind(f, layer)
				)
				project.undo_redo.add_undo_method(
					Global.animation_timeline.project_cel_removed.bind(f, layer)
				)
				project.undo_redo.add_do_method(
					Global.animation_timeline.project_cel_added.bind(f, layer)
				)
				project.undo_redo.add_undo_method(
					Global.animation_timeline.project_cel_added.bind(f, layer)
				)

			project.undo_redo.add_do_method(Global.undo_or_redo.bind(false))
			project.undo_redo.add_undo_method(Global.undo_or_redo.bind(true))
			project.undo_redo.commit_action()

		MenuOptions.CLONE_CEL:
			_clone_cel_content()
		MenuOptions.SELECT:
			if is_instance_valid(Global.animation_timeline):
				var manager := Global.animation_timeline.get_node_or_null(
					"TimelineTouchSelectionManager"
				)
				if is_instance_valid(manager) and manager.has_method(&"enter_cel_multiselect"):
					manager.call(&"enter_cel_multiselect", frame, layer)


## Clones the cel content only (skips other properties like duration, opacity etc...)
func _clone_cel_content() -> void:
	var indices := _get_cel_indices()
	var project: Project = Global.current_project
	project.undo_redo.create_action("Draw")
	var new_selected_cels := []
	var new_end_frame: Frame = null  # Frame to be added at end of timeline if required
	for cel_index in indices:
		var frame_index: int = cel_index[0]
		var layer_index: int = cel_index[1]
		var new_frame_layer := [frame_index + 1, layer_index]
		if !new_selected_cels.has(new_frame_layer):
			new_selected_cels.append(new_frame_layer)
		var selected_cel := project.frames[frame_index].cels[layer_index]
		var next_cel: PixelCel = null
		var is_using_new_frame := false
		if new_frame_layer[0] >= project.frames.size():
			if not new_end_frame:
				new_end_frame = Global.animation_timeline.undo_redo_add_frame(new_frame_layer[0])
			next_cel = new_end_frame.cels[new_frame_layer[1]]
			is_using_new_frame = true
		else:
			next_cel = project.frames[new_frame_layer[0]].cels[new_frame_layer[1]]
		var old_content = next_cel.get_content()
		var new_content = selected_cel.copy_content()
		if next_cel.link_set == null or next_cel.link_set.is_empty():
			project.undo_redo.add_do_method(next_cel.set_content.bind(new_content))
			project.undo_redo.add_undo_method(next_cel.set_content.bind(old_content))
		else:
			for linked_cel in next_cel.link_set["cels"]:
				project.undo_redo.add_do_method(linked_cel.set_content.bind(new_content))
				project.undo_redo.add_undo_method(linked_cel.set_content.bind(old_content))
		project.undo_redo.add_do_method(
			Global.undo_or_redo.bind(false, frame_index + 1, layer_index, project)
		)
		if not is_using_new_frame:
			project.undo_redo.add_undo_method(
				Global.undo_or_redo.bind(true, frame_index + 1, layer_index, project)
			)
	project.undo_redo.add_do_property(project, "selected_cels", new_selected_cels)
	project.undo_redo.add_do_method(project.change_cel.bind(new_selected_cels[0][0]))
	project.undo_redo.add_undo_property(project, "selected_cels", indices)
	project.undo_redo.add_undo_method(project.change_cel.bind(indices[0][0]))
	project.undo_redo.commit_action()


func _delete_cel_content() -> void:
	var indices := _get_cel_indices()
	var project: Project = Global.current_project
	project.undo_redo.create_action("Draw")
	for cel_index in indices:
		var frame_index: int = cel_index[0]
		var layer_index: int = cel_index[1]
		var selected_cel := project.frames[frame_index].cels[layer_index]
		var empty_content = selected_cel.create_empty_content()
		var old_content = selected_cel.get_content()
		if selected_cel.link_set == null:
			project.undo_redo.add_do_method(selected_cel.set_content.bind(empty_content))
			project.undo_redo.add_undo_method(selected_cel.set_content.bind(old_content))
		else:
			for linked_cel in selected_cel.link_set["cels"]:
				project.undo_redo.add_do_method(linked_cel.set_content.bind(empty_content))
				project.undo_redo.add_undo_method(linked_cel.set_content.bind(old_content))
		project.undo_redo.add_do_method(
			Global.undo_or_redo.bind(false, frame_index, layer_index, project)
		)
		project.undo_redo.add_undo_method(
			Global.undo_or_redo.bind(true, frame_index, layer_index, project)
		)
	project.undo_redo.commit_action()


func _dim_checker() -> void:
	if (
		not is_inside_tree()
		or not is_instance_valid(cel)
		or not is_instance_valid(transparent_checker)
	):
		return
	var image := cel.get_image()
	if image == null:
		return
	if image.is_empty() or image.is_invisible():
		transparent_checker.visible = false
	else:
		transparent_checker.visible = true


func _get_drag_data(_position: Vector2) -> Variant:
	if has_meta(IOS_TOUCH_MOUSE_FILTER_META):
		return null
	if DisplayServer.is_touchscreen_available() and not button_pressed:
		return null
	var button := Button.new()
	button.size = size
	button.theme = Global.control.theme
	var texture_rect := TextureRect.new()
	texture_rect.size = cel_texture.size
	texture_rect.position = cel_texture.position
	texture_rect.expand = true
	texture_rect.texture = cel_texture.texture
	button.add_child(texture_rect)
	set_drag_preview(button)
	return _build_cel_drag_data()


func _build_cel_drag_data(
	modifier_swap_override = null, anchor_cel = null, preserve_relative := false
) -> Array:
	var data: Array = ["Cel", _get_cel_indices()]
	if modifier_swap_override != null or preserve_relative:
		data.append(bool(modifier_swap_override) if modifier_swap_override != null else false)
	if preserve_relative:
		(
			data
			. append(
				{
					"anchor": anchor_cel if anchor_cel != null else [frame, layer],
					"preserve_relative": true,
				}
			)
		)
	return data


static func compute_relative_cel_shift(
	drop_cels: Array,
	anchor_cel: Array,
	target_cel: Array,
	frame_count: int,
	layer_count: int,
	layer_scripts: Array,
) -> Dictionary:
	if drop_cels.is_empty() or anchor_cel.size() < 2 or target_cel.size() < 2:
		return {"valid": false}
	var offset := Vector2i(
		int(target_cel[0]) - int(anchor_cel[0]), int(target_cel[1]) - int(anchor_cel[1])
	)
	if offset == Vector2i.ZERO:
		return {"valid": false}
	var targets := []
	for cel_idx in drop_cels:
		var src_f := int(cel_idx[0])
		var src_l := int(cel_idx[1])
		var dst_f := src_f + offset.x
		var dst_l := src_l + offset.y
		if dst_f < 0 or dst_f >= frame_count or dst_l < 0 or dst_l >= layer_count:
			return {"valid": false}
		if src_l < 0 or src_l >= layer_scripts.size() or dst_l >= layer_scripts.size():
			return {"valid": false}
		if layer_scripts[src_l] != layer_scripts[dst_l]:
			return {"valid": false}
		targets.append([dst_f, dst_l])
	return {"valid": true, "offset": offset, "targets": targets}


static func build_relative_swap_chain_ops(drop_cels: Array, offset: Vector2i) -> Array:
	var selected_set: Dictionary = {}
	for cel_idx in drop_cels:
		selected_set[Vector2i(int(cel_idx[0]), int(cel_idx[1]))] = true
	var ops := []
	for key: Vector2i in selected_set.keys():
		if selected_set.has(key - offset):
			continue
		var chain: Array[Vector2i] = []
		var cur := key
		while selected_set.has(cur):
			chain.append(cur)
			cur += offset
		chain.append(cur)
		for idx in range(chain.size() - 2, -1, -1):
			var src := chain[idx]
			var dst := chain[idx + 1]
			ops.append([[src.x, src.y], [dst.x, dst.y]])
	return ops


func _drag_uses_modifier_swap(data: Array) -> bool:
	if data.size() >= 3:
		return bool(data[2])
	return Global.is_ctrl_or_cmd_pressed()


func _can_drop_data(pos: Vector2, data) -> bool:
	var project: Project = Global.current_project
	if typeof(data) != TYPE_ARRAY or data.size() < 2:
		Global.animation_timeline.drag_highlight.visible = false
		return false
	if data[0] != "Cel":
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
	var cel_vbox := frame_container.get_parent()
	var frame_container_index := frame_container.get_index()
	if pos.y > size.y / 2.0 and frame_container_index + 1 < cel_vbox.get_child_count():
		Global.animation_timeline.timeline_scroll.ensure_control_visible(
			cel_vbox.get_child(frame_container_index + 1)
		)
	if pos.y < size.y / 2.0 and frame_container_index - 1 > 0:
		Global.animation_timeline.timeline_scroll.ensure_control_visible(
			cel_vbox.get_child(frame_container_index - 1)
		)

	var drop_cels: Array = data[1]
	drop_cels.sort_custom(_sort_cel_indices_by_frame)
	var rel_opts: Dictionary = data[3] if data.size() >= 4 and data[3] is Dictionary else {}
	if bool(rel_opts.get("preserve_relative", false)) and drop_cels.size() > 1:
		return _can_drop_relative_cels(project, drop_cels, rel_opts)
	var drop_frames: PackedInt32Array = []
	var drop_layers: PackedInt32Array = []
	for cel_idx in drop_cels:
		drop_frames.append(cel_idx[0])
		drop_layers.append(cel_idx[1])

	# Get offset
	var offset: Vector2i = Vector2i.ZERO
	if drop_cels.size() > 0:
		offset.x = frame - drop_cels[0][0]  # We don't need a new array for this
		offset.y = layer - Array(drop_layers).max()

	var drop_layer := drop_layers[0]
	# Check if all dropped cels are on the same layer
	var different_layers := false
	for l in drop_layers:
		if l != layer:
			different_layers = true
	var is_swapping := _drag_uses_modifier_swap(data) or different_layers

	if is_swapping:
		for cel_idx in drop_cels:
			# Can't move to the same cel
			if drop_cels.has([cel_idx[0] + offset.x, cel_idx[1] + offset.y]):
				Global.animation_timeline.drag_highlight.visible = false
				return false
			# Can't move different types of layers between them
			if (
				project.layers[cel_idx[1]].get_script()
				!= project.layers[cel_idx[1] + offset.y].get_script()
			):
				Global.animation_timeline.drag_highlight.visible = false
				return false
	else:
		# Can't move to the same cel
		for d_frame in drop_frames:
			if d_frame == frame and drop_layers[-1] == layer:
				Global.animation_timeline.drag_highlight.visible = false
				return false
		# Can't move different types of layers between them
		for d_layer in drop_layers:
			if project.layers[d_layer].get_script() != project.layers[layer].get_script():
				Global.animation_timeline.drag_highlight.visible = false
				return false

	# Check if any of the dropped cels are linked
	var are_dropped_cels_linked := false
	for f in drop_frames:
		if project.frames[f].cels[drop_layer].link_set != null:
			are_dropped_cels_linked = true

	if (  # If both cels are on the same layer, or both are not linked
		drop_layer == layer
		or (project.frames[frame].cels[layer].link_set == null and not are_dropped_cels_linked)
	):
		var region: Rect2
		if is_swapping:  # Swap cels
			var copy_drop_cels := drop_cels.duplicate()  # to prevent overriting original array.
			# Don't highlight this button right now (it is done later, a few lines ahead)
			Global.animation_timeline.set_cels_highlight(copy_drop_cels, offset)
		else:  # Move cels
			if pos.x < size.x / 2.0:
				region = _get_region_rect(-0.125, 0.125)
				region.position.x -= 2  # Container spacing
			else:
				region = _get_region_rect(0.875, 1.125)
				region.position.x += 2  # Container spacing
		Global.animation_timeline.drag_highlight.global_position = region.position
		Global.animation_timeline.drag_highlight.size = region.size
		Global.animation_timeline.drag_highlight.visible = true
		return true

	Global.animation_timeline.drag_highlight.visible = false
	return false


func _drop_data(pos: Vector2, data) -> void:
	var drop_cels: Array = data[1]
	drop_cels.sort_custom(_sort_cel_indices_by_frame)
	var project: Project = Global.current_project
	var rel_opts: Dictionary = data[3] if data.size() >= 4 and data[3] is Dictionary else {}
	if bool(rel_opts.get("preserve_relative", false)) and drop_cels.size() > 1:
		_drop_data_relative_cels(project, drop_cels, rel_opts)
		return
	var drop_frames: PackedInt32Array = []
	var drop_layers: PackedInt32Array = []
	for cel_idx in drop_cels:
		drop_frames.append(cel_idx[0])
		drop_layers.append(cel_idx[1])
	var different_layers := false
	for l in drop_layers:
		if l != layer:
			different_layers = true
	# Get offset
	var offset: Vector2i = Vector2i.ZERO
	if drop_cels.size() > 0:
		offset.x = frame - drop_cels[0][0]  # We don't need a new array for this
		offset.y = layer - Array(drop_layers).max()
	project.undo_redo.create_action("Move Cels")
	if _drag_uses_modifier_swap(data) or different_layers:  # Swap cels
		var swap_cel_positions := []
		for cel_idx in drop_cels:
			var drop_point_frame: int = cel_idx[0] + offset.x
			var drop_point_layer: int = cel_idx[1] + offset.y
			# If Swapping is done with currently non-existing cels, ignore those
			if drop_point_frame < 0 or drop_point_frame >= project.frames.size():
				continue
			if drop_point_layer < 0 or drop_point_layer >= project.layers.size():
				continue
			# if layer types are incompatible
			if (
				project.layers[drop_point_layer].get_layer_type()
				!= project.layers[cel_idx[1]].get_layer_type()
			):
				continue
			swap_cel_positions.append([drop_point_frame, drop_point_layer])
			project.undo_redo.add_do_method(
				project.swap_cel.bind(drop_point_frame, drop_point_layer, cel_idx[0], cel_idx[1])
			)
			project.undo_redo.add_undo_method(
				project.swap_cel.bind(drop_point_frame, drop_point_layer, cel_idx[0], cel_idx[1])
			)
		project.undo_redo.add_do_property(project, "selected_cels", swap_cel_positions)
	else:  # Move cels
		var to_frame: int
		if pos.x < size.x / 2.0:
			to_frame = frame
		else:
			to_frame = frame + 1
		for drop_frame in drop_frames:
			if drop_frame < frame:
				to_frame -= 1
		var to_frames := range(to_frame, to_frame + drop_frames.size())
		project.undo_redo.add_do_method(
			project.move_cels_same_layer.bind(drop_frames, to_frames, layer)
		)
		project.undo_redo.add_undo_method(
			project.move_cels_same_layer.bind(to_frames, drop_frames, layer)
		)

	project.undo_redo.add_do_method(project.change_cel.bind(frame, layer))
	project.undo_redo.add_undo_method(
		project.change_cel.bind(project.current_frame, project.current_layer)
	)
	project.undo_redo.add_undo_method(Global.undo_or_redo.bind(true))
	project.undo_redo.add_do_method(Global.undo_or_redo.bind(false))
	project.undo_redo.commit_action()


func _can_drop_relative_cels(project: Project, drop_cels: Array, rel_opts: Dictionary) -> bool:
	var layer_scripts: Array = []
	for layer_obj in project.layers:
		layer_scripts.append(layer_obj.get_script())
	var anchor = rel_opts.get("anchor", drop_cels[0])
	var shift := compute_relative_cel_shift(
		drop_cels,
		anchor if anchor is Array else drop_cels[0],
		[frame, layer],
		project.frames.size(),
		project.layers.size(),
		layer_scripts,
	)
	if not bool(shift.get("valid", false)):
		Global.animation_timeline.drag_highlight.visible = false
		return false
	var offset: Vector2i = shift["offset"]
	if offset.y != 0:
		for cel_idx in drop_cels:
			var src_f := int(cel_idx[0])
			var src_l := int(cel_idx[1])
			var dst_f := src_f + offset.x
			var dst_l := src_l + offset.y
			if (
				project.frames[src_f].cels[src_l].link_set != null
				or project.frames[dst_f].cels[dst_l].link_set != null
			):
				Global.animation_timeline.drag_highlight.visible = false
				return false
	Global.animation_timeline.set_cels_highlight(drop_cels.duplicate(true), offset)
	Global.animation_timeline.drag_highlight.global_position = Vector2.ZERO
	Global.animation_timeline.drag_highlight.size = Vector2.ZERO
	Global.animation_timeline.drag_highlight.visible = true
	return true


func _drop_data_relative_cels(project: Project, drop_cels: Array, rel_opts: Dictionary) -> void:
	var layer_scripts: Array = []
	for layer_obj in project.layers:
		layer_scripts.append(layer_obj.get_script())
	var anchor = rel_opts.get("anchor", drop_cels[0])
	var shift := compute_relative_cel_shift(
		drop_cels,
		anchor if anchor is Array else drop_cels[0],
		[frame, layer],
		project.frames.size(),
		project.layers.size(),
		layer_scripts,
	)
	if not bool(shift.get("valid", false)):
		return
	var offset: Vector2i = shift["offset"]
	var shifted_cels: Array = shift["targets"]
	var old_selected := project.selected_cels.duplicate(true)
	project.undo_redo.create_action("Move Cels")
	if offset.y == 0:
		var by_layer: Dictionary = {}
		for cel_idx in drop_cels:
			var l_idx := int(cel_idx[1])
			if not by_layer.has(l_idx):
				by_layer[l_idx] = []
			(by_layer[l_idx] as Array).append(int(cel_idx[0]))
		for l_idx in by_layer.keys():
			var frames_arr: Array = by_layer[l_idx]
			frames_arr.sort()
			var from_frames := PackedInt32Array(frames_arr)
			var to_frames := PackedInt32Array()
			for f_val in from_frames:
				to_frames.append(f_val + offset.x)
			project.undo_redo.add_do_method(
				project.move_cels_same_layer.bind(from_frames, to_frames, l_idx)
			)
			project.undo_redo.add_undo_method(
				project.move_cels_same_layer.bind(to_frames, from_frames, l_idx)
			)
	else:
		var ops := build_relative_swap_chain_ops(drop_cels, offset)
		for op in ops:
			var src: Array = op[0]
			var dst: Array = op[1]
			project.undo_redo.add_do_method(project.swap_cel.bind(dst[0], dst[1], src[0], src[1]))
		for idx in range(ops.size() - 1, -1, -1):
			var op: Array = ops[idx]
			var src: Array = op[0]
			var dst: Array = op[1]
			project.undo_redo.add_undo_method(project.swap_cel.bind(dst[0], dst[1], src[0], src[1]))
	project.undo_redo.add_do_property(project, "selected_cels", shifted_cels)
	project.undo_redo.add_undo_property(project, "selected_cels", old_selected)
	project.undo_redo.add_do_method(project.change_cel.bind(frame, layer))
	project.undo_redo.add_undo_method(
		project.change_cel.bind(project.current_frame, project.current_layer)
	)
	project.undo_redo.add_undo_method(Global.undo_or_redo.bind(true))
	project.undo_redo.add_do_method(Global.undo_or_redo.bind(false))
	project.undo_redo.commit_action()


func _get_region_rect(x_begin: float, x_end: float) -> Rect2:
	var rect := get_global_rect()
	rect.position.x += rect.size.x * x_begin
	rect.size.x *= x_end - x_begin
	return rect


func _get_cel_indices(add_current_cel := false) -> Array:
	var indices := (Global.current_project as Project).selected_cels.duplicate()
	if not [frame, layer] in indices:
		if add_current_cel:
			indices.append([frame, layer])
		else:
			indices = [[frame, layer]]
	return indices


func _sort_cel_indices_by_frame(a: Array, b: Array) -> bool:
	var frame_a: int = a[0]
	var frame_b: int = b[0]
	if frame_a < frame_b:
		return true
	return false


func _is_playing_audio() -> void:
	if not is_inside_tree() or Global.current_project == null:
		return
	var project: Project = Global.current_project
	if frame >= project.frames.size() or layer >= project.layers.size():
		return
	var frame_class := project.frames[frame]
	var layer_class := project.layers[layer] as AudioLayer
	if layer_class == null:
		return
	var audio_length := layer_class.get_audio_length()
	var frame_pos := frame_class.position_in_seconds(project, layer_class.playback_frame)
	var audio_color := Color.LIGHT_GRAY
	var current_theme := (
		Global.control.theme if is_instance_valid(Global.control) else ThemeDB.get_default_theme()
	)
	var pressed_stylebox := current_theme.get_stylebox(&"pressed", &"CelButton")
	if pressed_stylebox is StyleBoxFlat:
		audio_color = pressed_stylebox.border_color
	var is_last_frame := frame + 1 >= project.frames.size()
	if not is_last_frame:
		is_last_frame = (
			project.frames[frame + 1].position_in_seconds(project, layer_class.playback_frame)
			>= audio_length
		)
	if frame_pos == 0 or (is_last_frame and frame_pos < audio_length and audio_length >= 1.0):
		cel_texture.texture = preload("res://assets/graphics/misc/musical_note.png")
		cel_texture.self_modulate = audio_color
		linked_rect.visible = false
	else:
		linked_rect.visible = frame_pos < audio_length and frame_pos > 0
		linked_rect.color = audio_color
		cel_texture.texture = null
