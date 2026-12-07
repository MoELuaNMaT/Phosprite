@tool
class_name ValueSlider
extends TextureProgressBar
## Custom node that combines the behavior of a Slider and a SpinBox.
## Initial version made by MrTriPie, has been modified by Overloaded.

## Emitted when the grabber starts being dragged.
## This is emitted before the corresponding [signal Range.value_changed] signal.
signal drag_started
## Emitted when the grabber stops being dragged.
## If value_has_changed is true, [member Range.value] is different from the value
## when the dragging was started.
signal drag_ended(value_has_changed: bool)

enum { NORMAL, HELD, SLIDING, TYPING }

const VALUE_ARROW_ICON := preload("uid://ct8wn8m6x4m54")
const VALUE_ARROW_HOVER_ICON := preload("uid://bq8h66v4ie8xl")
const VALUE_ARROW_PRESS_ICON := preload("uid://hhxenhteahv6")
const VALUE_SLIDER_ICON := preload("uid://c7u0yofrpm50a")
const Stage4 := preload("res://src/UI/DesignSystem/PhospriteStage4Chrome.gd")
const TOOL_VERTICAL_ARROW_INSET := 3.0
const TOOL_VERTICAL_ARROW_HALF_WIDTH := 2.5
const TOOL_VERTICAL_VALUE_INSET := 7.0

@export var editable := true:
	set(v):
		editable = v
		var line_edit_color := get_theme_color("font_color", "LineEdit")
		var line_edit_disabled_col := get_theme_color("font_uneditable_color", "LineEdit")
		if editable:
			_line_edit.add_theme_color_override("font_uneditable_color", line_edit_color)
		else:
			_line_edit.add_theme_color_override("font_uneditable_color", line_edit_disabled_col)
@export var prefix: String:
	set(v):
		prefix = v
		_reset_display()
@export var suffix: String:
	set(v):
		suffix = v
		_reset_display()
## Size of additional snapping (applied in addition to Range's step).
## This should always be larger than step.
@export var snap_step := 1.0
## If snap_by_default is true, snapping is enabled when Control is NOT held (used for sliding in
## larger steps by default, and smaller steps when holding Control).
## If false, snapping is enabled when Control IS held (used for sliding in smaller steps by
## default, and larger steps when holding Control).
@export var snap_by_default := false
## If show_progress is true it will show the colored progress bar, good for values with a specific
## range. False will hide it, which is good for values that can be any number.
@export var show_progress := true
## If false, clicking never enters text editing; horizontal dragging remains available.
@export var allow_text_input := true
## When true and allow_text_input is false, tapping opens a floating numeric keypad/stepper popup.
@export var tap_value_popup_enabled := false
## Draws the read-only value as "< value >" to advertise horizontal drag adjustment.
@export var show_drag_arrows := false
## The tool-option-only layout: transparent, vertical arrows and vertical dragging.
## Other ValueSlider uses keep their existing horizontal behavior.
@export var tool_vertical_drag := false
## Multiplier applied to pointer drag distance. Values below 1.0 make drag adjustment slower.
@export_range(0.05, 2.0, 0.05) var drag_sensitivity := 1.0
@export var show_arrows := true:
	set(v):
		show_arrows = v
		if not _line_edit:
			return
		_value_up_button.visible = v
		_value_down_button.visible = v
@export var echo_arrow_time := 0.075
@export var allow_global_input_events := false:
	set(v):
		allow_global_input_events = v
		set_process_unhandled_input(allow_global_input_events)
@export var global_increment_action := ""  ## Global shortcut to increment
@export var global_decrement_action := ""  ## Global shortcut to decrement

var text_server := TextServerManager.get_primary_interface()
var state := NORMAL
var arrow_is_held := 0  ## Used for arrow button echo behavior. Is 1 for ValueUp, -1 for ValueDown.

var _start_value := value
var _line_edit := LineEdit.new()
var _value_up_button := TextureButton.new()
var _value_down_button := TextureButton.new()
var _timer := Timer.new()
var _value_popup_layer: CanvasLayer
var _value_popup: PanelContainer
var _value_popup_input: LineEdit
var _value_popup_start_value := 0.0


