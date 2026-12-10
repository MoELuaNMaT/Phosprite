class_name LayerButton
extends HBoxContainer

enum MenuOptions {
	PROPERTIES, CLIPPING_MASK, FLATTEN, FLATTEN_VISIBLE, DUPLICATE, MERGE_DOWN, EFFECTS
}

const HIERARCHY_DEPTH_PIXEL_SHIFT := 24
const Stage4 := preload("res://src/UI/DesignSystem/PhospriteStage4Chrome.gd")
const PhospriteTokens := preload("res://src/UI/DesignSystem/PhospriteTokens.gd")
const QIcons := preload("res://src/UI/DesignSystem/PhospriteQIcons.gd")
const Q_LAYER_TYPE_IDS := [&"layer_pixel", &"layer_group", &"", &"layer_tilemap", &"layer_audio"]
const ARRAY_TEXTURE_TYPES: Array[Texture2D] = [
	preload("res://assets/graphics/layers/type_icons/layer_pixel.png"),
	preload("res://assets/graphics/layers/type_icons/layer_group.png"),
	preload("res://assets/graphics/layers/type_icons/layer_3d.png"),
	preload("res://assets/graphics/layers/type_icons/layer_tilemap.png"),
	preload("res://assets/graphics/layers/type_icons/layer_sound.png")
]

var layer_index := 0:
	set(value):
		layer_index = value
		if is_instance_valid(main_button):
			main_button.layer_index = value
		if is_instance_valid(hierarchy_spacer):
			hierarchy_spacer.layer_index = value
var button_pressed := false:
	set(value):
		button_pressed = value
		main_button.button_pressed = value
	get:
		return main_button.button_pressed
var animation_running := false
var audio_playing_at_frame := 0
var audio_player: AudioStreamPlayer

var _old_camera_auto_release_gui_focus: bool
var _bound_layer: BaseLayer
var _bound_color_ancestors: Array[BaseLayer] = []
@onready var properties: AcceptDialog = (
	Global.control.find_child("LayerProperties") if is_instance_valid(Global.control) else null
)
@onready var main_button := %LayerMainButton as Button
@onready var expand_button := %ExpandButton as BaseButton
@onready var visibility_button := %VisibilityButton as BaseButton
@onready var lock_button := %LockButton as BaseButton
@onready var label := %LayerNameLabel as Label
@onready var line_edit := %LayerNameLineEdit as LineEdit
@onready var hierarchy_spacer := %LayerHierarchyIndicator as Control
@onready var layer_fx_texture_rect := %LayerFXTextureRect as TextureRect
@onready var layer_type_texture_rect := %LayerTypeTextureRect as TextureRect
@onready var layer_ui_color := $LayerMainButton/LayerUIColor as ColorRect
@onready var linked_button := %LinkButton as BaseButton
@onready var clipping_mask_icon := %ClippingMask as TextureRect
@onready var popup_menu := $PopupMenu as PopupMenu


