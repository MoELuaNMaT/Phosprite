extends "res://tests/test_base.gd"

const ProjectFactoryScript := preload("res://src/ProjectLibrary/ProjectFactory.gd")


func test_ipad_wide_layer_toolbar_keeps_frame_tags_aligned_and_non_overlapping() -> void:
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

	var tags: Array[AnimationTag] = [
		AnimationTag.new("Range1To3", Color.ORANGE, 1, 3),
		AnimationTag.new("Range3To7", Color.ORANGE, 3, 7),
	]
	test_project.animation_tags = tags
	tl.tag_scroll_container.visible = true
	tl.frame_scroll_bar.value = 0.0
	await tree.process_frame
	await tree.process_frame
	tl.adjust_scroll_container()
	await tree.process_frame

	var fb3 := tl.frame_hbox.get_child(2) as Control
	var fb7 := tl.frame_hbox.get_child(6) as Control
	var tag_1_to_3 := tl.tag_container.get_child(0) as Control
	var tag_3_to_7 := tl.tag_container.get_child(1) as Control
	var split_3 := AnimationTag.center_split_offset(fb3.size.x)
	var split_7 := AnimationTag.center_split_offset(fb7.size.x)
	var fb3_mid_global := fb3.global_position.x + fb3.size.x * 0.5
	var fb7_mid_global := fb7.global_position.x + fb7.size.x * 0.5

	check_almost_eq(
		tag_1_to_3.global_position.x + tag_1_to_3.size.x,
		fb3_mid_global - split_3,
		1.0,
		"Tag(1..3) right end sits left of Frame 3 center",
	)
	check_almost_eq(
		tag_3_to_7.global_position.x,
		fb3_mid_global + split_3,
		1.0,
		"Tag(3..7) left start sits right of Frame 3 center",
	)
	check_true(
		tag_1_to_3.global_position.x + tag_1_to_3.size.x + 6.0 < tag_3_to_7.global_position.x,
		"Tag(1..3) end and Tag(3..7) start do not overlap on shared Frame 3",
	)
	check_almost_eq(
		tag_3_to_7.global_position.x + tag_3_to_7.size.x,
		fb7_mid_global - split_7,
		1.0,
		"Tag(3..7) right end sits left of Frame 7 center",
	)

	# Horizontal scroll alignment and left-divider clipping.
	tl.frame_scroll_bar.value = 96.0
	await tree.process_frame
	await tree.process_frame
	fb3_mid_global = fb3.global_position.x + fb3.size.x * 0.5
	check_almost_eq(
		tag_3_to_7.global_position.x,
		fb3_mid_global + split_3,
		1.0,
		"Tag(3..7) left start tracks Frame 3 center-right while horizontally scrolled",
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
	fb3_mid_global = fb3.global_position.x + fb3.size.x * 0.5
	check_almost_eq(
		tag_3_to_7.global_position.x,
		fb3_mid_global + split_3,
		1.0,
		"Tag(3..7) stays aligned with Frame 3 center-right after splitter drag",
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
	split_3 = AnimationTag.center_split_offset(fb3.size.x)
	split_7 = AnimationTag.center_split_offset(fb7.size.x)
	fb3_mid_global = fb3.global_position.x + fb3.size.x * 0.5
	fb7_mid_global = fb7.global_position.x + fb7.size.x * 0.5
	check_almost_eq(
		tag_3_to_7.global_position.x,
		fb3_mid_global + split_3,
		1.0,
		"Tag(3..7) start stays aligned after cel_size change and Keyframe toggle round-trip",
	)
	check_almost_eq(
		tag_3_to_7.global_position.x + tag_3_to_7.size.x,
		fb7_mid_global - split_7,
		1.0,
		"Tag(3..7) end stays aligned after cel_size change and Keyframe toggle round-trip",
	)

	# Single-frame (1-cell) tag label visibility: must never collapse/fold when space exists,
	# must shift away from TagClip's left edge on Frame 1, and must avoid overlapping neighbors.
	tl.cel_size = 36
	var single_tags: Array[AnimationTag] = [
		AnimationTag.new("待机", Color.ORANGE, 1, 1),
		AnimationTag.new("攻击前摇事件", Color.ORANGE, 2, 2),
		AnimationTag.new("HitReaction", Color.ORANGE, 6, 6),
	]
	test_project.animation_tags = single_tags
	tl.tag_scroll_container.visible = true
	await tree.process_frame
	await tree.process_frame
	tl.adjust_scroll_container()
	await tree.process_frame

	var single_ui_1 := tl.tag_container.get_child(0) as Control
	var single_ui_2 := tl.tag_container.get_child(1) as Control
	var single_ui_6 := tl.tag_container.get_child(2) as Control
	var btn_1 := single_ui_1.get_node("Button") as Button
	var btn_2 := single_ui_2.get_node("Button") as Button
	var btn_6 := single_ui_6.get_node("Button") as Button
	var font_2 := btn_2.get_theme_font(&"font")
	var fsize_2 := btn_2.get_theme_font_size(&"font_size")
	var expected_w_2 := font_2.get_string_size(btn_2.text, HORIZONTAL_ALIGNMENT_LEFT, -1, fsize_2).x
	var expected_w_6 := font_2.get_string_size(btn_6.text, HORIZONTAL_ALIGNMENT_LEFT, -1, fsize_2).x

	check_true(not btn_1.clip_text, "1-cell CJK tag '待机' on Frame 1 is not clipped/folded")
	check_true(
		not btn_2.clip_text and btn_2.size.x >= expected_w_2,
		"1-cell tag '攻击前摇事件' on Frame 2 expands into open right lane without folding",
	)
	check_true(
		not btn_6.clip_text and btn_6.size.x >= expected_w_6,
		"isolated 1-cell tag 'HitReaction' on Frame 6 renders full label width without folding",
	)
	check_true(
		btn_1.global_position.x >= tag_clip.global_position.x,
		"Frame 1 single-cell tag label stays inside TagClip left boundary",
	)
	check_true(
		btn_1.global_position.x + btn_1.size.x <= btn_2.global_position.x + 0.5,
		"adjacent 1-cell tag labels (Frame 1 and Frame 2) never overlap each other",
	)

	# Long name on Frame 1 (1..1) with no right neighbor shifts right instead of clipping left.
	var frame1_long_tags: Array[AnimationTag] = [
		AnimationTag.new("Animation 1", Color.ORANGE, 1, 1),
	]
	test_project.animation_tags = frame1_long_tags
	await tree.process_frame
	await tree.process_frame
	tl.adjust_scroll_container()
	await tree.process_frame
	var long_ui_1 := tl.tag_container.get_child(0) as Control
	var long_btn_1 := long_ui_1.get_node("Button") as Button
	var expected_long_w := (
		font_2.get_string_size(long_btn_1.text, HORIZONTAL_ALIGNMENT_LEFT, -1, fsize_2).x
	)
	check_true(
		not long_btn_1.clip_text and long_btn_1.size.x >= expected_long_w,
		"long 1-cell tag 'Animation 1' on Frame 1 is never folded",
	)
	check_true(
		long_btn_1.global_position.x >= tag_clip.global_position.x,
		"long 1-cell tag 'Animation 1' on Frame 1 shifts right rather than clipping against divider",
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
