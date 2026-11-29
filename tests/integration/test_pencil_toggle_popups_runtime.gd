extends "res://tests/test_base.gd"

const GLOBAL_OPTIONS_SCENE := preload("res://src/UI/GlobalToolOptions/GlobalToolOptions.tscn")


func test_pencil_inline_toggles_and_right_popups_runtime() -> void:
	var prev_pp := Tools.pixel_perfect
	var prev_al := Tools.alpha_locked
	var prev_dyn := Tools.dynamics_enabled
	var prev_dyn_alpha := Tools.dynamics_alpha
	var prev_stab := Tools.stabilizer_enabled
	var prev_root_size := tree.root.size

	tree.root.size = Vector2i(1200, 800)
	Tools.pixel_perfect = false
	Tools.alpha_locked = false
	Tools.dynamics_enabled = false
	Tools.dynamics_alpha = Tools.Dynamics.NONE
	Tools.stabilizer_enabled = false

	var host := Control.new()
	host.size = Vector2(1200.0, 800.0)
	var mount_parent: Node = Global.control if is_instance_valid(Global.control) else tree.root
	mount_parent.add_child(host)

	var spawned_global_options: PanelContainer = null
	var global_options := tree.get_first_node_in_group(&"GlobalDrawOptions")
	if not is_instance_valid(global_options):
		spawned_global_options = GLOBAL_OPTIONS_SCENE.instantiate() as PanelContainer
		spawned_global_options.add_to_group(&"GlobalDrawOptions")
		host.add_child(spawned_global_options)
		global_options = spawned_global_options

	var sidebar := VBoxContainer.new()
	sidebar.position = Vector2(42.0, 64.0)
	sidebar.size = Vector2(56.0, 640.0)
	sidebar.custom_minimum_size = Vector2(56.0, 640.0)
	host.add_child(sidebar)

	var definition: Tools.Tool = Tools.tools["Pencil"]
	var pencil := definition.instantiate_scene() as BaseTool
	pencil.name = "Pencil"
	var slot := Tools.Slot.new("Left tool")
	slot.button = MOUSE_BUTTON_LEFT
	slot.color = Color.BLACK
	pencil.tool_slot = slot
	pencil.prepare_stacked_option_layout()
	sidebar.add_child(pencil)
	await tree.process_frame
	await tree.process_frame

	# Ensure clean default off state even if user:// config had prior dither settings
	pencil._on_Dither_toggled(false)
	await tree.process_frame

	var dither := pencil.get_node("Dither") as CheckBox
	var dither_btn := pencil.get_node("DitherSettingsButton") as Button
	var dither_popup := pencil.get_node("DitherPopup") as PopupPanel
	var pressure := pencil.get_node("Pressure") as CheckBox
	var pressure_btn := pencil.get_node("PressureSettings") as Button
	var perfect := pencil.get_node("PixelPerfect") as CheckBox
	var transparent := pencil.get_node("TransparentOnly") as CheckBox
	var dynamics_panel := global_options.get_node("DynamicsPanel") as PopupPanel
	dynamics_panel.hide()

	# 1. All 4 checkboxes are same-row left-aligned with full-row hit target and no stacked label
	for cb_name in ["Dither", "Pressure", "PixelPerfect", "TransparentOnly"]:
		var cb := pencil.get_node(cb_name) as CheckBox
		check_true(
			pencil.get_node_or_null(cb_name + "OptionLabel") == null,
			"%s must keep text on the same row instead of inserting a stacked OptionLabel" % cb_name
		)
		check_eq(
			cb.alignment,
			HORIZONTAL_ALIGNMENT_LEFT,
			"%s checkbox and text must align from the left on one row" % cb_name
		)
		check_eq(
			cb.icon_alignment,
			HORIZONTAL_ALIGNMENT_LEFT,
			"%s checkbox square must sit on the left of the option text" % cb_name
		)
		check_true(not cb.text.is_empty(), "%s must retain inline option text" % cb_name)
		check_true(
			cb.size.x >= BaseTool.SIDEBAR_CONTROL_WIDTH and cb.size.y >= 32.0,
			"%s row must provide a generous full-row hit box (got %s)" % [cb_name, str(cb.size)]
		)
		check_true(not cb.button_pressed, "%s must default to off" % cb_name)
		check_eq(
			cb.focus_mode,
			Control.FOCUS_NONE,
			"%s must not retain persistent focus after touch on iPad" % cb_name
		)
		for st in [&"normal", &"hover", &"pressed", &"hover_pressed", &"disabled", &"focus"]:
			check_true(
				cb.get_theme_stylebox(st) is StyleBoxEmpty,
				"%s %s stylebox must stay transparent without dark selected fill" % [cb_name, st]
			)
		for col in [
			&"font_color",
			&"font_hover_color",
			&"font_pressed_color",
			&"font_hover_pressed_color",
			&"font_focus_color",
		]:
			check_true(
				not cb.get_theme_color(col).is_equal_approx(Color.WHITE),
				"%s %s must never flip to unreadable white on Warm Paper" % [cb_name, col]
			)

	check_true(not dither_btn.visible, "Dither Settings button must be hidden when Dither is off")
	check_true(
		not pressure_btn.visible, "Pressure Settings button must be hidden when Pressure is off"
	)
	check_true(
		pencil.get_combined_minimum_size().x <= 56.0,
		"Pencil narrow sidebar minimum width must stay <= 56px"
	)

	# 2. Tapping Dither ON shows DitherSettingsButton directly below; clicking opens right-side popup
	dither.button_pressed = true
	await tree.process_frame
	check_true(dither_btn.visible, "Enabling Dither must reveal its Settings button below")
	check_true(
		dither_btn.global_position.y >= dither.global_position.y + dither.size.y - 2.0,
		"Dither Settings button must appear on the row below Dither"
	)

	dither_btn.button_down.emit()
	dither_btn.button_up.emit()
	dither_btn.pressed.emit()
	await tree.process_frame
	check_true(dither_popup.visible, "Clicking Dither Settings must open DitherPopup")
	check_true(
		float(dither_popup.position.x) >= dither_btn.get_global_rect().end.x,
		"DitherPopup must open to the right of the Settings button"
	)

	# Modify settings inside DitherPopup
	var pattern_opt := dither_popup.get_node("DitherSettings/PatternRow/Pattern") as OptionButton
	check_eq(dither_btn.focus_mode, Control.FOCUS_NONE, "DitherSettingsButton has no sticky focus")
	check_eq(pressure_btn.focus_mode, Control.FOCUS_NONE, "PressureSettings has no sticky focus")
	check_eq(pattern_opt.focus_mode, Control.FOCUS_NONE, "Dither Pattern OptionButton has no focus")
	var stabilizer_btn := dynamics_panel.find_child("EnableStabilizer", true, false) as BaseButton
	if stabilizer_btn != null:
		check_eq(
			stabilizer_btn.focus_mode,
			Control.FOCUS_NONE,
			"DynamicsPanel EnableStabilizer has no sticky focus"
		)
	var coverage_slider := dither_popup.get_node("DitherSettings/Coverage") as ValueSlider
	pattern_opt.select(2)
	pattern_opt.item_selected.emit(2)
	coverage_slider.value = 75.0
	check_eq(pencil._dither_size, 8, "Selecting 8x8 pattern in popup updates Pencil dither size")
	check_eq(pencil._dither_coverage, 75, "Changing coverage slider in popup updates Pencil")

	# Clicking DitherSettingsButton a second time closes DitherPopup without re-opening!
	dither_btn.button_down.emit()
	dither_btn.button_up.emit()
	dither_btn.pressed.emit()
	await tree.process_frame
	check_true(not dither_popup.visible, "Clicking Dither Settings again must close DitherPopup")

	# Re-open DitherPopup, then turn Dither OFF -> hides button AND closes popup
	dither_btn.pressed.emit()
	await tree.process_frame
	check_true(dither_popup.visible, "DitherPopup re-opens cleanly on subsequent click")
	dither.button_pressed = false
	await tree.process_frame
	check_true(not dither_btn.visible, "Turning Dither off hides DitherSettingsButton")
	check_true(not dither_popup.visible, "Turning Dither off closes open DitherPopup")

	# 3. Pressure toggle gates dynamics & reveals PressureSettings button + right-side DynamicsPanel
	Tools.dynamics_alpha = Tools.Dynamics.PRESSURE
	Tools.pen_pressure = 0.25
	check_true(
		is_equal_approx(Tools.get_alpha_dynamic(1.0), 1.0),
		"When Pressure switch is off, dynamics must not alter stroke alpha"
	)
	pressure.button_pressed = true
	await tree.process_frame
	check_true(Tools.dynamics_enabled, "Toggling Pressure switch enables Tools.dynamics_enabled")
	check_true(pressure_btn.visible, "Enabling Pressure reveals PressureSettings button below")
	check_true(
		Tools.get_alpha_dynamic(1.0) < 1.0,
		"When Pressure switch is on, configured pressure dynamics take effect"
	)

	pressure_btn.button_down.emit()
	pressure_btn.button_up.emit()
	pressure_btn.pressed.emit()
	await tree.process_frame
	check_true(dynamics_panel.visible, "Clicking Pressure Settings opens DynamicsPanel")
	check_true(
		float(dynamics_panel.position.x) >= pressure_btn.get_global_rect().end.x,
		"DynamicsPanel must open to the right of PressureSettings"
	)

	# Clicking PressureSettings a second time closes DynamicsPanel cleanly
	pressure_btn.button_down.emit()
	pressure_btn.button_up.emit()
	pressure_btn.pressed.emit()
	await tree.process_frame
	check_true(
		not dynamics_panel.visible, "Clicking Pressure Settings again must close DynamicsPanel"
	)

	# Re-open DynamicsPanel, then turn Pressure OFF -> hides button AND closes DynamicsPanel
	pressure_btn.pressed.emit()
	await tree.process_frame
	check_true(dynamics_panel.visible, "DynamicsPanel re-opens cleanly")
	pressure.button_pressed = false
	await tree.process_frame
	check_true(not Tools.dynamics_enabled, "Turning Pressure off disables Tools.dynamics_enabled")
	check_true(not pressure_btn.visible, "Turning Pressure off hides PressureSettings button")
	check_true(not dynamics_panel.visible, "Turning Pressure off closes DynamicsPanel")

	# 4. PixelPerfect & TransparentOnly toggle cleanly with NO extra settings buttons
	perfect.button_pressed = true
	transparent.button_pressed = true
	await tree.process_frame
	check_true(Tools.pixel_perfect, "PixelPerfect row toggles Tools.pixel_perfect")
	check_true(Tools.alpha_locked, "TransparentOnly row toggles Tools.alpha_locked")
	check_true(
		(
			pencil.get_node_or_null("PixelPerfectSettings") == null
			and pencil.get_node_or_null("TransparentOnlySettings") == null
		),
		"Options without sub-settings must not show any settings button"
	)

	# 5. UI 4 right-dock edge safety: when sidebar sits at right screen edge, popup stays uncovered
	sidebar.position = Vector2(1102.0, 64.0)
	dither.button_pressed = true
	await tree.process_frame
	var right_edge_rect := BaseTool.compute_option_popup_rect(dither_popup, dither_btn)
	check_true(
		right_edge_rect.end.x <= int(sidebar.position.x),
		"Right-edge docked sidebar flips popup left without covering Settings button"
	)
	dither.button_pressed = false
	await tree.process_frame

	# 6. UI 3 compact layout expands inline checkbox rows across full floating panel width
	sidebar.position = Vector2(130.0, 64.0)
	sidebar.size = Vector2(220.0, 640.0)
	sidebar.custom_minimum_size = Vector2(220.0, 640.0)
	pencil.set_compact_option_layout(true)
	await tree.process_frame
	check_true(
		dither.size.x >= 180.0 and perfect.size.x >= 180.0,
		"In UI 3 floating panel, inline checkbox rows span the full row width for easy tapping"
	)
	pencil.set_compact_option_layout(false)

	host.queue_free()
	await tree.process_frame

	tree.root.size = prev_root_size
	Tools.pixel_perfect = prev_pp
	Tools.alpha_locked = prev_al
	Tools.dynamics_enabled = prev_dyn
	Tools.dynamics_alpha = prev_dyn_alpha
	Tools.stabilizer_enabled = prev_stab
