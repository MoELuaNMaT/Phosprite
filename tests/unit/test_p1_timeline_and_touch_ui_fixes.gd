extends "res://tests/test_base.gd"

const STRIP_SCENE := preload("res://src/UI/Timeline/SingleFrameLayerStrip.tscn")
const CARD_SCENE := preload("res://src/UI/Timeline/SingleFrameLayerCard.tscn")
const LAYER_BUTTON_SCENE := preload("res://src/UI/Timeline/LayerButton.tscn")
const BRUSH_BUTTON_SCENE := preload("res://src/UI/Buttons/BrushButton.tscn")
const HEADER_SCENE := preload("res://src/UI/Workspace/TimelineHeaderControls.tscn")


func test_single_frame_touch_scroll_pass_and_opacity_keyframe_lock() -> void:
	var card_src := FileAccess.get_file_as_string("res://src/UI/Timeline/SingleFrameLayerCard.gd")
	var strip_src := FileAccess.get_file_as_string("res://src/UI/Timeline/SingleFrameLayerStrip.gd")
	check_has(
		card_src,
		'DisplayServer.is_touchscreen_available() or OS.get_name() == "iOS"',
		"SingleFrameLayerCard checks touchscreen / iOS for scroll pass-through",
	)
	check_has(
		card_src,
		"mouse_filter = Control.MOUSE_FILTER_PASS",
		"SingleFrameLayerCard uses MOUSE_FILTER_PASS on touch devices",
	)
	check_has(
		strip_src,
		"add_layer_button.mouse_filter = Control.MOUSE_FILTER_PASS",
		"SingleFrameLayerStrip AddLayer button uses MOUSE_FILTER_PASS on touch devices",
	)
	check_has(
		strip_src,
		'layer_opacity_slider.editable = has_layer and not layer.has_keyframes("opacity")',
		"SingleFrameLayerStrip locks opacity slider when layer has opacity keyframes",
	)

	var env := _create_timeline_test_env(2)
	var project: Project = env["project"]
	var strip := STRIP_SCENE.instantiate() as SingleFrameLayerStrip
	tree.root.add_child(strip)
	await tree.process_frame

	strip.apply_touch_scroll_filter(true)
	check_eq(
		strip.add_layer_button.mouse_filter,
		Control.MOUSE_FILTER_PASS,
		"AddLayer button switches to MOUSE_FILTER_PASS when touch is enabled",
	)
	for child in strip.layer_row.get_children():
		if child is SingleFrameLayerCard:
			check_eq(
				(child as Control).mouse_filter,
				Control.MOUSE_FILTER_PASS,
				"SingleFrameLayerCard switches to MOUSE_FILTER_PASS when touch is enabled",
			)

	var active_layer := project.layers[project.current_layer]
	check_true(
		strip.layer_opacity_slider.editable,
		"opacity slider is editable when active layer has no opacity keyframes",
	)
	active_layer.animated_params["opacity"][0] = {
		"id": 1,
		"value": 0.5,
		"trans": Tween.TRANS_LINEAR,
		"ease": Tween.EASE_IN,
	}
	strip._sync_layer_settings()
	check_true(
		not strip.layer_opacity_slider.editable,
		"opacity slider locks immediately when active layer has opacity keyframes",
	)
	active_layer.animated_params["opacity"].clear()
	strip._sync_layer_settings()
	check_true(
		strip.layer_opacity_slider.editable,
		"opacity slider unlocks when opacity keyframes are removed",
	)

	await tree.process_frame
	strip.free()
	_teardown_timeline_test_env(env)


