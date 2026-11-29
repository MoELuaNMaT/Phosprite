extends "res://tests/test_base.gd"

const TOUCH_MODAL_GUARD := preload("res://src/InputAdapter/TouchModalGuard.gd")
const FRAME_BUTTON_SCENE := preload("res://src/UI/Timeline/FrameButton.tscn")
const LAYER_BUTTON_SCENE := preload("res://src/UI/Timeline/LayerButton.tscn")
const CEL_BUTTON_SCENE := preload("res://src/UI/Timeline/CelButton.tscn")
const COLOR_PICKER_SCENE := preload("res://src/UI/ColorPickers/ColorPicker.tscn")
const SELECTION_MANAGER := preload("res://src/UI/Timeline/TimelineTouchSelectionManager.gd")
const LAYER_ADAPTER := preload("res://src/UI/Timeline/LayerTouchAdapter.gd")
const PANEL_MANAGER := preload("res://src/UI/Timeline/TimelinePanelTouchManager.gd")


func test_timeline_buttons_disconnect_signals_and_survive_post_free_emits() -> void:
	for path in [
		"res://src/UI/Timeline/FrameButton.gd",
		"res://src/UI/Timeline/LayerButton.gd",
		"res://src/UI/Timeline/CelButton.gd",
	]:
		var src := FileAccess.get_file_as_string(path)
		check_true(
			not src.contains(".connect(func(") and not src.contains(".connect(\n\t\tfunc("),
			"%s must not connect anonymous lambdas that outlive freed buttons" % path,
		)

	var env := _create_minimal_editor_env()
	var project: Project = env["project"]
	var pixel_layer: PixelLayer = env["pixel_layer"]
	var audio_layer: AudioLayer = env["audio_layer"]
	var pixel_cel: PixelCel = env["pixel_cel"]
	var audio_cel: AudioCel = env["audio_cel"]

	var frame_btn := FRAME_BUTTON_SCENE.instantiate()
	frame_btn.frame = 0
	tree.root.add_child(frame_btn)

	var pixel_layer_btn := LAYER_BUTTON_SCENE.instantiate() as LayerButton
	pixel_layer_btn.layer_index = 0
	tree.root.add_child(pixel_layer_btn)

	var audio_layer_btn := LAYER_BUTTON_SCENE.instantiate() as LayerButton
	audio_layer_btn.layer_index = 1
	tree.root.add_child(audio_layer_btn)

	var pixel_cel_btn := CEL_BUTTON_SCENE.instantiate()
	pixel_cel_btn.frame = 0
	pixel_cel_btn.layer = 0
	tree.root.add_child(pixel_cel_btn)

	var audio_cel_btn := CEL_BUTTON_SCENE.instantiate()
	audio_cel_btn.frame = 0
	audio_cel_btn.layer = 1
	tree.root.add_child(audio_cel_btn)

	await tree.process_frame

	check_true(
		Global.cel_switched.is_connected(frame_btn._on_cel_switched),
		"FrameButton connects named _on_cel_switched handler",
	)
	check_true(
		pixel_layer.name_changed.is_connected(pixel_layer_btn._on_layer_name_changed),
		"LayerButton connects named _on_layer_name_changed handler",
	)
	check_true(
		pixel_layer.ui_color_changed.is_connected(pixel_layer_btn._on_layer_ui_color_changed),
		"LayerButton connects named _on_layer_ui_color_changed handler",
	)
	check_true(
		pixel_layer.effects_added_removed.is_connected(
			pixel_layer_btn._on_layer_effects_added_removed
		),
		"LayerButton connects named _on_layer_effects_added_removed handler",
	)
	check_true(
		audio_layer.audio_changed.is_connected(audio_layer_btn._on_layer_audio_changed),
		"Audio LayerButton connects named _on_layer_audio_changed handler",
	)
	check_true(
		pixel_cel.z_index_changed.is_connected(pixel_cel_btn._on_cel_z_index_changed),
		"CelButton connects named _on_cel_z_index_changed handler",
	)
	check_true(
		pixel_cel.ui_color_changed.is_connected(pixel_cel_btn._on_cel_ui_color_changed),
		"CelButton connects named _on_cel_ui_color_changed handler",
	)

	# Simulate AnimationTimeline.project_changed() immediate .free() while
	# Project / BaseLayer / BaseCel remain alive in UndoRedo or open tabs.
	frame_btn.free()
	pixel_layer_btn.free()
	audio_layer_btn.free()
	pixel_cel_btn.free()
	audio_cel_btn.free()

	check_eq(
		pixel_layer.get_signal_connection_list(&"name_changed").size(),
		0,
		"freed LayerButton leaves zero dangling name_changed connections",
	)
	check_eq(
		pixel_layer.get_signal_connection_list(&"ui_color_changed").size(),
		0,
		"freed LayerButton leaves zero dangling ui_color_changed connections",
	)
	check_eq(
		pixel_layer.get_signal_connection_list(&"effects_added_removed").size(),
		0,
		"freed LayerButton leaves zero dangling effects_added_removed connections",
	)
	check_eq(
		audio_layer.get_signal_connection_list(&"audio_changed").size(),
		0,
		"freed Audio LayerButton leaves zero dangling audio_changed connections",
	)
	check_eq(
		pixel_cel.get_signal_connection_list(&"z_index_changed").size(),
		0,
		"freed CelButton leaves zero dangling z_index_changed connections",
	)
	check_eq(
		pixel_cel.get_signal_connection_list(&"ui_color_changed").size(),
		0,
		"freed CelButton leaves zero dangling ui_color_changed connections",
	)

	Global.cel_switched.emit()
	Themes.theme_switched.emit()
	Global.pixel_ui_unit_changed.emit()
	project.fps = 12.0
	pixel_layer.name = "Renamed After Free"
	pixel_layer.ui_color = Color.CORAL
	pixel_layer.effects_added_removed.emit()
	audio_layer.audio_changed.emit()
	audio_layer.playback_frame_changed.emit()
	pixel_cel.z_index = 3
	pixel_cel.ui_color = Color.AQUA
	pixel_cel.texture_changed.emit()
	audio_cel.z_index = 1

	check_eq(pixel_layer.name, "Renamed After Free", "layer signal emissions complete cleanly")
	_teardown_minimal_editor_env(env)


