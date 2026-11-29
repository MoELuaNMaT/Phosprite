extends "res://tests/test_base.gd"

const ProjectFactoryScript := preload("res://src/ProjectLibrary/ProjectFactory.gd")


func test_ipad_wide_layer_toolbar_keeps_frame_tags_aligned_across_scroll_split_and_zoom() -> void:
	var scene := tree.current_scene
	check_true(scene != null, "editor scene must be loaded")
	if scene == null:
		return

	var tl := Global.animation_timeline as AnimationTimeline
	check_true(tl != null, "AnimationTimeline must exist")
	if tl == null:
		return

	var prev_project_index := Global.current_project_index
	var prev_cel_size := tl.cel_size
	var prev_split := tl.layer_frame_h_split.split_offset
	var test_project := ProjectFactoryScript.create_blank_project(
		"tag_alignment_test", Vector2i(32, 32)
	)
	Global.projects.append(test_project)
	var added_index := Global.projects.size() - 1
	Global.current_project_index = added_index
	await tree.process_frame
	await tree.process_frame

	tl.set_timeline_mode(AnimationTimeline.TimelineMode.ANIMATION, false)
	for _i in 11:
		tl.add_frame()
	await tree.process_frame
	await tree.process_frame

	# Simulate the wide iPad LayerTools bar (wider than LayerHeaderContainer).
	var layer_tools := tl.find_child("LayerTools", true, false) as Control
	var prev_layer_tools_min := layer_tools.custom_minimum_size
	layer_tools.custom_minimum_size.x = 460.0

	var tags: Array[AnimationTag] = [AnimationTag.new("Range3To7", Color.ORANGE, 3, 7)]
	test_project.animation_tags = tags
	tl.tag_scroll_container.visible = true
	tl.frame_scroll_bar.value = 0.0
	await tree.process_frame
	await tree.process_frame
	tl.adjust_scroll_container()
	await tree.process_frame

	var fb3 := tl.frame_hbox.get_child(2) as Control
	var fb7 := tl.frame_hbox.get_child(6) as Control
	var tag_ui := tl.tag_container.get_child(0) as Control
	check_almost_eq(
		tag_ui.global_position.x,
		fb3.global_position.x + 1.0,
		1.0,
		"Tag(3..7) left edge aligns with Frame 3 despite wide iPad LayerTools bar",
	)
	check_almost_eq(
		tag_ui.global_position.x + tag_ui.size.x,
		fb7.global_position.x + fb7.size.x - 1.0,
		1.0,
		"Tag(3..7) right edge aligns with Frame 7 instead of drifting to Frame 10",
	)

	# Horizontal scroll alignment and left-divider clipping.
	tl.frame_scroll_bar.value = 96.0
	await tree.process_frame
	await tree.process_frame
	check_almost_eq(
		tag_ui.global_position.x,
		fb3.global_position.x + 1.0,
		1.0,
		"Tag(3..7) left edge tracks Frame 3 while horizontally scrolled",
	)
	var tag_clip := tl.tag_container.get_parent() as Control
	var header_clip := (tl.frame_hbox.get_parent() as Control).get_parent() as Control
	check_almost_eq(
		tag_clip.global_position.x,
		header_clip.global_position.x,
		1.0,
		"TagClip left boundary aligns with FrameScrollHeaderContainer divider",
	)

	# Splitter resize alignment.
	tl._on_layer_frame_h_split_dragged(-60)
	await tree.process_frame
	await tree.process_frame
	check_almost_eq(
		tag_ui.global_position.x,
		fb3.global_position.x + 1.0,
		1.0,
		"Tag(3..7) stays aligned with Frame 3 after Layer/Frame splitter drag",
	)

	# Cel size zoom alignment and Keyframe round-trip.
	tl.frame_scroll_bar.value = 0.0
	tl.cel_size = 54
	tl._on_keyframe_timeline_button_pressed()
	await tree.process_frame
	tl._on_keyframe_timeline_button_pressed()
	tl.tag_scroll_container.visible = true
	await tree.process_frame
	await tree.process_frame
	check_almost_eq(
		tag_ui.global_position.x,
		fb3.global_position.x + 1.0,
		1.0,
		"Tag(3..7) left edge stays aligned after cel_size change and Keyframe toggle round-trip",
	)
	check_almost_eq(
		tag_ui.global_position.x + tag_ui.size.x,
		fb7.global_position.x + fb7.size.x - 1.0,
		1.0,
		"Tag(3..7) right edge stays aligned after cel_size change and Keyframe toggle round-trip",
	)

	# Cleanup and restore shared editor state.
	layer_tools.custom_minimum_size = prev_layer_tools_min
	tl.cel_size = prev_cel_size
	tl._on_layer_frame_h_split_dragged(prev_split)
	Global.tabs.set_block_signals(true)
	if added_index < Global.tabs.tab_count:
		Global.tabs.remove_tab(added_index)
	test_project.remove()
	Global.tabs.set_block_signals(false)
	Global.current_project_index = clampi(prev_project_index, 0, Global.projects.size() - 1)
	if Global.current_project_index < Global.tabs.tab_count:
		Global.tabs.current_tab = Global.current_project_index
	await tree.process_frame