func _ready() -> void:
	if DisplayServer.is_touchscreen_available() or OS.get_name() == "iOS":
		mouse_filter = Control.MOUSE_FILTER_PASS
	main_button.layer_index = layer_index
	main_button.hierarchy_depth_pixel_shift = HIERARCHY_DEPTH_PIXEL_SHIFT
	hierarchy_spacer.hierarchy_depth_pixel_shift = HIERARCHY_DEPTH_PIXEL_SHIFT
	if not Global.cel_switched.is_connected(_on_cel_switched):
		Global.cel_switched.connect(_on_cel_switched)
	popup_menu.about_to_popup.connect(_sync_layer_context_menu)
	var layer := (Global.current_project as Project).layers[layer_index]
	_bound_layer = layer
	if not layer.name_changed.is_connected(_on_layer_name_changed):
		layer.name_changed.connect(_on_layer_name_changed)
	if not layer.visibility_changed.is_connected(_on_layer_visibility_changed):
		layer.visibility_changed.connect(_on_layer_visibility_changed)
	if not layer.locked_changed.is_connected(update_buttons):
		layer.locked_changed.connect(update_buttons)
	if not layer.ui_color_changed.is_connected(_on_layer_ui_color_changed):
		layer.ui_color_changed.connect(_on_layer_ui_color_changed)
	refresh_ancestor_color_sources()
	if layer is PixelLayer:
		linked_button.visible = true
	elif layer is GroupLayer:
		expand_button.visible = true
	elif layer is AudioLayer:
		audio_player = AudioStreamPlayer.new()
		audio_player.stream = layer.audio
		if not layer.audio_changed.is_connected(_on_layer_audio_changed):
			layer.audio_changed.connect(_on_layer_audio_changed)
		add_child(audio_player)
		if is_instance_valid(Global.animation_timeline):
			Global.animation_timeline.animation_started.connect(_on_animation_started)
			Global.animation_timeline.animation_looped.connect(_on_animation_looped)
			Global.animation_timeline.animation_finished.connect(_on_animation_finished)
	if is_instance_valid(Global.animation_timeline):
		custom_minimum_size.y = Global.animation_timeline.cel_size
	label.text = layer.name
	line_edit.text = layer.name
	layer_ui_color.color = layer.get_ui_color()
	layer_fx_texture_rect.visible = layer.effects.size() > 0
	layer_type_texture_rect.texture = ARRAY_TEXTURE_TYPES[layer.get_layer_type()]
	if not layer.effects_added_removed.is_connected(_on_layer_effects_added_removed):
		layer.effects_added_removed.connect(_on_layer_effects_added_removed)
	for child in $HBoxContainer.get_children():
		if not child is Button:
			continue
		var texture := child.get_child(0)
		if not texture is TextureRect:
			continue
		texture.modulate = Global.modulate_icon_color
	# Visualize how deep into the hierarchy the layer is
	hierarchy_spacer.layer_index = layer_index
	update_buttons()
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
	if is_instance_valid(Global.animation_timeline):
		if Global.animation_timeline.animation_started.is_connected(_on_animation_started):
			Global.animation_timeline.animation_started.disconnect(_on_animation_started)
		if Global.animation_timeline.animation_looped.is_connected(_on_animation_looped):
			Global.animation_timeline.animation_looped.disconnect(_on_animation_looped)
		if Global.animation_timeline.animation_finished.is_connected(_on_animation_finished):
			Global.animation_timeline.animation_finished.disconnect(_on_animation_finished)
	for ancestor in _bound_color_ancestors:
		if (
			is_instance_valid(ancestor)
			and ancestor.ui_color_changed.is_connected(_on_ancestor_ui_color_changed)
		):
			ancestor.ui_color_changed.disconnect(_on_ancestor_ui_color_changed)
	_bound_color_ancestors.clear()
	var layer := _bound_layer
	if is_instance_valid(layer):
		if layer.name_changed.is_connected(_on_layer_name_changed):
			layer.name_changed.disconnect(_on_layer_name_changed)
		if layer.visibility_changed.is_connected(_on_layer_visibility_changed):
			layer.visibility_changed.disconnect(_on_layer_visibility_changed)
		if layer.locked_changed.is_connected(update_buttons):
			layer.locked_changed.disconnect(update_buttons)
		if layer.ui_color_changed.is_connected(_on_layer_ui_color_changed):
			layer.ui_color_changed.disconnect(_on_layer_ui_color_changed)
		if layer.effects_added_removed.is_connected(_on_layer_effects_added_removed):
			layer.effects_added_removed.disconnect(_on_layer_effects_added_removed)
		if layer is AudioLayer and layer.audio_changed.is_connected(_on_layer_audio_changed):
			layer.audio_changed.disconnect(_on_layer_audio_changed)
	_bound_layer = null


func _on_layer_name_changed() -> void:
	if not is_inside_tree() or not is_instance_valid(_bound_layer):
		return
	if is_instance_valid(label):
		label.text = _bound_layer.name
	if is_instance_valid(line_edit):
		line_edit.text = _bound_layer.name