func test_layer_button_rename_handles_joypad_events_cancel_and_single_undo() -> void:
	var env := _create_minimal_editor_env()
	var project: Project = env["project"]
	var pixel_layer: PixelLayer = env["pixel_layer"]
	pixel_layer.name = "OriginLayer"

	var added_joy_cancel := false
	var joy_cancel := InputEventJoypadButton.new()
	joy_cancel.button_index = JOY_BUTTON_B
	if not InputMap.action_has_event(&"ui_cancel", joy_cancel):
		InputMap.action_add_event(&"ui_cancel", joy_cancel)
		added_joy_cancel = true

	var added_joy_accept := false
	var joy_accept := InputEventJoypadButton.new()
	joy_accept.button_index = JOY_BUTTON_A
	if not InputMap.action_has_event(&"ui_accept", joy_accept):
		InputMap.action_add_event(&"ui_accept", joy_accept)
		added_joy_accept = true

	var layer_btn := LAYER_BUTTON_SCENE.instantiate() as LayerButton
	layer_btn.layer_index = 0
	tree.root.add_child(layer_btn)
	await tree.process_frame

	var v0 := project.undo_redo.get_version()

	# 1. Joypad ui_cancel while not renaming must be a harmless no-op without touching .keycode.
	var joy_cancel_idle := InputEventJoypadButton.new()
	joy_cancel_idle.button_index = JOY_BUTTON_B
	joy_cancel_idle.pressed = false
	layer_btn._input(joy_cancel_idle)
	check_eq(project.undo_redo.get_version(), v0, "idle non-key input writes no undo")

	# 2. Joypad ui_cancel during active rename restores original name and writes 0 Undo records.
	layer_btn._show_rename_edit()
	check_true(layer_btn.line_edit.visible, "rename editor opens")
	layer_btn.line_edit.text = "DiscardedName"
	var joy_cancel_press := InputEventJoypadButton.new()
	joy_cancel_press.button_index = JOY_BUTTON_B
	joy_cancel_press.pressed = true
	layer_btn._input(joy_cancel_press)
	check_true(not layer_btn.line_edit.visible, "ui_cancel hides rename LineEdit")
	check_eq(pixel_layer.name, "OriginLayer", "ui_cancel preserves original layer name")
	check_eq(layer_btn.line_edit.text, "OriginLayer", "ui_cancel restores LineEdit text")
	check_eq(project.undo_redo.get_version(), v0, "ui_cancel must never push an UndoRedo action")

	# 3. Joypad ui_accept during active rename saves without .keycode crash and writes 1 Undo.
	layer_btn._show_rename_edit()
	layer_btn.line_edit.text = "JoypadLayer"
	var joy_accept_release := InputEventJoypadButton.new()
	joy_accept_release.button_index = JOY_BUTTON_A
	joy_accept_release.pressed = false
	layer_btn._input(joy_accept_release)
	check_true(not layer_btn.line_edit.visible, "joypad ui_accept finishes rename")
	check_eq(pixel_layer.name, "JoypadLayer", "joypad ui_accept commits new layer name")
	check_eq(project.undo_redo.get_version(), v0 + 1, "joypad ui_accept writes exactly 1 Undo")

	# 4. KEY_SPACE must not prematurely submit rename; Enter press+release+focus_exited writes 1 Undo.
	layer_btn._show_rename_edit()
	layer_btn.line_edit.text = "Hero Layer"
	var space_key := InputEventKey.new()
	space_key.keycode = KEY_SPACE
	space_key.pressed = true
	layer_btn._input(space_key)
	check_true(layer_btn.line_edit.visible, "KEY_SPACE must not commit or close layer rename")

	var enter_press := InputEventKey.new()
	enter_press.keycode = KEY_ENTER
	enter_press.pressed = true
	layer_btn._input(enter_press)
	var enter_release := InputEventKey.new()
	enter_release.keycode = KEY_ENTER
	enter_release.pressed = false
	layer_btn._input(enter_release)
	layer_btn._on_layer_name_line_edit_focus_exited()
	check_eq(pixel_layer.name, "Hero Layer", "Enter commits renamed layer")
	check_eq(
		project.undo_redo.get_version(),
		v0 + 2,
		"Enter press + release + focus_exited must record only 1 Undo action",
	)

	# 5. Empty/whitespace or unchanged name restores text without redundant Undo records.
	layer_btn._show_rename_edit()
	layer_btn.line_edit.text = "   "
	layer_btn._save_layer_name(layer_btn.line_edit.text)
	check_eq(pixel_layer.name, "Hero Layer", "blank layer name is rejected and restored")
	check_eq(layer_btn.line_edit.text, "Hero Layer", "blank LineEdit text is restored")
	check_eq(project.undo_redo.get_version(), v0 + 2, "blank layer name writes no Undo")

	layer_btn._show_rename_edit()
	layer_btn.line_edit.text = "Hero Layer"
	layer_btn._save_layer_name(layer_btn.line_edit.text)
	check_eq(project.undo_redo.get_version(), v0 + 2, "unchanged layer name writes no Undo")

	layer_btn.free()
	if added_joy_cancel:
		InputMap.action_erase_event(&"ui_cancel", joy_cancel)
	if added_joy_accept:
		InputMap.action_erase_event(&"ui_accept", joy_accept)
	_teardown_minimal_editor_env(env)


