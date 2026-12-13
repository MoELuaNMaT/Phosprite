extends "res://tests/test_base.gd"

const Builtins := preload("res://src/UI/Workspace/WorkspaceBuiltinModules.gd")
const FIXTURE := preload("res://tests/unit/test_p2_g_live_workspace_migration.gd")
const HEADER_SCENE := preload("res://src/UI/Workspace/TimelineHeaderControls.tscn")
const GROUP_BRACKET_SCENE := preload("res://src/UI/Timeline/SingleFrameLayerGroupBracket.tscn")
const STRIP_SCENE := preload("res://src/UI/Timeline/SingleFrameLayerStrip.tscn")
const TOP_MENU_SCRIPT := preload("res://src/UI/TopMenuContainer/TopMenuContainer.gd")


func test_timeline_header_exposes_effects_button_without_breaking_order() -> void:
	var header := HEADER_SCENE.instantiate() as TimelineHeaderControls
	check_true(header != null, "TimelineHeaderControls instantiates cleanly")
	if header == null:
		return
	tree.root.add_child(header)
	await tree.process_frame

	check_true(is_instance_valid(header.effects_button), "Effects button created in header")
	check_eq(header.effects_button.name, &"EffectsButton", "Effects button has expected name")
	var items: Array = header.get("_managed_items")
	check_eq(
		items.find(header.undo_history_button),
		items.find(header.redo_button) + 1,
		"Undo History remains directly after Redo",
	)
	check_eq(
		items.find(header.effects_button),
		items.find(header.undo_history_button) + 1,
		"Effects follows Undo History in managed header items",
	)
	check_true(
		header.effects_button.pressed.is_connected(Callable(header, "_on_effects_pressed")),
		"Effects button connects to popup handler",
	)

	header.queue_free()


func test_persistent_timeline_bar_and_topbar_canvas_view_contracts() -> void:
	var migration_src := (
		FileAccess
		. get_file_as_string("res://src/UI/Workspace/WorkspaceEditorMigration.gd")
		. replace("\r\n", "\n")
	)
	for token in [
		"var _persistent_timeline_bar: PanelContainer",
		"func get_persistent_timeline_bar()",
		"func _sync_persistent_timeline_bar()",
		'bar.name = &"PersistentTimelineBar"',
		"set_panel_visible.bind(Builtins.TIMELINE_ID, true)",
		"not is_panel_visible(Builtins.TIMELINE_ID)",
	]:
		check_has(migration_src, token, "WorkspaceEditorMigration.gd must contain %s" % token)

	var topmenu_src := (
		FileAccess
		. get_file_as_string("res://src/UI/TopMenuContainer/TopMenuContainer.gd")
		. replace("\r\n", "\n")
	)
	for token in [
		"var canvas_view_button: MenuButton",
		"func open_reference_image_import(",
		"_ipad_select_actions",
		"CANVAS_VIEW_HELPER",
		"CANVAS_VIEW_IMPORT_REFERENCE_ID",
	]:
		check_has(topmenu_src, token, "TopMenuContainer.gd must contain %s" % token)

	var helper_src := (
		FileAccess
		. get_file_as_string("res://src/UI/TopMenuContainer/TopbarCanvasViewHelper.gd")
		. replace("\r\n", "\n")
	)
	for token in [
		'btn.name = &"CanvasViewButton"',
		"Global.ViewMenu.SHOW_GRID",
		"Global.ViewMenu.SHOW_PIXEL_GRID",
		"Global.ViewMenu.MIRROR_VIEW",
		"Global.ViewMenu.GREYSCALE_VIEW",
		"IMPORT_REFERENCE_ID",
	]:
		check_has(helper_src, token, "TopbarCanvasViewHelper.gd must contain %s" % token)

	var ref_src := (
		FileAccess
		. get_file_as_string("res://src/UI/ReferenceImages/ReferencesPanel.gd")
		. replace("\r\n", "\n")
	)
	check_has(
		ref_src,
		'&"ImportReferenceButton"',
		"ReferencesPanel must provide a direct ImportReferenceButton in its header",
	)