func _on_layer_ui_color_changed() -> void:
	if (
		not is_inside_tree()
		or not is_instance_valid(_bound_layer)
		or not is_instance_valid(layer_ui_color)
	):
		return
	layer_ui_color.color = _bound_layer.get_ui_color()


func _on_layer_audio_changed() -> void:
	if (
		not is_inside_tree()
		or not is_instance_valid(_bound_layer)
		or not (_bound_layer is AudioLayer)
		or not is_instance_valid(audio_player)
	):
		return
	audio_player.stream = (_bound_layer as AudioLayer).audio


func _on_layer_effects_added_removed() -> void:
	if (
		not is_inside_tree()
		or not is_instance_valid(_bound_layer)
		or not is_instance_valid(layer_fx_texture_rect)
	):
		return
	layer_fx_texture_rect.visible = _bound_layer.effects.size() > 0


func _stop_audio_player() -> void:
	if is_instance_valid(audio_player):
		audio_player.stop()


func _refresh_stage4_visuals() -> void:
	if not is_inside_tree():
		return
	var mode := Stage4.active_mode()
	Stage4.style_button(main_button, mode)
	for side_button in [visibility_button, lock_button, linked_button, expand_button]:
		PhospriteStage4Timeline.style_flat_layer_button(side_button, mode)
	if (
		not is_node_ready()
		or Global.current_project == null
		or layer_index >= Global.current_project.layers.size()
	):
		return
	var layer := (Global.current_project as Project).layers[layer_index]
	var ltype := layer.get_layer_type()
	if mode != PhospriteTokens.LEGACY and ltype >= 0 and ltype < Q_LAYER_TYPE_IDS.size():
		var q_id: StringName = Q_LAYER_TYPE_IDS[ltype]
		if q_id != &"":
			var q_tex := QIcons.compact_icon_1x(q_id)
			if q_tex != null:
				layer_type_texture_rect.set_meta(&"phosprite_q_icon_active", true)
				layer_type_texture_rect.texture = q_tex
				layer_type_texture_rect.modulate = PhospriteTokens.color(mode, &"text_muted")
				layer_type_texture_rect.texture_filter = CanvasItem.TEXTURE_FILTER_NEAREST
	else:
		layer_type_texture_rect.remove_meta(&"phosprite_q_icon_active")
		layer_type_texture_rect.texture = ARRAY_TEXTURE_TYPES[ltype]
		layer_type_texture_rect.modulate = Global.modulate_icon_color
	update_buttons()


## Reparenting a layer changes the ancestors that affect its inherited UI color.
## Reuse this row on reorder, but rebind only those ancestor dependencies.
func refresh_ancestor_color_sources() -> void:
	for ancestor in _bound_color_ancestors:
		if (
			is_instance_valid(ancestor)
			and ancestor.ui_color_changed.is_connected(_on_ancestor_ui_color_changed)
		):
			ancestor.ui_color_changed.disconnect(_on_ancestor_ui_color_changed)
	_bound_color_ancestors.clear()
	var layer := _resolve_layer()
	if layer == null:
		return
	for ancestor in layer.get_ancestors():
		if not ancestor.ui_color_changed.is_connected(_on_ancestor_ui_color_changed):
			ancestor.ui_color_changed.connect(_on_ancestor_ui_color_changed)
		_bound_color_ancestors.append(ancestor)
	_on_ancestor_ui_color_changed()


func _on_ancestor_ui_color_changed() -> void:
	if not is_inside_tree() or not is_instance_valid(layer_ui_color):
		return
	var layer := _resolve_layer()
	if layer != null:
		layer_ui_color.color = layer.get_ui_color()


func _on_cel_switched() -> void:
	if not is_inside_tree() or not is_instance_valid(main_button):
		return
	z_index = 1 if button_pressed else 0
	var project: Project = Global.current_project
	var layer := _resolve_layer()
	if project == null or layer == null:
		return
	if layer is AudioLayer:
		if not is_instance_valid(audio_player):
			return
		if not layer.is_visible_in_hierarchy():
			audio_player.stop()
			return
		if animation_running:
			var current_frame := project.current_frame
			if (
				current_frame == layer.playback_frame
				or (current_frame == 0 and layer.playback_frame < 0)
				## True when switching cels while the animation is running
				or current_frame != audio_playing_at_frame + 1
			):
				_play_audio(false)
			audio_playing_at_frame = current_frame
		else:
			_play_audio(true)