func _init() -> void:
	nine_patch_stretch = true
	stretch_margin_left = 3
	stretch_margin_top = 3
	stretch_margin_right = 3
	stretch_margin_bottom = 3
	theme_type_variation = "ValueSlider"
	if is_layout_rtl():
		fill_mode = FILL_RIGHT_TO_LEFT
	else:
		fill_mode = FILL_LEFT_TO_RIGHT


func _ready() -> void:
	value_changed.connect(_on_value_changed)
	set_process_unhandled_input(allow_global_input_events)
	_reset_display(true)
	if not Engine.is_editor_hint():  # Pixelorama specific code
		_value_up_button.modulate = Global.modulate_icon_color
		_value_down_button.modulate = Global.modulate_icon_color
	_setup_nodes()
	Themes.theme_switched.connect(_refresh_stage4_visuals)
	Global.pixel_ui_unit_changed.connect(_refresh_stage4_visuals)


func _refresh_stage4_visuals() -> void:
	if tool_vertical_drag:
		queue_redraw()


func _notification(what: int) -> void:
	if what == NOTIFICATION_THEME_CHANGED:
		_reset_display(true)
		queue_redraw()
	elif what == NOTIFICATION_RESIZED:
		if tool_vertical_drag:
			queue_redraw()
	elif what == NOTIFICATION_TRANSLATION_CHANGED:
		_reset_display(false)
		if is_layout_rtl():
			fill_mode = FILL_RIGHT_TO_LEFT
		else:
			fill_mode = FILL_LEFT_TO_RIGHT
	elif what == NOTIFICATION_VISIBILITY_CHANGED and not is_visible_in_tree():
		_close_value_input_popup(false)


func _exit_tree() -> void:
	_close_value_input_popup(false)


## Use this only for numeric controls inside a tool's options panel. It
## changes presentation and drag direction, not the Range min/max/step or signals.
func configure_tool_vertical_drag() -> void:
	tool_vertical_drag = true
	show_drag_arrows = false
	show_arrows = false
	show_progress = false
	allow_text_input = false
	tap_value_popup_enabled = true
	_line_edit.offset_top = TOOL_VERTICAL_VALUE_INSET
	_line_edit.offset_bottom = -TOOL_VERTICAL_VALUE_INSET
	_line_edit.add_theme_font_size_override(&"font_size", 11)
	_reset_display(true)
	queue_redraw()


func _draw() -> void:
	if not tool_vertical_drag:
		return
	var mode := Stage4.active_mode() if not Engine.is_editor_hint() else PhospriteTokens.LEGACY
	if mode != PhospriteTokens.LEGACY:
		Stage4.draw_scrubby_pill(
			self, Rect2(Vector2(3.0, 0.0), Vector2(maxf(size.x - 6.0, 1.0), size.y)), mode
		)
	var center_x := size.x * 0.5
	var upper_y := TOOL_VERTICAL_ARROW_INSET + TOOL_VERTICAL_ARROW_HALF_WIDTH
	var lower_y := size.y - upper_y
	var ink := (
		PhospriteTokens.color(mode, &"text_muted")
		if mode != PhospriteTokens.LEGACY
		else get_theme_color(&"font_color", &"LineEdit")
	)
	var stroke := 1.5
	var antialias := mode == PhospriteTokens.LEGACY
	draw_line(
		Vector2(center_x - TOOL_VERTICAL_ARROW_HALF_WIDTH, upper_y),
		Vector2(center_x, TOOL_VERTICAL_ARROW_INSET),
		ink,
		stroke,
		antialias
	)
	draw_line(
		Vector2(center_x, TOOL_VERTICAL_ARROW_INSET),
		Vector2(center_x + TOOL_VERTICAL_ARROW_HALF_WIDTH, upper_y),
		ink,
		stroke,
		antialias
	)
	draw_line(
		Vector2(center_x - TOOL_VERTICAL_ARROW_HALF_WIDTH, lower_y),
		Vector2(center_x, size.y - TOOL_VERTICAL_ARROW_INSET),
		ink,
		stroke,
		antialias
	)
	draw_line(
		Vector2(center_x, size.y - TOOL_VERTICAL_ARROW_INSET),
		Vector2(center_x + TOOL_VERTICAL_ARROW_HALF_WIDTH, lower_y),
		ink,
		stroke,
		antialias
	)