func test_color_options_popup_auto_closes_on_hide_and_outside_press() -> void:
	var original_window_size := tree.root.size
	tree.root.size = Vector2i(1024, 768)
	var previous_slot := Tools.picking_color_for
	var inserted_left := not Tools._slots.has(MOUSE_BUTTON_LEFT)
	var inserted_right := not Tools._slots.has(MOUSE_BUTTON_RIGHT)
	if inserted_left:
		var left_slot := Tools.Slot.new("Left test")
		left_slot.button = MOUSE_BUTTON_LEFT
		left_slot.color = Color.CORAL
		Tools._slots[MOUSE_BUTTON_LEFT] = left_slot
	if inserted_right:
		var right_slot := Tools.Slot.new("Right test")
		right_slot.button = MOUSE_BUTTON_RIGHT
		right_slot.color = Color.WHITE
		Tools._slots[MOUSE_BUTTON_RIGHT] = right_slot
	Tools.picking_color_for = MOUSE_BUTTON_LEFT

	var host := Control.new()
	host.position = Vector2(24.0, 24.0)
	host.size = Vector2(300.0, 360.0)
	tree.root.add_child(host)

	var picker := COLOR_PICKER_SCENE.instantiate()
	picker.size = Vector2(300.0, 360.0)
	host.add_child(picker)
	await tree.process_frame
	await tree.process_frame
	await tree.process_frame

	picker._on_expand_button_pressed()
	await tree.process_frame
	await tree.process_frame
	await tree.process_frame
	check_true(picker.is_color_options_expanded(), "color options popup opens")
	check_true(
		is_instance_valid(picker._color_options_popup) and picker._color_options_popup.visible,
		"color options popup is visible on layer=100",
	)

	# Touching inside popup keeps it open.
	var popup_rect: Rect2 = picker._color_options_popup.get_global_rect()
	var inside_touch := InputEventScreenTouch.new()
	inside_touch.pressed = true
	inside_touch.position = popup_rect.get_center()
	picker._input(inside_touch)
	check_true(picker.is_color_options_expanded(), "touch inside popup keeps it open")

	# Touching outside popup and outside gear button auto-closes popup.
	var outside_touch := InputEventScreenTouch.new()
	outside_touch.pressed = true
	outside_touch.position = Vector2(920.0, 700.0)
	picker._input(outside_touch)
	check_true(not picker.is_color_options_expanded(), "outside touch auto-closes popup")
	check_eq(picker._color_options_popup, null, "popup reference cleared after outside touch")

	# Re-open and verify hiding ancestor container (e.g. UI3 palette close) auto-closes popup.
	picker._on_expand_button_pressed()
	await tree.process_frame
	await tree.process_frame
	await tree.process_frame
	check_true(picker.is_color_options_expanded(), "popup re-opens before hide test")

	host.visible = false
	check_true(
		not picker.is_color_options_expanded(),
		"hiding parent container immediately closes layer=100 color options popup",
	)
	check_true(
		not picker.expand_button.button_pressed,
		"gear toggle button resets when popup auto-closes on hide",
	)

	# Re-show, re-open, and verify viewport resize repositions popup within narrow viewport bounds.
	host.visible = true
	picker._on_expand_button_pressed()
	await tree.process_frame
	await tree.process_frame
	await tree.process_frame
	check_true(picker.is_color_options_expanded(), "popup opens before viewport resize")
	tree.root.size = Vector2i(480, 420)
	picker._on_viewport_size_changed()
	var resized_rect: Rect2 = picker._color_options_popup.get_global_rect()
	check_true(
		resized_rect.position.x >= 0.0 and resized_rect.end.x <= 480.5,
		"resized popup stays horizontally inside narrow viewport",
	)
	check_true(
		resized_rect.position.y >= 0.0 and resized_rect.end.y <= 420.5,
		"resized popup stays vertically inside narrow viewport",
	)

	host.free()
	if inserted_left:
		Tools._slots.erase(MOUSE_BUTTON_LEFT)
	if inserted_right:
		Tools._slots.erase(MOUSE_BUTTON_RIGHT)
	Tools.picking_color_for = previous_slot
	tree.root.size = original_window_size


