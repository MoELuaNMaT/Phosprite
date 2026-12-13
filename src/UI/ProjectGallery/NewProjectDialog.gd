class_name NewProjectDialog
extends ConfirmationDialog

signal create_requested(canvas_size: Vector2i)

enum PresetRatio {
	SQUARE,
	FOUR_THREE,
	SIXTEEN_NINE,
	CUSTOM,
}

const ProjectFactoryScript := preload("res://src/ProjectLibrary/ProjectFactory.gd")
const COMPACT_VIEWPORT_WIDTH := 760
const DEFAULT_DIALOG_SIZE := Vector2i(720, 310)
const COMPACT_MIN_WIDTH := 320
const LAST_SIZE_SECTION := "new_project"
const LAST_WIDTH_KEY := "last_width"
const LAST_HEIGHT_KEY := "last_height"

var selected_size := ProjectFactoryScript.DEFAULT_SIZE
var active_ratio := PresetRatio.SQUARE
var _ratio_group := ButtonGroup.new()

@onready var content_box := $Margin/Content as HBoxContainer
@onready var preset_panel := $Margin/Content/PresetPanel as PanelContainer
@onready var preset_margin := $Margin/Content/PresetPanel/PresetMargin as MarginContainer
@onready var custom_panel := $Margin/Content/CustomPanel as PanelContainer
@onready var custom_margin := $Margin/Content/CustomPanel/CustomMargin as MarginContainer
@onready var preset_selector := %PresetSelector as OptionButton
@onready var square_ratio := %SquareRatio as Button
@onready var four_three_ratio := %FourThreeRatio as Button
@onready var sixteen_nine_ratio := %SixteenNineRatio as Button
@onready var custom_ratio := %CustomRatio as Button
@onready var width_value := %WidthValue as SpinBox
@onready var height_value := %HeightValue as SpinBox
@onready var size_warning := %SizeWarning as Label


func _ready() -> void:
	_ratio_group.allow_unpress = false
	for button: Button in [square_ratio, four_three_ratio, sixteen_nine_ratio]:
		button.button_group = _ratio_group
	square_ratio.set_pressed_no_signal(true)

	square_ratio.pressed.connect(_on_ratio_pressed.bind(PresetRatio.SQUARE))
	four_three_ratio.pressed.connect(_on_ratio_pressed.bind(PresetRatio.FOUR_THREE))
	sixteen_nine_ratio.pressed.connect(_on_ratio_pressed.bind(PresetRatio.SIXTEEN_NINE))

	for spin_box: SpinBox in [width_value, height_value]:
		var line_edit := spin_box.get_line_edit()
		if (
			is_instance_valid(line_edit)
			and not line_edit.text_submitted.is_connected(_on_dimension_text_submitted)
		):
			line_edit.text_submitted.connect(_on_dimension_text_submitted)

	_rebuild_preset_selector()
	if is_instance_valid(custom_ratio):
		# 保留场景节点以兼容既有布局结构，但在界面上隐藏永久禁用的 Custom 占位项。
		custom_ratio.disabled = true
		custom_ratio.visible = false
	_apply_size(ProjectFactoryScript.DEFAULT_SIZE)


func _process(_delta: float) -> void:
	if not visible:
		return
	var parent_viewport: Viewport = (
		get_parent().get_viewport() if is_instance_valid(get_parent()) else null
	)
	if is_instance_valid(parent_viewport):
		var vp_size := Vector2i(parent_viewport.get_visible_rect().size)
		if vp_size.x > 0 and vp_size.y > 0:
			apply_viewport_layout(vp_size)
			_adjust_for_virtual_keyboard(vp_size)


static func get_remembered_size() -> Vector2i:
	if Global.config_cache == null:
		return ProjectFactoryScript.DEFAULT_SIZE
	if (
		not Global.config_cache.has_section_key(LAST_SIZE_SECTION, LAST_WIDTH_KEY)
		or not Global.config_cache.has_section_key(LAST_SIZE_SECTION, LAST_HEIGHT_KEY)
	):
		return ProjectFactoryScript.DEFAULT_SIZE
	var saved_size := Vector2i(
		int(Global.config_cache.get_value(LAST_SIZE_SECTION, LAST_WIDTH_KEY, 0)),
		int(Global.config_cache.get_value(LAST_SIZE_SECTION, LAST_HEIGHT_KEY, 0))
	)
	if ProjectFactoryScript.is_canvas_size_supported(saved_size):
		return saved_size
	return ProjectFactoryScript.DEFAULT_SIZE


