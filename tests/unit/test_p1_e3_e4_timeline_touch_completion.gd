extends "res://tests/test_base.gd"

const BOOTSTRAP := preload("res://src/UI/Timeline/TimelinePanelTouchBootstrap.gd")
const MANAGER := preload("res://src/UI/Timeline/TimelinePanelTouchManager.gd")
const BOOTSTRAP_SOURCE := "res://src/UI/Timeline/TimelinePanelTouchBootstrap.gd"
const MANAGER_SOURCE := "res://src/UI/Timeline/TimelinePanelTouchManager.gd"
const FRAME_SCENE_SOURCE := "res://src/UI/Timeline/FrameButton.tscn"


func test_frame_scene_installs_timeline_touch_manager_additively() -> void:
	var src := FileAccess.get_file_as_string(FRAME_SCENE_SOURCE)
	check_has(src, "FrameButton.gd", "native FrameButton behavior must remain installed")
	check_has(
		src,
		"TimelinePanelTouchBootstrap.gd",
		"E3/E4 touch layout bootstrap must be additive",
	)
	check_has(src, "TimelinePanelTouchBootstrap", "Frame scene must host the bootstrap node")


func test_e3_direct_timeline_actions_use_finger_sized_targets() -> void:
	check_eq(MANAGER.IOS_TOUCH_TARGET_PX, 44.0, "direct iPad Timeline actions must use 44 pt")
	check_eq(MANAGER.IOS_FPS_TARGET_WIDTH, 88.0, "FPS control needs a wider touch target")
	var src := FileAccess.get_file_as_string(MANAGER_SOURCE)
	for direct_action in [
		"_add_frame,",
		"_delete_frame,",
		"_copy_frame,",
		"_previous_frame,",
		"_play_forward,",
		"_next_frame,",
		"_onion_skinning,",
		"_loop_animation,",
	]:
		check_has(src, direct_action, "high-frequency Timeline actions must remain direct")
	check_has(
		src,
		"button.custom_minimum_size = Vector2(IOS_TOUCH_TARGET_PX, IOS_TOUCH_TARGET_PX)",
		"direct actions must share the 44 pt geometry",
	)
	check_has(
		src,
		"_fps_value.custom_minimum_size = Vector2(IOS_FPS_TARGET_WIDTH, IOS_TOUCH_TARGET_PX)",
		"FPS must remain direct and finger sized",
	)


func test_e3_removes_obsolete_overflow_but_preserves_native_frame_handlers() -> void:
	var src := FileAccess.get_file_as_string(MANAGER_SOURCE)
	for hidden_button in [
		"_play_backwards.hide()",
		"_move_frame_left.hide()",
		"_move_frame_right.hide()",
		"_first_frame.hide()",
		"_last_frame.hide()",
	]:
		check_has(src, hidden_button, "gesture-owned action is no longer an iPad toolbar item")
	check_true(
		not src.contains("TimelineActionsMenu"), "obsolete Frame overflow menu must be removed"
	)
	check_true(
		not src.contains("_timeline_settings.hide()"),
		"Timeline settings must be available as an independent button",
	)
	check_has(src, "_timeline_settings.custom_minimum_size", "Timeline settings is touch sized")


func test_e3_removes_direct_tag_buttons_but_keeps_native_frame_context_actions() -> void:
	var src := FileAccess.get_file_as_string(MANAGER_SOURCE)
	var frame_src := FileAccess.get_file_as_string("res://src/UI/Timeline/FrameButton.gd")
	check_true(not src.contains("TimelineNewTagButton"), "New Tag must not be in the iPad toolbar")
	check_true(
		not src.contains("TimelineImportTagButton"), "Import Tag must not be in the iPad toolbar"
	)
	check_true(not src.contains("_build_tag_buttons"), "no dynamic Tag toolbar controls remain")
	check_has(frame_src, "NEW_TAG:", "native Frame menu retains New Tag")
	check_has(frame_src, "IMPORT_TAG:", "native Frame handler retains Import Tag internally")
	check_true(not ("undo_redo" in src), "E3/E4 adapter must not create a second UndoRedo path")
	check_true(not ("move_frames" in src), "E3/E4 adapter must not implement Frame movement")


