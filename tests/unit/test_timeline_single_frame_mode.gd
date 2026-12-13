extends "res://tests/test_base.gd"

const TIMELINE_SOURCE := "res://src/UI/Timeline/AnimationTimeline.gd"
const TIMELINE_SCENE := "res://src/UI/Timeline/AnimationTimeline.tscn"
const HEADER_SOURCE := "res://src/UI/Workspace/TimelineHeaderControls.gd"
const HEADER_SCENE := "res://src/UI/Workspace/TimelineHeaderControls.tscn"
const STRIP_SOURCE := "res://src/UI/Timeline/SingleFrameLayerStrip.gd"
const STRIP_SCENE := "res://src/UI/Timeline/SingleFrameLayerStrip.tscn"
const CARD_SOURCE := "res://src/UI/Timeline/SingleFrameLayerCard.gd"
const CARD_SCENE := "res://src/UI/Timeline/SingleFrameLayerCard.tscn"
const GROUP_BRACKET_SOURCE := "res://src/UI/Timeline/SingleFrameLayerGroupBracket.gd"
const GROUP_BRACKET_SCENE := "res://src/UI/Timeline/SingleFrameLayerGroupBracket.tscn"
const MIGRATION_SOURCE := "res://src/UI/Workspace/WorkspaceEditorMigration.gd"
const INTERACTION_SOURCE := "res://src/UI/Workspace/WorkspaceInteractionController.gd"
const APP_SHELL_SOURCE := "res://src/AppShell/AppShellController.gd"
const PROJECT_STATE_SOURCE := "res://src/UI/Timeline/TimelineProjectState.gd"
const BLEND_MODE_MENU := preload("res://src/UI/Timeline/LayerBlendModeMenu.gd")


class FakeHeightProject:
	extends RefCounted

	var project_uuid := ""


func test_timeline_exposes_two_persistent_display_modes() -> void:
	var source := FileAccess.get_file_as_string(TIMELINE_SOURCE)
	var scene := FileAccess.get_file_as_string(TIMELINE_SCENE)
	var state_source := FileAccess.get_file_as_string(PROJECT_STATE_SOURCE)
	check_has(
		source,
		"enum TimelineMode { ANIMATION, SINGLE_FRAME }",
		"Timeline must expose explicit animation and single-frame modes",
	)
	check_has(
		state_source,
		'const MODE_META := &"phosprite_timeline_mode"',
		"Timeline mode must be stored as project-scoped state",
	)
	check_has(
		source,
		"store_project_timeline_mode(timeline_mode)",
		"user mode changes must persist against the current project",
	)
	check_has(
		source,
		"timeline_container.visible = timeline_mode == TimelineMode.ANIMATION",
		"Animation mode must keep the existing timeline intact",
	)
	check_has(
		source,
		"single_frame_layer_strip.visible = timeline_mode == TimelineMode.SINGLE_FRAME",
		"Single-frame mode must swap only the Timeline presentation",
	)
	check_has(
		scene,
		'[node name="SingleFrameLayerStrip" parent="." instance=ExtResource("32_single")]',
		"single-frame view must live beside the existing TimelineContainer",
	)


func test_timeline_modes_are_project_scoped_and_new_projects_default_single_frame() -> void:
	var timeline := AnimationTimeline.new()
	var project_a := FakeHeightProject.new()
	var project_b := FakeHeightProject.new()
	project_a.project_uuid = "timeline-mode-test-a"
	project_b.project_uuid = "timeline-mode-test-b"
	Global.config_cache.erase_section_key(
		AnimationTimeline.TIMELINE_MODE_SECTION, project_a.project_uuid
	)
	Global.config_cache.erase_section_key(
		AnimationTimeline.TIMELINE_MODE_SECTION, project_b.project_uuid
	)

	timeline.store_project_timeline_mode(AnimationTimeline.TimelineMode.SINGLE_FRAME, project_a)
	timeline.store_project_timeline_mode(AnimationTimeline.TimelineMode.ANIMATION, project_b)
	check_eq(
		timeline.get_project_timeline_mode(project_a),
		AnimationTimeline.TimelineMode.SINGLE_FRAME,
		"Project A must retain its own Single-frame mode",
	)
	check_eq(
		timeline.get_project_timeline_mode(project_b),
		AnimationTimeline.TimelineMode.ANIMATION,
		"Project B must retain its own Animation mode",
	)

	var app_shell := FileAccess.get_file_as_string(APP_SHELL_SOURCE)
	check_has(
		app_shell,
		"AnimationTimeline.TIMELINE_MODE_META, AnimationTimeline.TimelineMode.SINGLE_FRAME",
		"new managed projects must be created with Single-frame mode",
	)

	Global.config_cache.erase_section_key(
		AnimationTimeline.TIMELINE_MODE_SECTION, project_a.project_uuid
	)
	Global.config_cache.erase_section_key(
		AnimationTimeline.TIMELINE_MODE_SECTION, project_b.project_uuid
	)
	timeline.free()