func test_single_frame_context_menu_move_delete_reorder_and_clipping_mask_undo_redo() -> void:
	var env := _create_timeline_test_env(3)
	var project: Project = env["project"]
	var strip := STRIP_SCENE.instantiate() as SingleFrameLayerStrip
	tree.root.add_child(strip)
	await tree.process_frame
	await tree.process_frame

	var menu := strip.layer_context_menu
	check_true(
		menu.get_item_index(SingleFrameLayerStrip.ContextAction.MOVE_LEFT) >= 0,
		"Single-frame context menu exposes Move Left",
	)
	check_true(
		menu.get_item_index(SingleFrameLayerStrip.ContextAction.MOVE_RIGHT) >= 0,
		"Single-frame context menu exposes Move Right",
	)
	check_true(
		menu.get_item_index(SingleFrameLayerStrip.ContextAction.DELETE_LAYER) >= 0,
		"Single-frame context menu exposes Remove current layer",
	)

	# Boundary check: topmost layer (index 2, leftmost card) disables MOVE_LEFT, enables MOVE_RIGHT.
	strip._context_layer_index = 2
	strip._select_only_layer(2)
	strip._sync_context_menu()
	check_true(
		menu.is_item_disabled(menu.get_item_index(SingleFrameLayerStrip.ContextAction.MOVE_LEFT)),
		"leftmost card disables Move Left",
	)
	check_true(
		not menu.is_item_disabled(
			menu.get_item_index(SingleFrameLayerStrip.ContextAction.MOVE_RIGHT)
		),
		"leftmost card enables Move Right",
	)

	# Boundary check: bottommost layer (index 0, rightmost card) enables MOVE_LEFT,
	# and disables MOVE_RIGHT & CLIPPING_MASK.
	strip._context_layer_index = 0
	strip._select_only_layer(0)
	strip._sync_context_menu()
	check_true(
		not menu.is_item_disabled(
			menu.get_item_index(SingleFrameLayerStrip.ContextAction.MOVE_LEFT)
		),
		"rightmost card enables Move Left",
	)
	check_true(
		menu.is_item_disabled(menu.get_item_index(SingleFrameLayerStrip.ContextAction.MOVE_RIGHT)),
		"rightmost card disables Move Right",
	)
	check_true(
		menu.is_item_disabled(
			menu.get_item_index(SingleFrameLayerStrip.ContextAction.CLIPPING_MASK)
		),
		"bottommost card disables Clipping Mask",
	)

	# Move Left on layer 0 -> moves layer 0 up to index 1 with full Undo/Redo.
	var layer_zero_ref := project.layers[0]
	strip._on_context_action(SingleFrameLayerStrip.ContextAction.MOVE_LEFT)
	check_eq(project.layers[1], layer_zero_ref, "Move Left shifts layer up in stack")
	project.undo_redo.undo()
	check_eq(project.layers[0], layer_zero_ref, "Undo restores layer order after Move Left")
	project.undo_redo.redo()
	check_eq(project.layers[1], layer_zero_ref, "Redo reapplies Move Left")

	# Move Right on layer 1 -> moves back down to index 0 with Undo/Redo.
	strip._context_layer_index = 1
	strip._select_only_layer(1)
	strip._on_context_action(SingleFrameLayerStrip.ContextAction.MOVE_RIGHT)
	check_eq(project.layers[0], layer_zero_ref, "Move Right shifts layer down in stack")

	# Long-press horizontal card drag reorder: move layer 0 before layer 2 (to top index 2).
	strip.refresh()
	await tree.process_frame
	var card_top := strip._cards_by_layer[2] as SingleFrameLayerCard
	var card_bottom := strip._cards_by_layer[0] as SingleFrameLayerCard
	card_top.position = Vector2(0.0, 0.0)
	card_top.size = Vector2(104.0, 126.0)
	card_bottom.position = Vector2(220.0, 0.0)
	card_bottom.size = Vector2(104.0, 126.0)
	strip._on_card_reorder_started(0, card_bottom.get_global_rect().get_center())
	check_true(is_instance_valid(strip._reorder_preview), "card reorder creates floating preview")
	strip._on_card_reorder_finished(0, card_top.get_global_rect().position + Vector2(8.0, 40.0))
	check_eq(strip._reorder_preview, null, "card reorder cleans up floating preview on release")
	check_eq(project.layers[2], layer_zero_ref, "horizontal drag reorder moves layer to top")
	project.undo_redo.undo()
	check_eq(project.layers[0], layer_zero_ref, "Undo restores layer order after card drag reorder")

	# Clipping mask Undo/Redo from Single-frame context menu (delegating to LayerButton).
	var upper_layer := project.layers[1]
	check_true(not upper_layer.clipping_mask, "clipping_mask starts false")
	strip._context_layer_index = 1
	strip._select_only_layer(1)
	strip._on_context_action(SingleFrameLayerStrip.ContextAction.CLIPPING_MASK)
	check_true(upper_layer.clipping_mask, "Clipping Mask action enables layer.clipping_mask")
	project.undo_redo.undo()
	check_true(not upper_layer.clipping_mask, "Undo reverts layer.clipping_mask to false")
	project.undo_redo.redo()
	check_true(upper_layer.clipping_mask, "Redo restores layer.clipping_mask to true")

	# Delete layer via context menu + Undo/Redo + single-remaining-layer guard.
	var deleted_layer_name := project.layers[2].name
	strip._context_layer_index = 2
	strip._select_only_layer(2)
	strip._on_context_action(SingleFrameLayerStrip.ContextAction.DELETE_LAYER)
	check_eq(project.layers.size(), 2, "Remove current layer deletes targeted layer")
	project.undo_redo.undo()
	check_eq(project.layers.size(), 3, "Undo restores deleted layer")
	check_eq(project.layers[2].name, deleted_layer_name, "Undo restores exact deleted layer")
	project.undo_redo.redo()
	check_eq(project.layers.size(), 2, "Redo removes layer again")

	strip._context_layer_index = 1
	strip._select_only_layer(1)
	strip._on_context_action(SingleFrameLayerStrip.ContextAction.DELETE_LAYER)
	check_eq(project.layers.size(), 1, "second deletion leaves 1 layer")

	strip._context_layer_index = 0
	strip._select_only_layer(0)
	strip._sync_context_menu()
	check_true(
		menu.is_item_disabled(
			menu.get_item_index(SingleFrameLayerStrip.ContextAction.DELETE_LAYER)
		),
		"DELETE_LAYER is disabled when only 1 layer remains",
	)

	await tree.process_frame
	strip.free()
	_teardown_timeline_test_env(env)


