extends "res://tests/test_base.gd"

const TOP_MENU_SCRIPT := preload("res://src/UI/TopMenuContainer/TopMenuContainer.gd")
const TIMELINE_FX_BTN_SCRIPT := preload("res://src/UI/Timeline/TimelineEffectsButton.gd")


func test_ipad_topbar_drops_fx_icon_and_timeline_fx_button_opens_clamped_effects_popup() -> void:
	var top := TOP_MENU_SCRIPT.new()
	var row := HBoxContainer.new()
	var home := Button.new()
	var settings := MenuButton.new()
	var bar := MenuBar.new()
	var effects := PopupMenu.new()
	effects.name = &"Effects"
	effects.add_item("Re-apply last effect", 0)
	effects.add_separator()
	effects.add_check_item("Auto Outline", TOP_MENU_SCRIPT.EFFECTS_AUTO_OUTLINE_ID)
	bar.add_child(effects)
	row.add_child(home)
	row.add_child(settings)
	row.add_child(bar)
	top.set("return_home_button", home)
	top.set("settings_button", settings)
	top.set("menu_bar", bar)
	top.set("effects_menu", effects)
	row.size = Vector2(200, 32)
	tree.root.add_child(row)

	top._set_ipad_topbar_icons(true)
	check_true(
		row.get_node_or_null("EffectsIconButton") == null,
		"Effects button was moved out of the iPad topbar onto the timeline",
	)
	bar.visible = false
	await tree.process_frame
	await tree.process_frame
	var gap := settings.position.x - home.position.x - home.size.x
	check_almost_eq(gap, 4.0, 0.1, "topbar spacing matches the 4 px spec")
	check_almost_eq(home.size.x, settings.size.x, 0.1, "Projects and Settings widths match")

	var prev_top := Global.top_menu_container
	Global.top_menu_container = top
	var timeline_fx := TIMELINE_FX_BTN_SCRIPT.new()
	timeline_fx.size = Vector2(44, 44)
	var vp_size := tree.root.get_visible_rect().size
	timeline_fx.position = Vector2(260.0, maxf(120.0, vp_size.y - 52.0))
	tree.root.add_child(timeline_fx)
	await tree.process_frame

	timeline_fx.pressed.emit()
	await tree.process_frame
	check_true(effects.visible, "timeline Effects button opens the original Effects PopupMenu")
	check_true(
		effects.position.y <= int(timeline_fx.global_position.y),
		"Effects popup flips above the bottom timeline button within safe bounds",
	)
	effects.hide()
	Global.top_menu_container = prev_top
	top._set_ipad_topbar_icons(false)
	timeline_fx.queue_free()
	row.queue_free()
	top.free()


func test_live_keyframe_timeline_button_toggle_keeps_visible_icon() -> void:
	var timeline := Global.animation_timeline
	check_true(timeline != null, "live AnimationTimeline exists")
	if timeline == null:
		return
	var kf_btn: Button = timeline.keyframe_timeline_button
	var kf_tr := kf_btn.get_child(0) as TextureRect
	check_true(
		kf_tr != null and kf_tr.texture != null, "initial KeyframeTimelineButton icon exists"
	)

	timeline._on_keyframe_timeline_button_pressed()
	await tree.process_frame
	check_true(timeline.keyframe_timeline.visible, "KeyframeTimeline opens on first press")
	check_true(
		kf_tr.texture != null and kf_tr.texture.get_image() != null,
		"KeyframeTimelineButton retains a valid icon texture in keyframe view",
	)

	timeline._on_keyframe_timeline_button_pressed()
	await tree.process_frame
	check_true(not timeline.keyframe_timeline.visible, "KeyframeTimeline closes on second press")
	check_true(
		kf_tr.texture != null and kf_tr.texture.get_image() != null,
		"KeyframeTimelineButton retains a valid icon texture when returning to frame view",
	)