func _on_layer_visibility_changed() -> void:
	if not is_inside_tree():
		return
	update_buttons()
	var layer := _resolve_layer()
	if layer is AudioLayer:
		_play_audio(not animation_running)


func _on_animation_started(_dir: bool) -> void:
	animation_running = true
	_play_audio(false)


func _on_animation_looped() -> void:
	var layer := _resolve_layer()
	if layer is AudioLayer:
		if layer.playback_frame > 0 or not layer.is_visible_in_hierarchy():
			if is_instance_valid(audio_player):
				audio_player.stop()


func _set_side_q_icon(tex_rect: TextureRect, icon_id: StringName) -> void:
	if tex_rect == null:
		return
	var q_tex := QIcons.compact_icon_1x(icon_id)
	if q_tex == null:
		return
	tex_rect.set_meta(&"phosprite_q_icon_active", true)
	tex_rect.texture = q_tex
	tex_rect.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	tex_rect.stretch_mode = TextureRect.STRETCH_KEEP_CENTERED
	var mode := Stage4.active_mode()
	tex_rect.modulate = (
		PhospriteTokens.color(mode, &"text_primary")
		if mode != PhospriteTokens.LEGACY
		else Global.modulate_icon_color
	)
	tex_rect.texture_filter = CanvasItem.TEXTURE_FILTER_NEAREST


func _on_animation_finished() -> void:
	animation_running = false
	if is_instance_valid(audio_player):
		audio_player.stop()


func _play_audio(single_frame: bool) -> void:
	if not is_instance_valid(audio_player):
		return
	var project: Project = Global.current_project
	var base_layer := _resolve_layer()
	if project == null or not (base_layer is AudioLayer):
		return
	var layer := base_layer as AudioLayer
	if not layer.is_visible_in_hierarchy():
		return
	var audio_length := layer.get_audio_length()
	var frame := project.frames[project.current_frame]
	var frame_pos := frame.position_in_seconds(project, layer.playback_frame)
	if frame_pos >= 0 and frame_pos < audio_length:
		audio_player.play(frame_pos)
		audio_playing_at_frame = project.current_frame
		if single_frame:
			var timer := get_tree().create_timer(frame.get_duration_in_seconds(project.fps))
			timer.timeout.connect(_stop_audio_player)
	else:
		audio_player.stop()


func _resolve_layer() -> BaseLayer:
	var project: Project = Global.current_project
	if project != null and layer_index >= 0 and layer_index < project.layers.size():
		_bound_layer = project.layers[layer_index]
		return _bound_layer
	if is_instance_valid(_bound_layer):
		return _bound_layer
	return null