func test_hidden_controls_immediately_clear_z4096_drag_previews_and_touch_candidates() -> void:
	var env := _create_timeline_test_env(2)

	# 1. LayerTouchAdapter self-heals when host LayerButton or parent container hides mid-reorder.
	var host_panel := Control.new()
	tree.root.add_child(host_panel)
	var layer_btn := LAYER_BUTTON_SCENE.instantiate() as LayerButton
	layer_btn.layer_index = 0
	host_panel.add_child(layer_btn)
	await tree.process_frame

	var adapter := layer_btn.get_node("LayerTouchAdapter") as LayerTouchAdapter
	adapter._layer_button = layer_btn
	adapter._main_button = layer_btn.main_button
	adapter._popup_menu = layer_btn.popup_menu
	adapter._ios_touch_candidates[0] = {
		"origin": Vector2(40.0, 40.0),
		"position": Vector2(40.0, 80.0),
		"pressed_msec": Time.get_ticks_msec() - 600,
		"cancelled": false,
		"reordering": true,
		"menu_opened": false,
		"swipe_selected": false,
	}
	adapter._active_reorder_touch = 0
	adapter._reorder_data = ["Layer", PackedInt32Array([0]), false]
	adapter._create_reorder_preview()
	adapter._create_source_outline()
	adapter.set_process(true)

	check_true(
		is_instance_valid(adapter._reorder_preview) and adapter._reorder_preview.z_index == 4096,
		"LayerTouchAdapter mounts z=4096 reorder preview during drag",
	)
	host_panel.visible = false
	check_true(
		adapter._ios_touch_candidates.is_empty(),
		"hiding parent immediately clears LayerTouchAdapter touch candidates",
	)
	check_eq(
		adapter._active_reorder_touch,
		-1,
		"hiding parent resets active reorder touch index",
	)
	check_eq(
		adapter._reorder_preview,
		null,
		"hiding parent immediately clears z=4096 LayerTouchAdapter preview",
	)
	check_true(
		not adapter.is_processing(),
		"hiding parent stops LayerTouchAdapter edge auto-scroll processing",
	)
	host_panel.free()

	# 2. PaletteGrid & PaletteReorderTouchFeedback self-heal when PalettePanel hides mid-reorder.
	var palette_panel := Control.new()
	palette_panel.size = Vector2(240.0, 240.0)
	tree.root.add_child(palette_panel)
	var vbox := VBoxContainer.new()
	vbox.name = "PaletteVBoxContainer"
	palette_panel.add_child(vbox)
	var scroll := ScrollContainer.new()
	scroll.name = "ScrollContainer"
	scroll.size = Vector2(200.0, 180.0)
	vbox.add_child(scroll)
	var grid := PaletteGrid.new()
	grid.name = "PaletteGrid"
	scroll.add_child(grid)

	var test_palette := Palette.new("TestPalette", 4, 2)
	test_palette.add_color(Color.CORAL, 0)
	grid.current_palette = test_palette
	grid.resize_grid()

	var feedback := PaletteReorderTouchFeedback.new()
	feedback.name = "PaletteReorderTouchFeedback"
	palette_panel.add_child(feedback)
	await tree.process_frame

	grid._ios_touch_candidates[0] = {
		"action": &"swatch",
		"origin": Vector2(20.0, 20.0),
		"palette_index": 0,
		"pressed_msec": Time.get_ticks_msec() - 600,
		"cancelled": false,
		"reordering": true,
	}
	feedback._tracked_touches[0] = {"position": Vector2(24.0, 28.0), "start_scroll": 0.0}
	feedback._try_begin_reorder_feedback()
	check_true(
		is_instance_valid(feedback._preview) and feedback._preview.z_index == 4096,
		"PaletteReorderTouchFeedback mounts z=4096 swatch preview during drag",
	)
	check_true(
		grid.swatches[0].show_dragging_outline,
		"source swatch displays dashed dragging outline during reorder",
	)

	palette_panel.visible = false
	check_true(
		grid._ios_touch_candidates.is_empty(),
		"hiding PalettePanel clears PaletteGrid touch candidates on visibility change",
	)
	check_true(
		feedback._tracked_touches.is_empty(),
		"hiding PalettePanel clears PaletteReorderTouchFeedback tracked touches",
	)
	check_eq(
		feedback._preview,
		null,
		"hiding PalettePanel immediately clears z=4096 swatch preview",
	)
	check_true(
		not grid.swatches[0].show_dragging_outline,
		"hiding PalettePanel restores source swatch dragging outline to false",
	)

	# Hidden PaletteReorderTouchFeedback must ignore stray touches completely.
	var stray_touch := InputEventScreenTouch.new()
	stray_touch.index = 2
	stray_touch.pressed = true
	stray_touch.position = Vector2(16.0, 16.0)
	feedback._input(stray_touch)
	check_true(
		feedback._tracked_touches.is_empty(),
		"hidden PaletteReorderTouchFeedback rejects stray screen touches",
	)

	palette_panel.free()
	await tree.process_frame
	_teardown_timeline_test_env(env)


