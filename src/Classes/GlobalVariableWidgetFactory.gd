class_name GlobalVariableWidgetFactory
extends RefCounted

## 按需加载的变量编辑器控件构建工厂，避免 Global.gd 在冷启动期静态依赖
## ShaderLoader、ValueSliderV2/V3 与 BasisSliders 等重型编辑器脚本。


static func create_node_from_variable(
	global_node: Node,
	curr_value: Variant,
	value_changed: Callable,
	properties := {},
	started_editing := Callable()
) -> Control:
	var hint: PropertyHint = properties.get("hint", PROPERTY_HINT_NONE)
	var hint_string: String = properties.get("hint_string", "")
	var min_value = null
	var max_value = null
	var step = null
	var allow_lesser := false
	var allow_greater := false
	var prefix := ""
	var suffix := ""
	if "or_less" in hint_string:
		allow_lesser = true
	if "or_greater" in hint_string:
		allow_greater = true
	var hint_string_split := hint_string.split(",")
	for i in hint_string_split.size():
		var option := hint_string_split[i]
		if i == 0 and hint_string_split[0].is_valid_float():
			min_value = hint_string_split[0].to_float()
		elif i == 1 and hint_string_split[1].is_valid_float():
			max_value = hint_string_split[1].to_float()
		elif i == 2 and hint_string_split[2].is_valid_float():
			step = hint_string_split[2].to_float()
		elif option.begins_with("prefix:"):
			prefix = option.replace("prefix:", "")
		elif option.begins_with("suffix:"):
			suffix = option.replace("suffix:", "")
	var type := typeof(curr_value)
	match type:
		TYPE_BOOL:
			var check_box := CheckBox.new()
			check_box.text = "On"
			check_box.size_flags_horizontal = Control.SIZE_EXPAND_FILL
			check_box.button_pressed = curr_value == true
			if started_editing.is_valid():
				check_box.button_down.connect(started_editing)
			if value_changed.is_valid():
				check_box.toggled.connect(value_changed)
			return check_box
		TYPE_INT, TYPE_FLOAT:
			if hint == PROPERTY_HINT_ENUM or hint == PROPERTY_HINT_ENUM_SUGGESTION:
				var option_button := OptionButton.new()
				option_button.size_flags_horizontal = Control.SIZE_EXPAND_FILL
				for option in hint_string_split:
					option_button.add_item(option)
				option_button.select(curr_value)
				if started_editing.is_valid():
					option_button.button_down.connect(started_editing)
				if value_changed.is_valid():
					option_button.item_selected.connect(value_changed)
				return option_button
			else:
				var slider := ValueSlider.new()
				if type == TYPE_FLOAT:
					slider.step = 0.01
				if typeof(step) == type:
					step = snapped(step, 0.000001)
					slider.step = step
				slider.allow_lesser = allow_lesser
				slider.allow_greater = allow_greater
				if typeof(min_value) == type:
					slider.min_value = min_value
				if typeof(max_value) == type:
					slider.max_value = max_value
				slider.prefix = prefix
				slider.suffix = suffix
				slider.size_flags_horizontal = Control.SIZE_EXPAND_FILL
				slider.value = curr_value
				if started_editing.is_valid():
					slider.drag_started.connect(started_editing)
				if value_changed.is_valid():
					slider.value_changed.connect(value_changed)
				return slider
		TYPE_VECTOR2, TYPE_VECTOR2I:
			var slider := ShaderLoader.VALUE_SLIDER_V2_TSCN.instantiate() as ValueSliderV2
			slider.show_ratio = true
			if type == TYPE_VECTOR2:
				slider.step = 0.01
			if typeof(step) in [TYPE_FLOAT, TYPE_INT]:
				slider.step = step
			slider.allow_lesser = allow_lesser
			slider.allow_greater = allow_greater
			if typeof(min_value) == type:
				slider.min_value = min_value
			elif typeof(min_value) in [TYPE_FLOAT, TYPE_INT]:
				slider.min_value = Vector2(min_value, min_value)
			if typeof(max_value) == type:
				slider.max_value = max_value
			elif typeof(max_value) in [TYPE_FLOAT, TYPE_INT]:
				slider.max_value = Vector2(max_value, max_value)
			slider.size_flags_horizontal = Control.SIZE_EXPAND_FILL
			slider.value = curr_value
			if started_editing.is_valid():
				slider.drag_started.connect(started_editing)
			if value_changed.is_valid():
				slider.value_changed.connect(value_changed)
			return slider
		TYPE_VECTOR3, TYPE_VECTOR3I:
			var slider := ShaderLoader.VALUE_SLIDER_V3_TSCN.instantiate() as ValueSliderV3
			slider.show_ratio = true
			if type == TYPE_VECTOR3:
				slider.step = 0.01
			if typeof(step) in [TYPE_FLOAT, TYPE_INT]:
				slider.step = step
			slider.allow_lesser = allow_lesser
			slider.allow_greater = allow_greater
			if typeof(min_value) == type:
				slider.min_value = min_value
			elif typeof(min_value) in [TYPE_FLOAT, TYPE_INT]:
				if min_value <= -9999:
					min_value = -100
				slider.min_value = Vector3(min_value, min_value, min_value)
			if typeof(max_value) == type:
				slider.max_value = max_value
			elif typeof(max_value) in [TYPE_FLOAT, TYPE_INT]:
				if max_value >= 9999:
					max_value = 100
				slider.max_value = Vector3(max_value, max_value, max_value)
			slider.size_flags_horizontal = Control.SIZE_EXPAND_FILL
			if "radians_as_degrees" in hint_string:
				slider.value = global_node.call(&"radians_to_degrees", curr_value)
			else:
				slider.value = curr_value
			if started_editing.is_valid():
				slider.drag_started.connect(started_editing)
			if value_changed.is_valid():
				if "radians_as_degrees" in hint_string:
					slider.value_changed.connect(
						func(new_value):
							value_changed.call(global_node.call(&"degrees_to_radians", new_value))
					)
				else:
					slider.value_changed.connect(value_changed)
			return slider
		TYPE_VECTOR4, TYPE_VECTOR4I, TYPE_COLOR:
			var color_picker_button := ColorPickerButton.new()
			color_picker_button.size_flags_horizontal = Control.SIZE_EXPAND_FILL
			color_picker_button.color = curr_value
			if started_editing.is_valid():
				color_picker_button.button_down.connect(started_editing)
			if value_changed.is_valid():
				color_picker_button.color_changed.connect(value_changed)
			return color_picker_button
		TYPE_BASIS:
			var sliders := ShaderLoader.BASIS_SLIDERS_TSCN.instantiate() as BasisSliders
			if typeof(step) in [TYPE_FLOAT, TYPE_INT]:
				sliders.step = step
			sliders.allow_lesser = allow_lesser
			sliders.allow_greater = allow_greater
			if typeof(min_value) == type:
				sliders.min_value = min_value
			if typeof(max_value) == type:
				sliders.max_value = max_value
			sliders.size_flags_horizontal = Control.SIZE_EXPAND_FILL
			sliders.value = curr_value
			if started_editing.is_valid():
				sliders.drag_started.connect(started_editing)
			if value_changed.is_valid():
				sliders.value_changed.connect(value_changed)
			return sliders
		TYPE_STRING, TYPE_STRING_NAME:
			var line_edit := LineEdit.new()
			line_edit.size_flags_horizontal = Control.SIZE_EXPAND_FILL
			line_edit.text = curr_value
			if started_editing.is_valid():
				line_edit.editing_toggled.connect(
					func(toggled_on: bool):
						if toggled_on:
							started_editing.call()
				)
			if value_changed.is_valid():
				line_edit.text_submitted.connect(value_changed)
			return line_edit
		TYPE_OBJECT:
			if curr_value is Font:
				var option_button := OptionButton.new()
				option_button.size_flags_horizontal = Control.SIZE_EXPAND_FILL
				var font_name := (curr_value as Font).get_font_name()
				var available_fonts: PackedStringArray = global_node.call(
					&"get_available_font_names"
				)
				for available_font_name in available_fonts:
					option_button.add_item(available_font_name)
					if font_name == available_font_name:
						option_button.select(option_button.item_count - 1)
				if started_editing.is_valid():
					option_button.button_down.connect(started_editing)
				if value_changed.is_valid():
					option_button.item_selected.connect(value_changed)
				return option_button
			elif curr_value is Texture2D:
				var button := Button.new()
				button.text = "Load texture"
				if started_editing.is_valid():
					button.button_down.connect(started_editing)
				if value_changed.is_valid():
					button.pressed.connect(
						Callable(global_node, &"popup_image_file_dialog").bind(value_changed)
					)
				button.size_flags_horizontal = Control.SIZE_EXPAND_FILL
				button.mouse_default_cursor_shape = Control.CURSOR_POINTING_HAND
				var mod_button := Button.new()
				mod_button.name = "ModifyButton"
				mod_button.text = "Modify"
				if value_changed.is_valid():
					mod_button.pressed.connect(
						func():
							ShaderLoader.modify_texture_resource(
								curr_value.get_image(),
								"",
								Callable(global_node, &"on_resource_proj_updated").bind(
									value_changed
								)
							)
					)
				mod_button.size_flags_horizontal = Control.SIZE_EXPAND_FILL
				mod_button.mouse_default_cursor_shape = Control.CURSOR_POINTING_HAND
				var hbox := HBoxContainer.new()
				hbox.add_child(button)
				hbox.add_child(mod_button)
				return hbox
	return null