static func remember_last_created_size(canvas_size: Vector2i) -> void:
	if (
		Global.config_cache == null
		or not ProjectFactoryScript.is_canvas_size_supported(canvas_size)
	):
		return
	Global.config_cache.set_value(LAST_SIZE_SECTION, LAST_WIDTH_KEY, canvas_size.x)
	Global.config_cache.set_value(LAST_SIZE_SECTION, LAST_HEIGHT_KEY, canvas_size.y)


static func clear_remembered_size() -> void:
	if Global.config_cache == null:
		return
	for key in [LAST_WIDTH_KEY, LAST_HEIGHT_KEY]:
		if Global.config_cache.has_section_key(LAST_SIZE_SECTION, key):
			Global.config_cache.erase_section_key(LAST_SIZE_SECTION, key)


func popup_for_new_project() -> void:
	popup_with_size(get_remembered_size())


func popup_with_size(initial_size: Vector2i) -> void:
	var matching_ratio := ratio_for_preset_size(initial_size)
	_set_active_ratio(PresetRatio.SQUARE if matching_ratio < 0 else matching_ratio)
	_apply_size(initial_size)
	var parent_viewport: Viewport = (
		get_parent().get_viewport() if is_instance_valid(get_parent()) else null
	)
	var vp_size := (
		Vector2i(parent_viewport.get_visible_rect().size)
		if is_instance_valid(parent_viewport)
		else DEFAULT_DIALOG_SIZE
	)
	if vp_size.x > 0 and vp_size.y > 0:
		apply_viewport_layout(vp_size)
	if is_instance_valid(Global.error_dialog) and Global.error_dialog.visible:
		Global.error_dialog.hide()
	popup_centered_clamped(size)
	if vp_size.x > 0 and vp_size.y > 0:
		_adjust_for_virtual_keyboard(vp_size)


static func compact_dialog_size_for_viewport(viewport_size: Vector2i) -> Vector2i:
	if viewport_size.x <= 0 or viewport_size.x >= COMPACT_VIEWPORT_WIDTH:
		return DEFAULT_DIALOG_SIZE
	var target_width := clampi(viewport_size.x - 24, COMPACT_MIN_WIDTH, DEFAULT_DIALOG_SIZE.x)
	var target_height := mini(DEFAULT_DIALOG_SIZE.y, maxi(viewport_size.y - 24, 240))
	return Vector2i(target_width, target_height)


func apply_viewport_layout(viewport_size: Vector2i) -> void:
	if not is_node_ready() or viewport_size.x <= 0:
		return
	var is_compact := viewport_size.x < COMPACT_VIEWPORT_WIDTH
	var target_size := compact_dialog_size_for_viewport(viewport_size)
	if is_compact:
		content_box.add_theme_constant_override(&"separation", 8)
		preset_panel.custom_minimum_size.x = 0.0
		custom_panel.custom_minimum_size.x = 0.0
		for margin_node: MarginContainer in [preset_margin, custom_margin]:
			margin_node.add_theme_constant_override(&"margin_left", 8)
			margin_node.add_theme_constant_override(&"margin_right", 8)
			margin_node.add_theme_constant_override(&"margin_top", 10)
			margin_node.add_theme_constant_override(&"margin_bottom", 10)
		var spin_min_width := clampf(float(target_size.x) * 0.22, 92.0, 172.0)
		width_value.custom_minimum_size.x = spin_min_width
		height_value.custom_minimum_size.x = spin_min_width
	else:
		content_box.add_theme_constant_override(&"separation", 18)
		preset_panel.custom_minimum_size.x = 330.0
		custom_panel.custom_minimum_size.x = 300.0
		for margin_node: MarginContainer in [preset_margin, custom_margin]:
			margin_node.add_theme_constant_override(&"margin_left", 14)
			margin_node.add_theme_constant_override(&"margin_right", 14)
			margin_node.add_theme_constant_override(&"margin_top", 14)
			margin_node.add_theme_constant_override(&"margin_bottom", 14)
		width_value.custom_minimum_size.x = 172.0
		height_value.custom_minimum_size.x = 172.0
	if size != target_size:
		size = target_size