func test_secondary_popups_flip_and_clamp_within_safe_bounds() -> void:
	# 1. ImageEffect.compute_animate_dialog_rect flips left on right overflow and avoids full cover.
	var safe_wide := Rect2i(0, 0, 1024, 768)
	var right_fit := ImageEffect.compute_animate_dialog_rect(
		Rect2i(160, 120, 360, 320), 260, safe_wide
	)
	check_eq(right_fit.position.x, 520, "animate dialog opens to the right when space permits")

	var near_right := ImageEffect.compute_animate_dialog_rect(
		Rect2i(620, 120, 340, 320), 260, safe_wide
	)
	check_eq(
		near_right.position.x,
		360,
		"animate dialog flips cleanly to the left when right side would overflow",
	)
	check_true(
		near_right.position.x >= safe_wide.position.x and near_right.end.x <= safe_wide.end.x,
		"flipped animate dialog stays inside safe bounds",
	)

	var split_narrow := Rect2i(0, 0, 460, 768)
	var main_dialog := Rect2i(40, 140, 360, 300)
	var narrow_rect := ImageEffect.compute_animate_dialog_rect(main_dialog, 360, split_narrow)
	check_true(
		(
			narrow_rect.position.x >= split_narrow.position.x
			and narrow_rect.end.x <= split_narrow.end.x
		),
		"narrow split-screen animate dialog clamps inside safe area",
	)
	check_true(
		narrow_rect.size.x < main_dialog.size.x,
		"narrow split-screen animate dialog caps width so main filter dialog is never 100% covered",
	)

	# 2. TimelineHeaderControls & AnimationTimeline settings popups flip upward near bottom edge.
	var safe_viewport := Rect2(0.0, 24.0, 1024.0, 724.0)
	var bottom_button_rect := Rect2(940.0, 690.0, 44.0, 36.0)
	var flipped_up := TimelineHeaderControls.clamp_anchored_popup_rect(
		bottom_button_rect, Vector2i(220, 160), safe_viewport, true
	)
	check_true(
		flipped_up.end.y <= int(bottom_button_rect.position.y) + 1,
		"popup near bottom edge flips upward above the anchor button",
	)
	check_true(
		(
			flipped_up.position.x >= int(safe_viewport.position.x)
			and flipped_up.end.x <= int(safe_viewport.end.x)
			and flipped_up.position.y >= int(safe_viewport.position.y)
			and flipped_up.end.y <= int(safe_viewport.end.y)
		),
		"upward-flipped popup remains completely inside safe bounds",
	)

	var env := _create_timeline_test_env(1)
	var original_window_size := tree.root.size
	tree.root.size = Vector2i(1024, 768)
	var header := HEADER_SCENE.instantiate() as TimelineHeaderControls
	header.position = Vector2(520.0, 712.0)
	header.size = Vector2(240.0, 40.0)
	tree.root.add_child(header)
	await tree.process_frame
	header.set_available_width(220.0)
	await tree.process_frame
	check_true(header.has_overflow(), "narrow header enables overflow button")
	header._on_overflow_pressed()
	var panel_rect := Rect2i(header.overflow_panel.position, header.overflow_panel.size)
	check_true(
		(
			panel_rect.position.x >= 0
			and panel_rect.end.x <= 1024
			and panel_rect.position.y >= 0
			and panel_rect.end.y <= 768
		),
		"TimelineHeaderControls overflow panel stays within viewport bounds",
	)
	check_true(
		panel_rect.end.y <= roundi(header.overflow_button.global_position.y) + 1,
		"TimelineHeaderControls overflow panel flips above button near bottom of screen",
	)
	header.overflow_panel.hide()
	header.free()
	tree.root.size = original_window_size
	_teardown_timeline_test_env(env)