func _unhandled_input(event: InputEvent) -> void:
	if not editable or not is_visible_in_tree():
		return
	if (
		not global_increment_action.is_empty()
		and event.is_action_pressed(global_increment_action, true)
	):
		if snap_by_default:
			value += step if event.ctrl_pressed else snap_step
		else:
			value += snap_step if event.ctrl_pressed else step
	elif (
		not global_decrement_action.is_empty()
		and event.is_action_pressed(global_decrement_action, true)
	):
		if snap_by_default:
			value -= step if event.ctrl_pressed else snap_step
		else:
			value -= snap_step if event.ctrl_pressed else step


func _gui_input(event: InputEvent) -> void:
	if not editable:
		return
	if state == NORMAL:
		if event is InputEventMouseButton and event.pressed:
			if event.button_index == MOUSE_BUTTON_LEFT:
				state = HELD
				set_meta("mouse_start_position", event.position)
				if tool_vertical_drag:
					accept_event()
			elif event.button_index == MOUSE_BUTTON_WHEEL_UP:
				drag_started.emit()
				_start_value = value
				if snap_by_default:
					value += step if event.ctrl_pressed else snap_step
				else:
					value += snap_step if event.ctrl_pressed else step
				drag_ended.emit(not is_equal_approx(_start_value, value))
				get_viewport().set_input_as_handled()
			elif event.button_index == MOUSE_BUTTON_WHEEL_DOWN:
				drag_started.emit()
				_start_value = value
				if snap_by_default:
					value -= step if event.ctrl_pressed else snap_step
				else:
					value -= snap_step if event.ctrl_pressed else step
				drag_ended.emit(not is_equal_approx(_start_value, value))
				get_viewport().set_input_as_handled()
	elif state == HELD:
		if event.is_action_released("left_mouse"):
			if allow_text_input:
				_line_edit.grab_focus()
			elif tap_value_popup_enabled:
				state = NORMAL
				remove_meta("mouse_start_position")
				_open_value_input_popup()
			else:
				state = NORMAL
				remove_meta("mouse_start_position")
			if tool_vertical_drag:
				accept_event()
		elif event is InputEventMouseMotion:
			var start_position: Vector2 = get_meta("mouse_start_position")
			if start_position.distance_to(event.position) > 2.0:
				state = SLIDING
				drag_started.emit()
				set_meta("shift_pressed", event.shift_pressed)
				set_meta("start_ratio", ratio)
				_start_value = value
			if tool_vertical_drag:
				accept_event()
	elif state == SLIDING:
		if event.is_action_released("left_mouse"):
			state = NORMAL
			drag_ended.emit(not is_equal_approx(_start_value, value))
			remove_meta("mouse_start_position")
			remove_meta("start_ratio")
			remove_meta("shift_pressed")
		if event is InputEventMouseMotion:
			# When pressing/releasing Shift, reset starting values to prevent slider jumping around
			if get_meta("shift_pressed") != event.shift_pressed:
				set_meta("mouse_start_position", event.position)
				set_meta("start_ratio", ratio)
				_start_value = value
				set_meta("shift_pressed", event.shift_pressed)
			var start_position: Vector2 = get_meta("mouse_start_position")
			var axis_delta := 0.0
			if tool_vertical_drag:
				axis_delta = start_position.y - event.position.y
			elif is_layout_rtl():
				axis_delta = start_position.x - event.position.x
			else:
				axis_delta = event.position.x - start_position.x
			# Slow down to allow for more precision.
			if event.shift_pressed:
				axis_delta *= 0.1
			var drag_delta := axis_delta * drag_sensitivity
			if show_progress:
				# Keep accumulating drag distance even after the visible ratio reaches its bounds.
				var start_ratio: float = get_meta("start_ratio")
				var axis_length := size.y if tool_vertical_drag else size.x
				var new_ratio := start_ratio + drag_delta / maxf(axis_length, 1.0)
				value = _start_value + (max_value - min_value) * (new_ratio - start_ratio)
			else:
				value = _start_value + drag_delta * step
			# Snap when snap_by_default is true, do the opposite when Control is pressed
			if snap_by_default:
				if not event.ctrl_pressed:
					value = roundf(value / snap_step) * snap_step
			else:
				if event.ctrl_pressed:
					value = roundf(value / snap_step) * snap_step
			get_viewport().set_input_as_handled()