func test_timeline_mode_heights_are_project_scoped_and_have_distinct_defaults() -> void:
	var timeline := AnimationTimeline.new()
	var project_a := FakeHeightProject.new()
	var project_b := FakeHeightProject.new()
	project_a.project_uuid = "timeline-height-test-a"
	project_b.project_uuid = "timeline-height-test-b"
	Global.config_cache.erase_section_key(
		AnimationTimeline.TIMELINE_HEIGHT_SECTION, project_a.project_uuid
	)
	Global.config_cache.erase_section_key(
		AnimationTimeline.TIMELINE_HEIGHT_SECTION, project_b.project_uuid
	)

	check_eq(
		timeline.get_default_workspace_height(AnimationTimeline.TimelineMode.SINGLE_FRAME),
		180.0,
		"Single-frame default height must fully fit the layer cards without excess space",
	)
	check_eq(
		timeline.get_default_workspace_height(AnimationTimeline.TimelineMode.ANIMATION),
		220.0,
		"Animation default height must be slightly taller than single-frame mode",
	)

	timeline.store_workspace_height(248.0, AnimationTimeline.TimelineMode.ANIMATION, project_a)
	timeline.store_workspace_height(186.0, AnimationTimeline.TimelineMode.SINGLE_FRAME, project_a)
	timeline.store_workspace_height(276.0, AnimationTimeline.TimelineMode.ANIMATION, project_b)
	timeline.store_workspace_height(194.0, AnimationTimeline.TimelineMode.SINGLE_FRAME, project_b)

	check_eq(
		timeline.get_saved_workspace_height(AnimationTimeline.TimelineMode.ANIMATION, project_a),
		248.0,
		"Project A must retain its own Animation height",
	)
	check_eq(
		timeline.get_saved_workspace_height(AnimationTimeline.TimelineMode.SINGLE_FRAME, project_a),
		186.0,
		"Project A must retain its own Single-frame height",
	)
	check_eq(
		timeline.get_saved_workspace_height(AnimationTimeline.TimelineMode.ANIMATION, project_b),
		276.0,
		"Project B must not inherit Project A's Animation height",
	)
	check_eq(
		timeline.get_saved_workspace_height(AnimationTimeline.TimelineMode.SINGLE_FRAME, project_b),
		194.0,
		"Project B must not inherit Project A's Single-frame height",
	)

	Global.config_cache.erase_section_key(
		AnimationTimeline.TIMELINE_HEIGHT_SECTION, project_a.project_uuid
	)
	Global.config_cache.erase_section_key(
		AnimationTimeline.TIMELINE_HEIGHT_SECTION, project_b.project_uuid
	)
	timeline.free()


func test_mode_switch_and_manual_resize_have_height_persistence_bridges() -> void:
	var timeline_source := FileAccess.get_file_as_string(TIMELINE_SOURCE)
	var migration_source := FileAccess.get_file_as_string(MIGRATION_SOURCE)
	var interaction_source := FileAccess.get_file_as_string(INTERACTION_SOURCE)
	check_has(
		timeline_source,
		"timeline_mode_changing.emit(timeline_mode, next_mode)",
		"mode switch must announce the outgoing mode before replacing it",
	)
	check_has(
		migration_source,
		"_store_current_timeline_height(from_mode)",
		"Workspace must save the outgoing mode height before switching views",
	)
	check_has(
		migration_source,
		"_schedule_timeline_height_reconcile(mode)",
		"Workspace must reconcile the incoming mode height after the layout settles",
	)
	check_has(
		migration_source,
		"await get_tree().process_frame",
		"final Timeline height reconciliation must wait for one real layout frame",
	)
	check_has(
		migration_source,
		"_on_timeline_project_about_to_switch",
		"leaving a project must persist that project's current Timeline height",
	)
	check_has(
		migration_source,
		"_on_timeline_project_switched",
		"opening another project must restore that project's own Timeline height",
	)
	check_has(
		interaction_source,
		"Global.animation_timeline.store_workspace_height(final_height, mode, project)",
		"manual Timeline resize must persist to the mode/project captured by the resize transaction",
	)
	check_has(
		interaction_source,
		"_resize_timeline_mode = Global.animation_timeline.get_timeline_mode()",
		"Timeline resize must pin the active mode before pointer release can race a mode toggle",
	)