func update_buttons() -> void:
	if not is_inside_tree():
		return
	var layer := _resolve_layer()
	if (
		layer == null
		or not is_instance_valid(visibility_button)
		or not is_instance_valid(lock_button)
	):
		return
	if layer is GroupLayer and is_instance_valid(expand_button):
		if layer.expanded:
			Global.change_button_texturerect(expand_button.get_child(0), "group_expanded.png")
		else:
			Global.change_button_texturerect(expand_button.get_child(0), "group_collapsed.png")

	var px_mode := Stage4.active_mode() != PhospriteTokens.LEGACY
	var vis_tr := visibility_button.get_child(0) as TextureRect
	var lock_tr := lock_button.get_child(0) as TextureRect
	if px_mode:
		var cur_mode := Stage4.active_mode()
		PhospriteStage4Timeline.apply_layer_icon(
			vis_tr, &"eye_open" if layer.visible else &"eye_closed", cur_mode
		)
		PhospriteStage4Timeline.apply_layer_icon(
			lock_tr, &"lock_closed" if layer.locked else &"lock_open", cur_mode
		)
		if linked_button:
			var link_tr := linked_button.get_child(0) as TextureRect
			PhospriteStage4Timeline.apply_layer_icon(
				link_tr,
				&"cel_linked" if layer.new_cels_linked else &"cel_unlinked",
				Stage4.active_mode()
			)
	else:
		var legacy_seed := load("res://assets/graphics/layers/layer_visible.png") as Texture2D
		for tr_item in [vis_tr, lock_tr, linked_button.get_child(0) if linked_button else null]:
			if tr_item is TextureRect:
				var rect := tr_item as TextureRect
				rect.remove_meta(&"phosprite_q_icon_active")
				rect.modulate = Global.modulate_icon_color
				if rect.texture == null or rect.texture.resource_path.is_empty():
					rect.texture = legacy_seed
		if layer.visible:
			Global.change_button_texturerect(vis_tr, "layer_visible.png")
		else:
			Global.change_button_texturerect(vis_tr, "layer_invisible.png")
		if layer.locked:
			Global.change_button_texturerect(lock_tr, "lock.png")
		else:
			Global.change_button_texturerect(lock_tr, "unlock.png")
		if linked_button:
			if layer.new_cels_linked:
				Global.change_button_texturerect(linked_button.get_child(0), "linked_layer.png")
			else:
				Global.change_button_texturerect(linked_button.get_child(0), "unlinked_layer.png")

	visibility_button.modulate.a = 1
	lock_button.modulate.a = 1
	if is_instance_valid(popup_menu):
		popup_menu.set_item_checked(MenuOptions.CLIPPING_MASK, layer.clipping_mask)
	if is_instance_valid(clipping_mask_icon):
		clipping_mask_icon.visible = layer.clipping_mask
	if is_instance_valid(layer.parent):
		if not layer.parent.is_visible_in_hierarchy():
			visibility_button.modulate.a = 0.33
		if layer.parent.is_locked_in_hierarchy():
			lock_button.modulate.a = 0.33


## When pressing a button, change the appearance of other layers (ie: expand or visible)
func _update_buttons_all_layers() -> void:
	Global.animation_timeline.update_layer_expanded_status()
	Global.animation_timeline.update_global_layer_buttons()


static func _refresh_clipping_mask_ui() -> void:
	if is_instance_valid(Global.animation_timeline):
		if Global.animation_timeline.has_method("update_layer_expanded_status"):
			Global.animation_timeline.update_layer_expanded_status()
		if Global.animation_timeline.has_method("update_global_layer_buttons"):
			Global.animation_timeline.update_global_layer_buttons()
	if is_instance_valid(Global.canvas):
		Global.canvas.update_all_layers = true
		Global.canvas.draw_layers()


func _input(event: InputEvent) -> void:
	if not is_instance_valid(line_edit):
		return
	if not line_edit.visible:
		if (
			Global.current_project != null
			and Input.is_action_just_pressed(&"rename_layer")
			and layer_index == Global.current_project.current_layer
		):
			_show_rename_edit()
		return
	if event.is_action_pressed(&"ui_cancel") or event.is_action_released(&"ui_cancel"):
		_cancel_layer_rename()
		return
	if event.is_action_pressed(&"ui_accept") or event.is_action_released(&"ui_accept"):
		if event is InputEventKey and (event as InputEventKey).keycode == KEY_SPACE:
			return
		_save_layer_name(line_edit.text)
		var viewport := get_viewport()
		if viewport != null:
			viewport.set_input_as_handled()


func _cancel_layer_rename() -> void:
	var layer := _resolve_layer()
	if layer != null:
		line_edit.text = layer.name
		if is_instance_valid(label):
			label.text = layer.name
	# Hide before focus changes so focus_exited sees line_edit.visible == false and skips saving.
	line_edit.visible = false
	line_edit.editable = false
	if is_instance_valid(label):
		label.visible = true
	if is_instance_valid(Global.camera):
		Global.camera.auto_release_gui_focus = _old_camera_auto_release_gui_focus
	var viewport := get_viewport()
	if viewport != null:
		viewport.set_input_as_handled()