func _setup_nodes() -> void:  ## Only called once on _ready()
	focus_mode = Control.FOCUS_NONE
	_line_edit.alignment = HORIZONTAL_ALIGNMENT_CENTER
	_line_edit.anchor_right = 1
	_line_edit.anchor_bottom = 1
	_line_edit.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_line_edit.focus_mode = Control.FOCUS_ALL if allow_text_input else Control.FOCUS_NONE
	_line_edit.add_theme_stylebox_override("read_only", StyleBoxEmpty.new())
	_line_edit.add_theme_stylebox_override("normal", StyleBoxEmpty.new())
	_line_edit.text_submitted.connect(_on_line_edit_text_entered)
	_line_edit.focus_entered.connect(_on_line_edit_focus_entered)
	_line_edit.focus_exited.connect(_confirm_text)
	_line_edit.gui_input.connect(_on_line_edit_gui_input)
	add_child(_line_edit)

	var value_up_texture_size := Vector2.ONE
	if is_instance_valid(_value_up_button.texture_normal):
		value_up_texture_size = _value_up_button.texture_normal.get_size()
	_value_up_button.scale.y = -1
	_value_up_button.anchor_left = 1
	_value_up_button.anchor_right = 1
	_value_up_button.offset_left = -value_up_texture_size.x - 3
	_value_up_button.offset_top = value_up_texture_size.y
	_value_up_button.offset_right = -3
	_value_up_button.offset_bottom = value_up_texture_size.y * 2
	_value_up_button.focus_mode = Control.FOCUS_NONE
	_value_up_button.add_to_group("UIButtons")
	_value_up_button.button_down.connect(_on_value_button_down.bind(1))
	_value_up_button.button_up.connect(_on_value_button_up)
	add_child(_value_up_button)

	var value_down_texture_size := Vector2.ONE
	if is_instance_valid(_value_down_button.texture_normal):
		value_down_texture_size = _value_down_button.texture_normal.get_size()
	_value_down_button.anchor_left = 1
	_value_down_button.anchor_top = 1
	_value_down_button.anchor_right = 1
	_value_down_button.anchor_bottom = 1
	_value_down_button.offset_left = -value_down_texture_size.x - 3
	_value_down_button.offset_top = -value_up_texture_size.y
	_value_down_button.offset_right = -3
	_value_down_button.offset_bottom = 0
	_value_down_button.focus_mode = Control.FOCUS_NONE
	_value_down_button.add_to_group("UIButtons")
	_value_down_button.button_down.connect(_on_value_button_down.bind(-1))
	_value_down_button.button_up.connect(_on_value_button_up)
	add_child(_value_down_button)

	_timer.timeout.connect(_on_timer_timeout)
	add_child(_timer)


func _on_value_changed(_value: float) -> void:
	_reset_display()


func _on_line_edit_gui_input(event: InputEvent) -> void:
	if state == TYPING:
		if event is InputEventKey and event.keycode == KEY_ESCAPE:
			_confirm_text(false)  # Cancel
			_line_edit.release_focus()


## When pressing enter, release focus, which will call _confirm_text on focus_exited signal
func _on_line_edit_text_entered(_new_text: String) -> void:
	_line_edit.release_focus()


func _on_line_edit_focus_entered() -> void:
	if not allow_text_input:
		_line_edit.release_focus()
		return
	state = TYPING
	drag_started.emit()
	_start_value = value
	_line_edit.text = _format_float_string(true)
	_line_edit.editable = true
	_line_edit.selecting_enabled = true
	_line_edit.select_all()
	_line_edit.caret_column = _line_edit.text.length()
	tint_progress = Color.TRANSPARENT


## Called on LineEdit's focus_exited signal
## If confirm is false it will cancel setting value
func _confirm_text(confirm := true) -> void:
	if state != TYPING:
		return
	state = NORMAL
	if confirm:
		var expression := Expression.new()
		var error := expression.parse(_line_edit.text, [])
		if error != OK:
			_reset_display(true)
			return
		var result = expression.execute([], null, true)
		if expression.has_execute_failed() or not (result is int or result is float):
			_reset_display(true)
			return
		value = result
	drag_ended.emit(not is_equal_approx(_start_value, value))
	_reset_display(true)