func test_single_frame_mode_stops_active_animation() -> void:
	var source := FileAccess.get_file_as_string(TIMELINE_SOURCE)
	check_has(
		source,
		"if next_mode == TimelineMode.SINGLE_FRAME and is_animation_running:",
		"single-frame mode must not leave animation playback running behind the layer strip",
	)
	check_has(
		source,
		"play_forward.button_pressed = false",
		"forward animation must be stoppable when entering single-frame mode",
	)
	check_has(
		source,
		"play_backwards.button_pressed = false",
		"reverse animation must be stoppable when entering single-frame mode",
	)


func test_mode_switch_is_fixed_on_timeline_header_right_side() -> void:
	var scene := FileAccess.get_file_as_string(HEADER_SCENE)
	var source := FileAccess.get_file_as_string(HEADER_SOURCE)
	var overflow_pos := scene.find('[node name="OverflowButton"')
	var mode_pos := scene.find('[node name="ModeSwitch"')
	check_true(
		overflow_pos >= 0 and mode_pos > overflow_pos,
		"mode switch must be placed to the right of the responsive overflow button",
	)
	check_has(scene, "toggle_mode = true", "mode switch must toggle both views directly")
	check_has(scene, 'text = "Animation"', "Animation must be the default visible mode label")
	check_has(
		source,
		"mode_switch_button.get_combined_minimum_size().x",
		"responsive overflow must reserve width for the mode switch",
	)
	check_has(
		source,
		"share_export_button.get_combined_minimum_size().x",
		"responsive overflow must reserve width for the Share / Export button",
	)
	check_has(
		source,
		"undo_button, redo_button, undo_history_button, frame_group",
		"mode switch stays fixed while Undo History joins the overflow-managed commands",
	)


func test_single_frame_layer_strip_is_horizontal_and_keeps_add_layer_at_tail() -> void:
	var scene := FileAccess.get_file_as_string(STRIP_SCENE)
	var source := FileAccess.get_file_as_string(STRIP_SOURCE)
	check_has(scene, '[node name="LayerScroll" type="ScrollContainer"', "layer view must scroll")
	check_has(scene, "vertical_scroll_mode = 0", "single-frame layer view must scroll horizontally")
	check_has(
		scene,
		'[node name="LayerRow" type="HBoxContainer"',
		"single-frame layers must use a horizontal thumbnail row",
	)
	check_has(
		scene,
		"custom_minimum_size = Vector2(104, 104)",
		"new-layer control must be a fixed square button",
	)
	check_has(
		source,
		"var layer_index := project.layers.size() - 1 - visual_index",
		"horizontal order must preserve the existing top-to-bottom visual layer order",
	)
	check_has(
		source,
		"layer_row.move_child(card, layer_row.get_child_count() - 2)",
		"layer cards must stay before the trailing new-layer button",
	)
	check_has(
		source,
		"Global.animation_timeline.add_default_pixel_layer()",
		"tail button must reuse the existing undoable pixel-layer creation path",
	)


func test_single_frame_cards_show_fixed_square_checkerboard_thumbnails() -> void:
	var scene := FileAccess.get_file_as_string(CARD_SCENE)
	var source := FileAccess.get_file_as_string(CARD_SOURCE)
	check_has(
		scene,
		"offset_right = 98.0",
		"thumbnail width must remain fixed inside the layer card",
	)
	check_has(
		scene,
		"offset_bottom = 98.0",
		"thumbnail height must equal its width",
	)
	check_has(
		scene,
		'path="res://src/UI/Nodes/TransparentChecker.tscn"',
		"every layer thumbnail must expose transparent pixels through the checkerboard",
	)
	check_has(scene, "texture_filter = 1", "layer preview must use nearest-neighbor filtering")
	check_has(
		scene,
		"stretch_mode = 5",
		"layer image must preserve aspect ratio and fit its long edge inside the square preview",
	)
	check_has(scene, "clip_text = true", "layer name must remain a single clipped line")
	check_has(
		scene,
		"offset_top = 98.0",
		"layer name band must start flush below the 98px preview box",
	)
	check_has(
		scene,
		"offset_bottom = -6.0",
		"layer name must clear the bottom pixel border and lip to stay centered",
	)
	check_has(
		source,
		"preview_texture.texture = _cel.image_texture",
		"thumbnail must reuse the current frame cel texture rather than render duplicate image data",
	)
	check_has(
		source,
		"_cel.texture_changed.connect(_on_cel_texture_changed)",
		"thumbnail must update live when drawing changes the current cel texture",
	)