func _adjust_for_virtual_keyboard(viewport_size: Vector2i) -> void:
	if not DisplayServer.has_feature(DisplayServer.FEATURE_VIRTUAL_KEYBOARD):
		return
	var keyboard_height := DisplayServer.virtual_keyboard_get_height()
	if keyboard_height <= 0:
		return
	var root_window := get_tree().root if get_tree() != null else null
	var scale := root_window.content_scale_factor if is_instance_valid(root_window) else 1.0
	position = ProjectGallery.dialog_position_above_virtual_keyboard(
		viewport_size, size, keyboard_height, scale
	)


static func ratio_for_preset_size(canvas_size: Vector2i) -> int:
	for ratio in [PresetRatio.SQUARE, PresetRatio.FOUR_THREE, PresetRatio.SIXTEEN_NINE]:
		if presets_for_ratio(ratio).has(canvas_size):
			return ratio
	return -1


static func presets_for_ratio(ratio: int) -> Array[Vector2i]:
	match ratio:
		PresetRatio.SQUARE:
			return ProjectFactoryScript.SQUARE_PRESETS
		PresetRatio.FOUR_THREE:
			return ProjectFactoryScript.FOUR_THREE_PRESETS
		PresetRatio.SIXTEEN_NINE:
			return ProjectFactoryScript.SIXTEEN_NINE_PRESETS
		_:
			return []


func _set_active_ratio(ratio: int) -> void:
	active_ratio = ratio
	square_ratio.set_pressed_no_signal(ratio == PresetRatio.SQUARE)
	four_three_ratio.set_pressed_no_signal(ratio == PresetRatio.FOUR_THREE)
	sixteen_nine_ratio.set_pressed_no_signal(ratio == PresetRatio.SIXTEEN_NINE)
	_rebuild_preset_selector()


func _rebuild_preset_selector() -> void:
	preset_selector.clear()
	for preset: Vector2i in presets_for_ratio(active_ratio):
		preset_selector.add_item("%d × %d" % [preset.x, preset.y])
	_sync_preset_selection()


func _sync_preset_selection() -> void:
	var presets := presets_for_ratio(active_ratio)
	for index in presets.size():
		if presets[index] == selected_size:
			preset_selector.select(index)
			return
	preset_selector.select(-1)


func _apply_size(canvas_size: Vector2i, update_inputs := true) -> void:
	selected_size = Vector2i(
		clampi(canvas_size.x, 1, ProjectFactoryScript.MAX_CANVAS_SIDE),
		clampi(canvas_size.y, 1, ProjectFactoryScript.MAX_CANVAS_SIDE)
	)
	if update_inputs:
		width_value.set_value_no_signal(selected_size.x)
		height_value.set_value_no_signal(selected_size.y)
	_sync_preset_selection()
	_update_size_validation()


func _update_size_validation() -> void:
	var message := ProjectFactoryScript.canvas_size_limit_message(selected_size)
	size_warning.text = message
	size_warning.visible = not message.is_empty()
	get_ok_button().disabled = not ProjectFactoryScript.is_canvas_size_supported(selected_size)


func _on_ratio_pressed(ratio: int) -> void:
	var preset_tier := preset_selector.selected
	_set_active_ratio(ratio)
	if preset_tier < 0:
		return
	var presets := presets_for_ratio(ratio)
	if preset_tier >= presets.size():
		return
	_apply_size(presets[preset_tier])


func _on_preset_item_selected(index: int) -> void:
	var presets := presets_for_ratio(active_ratio)
	if index < 0 or index >= presets.size():
		return
	_apply_size(presets[index])


func _on_width_value_changed(value: float) -> void:
	_apply_size(Vector2i(int(value), selected_size.y), false)


func _on_height_value_changed(value: float) -> void:
	_apply_size(Vector2i(selected_size.x, int(value)), false)


func _on_dimension_text_submitted(_new_text: String) -> void:
	width_value.apply()
	height_value.apply()
	_apply_size(Vector2i(int(width_value.value), int(height_value.value)), false)
	if not ProjectFactoryScript.is_canvas_size_supported(selected_size):
		return
	if visible:
		hide()
	_on_confirmed()


func _on_confirmed() -> void:
	if not ProjectFactoryScript.is_canvas_size_supported(selected_size):
		return
	create_requested.emit(selected_size)