func set_value_no_signal_update_display(new_value: float) -> void:
	set_value_no_signal(new_value)
	_reset_display()


func _reset_display(theme_has_changed := false) -> void:
	_line_edit.selecting_enabled = false  # Remove the selection
	_line_edit.editable = false
	if theme_has_changed and not Engine.is_editor_hint():
		if has_theme_icon(&"texture_under", &"ValueSlider"):
			texture_under = get_theme_icon(&"texture_under", &"ValueSlider")
		else:
			texture_under = VALUE_SLIDER_ICON

#		texture_over = get_theme_icon("texture_over", "ValueSlider")
		if has_theme_icon(&"texture_under", &"ValueSlider"):
			texture_progress = get_theme_icon(&"texture_progress", &"ValueSlider")
		else:
			texture_progress = VALUE_SLIDER_ICON
		if has_theme_icon(&"arrow_normal", &"ValueSlider"):
			_value_up_button.texture_normal = get_theme_icon(&"arrow_normal", &"ValueSlider")
			_value_down_button.texture_normal = get_theme_icon(&"arrow_normal", &"ValueSlider")
		else:
			_value_up_button.texture_normal = VALUE_ARROW_ICON
			_value_down_button.texture_normal = VALUE_ARROW_ICON
		if has_theme_icon(&"arrow_pressed", &"ValueSlider"):
			_value_up_button.texture_pressed = get_theme_icon(&"arrow_pressed", &"ValueSlider")
			_value_down_button.texture_pressed = get_theme_icon(&"arrow_pressed", &"ValueSlider")
		else:
			_value_up_button.texture_pressed = VALUE_ARROW_PRESS_ICON
			_value_down_button.texture_pressed = VALUE_ARROW_PRESS_ICON
		if has_theme_icon(&"arrow_pressed", &"ValueSlider"):
			_value_up_button.texture_hover = get_theme_icon(&"arrow_pressed", &"ValueSlider")
			_value_down_button.texture_hover = get_theme_icon(&"arrow_pressed", &"ValueSlider")
		else:
			_value_up_button.texture_hover = VALUE_ARROW_HOVER_ICON
			_value_down_button.texture_hover = VALUE_ARROW_HOVER_ICON

		editable = editable  # Call the setter
		tint_under = get_theme_color(&"under_color", &"ValueSlider")
		if show_progress:
			tint_progress = get_theme_color(&"progress_color", &"ValueSlider")
		else:
			tint_progress = Color.TRANSPARENT
	if tool_vertical_drag:
		# Tool values are drawn over the panel itself, with no black track.
		texture_under = null
		texture_progress = null
		tint_under = Color.TRANSPARENT
		tint_progress = Color.TRANSPARENT
	_line_edit.text = _format_float_string()


## Format the value string so that integers won't appear as floats.
func _format_float_string(is_typing := false) -> String:
	var format_string := "%*.*f"
	var split_str := str(minf(step, snap_step)).split(".")
	var n_of_decimals := 0
	if split_str.size() > 1:
		var decimal_str := split_str[1]
		if str_to_var(decimal_str) != 0:
			n_of_decimals = split_str[1].length()
	var float_str := format_string % [0, n_of_decimals, value]
	if localize_numeral_system:
		float_str = text_server.format_number(float_str)
	if is_typing:
		return float_str
	var display_value := str(float_str, " ", tr(suffix)).strip_edges()
	if show_drag_arrows:
		return str(tr(prefix), " < ", display_value, " >").strip_edges()
	return str(tr(prefix), " ", display_value).strip_edges()


func _on_value_button_down(direction: int) -> void:
	if not editable:
		return
	_start_value = value
	drag_started.emit()
	# Direction is either 1 or -1
	value += (snap_step if Input.is_action_pressed("ctrl") else step) * direction
	arrow_is_held = direction
	_timer.wait_time = echo_arrow_time * 8  # 0.6 with the default value
	_timer.one_shot = true
	_timer.start()