func test_touch_modal_guard_blocks_dialogs_canvas_layers_and_floating_panels() -> void:
	var original_window_size := tree.root.size
	tree.root.size = Vector2i(1024, 768)

	var dock_host := Control.new()
	dock_host.size = Vector2(1024.0, 768.0)
	tree.root.add_child(dock_host)

	var timeline := FakeGuardTimeline.new()
	timeline.position = Vector2(0.0, 500.0)
	timeline.size = Vector2(1024.0, 268.0)
	dock_host.add_child(timeline)

	var frame_hbox := HBoxContainer.new()
	frame_hbox.position = Vector2(200.0, 40.0)
	frame_hbox.size = Vector2(200.0, 40.0)
	timeline.add_child(frame_hbox)
	timeline.frame_hbox = frame_hbox

	var frame_btn := Button.new()
	frame_btn.custom_minimum_size = Vector2(44.0, 36.0)
	frame_btn.size = Vector2(44.0, 36.0)
	frame_hbox.add_child(frame_btn)

	var tag_container := Control.new()
	tag_container.position = Vector2(200.0, 4.0)
	tag_container.size = Vector2(200.0, 32.0)
	timeline.add_child(tag_container)
	timeline.tag_container = tag_container
	var tag_ui := FakeTagUI.new()
	tag_ui.position = Vector2(0.0, 0.0)
	tag_ui.size = Vector2(88.0, 32.0)
	tag_ui.tag = AnimationTag.new("Idle", Color.ORANGE, 1, 2)
	tag_container.add_child(tag_ui)

	var floating_layer := Control.new()
	floating_layer.name = "WorkspaceFloatingLayer"
	floating_layer.mouse_filter = Control.MOUSE_FILTER_IGNORE
	floating_layer.size = Vector2(1024.0, 768.0)
	dock_host.add_child(floating_layer)

	await tree.process_frame

	var target_pos := frame_btn.get_global_rect().get_center()
	var tag_edge_pos := Vector2(
		tag_ui.get_global_rect().position.x + 2.0, tag_ui.get_global_rect().get_center().y
	)
	check_true(
		not TOUCH_MODAL_GUARD.is_occluded_for_control(frame_btn, target_pos),
		"unoccluded timeline button is interactive",
	)

	# 1. Visible embedded AcceptDialog blocks underlying controls (both by rect and exclusive).
	var dialog := AcceptDialog.new()
	dialog.exclusive = true
	tree.root.add_child(dialog)
	dialog.popup_centered(Vector2i(320, 200))
	await tree.process_frame
	check_true(
		TOUCH_MODAL_GUARD.is_occluded_for_control(frame_btn, target_pos),
		"visible modal AcceptDialog occludes underlying timeline control",
	)

	var sel_mgr := SELECTION_MANAGER.new()
	sel_mgr._timeline = timeline
	var press_touch := InputEventScreenTouch.new()
	press_touch.index = 0
	press_touch.pressed = true
	press_touch.position = target_pos
	check_true(
		not sel_mgr._handle_screen_touch(press_touch),
		"TimelineTouchSelectionManager ignores touch press while AcceptDialog is open",
	)

	var panel_mgr := PANEL_MANAGER.new()
	panel_mgr._timeline = timeline
	var tag_press := InputEventScreenTouch.new()
	tag_press.index = 1
	tag_press.pressed = true
	tag_press.position = tag_edge_pos
	check_true(
		not panel_mgr._handle_tag_screen_touch(tag_press),
		"TimelinePanelTouchManager ignores tag edge press while AcceptDialog is open",
	)

	dialog.hide()
	await tree.process_frame
	check_true(
		not TOUCH_MODAL_GUARD.is_occluded_for_control(frame_btn, target_pos),
		"hiding AcceptDialog restores timeline touch availability",
	)

	# Verify active touch candidate still cleans up on finger release even if modal opens mid-touch.
	check_true(
		sel_mgr._handle_screen_touch(press_touch),
		"unoccluded press registers touch candidate",
	)
	dialog.popup_centered(Vector2i(320, 200))
	var release_touch := InputEventScreenTouch.new()
	release_touch.index = 0
	release_touch.pressed = false
	release_touch.position = target_pos + Vector2(40.0, 40.0)
	sel_mgr._handle_screen_touch(release_touch)
	check_true(
		sel_mgr._touch_candidates.is_empty(),
		"finger release cleans up tracked candidate even when modal opened mid-gesture",
	)
	dialog.free()

	# 2. Top-level CanvasLayer (layer=100) occludes only over interactive controls, not IGNORE HUDs.
	var top_layer := CanvasLayer.new()
	top_layer.layer = 100
	tree.root.add_child(top_layer)

	var hud_ignore := Control.new()
	hud_ignore.mouse_filter = Control.MOUSE_FILTER_IGNORE
	hud_ignore.position = Vector2.ZERO
	hud_ignore.size = Vector2(1024.0, 768.0)
	top_layer.add_child(hud_ignore)
	check_true(
		not TOUCH_MODAL_GUARD.is_occluded_for_control(frame_btn, target_pos),
		"MOUSE_FILTER_IGNORE HUD on CanvasLayer(100) must not block touches",
	)

	var popup_panel := PanelContainer.new()
	popup_panel.position = target_pos - Vector2(40.0, 40.0)
	popup_panel.size = Vector2(160.0, 140.0)
	top_layer.add_child(popup_panel)
	await tree.process_frame
	check_true(
		TOUCH_MODAL_GUARD.is_occluded_for_control(frame_btn, target_pos),
		"interactive PanelContainer on CanvasLayer(100) occludes underlying timeline button",
	)
	check_true(
		not TOUCH_MODAL_GUARD.is_occluded_for_control(frame_btn, Vector2(20.0, 20.0)),
		"CanvasLayer(100) panel does not occlude points outside its bounds",
	)
	top_layer.free()

	# 3. WorkspaceFloatingLayer panel occludes docked timeline below it, but not controls inside it.
	var floating_panel := PanelContainer.new()
	floating_panel.position = target_pos - Vector2(30.0, 30.0)
	floating_panel.size = Vector2(180.0, 120.0)
	floating_layer.add_child(floating_panel)
	var floating_inner_btn := Button.new()
	floating_inner_btn.size = Vector2(60.0, 30.0)
	floating_panel.add_child(floating_inner_btn)
	await tree.process_frame

	check_true(
		TOUCH_MODAL_GUARD.is_occluded_for_control(frame_btn, target_pos),
		"WorkspaceFloatingLayer module occludes docked timeline underneath",
	)
	check_true(
		not TOUCH_MODAL_GUARD.is_occluded_for_control(
			floating_inner_btn, floating_inner_btn.get_global_rect().get_center()
		),
		"control inside the floating module itself is not self-occluded",
	)

	# Also verify LayerTouchAdapter & ColorPicker touch press guards exist and reject occlusion.
	var layer_adapter := LAYER_ADAPTER.new()
	var fake_main_btn := Button.new()
	fake_main_btn.position = target_pos - Vector2(10.0, 10.0)
	fake_main_btn.size = Vector2(80.0, 32.0)
	timeline.add_child(fake_main_btn)
	layer_adapter._main_button = fake_main_btn
	check_true(
		not layer_adapter._handle_ios_layer_touch(press_touch),
		"LayerTouchAdapter rejects touch press when occluded by WorkspaceFloatingLayer",
	)
	layer_adapter.free()
	sel_mgr.free()
	panel_mgr.free()
	dock_host.free()
	tree.root.size = original_window_size