func _on_layer_main_button_pressed() -> void:
	var project: Project = Global.current_project
	Global.transform_content_confirmed.emit()
	var prev_curr_layer := project.current_layer
	if Input.is_action_pressed(&"shift"):
		var layer_diff_sign := signi(layer_index - prev_curr_layer)
		if layer_diff_sign == 0:
			layer_diff_sign = 1
		for i in range(0, project.frames.size()):
			for j in range(prev_curr_layer, layer_index + layer_diff_sign, layer_diff_sign):
				var frame_layer := [i, j]
				if !project.selected_cels.has(frame_layer):
					project.selected_cels.append(frame_layer)
		project.change_cel(-1, layer_index)
	elif Global.is_ctrl_or_cmd_pressed():
		for i in range(0, project.frames.size()):
			var frame_layer := [i, layer_index]
			if !project.selected_cels.has(frame_layer):
				project.selected_cels.append(frame_layer)
		project.change_cel(-1, layer_index)
	else:  # If the button is pressed without Shift or Control
		_select_current_layer()


func _on_main_button_gui_input(event: InputEvent) -> void:
	if not event is InputEventMouseButton:
		return
	if event.button_index == MOUSE_BUTTON_LEFT:
		if event.double_click:
			_show_rename_edit()

	elif event.button_index == MOUSE_BUTTON_RIGHT and event.pressed:
		popup_menu.popup_on_parent(Rect2(get_global_mouse_position(), Vector2.ONE))


func _on_layer_name_line_edit_focus_exited() -> void:
	_save_layer_name(line_edit.text)


func _show_rename_edit() -> void:
	# Temporarily disable gui focus release mechanism when renaming layer.
	if is_instance_valid(Global.camera):
		_old_camera_auto_release_gui_focus = Global.camera.auto_release_gui_focus
		Global.camera.auto_release_gui_focus = false
	label.visible = false
	line_edit.visible = true
	line_edit.editable = true
	line_edit.grab_focus()
	line_edit.select_all()
	line_edit.caret_column = line_edit.text.length()


func _save_layer_name(new_name: String) -> void:
	if not is_instance_valid(line_edit) or not line_edit.visible:
		return
	line_edit.visible = false
	line_edit.editable = false
	if is_instance_valid(label):
		label.visible = true
	if is_instance_valid(Global.camera):
		Global.camera.auto_release_gui_focus = _old_camera_auto_release_gui_focus

	var project: Project = Global.current_project
	if project == null or layer_index < 0 or layer_index >= project.layers.size():
		return
	var layer: BaseLayer = project.layers[layer_index]
	if new_name.strip_edges().is_empty() or new_name == layer.name:
		line_edit.text = layer.name
		if is_instance_valid(label):
			label.text = layer.name
		return

	project.undo_redo.create_action("Rename Layer")
	project.undo_redo.add_do_property(layer, "name", new_name)
	project.undo_redo.add_undo_property(layer, "name", layer.name)
	project.undo_redo.add_do_method(Global.undo_or_redo.bind(false))
	project.undo_redo.add_undo_method(Global.undo_or_redo.bind(true))
	project.undo_redo.commit_action()


func _on_expand_button_pressed() -> void:
	var layer := (Global.current_project as Project).layers[layer_index]
	layer.expanded = !layer.expanded
	_update_buttons_all_layers()