func test_brush_button_and_keyframe_controls_support_stationary_touch_long_press() -> void:
	var original_window_size := tree.root.size
	tree.root.size = Vector2i(640, 480)
	var prev_brushes_popup := Global.brushes_popup
	var fake_brushes := FakeBrushesPopup.new()
	tree.root.add_child(fake_brushes)
	Global.brushes_popup = fake_brushes

	# 1. BrushButton: default brush ignores hold; custom brush reveals DeleteButton on >=450ms hold.
	var default_btn := BRUSH_BUTTON_SCENE.instantiate()
	default_btn.brush.type = Brushes.PIXEL
	tree.root.add_child(default_btn)
	var custom_btn := BRUSH_BUTTON_SCENE.instantiate()
	custom_btn.brush.type = Brushes.CUSTOM
	tree.root.add_child(custom_btn)
	await tree.process_frame

	var touch_down := InputEventScreenTouch.new()
	touch_down.index = 0
	touch_down.pressed = true
	touch_down.position = Vector2(18.0, 18.0)

	default_btn._on_gui_input(touch_down)
	check_true(
		not default_btn.get_node("DeleteButton").visible,
		"default brush never reveals DeleteButton on touch",
	)

	# Dragging >= 12px cancels custom brush long press.
	custom_btn._on_gui_input(touch_down)
	var drag_far := InputEventScreenDrag.new()
	drag_far.index = 0
	drag_far.position = Vector2(34.0, 18.0)
	custom_btn._on_gui_input(drag_far)
	custom_btn._touch_pressed_msec = Time.get_ticks_msec() - 500
	custom_btn._process(0.016)
	check_true(
		not custom_btn.get_node("DeleteButton").visible,
		"touch drag >= 12px cancels custom brush delete reveal",
	)

	# Stationary >= 450ms hold reveals DeleteButton, suppresses select_brush on release,
	# and deletes the custom brush on tap.
	custom_btn._on_gui_input(touch_down)
	custom_btn._touch_pressed_msec = Time.get_ticks_msec() - 500
	custom_btn._process(0.016)
	var delete_node := custom_btn.get_node("DeleteButton") as Button
	check_true(
		delete_node.visible, "450ms stationary touch reveals custom BrushButton DeleteButton"
	)
	custom_btn._on_BrushButton_mouse_exited()
	check_true(
		delete_node.visible,
		"synthetic mouse_exited does not hide touch-revealed DeleteButton",
	)
	custom_btn._on_BrushButton_pressed()
	check_eq(
		fake_brushes.selected_count,
		0,
		"releasing the long-press finger suppresses accidental brush selection",
	)
	custom_btn._on_DeleteButton_pressed()
	check_eq(
		fake_brushes.removed_buttons.size(),
		1,
		"tapping revealed DeleteButton removes the custom brush",
	)

	default_btn.free()
	custom_btn.free()
	Global.brushes_popup = prev_brushes_popup
	fake_brushes.free()

	# 2. KeyframeAnimationTrack & KeyframeButton stationary touch hold near bottom-right edge.
	var track := KeyframeAnimationTrack.new()
	track.is_property = true
	track.param_name = "opacity"
	track.position = Vector2(460.0, 444.0)
	track.size = Vector2(250.0, 28.0)
	tree.root.add_child(track)

	var kf_btn := KeyframeButton.new()
	kf_btn.keyframe_id = 42
	kf_btn.frame_index = 1
	kf_btn.position = Vector2(50.0, 4.0)
	kf_btn.drag_pos = 50.0
	kf_btn.is_dragged = true
	track.add_child(kf_btn)
	await tree.process_frame

	var track_touch := InputEventScreenTouch.new()
	track_touch.index = 1
	track_touch.pressed = true
	track_touch.position = Vector2(148.0, 12.0)
	track._gui_input(track_touch)
	track._touch_hold_pressed_msec = Time.get_ticks_msec() - 500
	track._process(0.016)
	check_eq(track.keyframe_at, 3, "KeyframeAnimationTrack long press snaps keyframe_at to frame 3")
	check_true(
		track.popup_menu.visible, "KeyframeAnimationTrack long press opens Insert keyframe menu"
	)
	check_true(
		(
			track.popup_menu.position.x + track.popup_menu.size.x <= 640
			and track.popup_menu.position.y + track.popup_menu.size.y <= 480
		),
		"KeyframeAnimationTrack popup menu is clamped inside viewport",
	)
	track.popup_menu.hide()

	var deleted_ids: Array[int] = []
	kf_btn.deleted.connect(func(id: int) -> void: deleted_ids.append(id))
	var kf_touch := InputEventScreenTouch.new()
	kf_touch.index = 2
	kf_touch.pressed = true
	kf_touch.position = Vector2(6.0, 6.0)
	kf_btn._on_gui_input(kf_touch)
	kf_btn._touch_hold_pressed_msec = Time.get_ticks_msec() - 500
	kf_btn._process(0.016)
	check_true(not kf_btn.is_dragged, "KeyframeButton long press cancels accidental drag state")
	check_true(
		is_instance_valid(kf_btn._active_popup_menu) and kf_btn._active_popup_menu.visible,
		"KeyframeButton long press opens Delete keyframe popup menu",
	)
	check_true(
		(
			kf_btn._active_popup_menu.position.x + kf_btn._active_popup_menu.size.x <= 640
			and kf_btn._active_popup_menu.position.y + kf_btn._active_popup_menu.size.y <= 480
		),
		"KeyframeButton popup menu is clamped inside viewport",
	)
	kf_btn._on_popup_menu_id_pressed(0)
	check_eq(deleted_ids, [42], "KeyframeButton context menu triggers deleted(keyframe_id)")
	if is_instance_valid(kf_btn._active_popup_menu):
		kf_btn._active_popup_menu.hide()

	track.free()
	await tree.process_frame
	tree.root.size = original_window_size