func test_live_hidden_timeline_shows_persistent_bar_without_unparking_module() -> void:
	var harness := FIXTURE.new()
	var fixture := harness._make_live_fixture()
	var migration := fixture["migration"] as WorkspaceEditorMigration
	var surface := fixture["surface"] as WorkspaceSurface
	check_true(
		migration != null and migration.live,
		"Fixture must expose an active WorkspaceEditorMigration",
	)
	if migration == null or not migration.live:
		harness._free_fixture(fixture)
		harness.free()
		return

	var bar := migration.get_persistent_timeline_bar()
	check_true(
		bar == null or not bar.visible,
		"PersistentTimelineBar stays hidden while Timeline is visible",
	)
	check_true(
		migration.set_panel_visible(Builtins.TIMELINE_ID, false),
		"Timeline can be hidden via WorkspaceEditorMigration",
	)
	bar = migration.get_persistent_timeline_bar()
	check_true(is_instance_valid(bar) and bar.visible, "PersistentTimelineBar appears when hidden")
	check_eq(
		surface.get_module_placement(Builtins.TIMELINE_ID),
		WorkspaceSurface.Placement.NONE,
		"Hidden timeline module placement remains NONE",
	)
	check_true(
		surface.is_module_parked(Builtins.TIMELINE_ID),
		"Hidden timeline module stays parked",
	)

	var restore_btn := bar.find_child("ShowTimelineButton", true, false) as Button
	check_true(restore_btn != null, "PersistentTimelineBar includes ShowTimelineButton")
	if restore_btn != null:
		restore_btn.pressed.emit()
	check_true(
		migration.is_panel_visible(Builtins.TIMELINE_ID),
		"Clicking ShowTimelineButton restores full Timeline",
	)
	check_true(not bar.visible, "PersistentTimelineBar hides once Timeline is visible again")

	harness._free_fixture(fixture)
	harness.free()


func test_single_frame_group_bracket_and_collapsed_folder_cards() -> void:
	var bracket := GROUP_BRACKET_SCENE.instantiate() as SingleFrameLayerGroupBracket
	check_true(bracket != null, "SingleFrameLayerGroupBracket instantiates cleanly")
	if bracket == null:
		return
	var project := Project.new()
	var group := GroupLayer.new(project, "FolderA")
	var child_layer := PixelLayer.new(project, "ChildA")
	child_layer.parent = group
	project.layers = [child_layer, group]
	group.index = 1
	child_layer.index = 0

	tree.root.add_child(bracket)
	bracket.setup(group)
	bracket.set_span(10.0, 140.0, 0)

	var selected_layers: Array[int] = []
	var toggled_layers: Array[int] = []
	var context_layers: Array[int] = []
	bracket.select_requested.connect(func(idx: int): selected_layers.append(idx))
	bracket.toggle_expand_requested.connect(func(idx: int): toggled_layers.append(idx))
	bracket.context_requested.connect(func(idx: int, _pos: Vector2): context_layers.append(idx))

	var expand_btn := bracket.find_child("FolderExpandButton", true, false) as Button
	check_true(expand_btn != null, "Bracket exposes clickable FolderExpandButton")
	if expand_btn != null:
		expand_btn.pressed.emit()
		check_eq(toggled_layers, [1], "Clicking FolderExpandButton emits toggle_expand_requested")

	var select_btn := bracket.find_child("FolderSelectButton", true, false) as Button
	check_true(select_btn != null, "Bracket exposes clickable FolderSelectButton")
	if select_btn != null:
		var click := InputEventMouseButton.new()
		click.button_index = MOUSE_BUTTON_LEFT
		click.pressed = true
		bracket._on_name_gui_input(click)
		click.pressed = false
		bracket._on_name_gui_input(click)
		check_eq(selected_layers, [1], "Tapping FolderSelectButton emits select_requested")

		var right_click := InputEventMouseButton.new()
		right_click.button_index = MOUSE_BUTTON_RIGHT
		right_click.pressed = true
		bracket._on_name_gui_input(right_click)
		check_eq(context_layers, [1], "Right-clicking FolderSelectButton emits context_requested")

		bracket._gesture_resolver.reset()
		var tap := InputEventScreenTouch.new()
		tap.index = 0
		tap.position = Vector2(8.0, 8.0)
		tap.pressed = true
		bracket._on_name_gui_input(tap)
		tap.pressed = false
		bracket._on_name_gui_input(tap)
		tap.pressed = true
		bracket._on_name_gui_input(tap)
		tap.pressed = false
		bracket._on_name_gui_input(tap)
		check_eq(
			context_layers,
			[1, 1],
			"Double-tapping FolderSelectButton emits context_requested without timer long-press",
		)

	bracket.queue_free()

	var strip := STRIP_SCENE.instantiate() as SingleFrameLayerStrip
	tree.root.add_child(strip)
	var prev_project: Project = Global.current_project
	Global.current_project = project
	strip.set_project(project)
	await tree.process_frame
	check_eq(strip._cards_by_layer.size(), 1, "Expanded group renders its child layer card")
	check_eq(strip._group_cards_by_layer.size(), 0, "Expanded non-empty group hides folder card")

	strip._on_group_toggle_expand_requested(1)
	await tree.process_frame
	check_true(not group.expanded, "Toggling group collapses GroupLayer.expanded")
	check_eq(strip._cards_by_layer.size(), 0, "Collapsed group hides descendant child cards")
	check_eq(strip._group_cards_by_layer.size(), 1, "Collapsed group renders a folder card")
	check_true(
		strip._is_valid_context_layer(1),
		"Collapsed group folder remains valid target for selection and context menu",
	)

	Global.current_project = prev_project
	strip.queue_free()