func test_single_frame_strip_is_bound_to_explicit_project_before_rendering() -> void:
	var source := FileAccess.get_file_as_string(STRIP_SOURCE).replace("\r\n", "\n")
	check_has(
		source,
		"func set_project(project: Project) -> void:",
		"Single-frame strip must expose one explicit project-binding entry point",
	)
	check_has(
		source,
		"var project := _bound_project",
		"rendering must use the bound Project instead of reading a stale global project",
	)
	check_has(
		source,
		"card.setup(project, layer_index, project.current_frame)",
		"every layer card must receive the same explicit Project binding",
	)
	check_has(
		source,
		"func _on_layers_updated() -> void:\n\trefresh()",
		"adding a layer must immediately rebuild the visible horizontal strip",
	)


func test_single_frame_layer_selection_never_changes_the_current_frame() -> void:
	var source := FileAccess.get_file_as_string(STRIP_SOURCE)
	check_has(
		source,
		"project.selected_cels.append([project.current_frame, layer_index])",
		"single-frame card selection must remain bound to the current frame",
	)
	check_has(
		source,
		"project.change_cel(-1, layer_index)",
		"single-frame taps must change only the layer and preserve the active frame",
	)
	check_has(
		source,
		"_bound_project == Global.current_project",
		"stale cards from another project must never accept selection input",
	)


func test_single_frame_visibility_uses_eye_button_and_not_double_tap() -> void:
	var strip_source := FileAccess.get_file_as_string(STRIP_SOURCE).replace("\r\n", "\n")
	var card_source := FileAccess.get_file_as_string(CARD_SOURCE).replace("\r\n", "\n")
	var scene := FileAccess.get_file_as_string(STRIP_SCENE).replace("\r\n", "\n")
	check_has(scene, '[node name="OpacityEye" type="Button"', "eye must accept direct taps")
	check_has(
		scene, '[node name="OpacityEyeIcon" type="TextureRect"', "eye texture must remain visible"
	)
	check_has(
		strip_source,
		"layer_visibility_button.pressed.connect(_on_layer_visibility_pressed)",
		"eye button must toggle layer visibility",
	)
	check_has(
		strip_source,
		"var layer := project.layers[project.current_layer]",
		"eye must target the selected layer, not a previously tapped card",
	)
	check_has(
		strip_source,
		'project.undo_redo.create_action("Change Layer Visibility")',
		"eye visibility action must be undoable",
	)
	check_has(
		strip_source,
		'project.undo_redo.add_do_property(layer, "visible", not layer.visible)',
		"eye must invert selected-layer visibility",
	)
	check_has(
		strip_source,
		'project.undo_redo.add_undo_property(layer, "visible", layer.visible)',
		"undo must restore the previous visibility",
	)
	check_has(
		strip_source,
		"Global.canvas.queue_redraw",
		"visibility changes must redraw the canvas",
	)
	check_has(
		strip_source,
		"layer_visibility_icon.texture = VISIBLE_EYE_TEXTURE if layer.visible else INVISIBLE_EYE_TEXTURE",
		"eye graphic must show the selected layer's real visibility state",
	)
	check_has(
		strip_source,
		"_settings_layer.visibility_changed.connect(_on_settings_layer_visibility_changed)",
		"external visibility changes and undo must refresh the eye",
	)
	check_has(
		strip_source,
		"_settings_layer.visibility_changed.disconnect(_on_settings_layer_visibility_changed)",
		"switching projects and layers must disconnect the old signal",
	)
	check_has(
		strip_source,
		"layer_visibility_button.disabled = not has_layer",
		"eye must be disabled without a valid selected layer",
	)
	check_has(
		strip_source,
		"func _on_resolved_single_tap(layer_index: int) -> void:\n\tif multiselect_mode:",
		"single tap detects active multi-selection so it can exit and refocus",
	)
	check_true(
		not strip_source.contains("toggle_layer_visibility"),
		"double-tap must open context menu rather than toggling visibility",
	)
	check_true(
		not card_source.contains("func toggle_layer_visibility()"),
		"layer cards must no longer expose a separate visibility action",
	)