func _on_value_button_up() -> void:
	drag_ended.emit(not is_equal_approx(_start_value, value))
	arrow_is_held = 0
	_timer.stop()


## Echo behavior. If the user keeps pressing the button, the value keeps changing.
func _on_timer_timeout() -> void:
	if arrow_is_held == 0:
		_timer.stop()
		return
	value += (snap_step if Input.is_action_pressed("ctrl") else step) * arrow_is_held
	if _timer.one_shot:
		_timer.wait_time = echo_arrow_time
		_timer.one_shot = false
		_timer.start()


static func parse_and_clamp_numeric_text(
	text: String, min_val: float, max_val: float, allow_less_val: bool, allow_greater_val: bool
) -> Dictionary:
	var trimmed := text.strip_edges()
	if trimmed.is_empty():
		return {"ok": false, "value": min_val}
	var numeric_regex := RegEx.new()
	if (
		numeric_regex.compile("^[0-9\\s\\.\\+\\-\\*/\\(\\)]+$") == OK
		and numeric_regex.search(trimmed) == null
	):
		return {"ok": false, "value": min_val}
	var expression := Expression.new()
	if expression.parse(trimmed, []) != OK:
		return {"ok": false, "value": min_val}
	var parsed: Variant = expression.execute([], expression, true)
	if expression.has_execute_failed() or not (parsed is int or parsed is float):
		return {"ok": false, "value": min_val}
	var num := float(parsed)
	if not allow_less_val:
		num = maxf(num, min_val)
	if not allow_greater_val:
		num = minf(num, max_val)
	return {"ok": true, "value": num}


func _open_value_input_popup() -> void:
	if Engine.is_editor_hint() or get_tree() == null or not editable:
		return
	_close_value_input_popup(false)
	_value_popup_start_value = value
	drag_started.emit()

	_value_popup_layer = CanvasLayer.new()
	_value_popup_layer.name = &"ValueSliderNumericLayer"
	_value_popup_layer.layer = 110
	get_tree().root.add_child(_value_popup_layer)

	var dismiss_backdrop := ColorRect.new()
	dismiss_backdrop.name = &"Backdrop"
	dismiss_backdrop.color = Color(0.0, 0.0, 0.0, 0.01)
	dismiss_backdrop.set_anchors_preset(Control.PRESET_FULL_RECT)
	dismiss_backdrop.mouse_filter = Control.MOUSE_FILTER_STOP
	dismiss_backdrop.gui_input.connect(
		func(ev: InputEvent) -> void:
			if ev is InputEventMouseButton and ev.pressed:
				_close_value_input_popup(false)
			elif ev is InputEventScreenTouch and ev.pressed:
				_close_value_input_popup(false)
	)
	_value_popup_layer.add_child(dismiss_backdrop)

	_value_popup = PanelContainer.new()
	_value_popup.name = &"ValueSliderNumericPopup"
	_value_popup.mouse_filter = Control.MOUSE_FILTER_STOP
	var style := StyleBoxFlat.new()
	style.bg_color = Color(0.12, 0.13, 0.16, 0.98)
	style.border_color = Color(1.0, 1.0, 1.0, 0.22)
	style.set_border_width_all(1)
	style.set_corner_radius_all(8)
	style.set_content_margin_all(10)
	_value_popup.add_theme_stylebox_override(&"panel", style)
	_value_popup_layer.add_child(_value_popup)

	var vbox := VBoxContainer.new()
	vbox.add_theme_constant_override(&"separation", 8)
	_value_popup.add_child(vbox)

	var title_text := tr(prefix).strip_edges().trim_suffix(":")
	if title_text.is_empty():
		title_text = name
	var header := Label.new()
	header.text = "%s (%g - %g)" % [title_text, min_value, max_value]
	vbox.add_child(header)

	_value_popup_input = LineEdit.new()
	_value_popup_input.text = _format_float_string(true)
	_value_popup_input.virtual_keyboard_type = LineEdit.KEYBOARD_TYPE_NUMBER_DECIMAL
	_value_popup_input.custom_minimum_size = Vector2(210.0, 38.0)
	_value_popup_input.alignment = HORIZONTAL_ALIGNMENT_CENTER
	_value_popup_input.text_submitted.connect(
		func(_t: String) -> void: _close_value_input_popup(true)
	)
	_value_popup_input.gui_input.connect(
		func(ev: InputEvent) -> void:
			if ev is InputEventKey and ev.pressed and ev.keycode == KEY_ESCAPE:
				_close_value_input_popup(false)
	)
	vbox.add_child(_value_popup_input)

	var stepper_row := HBoxContainer.new()
	stepper_row.add_theme_constant_override(&"separation", 4)
	vbox.add_child(stepper_row)
	var small_step := maxf(step, 0.01)
	var big_step := maxf(small_step * 10.0, snap_step)
	var deltas: Array[float] = [-big_step, -small_step, small_step, big_step]
	for delta in deltas:
		var step_btn := Button.new()
		step_btn.text = "%+g" % delta
		step_btn.custom_minimum_size = Vector2(48.0, 36.0)
		step_btn.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		step_btn.focus_mode = Control.FOCUS_NONE
		step_btn.pressed.connect(_nudge_popup_value.bind(delta))
		stepper_row.add_child(step_btn)

	var button_row := HBoxContainer.new()
	button_row.add_theme_constant_override(&"separation", 6)
	vbox.add_child(button_row)
	var cancel_btn := Button.new()
	cancel_btn.text = tr("Cancel")
	cancel_btn.custom_minimum_size = Vector2(80.0, 38.0)
	cancel_btn.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	cancel_btn.focus_mode = Control.FOCUS_NONE
	cancel_btn.pressed.connect(_close_value_input_popup.bind(false))
	button_row.add_child(cancel_btn)

	var ok_btn := Button.new()
	ok_btn.text = tr("OK")
	ok_btn.custom_minimum_size = Vector2(80.0, 38.0)
	ok_btn.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	ok_btn.focus_mode = Control.FOCUS_NONE
	ok_btn.pressed.connect(_close_value_input_popup.bind(true))
	button_row.add_child(ok_btn)

	_position_value_input_popup()
	_value_popup_input.grab_focus()
	_value_popup_input.select_all()