func _create_minimal_editor_env() -> Dictionary:
	var prev := {
		"control": Global.control,
		"tabs": Global.tabs,
		"canvas": Global.canvas,
		"animation_timeline": Global.animation_timeline,
		"current_project": Global.current_project,
		"show_notification_label": Global.show_notification_label,
	}
	Global.show_notification_label = false
	var fake_control := FakeMainControl.new()
	fake_control.theme = Theme.new()
	Global.control = fake_control

	var fake_tabs := TabBar.new()
	Global.tabs = fake_tabs

	var fake_canvas := Canvas.new()
	var fake_selection := SelectionNode.new()
	fake_canvas.selection = fake_selection
	Global.canvas = fake_canvas

	var fake_timeline := FakeSignalTimeline.new()
	Global.animation_timeline = fake_timeline

	var project := Project.new([], "p0_13_unit", Vector2i(8, 8))
	var pixel_layer := PixelLayer.new(project, "Layer 0")
	pixel_layer.index = 0
	var audio_layer := AudioLayer.new(project, "Audio 0")
	audio_layer.index = 1
	project.layers = [pixel_layer, audio_layer]
	var pixel_cel := pixel_layer.new_empty_cel() as PixelCel
	var audio_cel := audio_layer.new_empty_cel() as AudioCel
	var frame := Frame.new([pixel_cel, audio_cel])
	project.frames = [frame]
	project.current_frame = 0
	project.current_layer = 0
	project.selected_cels = [[0, 0]]
	Global.current_project = project

	return {
		"prev": prev,
		"fake_control": fake_control,
		"fake_tabs": fake_tabs,
		"fake_canvas": fake_canvas,
		"fake_selection": fake_selection,
		"fake_timeline": fake_timeline,
		"project": project,
		"pixel_layer": pixel_layer,
		"audio_layer": audio_layer,
		"pixel_cel": pixel_cel,
		"audio_cel": audio_cel,
	}


func _teardown_minimal_editor_env(env: Dictionary) -> void:
	var prev: Dictionary = env["prev"]
	Global.current_project = prev["current_project"]
	Global.animation_timeline = prev["animation_timeline"]
	Global.canvas = prev["canvas"]
	Global.tabs = prev["tabs"]
	Global.control = prev["control"]
	Global.show_notification_label = prev["show_notification_label"]
	(env["fake_timeline"] as Node).free()
	(env["fake_selection"] as Node).free()
	(env["fake_canvas"] as Node).free()
	(env["fake_tabs"] as Node).free()
	(env["fake_control"] as Node).free()


class FakeMainControl:
	extends Control
	var redone := false


class FakeSignalTimeline:
	extends Panel
	signal animation_started(forward: bool)
	signal animation_looped
	signal animation_finished

	var cel_size := 36
	var drag_highlight: Control = Control.new()

	func _notification(what: int) -> void:
		if what == NOTIFICATION_PREDELETE and is_instance_valid(drag_highlight):
			drag_highlight.free()


class FakeGuardTimeline:
	extends Panel
	var cel_size := 36
	var frame_hbox: HBoxContainer
	var tag_container: Control


class FakeTagUI:
	extends Control
	var tag: AnimationTag