func test_e4_frame_and_cel_actions_are_available_at_the_object_long_press() -> void:
	var manager_src := FileAccess.get_file_as_string(MANAGER_SOURCE)
	var frame_src := FileAccess.get_file_as_string("res://src/UI/Timeline/FrameButton.gd")
	var cel_src := FileAccess.get_file_as_string("res://src/UI/Timeline/CelButton.gd")
	var layer_src := FileAccess.get_file_as_string("res://src/UI/Timeline/LayerButton.gd")
	check_true(
		not manager_src.contains('popup.add_item(tr("Frame properties / duration")'),
		"per-frame duration must not appear in the iPad toolbar",
	)
	check_has(
		frame_src,
		"MOVE_LEFT, MOVE_RIGHT, IMPORT_TAG",
		"iPad Frame context hides settings relocated to gestures or dedicated controls",
	)
	check_has(
		frame_src,
		"popup_menu.set_item_hidden(PROPERTIES, false)",
		"iPad Frame context exposes Frame duration Properties",
	)
	check_has(
		frame_src,
		"popup_menu.set_item_hidden(NEW_TAG, false)",
		"iPad Frame context exposes New Tag for single and multiple frames",
	)
	check_has(
		frame_src,
		"Global.animation_timeline.reverse_frames(indices)",
		"Frame long press keeps Reverse Frames"
	)
	check_has(frame_src, "DrawingAlgos.center(indices)", "Frame long press keeps Center Frames")
	check_has(cel_src, 'tr("Cel Properties")', "iPad Cel menu labels the targeted properties")
	check_has(cel_src, "_sync_link_actions_visibility", "Cel long press owns Link and Unlink")
	check_has(cel_src, "selected_frames.size() >= 2", "Link actions require multi-selection")
	for layer_action in ["DUPLICATE", "MERGE_DOWN", "EFFECTS"]:
		check_has(layer_src, "MenuOptions." + layer_action, "Animation layer menu includes action")
	check_has(
		frame_src,
		"tag_properties.show_dialog(Rect2i(), current_tag_id, false, indices)",
		"Frame context New Tag still uses the original dialog",
	)


func test_ios_timeline_toolbar_places_blend_modes_after_remove_layer() -> void:
	var src := FileAccess.get_file_as_string(MANAGER_SOURCE)
	check_has(
		src, '_pixel_layer_button.tooltip_text = tr("Add Pixel Layer")', "pixel add is direct"
	)
	check_has(src, '_group_layer_button.name = "AddGroupLayer"', "group gets an independent button")
	check_has(
		src, 'preload("res://assets/graphics/layers/group_new.png")', "group uses folder icon"
	)
	check_has(
		src,
		'_timeline.call("on_add_layer_list_id_pressed", Global.LayerTypes.GROUP)',
		"group button delegates to existing undoable creation",
	)
	check_has(
		src,
		"_layer_type_menu.reparent(_layer_buttons)",
		"the extra layer types get a separate dropdown"
	)
	for layer_type in ["THREE_D", "TILEMAP", "AUDIO"]:
		check_has(src, "Global.LayerTypes." + layer_type, "extra dropdown retains " + layer_type)
	var start := src.find("extra_layer_types.clear()")
	var finish := src.find("var dropdown_icon", start)
	check_true(start >= 0 and finish > start, "extra layer popup must be rebuilt")
	if finish > start:
		var menu_src := src.substr(start, finish - start)
		check_true(not menu_src.contains("Global.LayerTypes.PIXEL"), "Pixel is not in popup")
		check_true(not menu_src.contains("Global.LayerTypes.GROUP"), "Group is not in popup")
	check_has(
		src,
		'_remove_layer_button = _layer_buttons.get_node_or_null("RemoveLayer") as Button',
		"the blend menu must anchor to the real RemoveLayer Button",
	)
	check_has(
		src,
		"_blend_modes.reparent(_layer_buttons)",
		"keep the existing BlendModes dropdown in the layer toolbar",
	)
	check_has(
		src,
		"_layer_buttons.move_child(_blend_modes, _remove_layer_button.get_index() + 1)",
		"BlendModes is placed immediately after RemoveLayer",
	)
	check_has(
		src,
		"Vector2(IOS_BLEND_MODE_WIDTH, IOS_TOUCH_TARGET_PX)",
		"BlendModes height matches one finger-sized toolbar row",
	)
	check_has(
		src,
		'_effects_button = _layer_buttons.get_node_or_null("EffectsIconButton") as Button',
		"iPad layer toolbar binds EffectsIconButton",
	)
	check_has(
		src,
		"_layer_buttons.move_child(_effects_button, _blend_modes.get_index() + 1)",
		"EffectsIconButton sits immediately to the right of Normal (between Normal and Keyframe)",
	)