func _create_timeline_test_env(layer_count: int) -> Dictionary:
	var prev := {
		"control": Global.control,
		"tabs": Global.tabs,
		"canvas": Global.canvas,
		"animation_timeline": Global.animation_timeline,
		"current_project": Global.current_project,
		"show_notification_label": Global.show_notification_label,
	}
	Global.show_notification_label = false
	var fake_control := FakeEditorControl.new()
	fake_control.theme = Theme.new()
	Global.control = fake_control

	var fake_tabs := TabBar.new()
	Global.tabs = fake_tabs

	var fake_canvas := FakeEditorCanvas.new()
	var fake_selection := SelectionNode.new()
	fake_canvas.selection = fake_selection
	Global.canvas = fake_canvas

	var fake_timeline := TestAnimationTimeline.new()
	tree.root.add_child(fake_timeline)
	fake_timeline.setup_nodes()
	Global.animation_timeline = fake_timeline

	var project := Project.new([], "p1_18_19_unit", Vector2i(8, 8))
	var layers: Array[BaseLayer] = []
	var cels: Array[BaseCel] = []
	for i in layer_count:
		var layer := PixelLayer.new(project, "Layer %d" % i)
		layer.index = i
		layers.append(layer)
		cels.append(layer.new_empty_cel())
	project.layers = layers
	project.frames = [Frame.new(cels)]
	project.current_frame = 0
	project.current_layer = layer_count - 1
	project.selected_cels = [[0, layer_count - 1]]
	Global.current_project = project
	fake_timeline.rebuild_from_project(project)

	return {
		"prev": prev,
		"fake_control": fake_control,
		"fake_tabs": fake_tabs,
		"fake_canvas": fake_canvas,
		"fake_selection": fake_selection,
		"fake_timeline": fake_timeline,
		"project": project,
	}