func test_single_frame_long_press_opens_layer_menu_with_multiselect_action() -> void:
	var source := FileAccess.get_file_as_string(STRIP_SOURCE).replace("\r\n", "\n")
	var card_source := FileAccess.get_file_as_string(CARD_SOURCE).replace("\r\n", "\n")
	var scene := FileAccess.get_file_as_string(STRIP_SCENE).replace("\r\n", "\n")
	check_has(source, "ProjectCardGestureResolver.gd", "reuse established gesture resolver")
	check_has(
		source,
		"GESTURE_RESOLVER.ActionKind.DOUBLE_TAP:",
		"single frame opens context menu via double tap",
	)
	check_has(
		source,
		"_should_defer_card_single_tap(layer_index)",
		"single frame defers tap only when tapping an already-selected card in multiselect",
	)
	check_has(source, "_show_card_context_menu(layer_index", "double tap opens context menu")
	check_eq(
		SingleFrameLayerCard.REORDER_HOLD_MSEC,
		350,
		"single-frame layer card reorder hold is 350ms",
	)
	check_has(
		card_source,
		"reorder_started.emit(layer_index, _to_global_position(_pointer_current_pos))",
		"single-frame layer card lifts in-place for reorder after 350ms hold",
	)
	check_has(scene, 'name="LayerContextMenu"', "single frame provides a context menu")
	check_has(source, "Clipping mask (layer to right)", "clipping uses right-hand lower layer")
	check_true(not source.contains('tr("Move layer left (up)")'), "gesture owns upward movement")
	check_true(
		not source.contains('tr("Move layer right (down)")'), "gesture owns downward movement"
	)
	check_has(source, "Select multiple layers", "menu keeps multi-select accessible")
	check_has(source, "set_multiselect_mode(true, _context_layer_index)", "selection mode works")
	check_has(source, "project.selected_cels.erase(frame_layer)", "multi-select can remove a layer")
	check_has(source, "project.selected_cels.append(frame_layer)", "multi-select can add a layer")
	check_has(
		source, "if project.selected_cels.is_empty():", "swipe can clear the last selected layer"
	)
	check_has(card_source, "pointer_cancel.emit(layer_index)", "drag slop cancels tap for scroll")

	# 真实 SingleFrameLayerCard 静止长按 >= 350ms 原地浮起测试（无需先移出 12px）
	var card := preload("res://src/UI/Timeline/SingleFrameLayerCard.tscn").instantiate() as SingleFrameLayerCard
	card.layer_index = 2
	tree.root.add_child(card)
	await tree.process_frame
	var started_layers: Array[int] = []
	card.reorder_started.connect(func(idx: int, _pos: Vector2) -> void: started_layers.append(idx))
	card._begin_pointer(Vector2(20.0, 20.0))
	card._pointer_pressed_msec = Time.get_ticks_msec() - SingleFrameLayerCard.REORDER_HOLD_MSEC - 5
	card._process(0.016)
	check_eq(started_layers, [2], "stationary 350ms hold must start card reorder in-place")
	check_true(card._reordering, "card must enter reordering state after in-place lift")
	card.queue_free()
	await tree.process_frame


func test_single_frame_multiselect_removes_sidebar_and_keeps_batch_actions() -> void:
	var scene := FileAccess.get_file_as_string(STRIP_SCENE)
	var source := FileAccess.get_file_as_string(STRIP_SOURCE)
	check_true(not scene.contains('name="MultiSelectBar"'), "old right sidebar must be absent")
	check_true(not scene.contains('name="SelectionCount"'), "old stale count label removed")
	check_true(not scene.contains('name="ExitMultiSelect"'), "old sidebar action buttons removed")
	check_true(not source.contains("_update_multiselect_bar"), "no stale sidebar update calls")
	check_has(source, 'tr("Create folder from selection")', "folder action remains in hold menu")
	check_has(source, 'tr("Merge selected layers")', "merge action remains in hold menu")
	check_has(source, "_selected_layers_for_frame(", "batch selection reads project data")
	check_has(
		source,
		"Global.animation_timeline.flatten_layers(indices, false)",
		"merge still uses undoable flatten-layers operation",
	)
	check_has(
		source,
		'project.undo_redo.create_action("Add Layer")',
		"duplicate remains undoable",
	)