func test_empty_ios_tag_lane_collapses_and_restores_with_tags() -> void:
	var source := FileAccess.get_file_as_string("res://src/UI/Timeline/AnimationTimeline.gd")
	check_true(
		not AnimationTimeline._should_show_tag_row(false, false, true),
		"iPad without animation tags has no blank Tag row",
	)
	check_true(
		AnimationTimeline._should_show_tag_row(true, false, true),
		"iPad with any animation tag expands the Tag row",
	)
	check_true(
		not AnimationTimeline._should_show_tag_row(true, true, true),
		"keyframe timeline hides the Tag row even when tags exist",
	)
	check_true(
		AnimationTimeline._should_show_tag_row(false, false, false),
		"desktop preserves its existing Tag lane behavior",
	)
	check_has(source, "_sync_tag_row_visibility()", "Tag row visibility is synchronized")
	check_has(source, "tag_scroll_container.visible = show_row", "Tag Scroll collapses in the VBox")
	check_has(
		source,
		"adjust_scroll_container.call_deferred()",
		"Tag alignment is refreshed after the row reflows",
	)


func test_tag_row_reacts_to_creation_deletion_and_project_switching() -> void:
	var source := FileAccess.get_file_as_string("res://src/UI/Timeline/AnimationTimeline.gd")
	var tags_changed := source.find("func _on_animation_tags_changed()")
	var tags_changed_end := source.find("func set_timeline_first_and_last_frames()", tags_changed)
	var tag_logic := source.substr(tags_changed, tags_changed_end - tags_changed)
	check_has(tag_logic, "_sync_tag_row_visibility()", "creating or deleting tags resizes the lane")
	var project_switched := source.find("func project_changed()")
	var project_switched_end := source.find("func project_frame_added(", project_switched)
	var project_logic := source.substr(project_switched, project_switched_end - project_switched)
	check_has(
		project_logic,
		"_on_animation_tags_changed()",
		"switching projects restores both the Tag contents and lane visibility",
	)
	var toggle := source.find("func _on_keyframe_timeline_button_pressed()")
	check_has(
		source.substr(toggle),
		"_sync_tag_row_visibility()",
		"switching Keyframe/Animation view respects empty Tag lanes",
	)