func _nudge_popup_value(delta: float) -> void:
	if not is_instance_valid(_value_popup_input):
		return
	var current := value
	var parsed := parse_and_clamp_numeric_text(
		_value_popup_input.text, min_value, max_value, allow_lesser, allow_greater
	)
	if bool(parsed.get("ok", false)):
		current = float(parsed.get("value", value))
	var next_val := current + delta
	if not allow_lesser:
		next_val = maxf(next_val, min_value)
	if not allow_greater:
		next_val = minf(next_val, max_value)
	value = next_val
	_value_popup_input.text = _format_float_string(true)


func _position_value_input_popup() -> void:
	if not is_instance_valid(_value_popup):
		return
	_value_popup.reset_size()
	var popup_size := _value_popup.get_combined_minimum_size()
	var viewport_size := get_viewport_rect().size
	var slider_rect := get_global_rect()
	var x := clampf(
		slider_rect.position.x - popup_size.x - 8.0,
		8.0,
		maxf(8.0, viewport_size.x - popup_size.x - 8.0),
	)
	if (
		x + popup_size.x > slider_rect.position.x
		and slider_rect.end.x + popup_size.x + 8.0 <= viewport_size.x
	):
		x = slider_rect.end.x + 8.0
	var y := clampf(
		slider_rect.position.y,
		8.0,
		maxf(8.0, viewport_size.y - popup_size.y - 8.0),
	)
	_value_popup.position = Vector2(x, y)
	_value_popup.size = popup_size


func _close_value_input_popup(commit: bool) -> void:
	var had_popup := is_instance_valid(_value_popup_layer)
	if commit and is_instance_valid(_value_popup_input):
		var parsed := parse_and_clamp_numeric_text(
			_value_popup_input.text, min_value, max_value, allow_lesser, allow_greater
		)
		if bool(parsed.get("ok", false)):
			value = float(parsed.get("value", value))
	elif had_popup:
		value = _value_popup_start_value
	_value_popup_input = null
	_value_popup = null
	if is_instance_valid(_value_popup_layer):
		_value_popup_layer.queue_free()
	_value_popup_layer = null
	if had_popup:
		drag_ended.emit(not is_equal_approx(_value_popup_start_value, value))