func _teardown_timeline_test_env(env: Dictionary) -> void:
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


class FakeEditorControl:
	extends Control
	var redone := false


class FakeEditorCanvas:
	extends Canvas

	func draw_layers(_force_recreate := false) -> void:
		queue_redraw()


class FakeBrushesPopup:
	extends Popup
	var selected_count := 0
	var removed_buttons: Array = []

	func select_brush(_brush) -> void:
		selected_count += 1

	func remove_brush(btn: Node) -> void:
		removed_buttons.append(btn)


class TestAnimationTimeline:
	extends AnimationTimeline

	func _ready() -> void:
		pass

	func _notification(_what: int) -> void:
		pass

	func _input(_event: InputEvent) -> void:
		pass

	func setup_nodes() -> void:
		layer_vbox = VBoxContainer.new()
		add_child(layer_vbox)
		cel_vbox = VBoxContainer.new()
		add_child(cel_vbox)
		timeline_scroll = ScrollContainer.new()
		add_child(timeline_scroll)
		opacity_slider = ValueSlider.new()
		add_child(opacity_slider)
		remove_layer = Button.new()
		add_child(remove_layer)
		move_up_layer = Button.new()
		add_child(move_up_layer)
		move_down_layer = Button.new()
		add_child(move_down_layer)
		merge_down_layer = Button.new()
		add_child(merge_down_layer)
		layer_fx = Button.new()
		add_child(layer_fx)
		drag_highlight = ColorRect.new()
		add_child(drag_highlight)

	func rebuild_from_project(project: Project) -> void:
		for child in layer_vbox.get_children():
			layer_vbox.remove_child(child)
			child.free()
		for child in cel_vbox.get_children():
			cel_vbox.remove_child(child)
			child.free()
		for i in project.layers.size():
			project_layer_added(i)

	func project_layer_added(layer_index: int) -> void:
		var btn := LAYER_BUTTON_SCENE.instantiate() as LayerButton
		btn.layer_index = layer_index
		layer_vbox.add_child(btn)
		var count := layer_vbox.get_child_count()
		layer_vbox.move_child(btn, count - 1 - layer_index)
		var cel_row := HBoxContainer.new()
		cel_vbox.add_child(cel_row)
		cel_vbox.move_child(cel_row, count - 1 - layer_index)
		_reindex_rows()

	func project_layer_removed(layer_index: int) -> void:
		var count := layer_vbox.get_child_count()
		var visual_idx := count - 1 - layer_index
		var btn := layer_vbox.get_child(visual_idx)
		layer_vbox.remove_child(btn)
		btn.free()
		var cel_row := cel_vbox.get_child(visual_idx)
		cel_vbox.remove_child(cel_row)
		cel_row.free()
		_reindex_rows()

	func _reindex_rows() -> void:
		var project: Project = Global.current_project
		if project == null:
			return
		var count := layer_vbox.get_child_count()
		for visual_idx in count:
			var model_idx := count - 1 - visual_idx
			if model_idx >= 0 and model_idx < project.layers.size():
				project.layers[model_idx].index = model_idx
			var row := layer_vbox.get_child(visual_idx) as LayerButton
			if is_instance_valid(row):
				row.layer_index = model_idx

	func update_global_layer_buttons() -> void:
		pass

	func _update_layers() -> void:
		if is_instance_valid(Global.canvas):
			Global.canvas.update_all_layers = true
			Global.canvas.draw_layers()