func _on_visibility_button_pressed() -> void:
	var project = Global.current_project
	if Global.layer_visibility_undoable:
		project.undo_redo.create_action("Change Layer Visibility")

	Global.transform_content_confirmed.emit()
	var layer := (Global.current_project as Project).layers[layer_index]
	if Input.is_key_pressed(KEY_ALT):
		var one_hidden_by_other_layer := false
		for other_layer in Global.current_project.layers:
			if other_layer.hidden_by_other_layer:
				one_hidden_by_other_layer = true
				break
		for other_layer in Global.current_project.layers:
			if other_layer != layer and other_layer not in layer.get_ancestors():
				if Global.layer_visibility_undoable:
					project.undo_redo.add_do_property(
						other_layer, "visible", one_hidden_by_other_layer
					)
					project.undo_redo.add_undo_property(other_layer, "visible", other_layer.visible)
				else:
					other_layer.visible = one_hidden_by_other_layer
			else:
				if Global.layer_visibility_undoable:
					project.undo_redo.add_do_property(other_layer, "visible", true)
					project.undo_redo.add_undo_property(other_layer, "visible", other_layer.visible)
				else:
					other_layer.visible = true

			if Global.layer_visibility_undoable:
				project.undo_redo.add_do_property(
					other_layer, "hidden_by_other_layer", not one_hidden_by_other_layer
				)
				project.undo_redo.add_undo_property(
					other_layer, "hidden_by_other_layer", other_layer.hidden_by_other_layer
				)
			else:
				other_layer.hidden_by_other_layer = not one_hidden_by_other_layer
	else:
		if Global.layer_visibility_undoable:
			project.undo_redo.add_do_property(layer, "visible", not layer.visible)
			project.undo_redo.add_undo_property(layer, "visible", layer.visible)
		else:
			layer.visible = not layer.visible

	if Global.select_layer_on_button_click:
		_select_current_layer()

	if Global.layer_visibility_undoable:
		project.undo_redo.add_do_property(Global.canvas, "update_all_layers", true)
		project.undo_redo.add_undo_property(Global.canvas, "update_all_layers", true)
		project.undo_redo.add_do_method(Global.canvas.queue_redraw)
		project.undo_redo.add_undo_method(Global.canvas.queue_redraw)
		project.undo_redo.add_do_method(_update_buttons_all_layers)
		project.undo_redo.add_undo_method(_update_buttons_all_layers)
		project.undo_redo.add_do_method(Global.undo_or_redo.bind(false))
		project.undo_redo.add_undo_method(Global.undo_or_redo.bind(true))
		project.undo_redo.commit_action()
	else:
		Global.canvas.update_all_layers = true
		Global.canvas.queue_redraw()
		_update_buttons_all_layers()


func _on_lock_button_pressed() -> void:
	var project = Global.current_project
	Global.transform_content_confirmed.emit()
	var layer := (Global.current_project as Project).layers[layer_index]

	if Global.layer_locking_undoable:
		project.undo_redo.create_action("Change Layer Locked Status")
		project.undo_redo.add_do_property(layer, "locked", not layer.locked)
		project.undo_redo.add_undo_property(layer, "locked", layer.locked)
	else:
		layer.locked = not layer.locked

	if Global.select_layer_on_button_click:
		_select_current_layer()

	if Global.layer_locking_undoable:
		project.undo_redo.add_do_method(_update_buttons_all_layers)
		project.undo_redo.add_undo_method(_update_buttons_all_layers)
		project.undo_redo.add_do_method(_update_delete_layer_button)
		project.undo_redo.add_undo_method(_update_delete_layer_button)
		project.undo_redo.add_do_method(Global.undo_or_redo.bind(false))
		project.undo_redo.add_undo_method(Global.undo_or_redo.bind(true))

		project.undo_redo.commit_action()
	else:
		_update_buttons_all_layers()
		_update_delete_layer_button()


func _update_delete_layer_button() -> void:
	var layer := (Global.current_project as Project).layers[
		(Global.current_project as Project).current_layer
	]
	var child_count := layer.get_child_count(true)
	Global.disable_button(
		Global.animation_timeline.remove_layer,
		layer.is_locked_in_hierarchy() or Global.current_project.layers.size() == child_count + 1
	)


func _on_link_button_pressed() -> void:
	Global.transform_content_confirmed.emit()
	var layer := (Global.current_project as Project).layers[layer_index]
	if not layer is PixelLayer:
		return
	layer.new_cels_linked = !layer.new_cels_linked
	update_buttons()
	if Global.select_layer_on_button_click:
		_select_current_layer()


func _select_current_layer() -> void:
	Global.current_project.selected_cels.clear()
	var frame_layer := [(Global.current_project as Project).current_frame, layer_index]
	if !Global.current_project.selected_cels.has(frame_layer):
		Global.current_project.selected_cels.append(frame_layer)

	Global.current_project.change_cel(-1, layer_index)