func test_frame_context_reveals_new_tag_only_for_frame_multi_selection() -> void:
	var frame_src := FileAccess.get_file_as_string("res://src/UI/Timeline/FrameButton.gd").replace(
		"\r\n", "\n"
	)
	var manager_src := (
		FileAccess
		. get_file_as_string("res://src/UI/Timeline/TimelineTouchSelectionManager.gd")
		. replace("\r\n", "\n")
	)
	check_has(
		frame_src,
		"popup_menu.about_to_popup.connect(_sync_ios_new_tag_context)",
		"Frame long-press must refresh context items on each popup",
	)
	check_has(
		frame_src,
		"popup_menu.set_item_hidden(PROPERTIES, false)",
		"Frame duration properties must stay visible on iOS for single and multi frames",
	)
	check_has(
		frame_src,
		"popup_menu.set_item_hidden(NEW_TAG, false)",
		"New Tag must stay visible on iOS for both single frames and multi-selections",
	)
	check_has(
		manager_src, "if not has_target:", "long-press on a selected Frame keeps batch selection"
	)
	check_has(
		frame_src,
		"tag_properties.show_dialog(Rect2i(), current_tag_id, false, indices)",
		"New Tag continues using the native selected-frame range dialog",
	)


func test_e4_onion_skin_stays_direct_without_algorithm_changes() -> void:
	var src := FileAccess.get_file_as_string(MANAGER_SOURCE)
	check_has(src, "_onion_skinning,", "Onion Skin must stay in the direct iPad toolbar")
	check_true(
		not ("onion_skinning_past_rate" in src),
		"E4 must not reimplement Onion Skin settings or rendering",
	)
	check_true(not ("canvas_onion_skinning" in src), "E4 must not enter Onion Skin algorithms")


func test_e4_tag_resize_uses_touch_edge_zone_and_native_resize_transaction() -> void:
	check_eq(MANAGER.TAG_EDGE_TOUCH_PX, 22.0, "each Tag edge needs a 44 pt total touch zone")
	var src := FileAccess.get_file_as_string(MANAGER_SOURCE)
	check_has(src, "InputEventScreenTouch", "Tag resize must accept direct Finger touch")
	check_has(src, "InputEventScreenDrag", "Tag resize must follow direct Finger drag")
	check_has(
		src,
		'_tag_resize_ui.call("_resize_tag", _tag_resize_side, value)',
		"Tag touch resize must commit through AnimationTagUI._resize_tag",
	)
	check_has(
		src,
		'_tag_resize_ui.call("update_position_and_size", _tag_resize_preview)',
		"Tag touch resize must preview through existing Tag UI geometry",
	)
	check_true(
		not ('&"animation_tags"' in src),
		"adapter must not duplicate AnimationTagUI's animation_tags transaction",
	)


func test_e4_short_tag_keeps_center_tap_for_editing() -> void:
	var manager := MANAGER.new()
	var rect := Rect2(100.0, 0.0, 30.0, 32.0)
	check_eq(
		manager.call("_tag_resize_side_for_x", rect, 100.0),
		MANAGER.TAG_DRAG_FROM,
		"short Tag left edge must remain resizeable",
	)
	check_eq(
		manager.call("_tag_resize_side_for_x", rect, 130.0),
		MANAGER.TAG_DRAG_TO,
		"short Tag right edge must remain resizeable",
	)
	check_eq(
		manager.call("_tag_resize_side_for_x", rect, 115.0),
		0,
		"short Tag center must stay available for the native edit tap",
	)
	manager.free()


func test_e3_e4_adapter_is_ios_only_and_keeps_existing_touch_manager_separate() -> void:
	var bootstrap_src := FileAccess.get_file_as_string(BOOTSTRAP_SOURCE)
	var manager_src := FileAccess.get_file_as_string(MANAGER_SOURCE)
	check_has(bootstrap_src, 'OS.get_name() != "iOS"', "bootstrap must be iOS-only")
	check_has(manager_src, 'OS.get_name() != "iOS"', "manager must be iOS-only")
	check_true(
		not ("TimelineTouchSelectionManager" in manager_src),
		"E3/E4 must not take ownership of E1/E2 selection/reorder",
	)
	check_has(
		bootstrap_src,
		"timeline.has_node(PANEL_MANAGER_NAME)",
		"many FrameButton instances must still install only one manager",
	)
