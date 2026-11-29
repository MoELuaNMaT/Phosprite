extends "res://tests/test_base.gd"

const TAG_UI_SCENE := preload("res://src/UI/Timeline/AnimationTagUI.tscn")
const TAG_PROPERTIES_SCENE := preload("res://src/UI/Timeline/TagProperties.tscn")
const Stage4 := preload("res://src/UI/DesignSystem/PhospriteStage4Chrome.gd")
const PhospriteTokens := preload("res://src/UI/DesignSystem/PhospriteTokens.gd")


func test_animation_tag_range_line_uses_project_orange_accent() -> void:
	var mode := Stage4.active_mode()
	var tag_ui := TAG_UI_SCENE.instantiate() as Control
	var tag := AnimationTag.new("Walk", Color.WHITE, 1, 3)
	tag_ui.tag = tag
	tree.root.add_child(tag_ui)
	var line := tag_ui.get_node("Line2D") as Line2D
	if mode != PhospriteTokens.LEGACY:
		var expected := PhospriteTokens.color(mode, &"accent_primary")
		check_eq(
			line.default_color,
			expected,
			"timeline tag range line uses project orange accent instead of white",
		)
		check_almost_eq(line.width, 2.0, 0.01, "pixel mode tag range line uses 2px width")
	else:
		check_eq(line.default_color, Color.WHITE, "legacy mode keeps tag color")
	tag_ui.queue_free()


func test_tag_properties_does_not_auto_focus_name_input() -> void:
	var source := FileAccess.get_file_as_string("res://src/UI/Timeline/TagProperties.gd")
	check_true(
		source.find("name_line_edit.grab_focus()") == -1,
		"TagProperties no longer auto-focuses NameLineEdit on open",
	)
	var dialog := TAG_PROPERTIES_SCENE.instantiate() as ConfirmationDialog
	tree.root.add_child(dialog)
	dialog.show_dialog(Rect2i(), 0, false, PackedInt32Array([0]))
	var name_edit := dialog.get_node("GridContainer/NameLineEdit") as LineEdit
	check_true(
		not name_edit.has_focus(),
		"opening TagProperties does not automatically focus name input",
	)
	var mode := Stage4.active_mode()
	if mode != PhospriteTokens.LEGACY:
		var picker := dialog.get_node("GridContainer/ColorPickerButton") as ColorPickerButton
		check_eq(
			picker.color,
			PhospriteTokens.color(mode, &"accent_primary"),
			"new tag defaults to project orange accent color",
		)
	dialog.hide()
	dialog.queue_free()


func test_animation_tag_places_start_center_right_and_end_center_left_without_overlap() -> void:
	var tag_a := AnimationTag.new("Intro", Color.WHITE, 1, 3)
	var tag_b := AnimationTag.new("Loop", Color.WHITE, 3, 7)
	var single_tag := AnimationTag.new("Hit", Color.WHITE, 3, 3)
	var next_single_tag := AnimationTag.new("Recover", Color.WHITE, 4, 4)
	var cel_w: float = float(
		Global.animation_timeline.cel_size if is_instance_valid(Global.animation_timeline) else 36
	)
	var split := AnimationTag.center_split_offset(cel_w)

	var a_pos := tag_a.get_position().x
	var a_end := a_pos + float(tag_a.get_minimum_size())
	var b_pos := tag_b.get_position().x
	var b_end := b_pos + float(tag_b.get_minimum_size())

	var frame1_mid := cel_w * 0.5
	var frame3_mid := 2.0 * cel_w + cel_w * 0.5
	var frame7_mid := 6.0 * cel_w + cel_w * 0.5

	check_almost_eq(a_pos, frame1_mid + split, 0.5, "Tag A start sits right of Frame 1 center")
	check_almost_eq(a_end, frame3_mid - split, 0.5, "Tag A end sits left of Frame 3 center")
	check_almost_eq(b_pos, frame3_mid + split, 0.5, "Tag B start sits right of Frame 3 center")
	check_almost_eq(b_end, frame7_mid - split, 0.5, "Tag B end sits left of Frame 7 center")
	check_true(
		a_end < frame3_mid and frame3_mid < b_pos and (b_pos - a_end) >= 8.0,
		"Tags sharing Frame 3 (1..3 and 3..7) never cross or overlap on Frame 3",
	)
	check_true(
		single_tag.get_minimum_size() >= int(cel_w) - 8,
		"single-frame tag (from == to) spans almost the full frame cell width",
	)
	check_true(
		(
			single_tag.get_position().x + float(single_tag.get_minimum_size())
			< next_single_tag.get_position().x
		),
		"consecutive single-frame tags (3..3 and 4..4) keep a clean visual gap",
	)

	var tl_source := FileAccess.get_file_as_string("res://src/Classes/AnimationTag.gd")
	check_has(
		tl_source,
		"var unscrolled_frame_x := frame_hbox.global_position.x + scroll_x",
		"sync_tag_scroll_alignment computes unscrolled FrameHBox global X",
	)
	check_has(
		tl_source,
		"tag_container.position = Vector2(frame_hbox.global_position.x - expected_clip_global_x, 0.0)",
		"TagContainer anchors directly to FrameHBox global X inside TagClip",
	)
	var tscn := FileAccess.get_file_as_string("res://src/UI/Timeline/AnimationTimeline.tscn")
	check_has(
		tscn,
		'parent="TimelineContainer/MainBodyPanel/MainBodyVBoxContainer"',
		"TagScroll lives inside MainBodyVBoxContainer directly above the Frame header row",
	)