func _on_popup_menu_id_pressed(id: int) -> void:
	var project: Project = Global.current_project
	var context_layer := project.layers[layer_index]
	if id == MenuOptions.PROPERTIES:
		properties.layer_indices = _get_layer_indices()
		properties.popup_centered_clamped()
	elif id == MenuOptions.CLIPPING_MASK:
		# Layer context actions must respect the swipe-selected batch.
		var new_clipping_mask := not context_layer.clipping_mask
		var has_change := false
		for selected_index in _get_layer_indices():
			if selected_index <= 0 and new_clipping_mask:
				continue
			if project.layers[selected_index].clipping_mask != new_clipping_mask:
				has_change = true
				break
		if not has_change:
			return
		project.undo_redo.create_action("Set Layer Clipping Mask")
		for selected_index in _get_layer_indices():
			if selected_index <= 0 and new_clipping_mask:
				continue
			var layer := project.layers[selected_index]
			project.undo_redo.add_do_property(layer, "clipping_mask", new_clipping_mask)
			project.undo_redo.add_undo_property(layer, "clipping_mask", layer.clipping_mask)
		project.undo_redo.add_do_method(LayerButton._refresh_clipping_mask_ui)
		project.undo_redo.add_undo_method(LayerButton._refresh_clipping_mask_ui)
		project.undo_redo.add_do_method(Global.undo_or_redo.bind(false))
		project.undo_redo.add_undo_method(Global.undo_or_redo.bind(true))
		project.undo_redo.commit_action()
		update_buttons()
	elif id == MenuOptions.FLATTEN:
		var indices := _get_layer_indices()
		Global.animation_timeline.flatten_layers.call_deferred(indices, false)
	elif id == MenuOptions.FLATTEN_VISIBLE:
		var indices := _get_layer_indices()
		Global.animation_timeline.flatten_layers.call_deferred(indices, true)
	elif id == MenuOptions.DUPLICATE:
		_focus_context_layer()
		Global.animation_timeline._on_CloneLayer_pressed()
	elif id == MenuOptions.MERGE_DOWN:
		_focus_context_layer()
		Global.animation_timeline._toggle_layer_buttons()
		if not Global.animation_timeline.merge_down_layer.disabled:
			Global.animation_timeline._on_MergeDownLayer_pressed()
	elif id == MenuOptions.EFFECTS:
		_focus_context_layer()
		Global.animation_timeline.open_current_layer_effects()


func _sync_layer_context_menu() -> void:
	_focus_context_layer()
	var project: Project = Global.current_project
	if project == null or layer_index >= project.layers.size():
		return
	var timeline := Global.animation_timeline as AnimationTimeline
	if not is_instance_valid(timeline):
		return
	timeline._toggle_layer_buttons()
	popup_menu.set_item_checked(
		MenuOptions.CLIPPING_MASK, project.layers[layer_index].clipping_mask
	)
	popup_menu.set_item_disabled(MenuOptions.CLIPPING_MASK, layer_index == 0)
	popup_menu.set_item_disabled(MenuOptions.MERGE_DOWN, timeline.merge_down_layer.disabled)
	popup_menu.set_item_disabled(MenuOptions.EFFECTS, project.layers[layer_index] is AudioLayer)


func _focus_context_layer() -> void:
	var project: Project = Global.current_project
	if project == null or layer_index < 0 or layer_index >= project.layers.size():
		return
	var selected := false
	for selected_cel in project.selected_cels:
		if int(selected_cel[1]) == layer_index:
			selected = true
			break
	if not selected:
		_select_current_layer()
	elif project.current_layer != layer_index:
		project.change_cel(-1, layer_index)


func _get_layer_indices() -> PackedInt32Array:
	var indices := []
	for cel in Global.current_project.selected_cels:
		var l: int = cel[1]
		if not l in indices:
			indices.append(l)
	indices.sort()
	if not layer_index in indices:
		indices = [layer_index]
	return indices