func test_single_frame_layer_settings_stay_fixed_and_follow_current_layer() -> void:
	var scene := FileAccess.get_file_as_string(STRIP_SCENE)
	var strip_source := FileAccess.get_file_as_string(STRIP_SOURCE)
	var timeline_source := FileAccess.get_file_as_string(TIMELINE_SOURCE)
	check_has(
		scene,
		'[node name="LayerSettingsPanel" type="PanelContainer"',
		"single-frame mode must expose a fixed layer settings panel",
	)
	check_has(
		scene,
		'[node name="LayerScroll" type="ScrollContainer" parent="MarginContainer/SingleFrameBody"]',
		"layer settings must sit outside the horizontal layer scroll area",
	)
	check_has(
		scene,
		'[node name="OpacitySlider"',
		"single-frame layer settings must expose opacity",
	)
	check_has(
		scene,
		"allow_text_input = false",
		"single-frame opacity must not enter numeric text editing on tap",
	)
	check_has(
		scene,
		"show_drag_arrows = true",
		"single-frame opacity must advertise horizontal drag adjustment",
	)
	check_has(
		scene,
		"show_arrows = false",
		"single-frame opacity must remove increment/decrement arrow buttons",
	)
	check_has(scene, '[node name="OpacityEye" type="Button"', "eye controls layer visibility")
	check_has(scene, 'suffix = "%"', "opacity value shows a percentage")
	check_true(not scene.contains('prefix = "Opacity:"'), "old opacity text label is removed")
	check_has(
		scene,
		'[node name="LayerStyle" type="OptionButton"',
		"single-frame settings must expose the layer blend mode dropdown",
	)
	check_has(
		strip_source,
		"current_layer_name.text = layer.name",
		"the fixed panel must follow the active layer name",
	)
	check_has(
		strip_source,
		"_set_opacity_slider_value(layer.opacity * 100.0)",
		"the opacity control must refresh from the active layer",
	)
	check_has(
		strip_source,
		"var layer := project.layers[project.current_layer]",
		"single-frame settings must edit only the active layer",
	)
	check_has(
		strip_source,
		'project.undo_redo.create_action("Change Layer Opacity", UndoRedo.MergeMode.MERGE_ENDS)',
		"single-frame opacity changes must remain undoable",
	)
	check_has(
		strip_source,
		"BLEND_MODE_MENU.populate(layer_style_button, allows_group)",
		"single frame blend modes must share the animation view's menu definition",
	)
	check_has(
		timeline_source,
		"BLEND_MODE_MENU.populate(blend_modes_button, selected_layers_are_groups)",
		"animation view must use the same blend mode menu as Single Frame",
	)
	check_has(
		strip_source,
		"if layer is AudioLayer:",
		"single frame blend mode selection must exclude audio layers",
	)


func test_single_frame_and_animation_share_actual_blend_mode_items() -> void:
	var animation_menu := OptionButton.new()
	var single_frame_menu := OptionButton.new()
	tree.root.add_child(animation_menu)
	tree.root.add_child(single_frame_menu)
	BLEND_MODE_MENU.populate(animation_menu, false)
	BLEND_MODE_MENU.populate(single_frame_menu, false)
	check_eq(
		single_frame_menu.item_count,
		animation_menu.item_count,
		"Single Frame and Animation have the same blend options and separators",
	)
	for item_index in animation_menu.item_count:
		check_eq(
			single_frame_menu.get_item_text(item_index),
			animation_menu.get_item_text(item_index),
			"mode labels match both timeline views",
		)
		check_eq(
			single_frame_menu.get_item_id(item_index),
			animation_menu.get_item_id(item_index),
			"mode enum IDs match both timeline views",
		)
	for mode in [
		BaseLayer.BlendModes.NORMAL,
		BaseLayer.BlendModes.ERASE,
		BaseLayer.BlendModes.DARKEN,
		BaseLayer.BlendModes.MULTIPLY,
		BaseLayer.BlendModes.COLOR_BURN,
		BaseLayer.BlendModes.SCREEN,
		BaseLayer.BlendModes.OVERLAY,
	]:
		check_true(
			single_frame_menu.get_item_index(mode) >= 0,
			"required layer blend mode appears in Single Frame",
		)
	check_eq(
		single_frame_menu.get_item_index(BaseLayer.BlendModes.PASS_THROUGH),
		-1,
		"Pass through must not appear for ordinary pixel layers",
	)
	BLEND_MODE_MENU.populate(single_frame_menu, true)
	check_true(
		single_frame_menu.get_item_index(BaseLayer.BlendModes.PASS_THROUGH) >= 0,
		"Pass through becomes available on folder/group layers",
	)
	animation_menu.free()
	single_frame_menu.free()


func test_single_frame_blend_mode_edit_is_undoable_and_refreshes_canvas() -> void:
	var source := FileAccess.get_file_as_string(STRIP_SOURCE)
	check_has(
		source,
		"layer_style_button.item_selected.connect(_on_blend_mode_selected)",
		"dropdown changes layer blend mode, never opens layer effects",
	)
	check_true(
		not source.contains("open_current_layer_effects()"),
		"Single Frame has no FX dialog action",
	)
	check_has(source, 'project.undo_redo.create_action("Set Blend Mode")', "edit is undoable")
	check_has(
		source,
		'project.undo_redo.add_do_property(layer, "blend_mode", mode)',
		"edit updates selected layer"
	)
	check_has(
		source,
		'project.undo_redo.add_undo_property(layer, "blend_mode", layer.blend_mode)',
		"undo restores mode",
	)
	check_has(source, "_refresh_blend_mode_rendering()", "blend edit recomposites canvas")
	check_has(
		source,
		"layer_style_button.selected = layer_style_button.get_item_index(layer.blend_mode)",
		"active layer is reflected by dropdown selection",
	)


func test_single_frame_folder_uses_group_layers_and_tag_like_brackets() -> void:
	var strip_source := FileAccess.get_file_as_string(STRIP_SOURCE)
	var bracket_source := FileAccess.get_file_as_string(GROUP_BRACKET_SOURCE)
	var bracket_scene := FileAccess.get_file_as_string(GROUP_BRACKET_SCENE)
	check_has(
		strip_source,
		"var folder := GroupLayer.new(project)",
		"single-frame folders must reuse the existing GroupLayer project model",
	)
	check_has(
		strip_source,
		"project.move_layers.bind(indices, target_indices, folder_parents)",
		"folder creation must gather selected sibling layers into one contiguous group",
	)
	check_has(
		strip_source,
		"layer.parent != common_parent",
		"folder creation must reject selections that cross existing parent hierarchies",
	)
	check_has(
		strip_source,
		"if project.layers[layer_index] is GroupLayer:",
		"GroupLayer itself must be represented by a bracket instead of a duplicate thumbnail card",
	)
	check_has(
		bracket_scene,
		"points = PackedVector2Array(0, 27, 0, 4, 1, 4, 1, 27)",
		"folder range must use the same horizontal bracket visual language as animation Tags",
	)
	check_has(
		bracket_source,
		"label.text = group_layer.name",
		"the folder bracket must display the real GroupLayer name",
	)
	check_has(
		strip_source,
		"group_bracket_lane.size = layer_content.size",
		"folder brackets must overlay the card lane without changing saved Timeline height",
	)


func test_drag_only_value_sliders_are_opt_in_at_touch_surfaces() -> void:
	var slider_source := FileAccess.get_file_as_string("res://src/UI/Nodes/Sliders/ValueSlider.gd")
	var tool_source := FileAccess.get_file_as_string("res://src/Tools/BaseTool.gd")
	check_has(
		slider_source,
		"@export var allow_text_input := true",
		"shared ValueSlider must retain its safe general-purpose text-input default",
	)
	check_has(
		tool_source,
		"slider.allow_text_input = false",
		"Tool Options must explicitly opt sliders into drag-only interaction",
	)
	check_has(
		tool_source,
		"slider.configure_tool_vertical_drag()",
		"Tool Options must explicitly use the vertical drag control",
	)
	check_has(
		slider_source,
		"tool_vertical_drag = true",
		"Tool Options must hide the old track and draw vertical arrow indicators",
	)
	check_has(
		FileAccess.get_file_as_string(STRIP_SCENE),
		"allow_text_input = false",
		"single-frame opacity must explicitly opt into drag-only interaction",
	)
