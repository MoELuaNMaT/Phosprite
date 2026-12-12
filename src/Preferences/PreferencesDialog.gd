extends AcceptDialog

const PixelTokens := preload("res://src/UI/DesignSystem/PhospriteTokens.gd")
const PixelStyle := preload("res://src/UI/DesignSystem/PhospritePixelStyle.gd")
const Stage2Chrome := preload("res://src/UI/DesignSystem/PhospriteStage2Chrome.gd")

## iPad 偏好设置分类的中英文关键词与同义词表，弥补默认仅按英文 prop_name 搜索的缺失
const IPAD_SEARCH_SYNONYMS: Dictionary = {
	"Project": ["项目", "工程", "色彩模式", "颜色模式", "索引", "rgba", "属性", "作者", "署名", "版权", "license"],
	"Canvas & Display":
	[
		"画布",
		"显示",
		"网格",
		"像素网格",
		"参考线",
		"棋盘格",
		"透明背景",
		"缩放",
		"整数缩放",
		"平滑缩放",
		"吸附",
		"平铺",
		"参考图",
		"图层效果",
		"像素索引",
		"grid",
		"zoom",
		"snap",
		"guide",
		"checker",
	],
	"Workspace & Panels":
	["工作区", "布局", "面板", "预设", "经典", "极简", "触控", "停靠", "ui1", "ui3", "ui4", "layout", "panel"],
	"Tools & Input":
	[
		"工具",
		"输入",
		"手势",
		"手指",
		"触控",
		"吸色",
		"长按",
		"撤销",
		"重做",
		"apple pencil",
		"防误触",
		"选区",
		"蚂蚁线",
		"蚂蚁",
		"选框",
		"共享选项",
		"touch",
		"gesture",
		"finger",
		"selection",
	],
	"Animation & Layers":
	["动画", "时间轴", "图层", "洋葱皮", "帧", "锁定", "可见性", "onion", "timeline", "layer"],
	"Interface & Appearance":
	[
		"界面",
		"外观",
		"主题",
		"暖纸",
		"暗卡",
		"像素",
		"边框",
		"粗细",
		"字号",
		"字体",
		"大小",
		"语言",
		"中文",
		"英语",
		"通知",
		"弹窗",
		"方向",
		"font",
		"size",
		"theme",
		"language",
		"locale",
	],
	"Advanced & System": ["高级", "系统", "性能", "撤销步数", "持续刷新", "重置", "恢复默认", "还原", "undo", "reset"],
	"Help & About": ["帮助", "关于", "版本", "phosprite", "about"],
}

var pref_theme_base_color := Preference.new(
	"theme_base_color",
	"Interface/ThemeOptions/BaseColor",
	"color",
	Color.GRAY,
	false,
	_on_theme_color_changed
)
var pref_theme_accent_color := Preference.new(
	"theme_accent_color",
	"Interface/ThemeOptions/AccentColor",
	"color",
	Color.GRAY,
	false,
	_on_theme_color_changed
)
var pref_theme_color_contrast := Preference.new(
	"theme_color_contrast",
	"Interface/ThemeOptions/ContrastSlider",
	"value",
	0.3,
	false,
	_on_theme_color_changed
)

var preferences: Array[Preference] = [
	Preference.new(
		"open_last_project", "Startup/StartupContainer/OpenLastProject", "button_pressed", false
	),
	Preference.new(
		"quit_confirmation", "Startup/StartupContainer/QuitConfirmation", "button_pressed", false
	),
	Preference.new("ffmpeg_path", "Startup/StartupContainer/FFMPEGPath", "text", ""),
	Preference.new("shrink", "%ShrinkSlider", "value", Global.auto_content_scale_factor),
	Preference.new("theme_font_index", "%FontOptionButton", "selected", 1),
	Preference.new("font_size", "%FontSizeSlider", "value", 16),
	Preference.new(
		"dim_on_popup", "Interface/InterfaceOptions/DimCheckBox", "button_pressed", true
	),
	Preference.new(
		"screen_orientation",
		"Interface/InterfaceOptions/ScreenOrientationOptionButton",
		"selected",
		DisplayServer.SCREEN_SENSOR
	),
	Preference.new(
		"show_notification_label",
		"Interface/InterfaceOptions/ShowNotificationCheckBox",
		"button_pressed",
		true
	),
	Preference.new(
		"use_native_file_dialogs",
		"Interface/InterfaceOptions/NativeFileDialogs",
		"button_pressed",
		false
	),
	Preference.new(
		"single_window_mode",
		"Interface/InterfaceOptions/SingleWindowMode",
		"button_pressed",
		true,
		true
	),
	(
		Preference
		. new(
			"collapse_main_menu",
			"Interface/InterfaceOptions/CollapseMainMenu",
			"button_pressed",
			OS.has_feature("mobile"),
		)
	),
	Preference.new("theme_preset_index", "%ThemePresetOptionButton", "selected", 0),
	pref_theme_base_color,
	pref_theme_accent_color,
	pref_theme_color_contrast,
	Preference.new(
		"reset_swap_on_shortcut_release",
		"Tools/ToolOptions/ResetSwapCheckBox",
		"button_pressed",
		false
	),
	Preference.new(
		"swap_color_on_tool_swap",
		"Tools/ToolOptions/SwapColorWithToolCheckBox",
		"button_pressed",
		false
	),
	Preference.new(
		"single_tool_mode",
		"Tools/ToolOptions/SingleToolModeCheckBox",
		"button_pressed",
		DisplayServer.is_touchscreen_available()
	),
	Preference.new(
		"share_options_between_tools",
		"Tools/ToolOptions/ShareOptionsCheckBox",
		"button_pressed",
		false
	),
	Preference.new(
		"left_tool_color", "Tools/ToolOptions/LeftToolColorButton", "color", Color("0086cf")
	),
	Preference.new(
		"right_tool_color", "Tools/ToolOptions/RightToolColorButton", "color", Color("fd6d14")
	),
	Preference.new(
		"global_palettes_readonly",
		"Palettes/PaletteOptions/GlobalPalettesReadonly",
		"button_pressed",
		true
	),
	Preference.new(
		"tool_button_size",
		"Interface/InterfaceOptions/ToolButtonSizeOptionButton",
		"selected",
		Global.ButtonSize.SMALL
	),
	Preference.new(
		"left_square_indicator_visible",
		"Cursors/CursorsContainer/LeftIndicatorCheckbox",
		"button_pressed",
		true
	),
	Preference.new(
		"right_square_indicator_visible",
		"Cursors/CursorsContainer/RightIndicatorCheckbox",
		"button_pressed",
		true
	),
	Preference.new(
		"native_cursors", "Cursors/CursorsContainer/NativeCursorsCheckbox", "button_pressed", false
	),
	Preference.new(
		"cross_cursor", "Cursors/CursorsContainer/CrossCursorCheckbox", "button_pressed", true
	),
	Preference.new(
		"max_backed_sessions", "Backup/AutosaveContainer/MaxStoredSessions", "value", 20.0
	),
	Preference.new("autosave_interval", "Backup/AutosaveContainer/AutosaveInterval", "value", 1.0),
	Preference.new(
		"enable_autosave", "Backup/AutosaveContainer/EnableAutosave", "button_pressed", true
	),
	Preference.new("default_width", "Image/ImageOptions/ImageDefaultWidth", "value", 64),
	Preference.new("default_height", "Image/ImageOptions/ImageDefaultHeight", "value", 64),
	Preference.new("default_fill_color", "Image/ImageOptions/DefaultFillColor", "color", Color(0)),
	Preference.new("smooth_zoom", "Canvas/ZoomOptions/SmoothZoom", "button_pressed", true),
	Preference.new("integer_zoom", "Canvas/ZoomOptions/IntegerZoom", "button_pressed", false),
	Preference.new("snapping_distance", "Canvas/SnappingOptions/DistanceValue", "value", 32.0),
	Preference.new(
		"pixel_grid_show_at_zoom", "Canvas/PixelGridOptions/ShowAtZoom", "value", 1500.0
	),
	Preference.new(
		"pixel_grid_color", "Canvas/PixelGridOptions/GridColor", "color", Color("21212191")
	),
	Preference.new("guide_color", "Canvas/GuideOptions/GuideColor", "color", Color.PURPLE),
	Preference.new("checker_size", "Canvas/CheckerOptions/CheckerSizeValue", "value", 10),
	Preference.new(
		"checker_color_1",
		"Canvas/CheckerOptions/CheckerColor1",
		"color",
		Color(0.47, 0.47, 0.47, 1)
	),
	Preference.new(
		"checker_color_2",
		"Canvas/CheckerOptions/CheckerColor2",
		"color",
		Color(0.34, 0.35, 0.34, 1)
	),
	Preference.new(
		"checker_follow_movement",
		"Canvas/CheckerOptions/CheckerFollowMovement",
		"button_pressed",
		false
	),
	Preference.new(
		"checker_follow_scale", "Canvas/CheckerOptions/CheckerFollowScale", "button_pressed", false
	),
	Preference.new("tilemode_opacity", "Canvas/CheckerOptions/TileModeOpacity", "value", 1.0),
	Preference.new(
		"select_layer_on_button_click",
		"Timeline/TimelineOptions/SelectLayerOnButton",
		"button_pressed",
		false
	),
	Preference.new(
		"onion_skinning_past_color",
		"Timeline/TimelineOptions/OnionSkinningPastColor",
		"color",
		Color.RED
	),
	Preference.new(
		"onion_skinning_future_color",
		"Timeline/TimelineOptions/OnionSkinningFutureColor",
		"color",
		Color.BLUE
	),
	Preference.new(
		"layer_locking_undoable",
		"Timeline/TimelineOptions/LayerLockingUndoableButton",
		"button_pressed",
		true
	),
	Preference.new(
		"layer_visibility_undoable",
		"Timeline/TimelineOptions/LayerVisibilityUndoableButton",
		"button_pressed",
		true
	),
	Preference.new(
		"selection_animated_borders", "Selection/SelectionOptions/Animate", "button_pressed", true
	),
	Preference.new(
		"selection_border_color_1", "Selection/SelectionOptions/BorderColor1", "color", Color.WHITE
	),
	Preference.new(
		"selection_border_color_2", "Selection/SelectionOptions/BorderColor2", "color", Color.BLACK
	),
	Preference.new(
		"transformation_preview_alpha",
		"Selection/SelectionOptions/TransformationPreviewAlpha",
		"value",
		0.5
	),
	Preference.new("fps_limit", "Performance/PerformanceContainer/SetFPSLimit", "value", 0),
	Preference.new("max_undo_steps", "Performance/PerformanceContainer/MaxUndoSteps", "value", 0),
	Preference.new(
		"pause_when_unfocused",
		"Performance/PerformanceContainer/PauseAppFocus",
		"button_pressed",
		true
	),
	Preference.new(
		"update_continuously",
		"Performance/PerformanceContainer/UpdateContinuously",
		"button_pressed",
		OS.has_feature("mobile")
	),
	Preference.new(
		"window_transparency",
		"Performance/PerformanceContainer/WindowTransparency",
		"button_pressed",
		false,
		true
	),
	Preference.new(
		"dummy_audio_driver",
		"Performance/PerformanceContainer/DummyAudioDriver",
		"button_pressed",
		false,
		true
	),
	Preference.new("tablet_driver", "Drivers/DriversContainer/TabletDriver", "selected", 0),
	Preference.new("author_display_name", "Attribution/AuthorContainer/DisplayName", "text", ""),
	Preference.new("author_real_name", "Attribution/AuthorContainer/RealName", "text", ""),
	Preference.new("author_contact", "Attribution/AuthorContainer/Contact", "text", ""),
	Preference.new("author_company", "Attribution/AuthorContainer/CompanyStudio", "text", ""),
	Preference.new("default_licence", "Attribution/LicenseProperties/LicenceName", "text", ""),
]

var content_list := PackedStringArray([])
var selected_item := 0
var _ipad_categories: Array[Dictionary] = []
var _ipad_filtered_categories := PackedInt32Array()
var _ipad_pixel_unit_select: OptionButton
var _ipad_pixel_style_preview: PanelContainer
var _ipad_pixel_style_preview_label: Label
var _ipad_profile_select: OptionButton
var _ipad_profile_segment: HBoxContainer
var _ipad_profile_buttons: Dictionary = {}
var _ipad_color_mode_select: OptionButton
var _ipad_view_toggles: Dictionary = {}
var _ipad_workspace_panels: VBoxContainer
var _ipad_workspace_layouts: MenuButton

@onready var search_line_edit: LineEdit = %SearchLineEdit
@onready var list: ItemList = $HSplitContainer/SearchandList/List
@onready var right_side: VBoxContainer = $"%RightSide"
@onready var language: VBoxContainer = %Language
@onready var system_language := language.get_node(^"System Language") as CheckBox
@onready var theme_preset_option_button: OptionButton = %ThemePresetOptionButton
@onready var grid_options: GridContainer = %GridOptions
@onready var autosave_container: Container = right_side.get_node("Backup/AutosaveContainer")
@onready var autosave_interval: SpinBox = autosave_container.get_node("AutosaveInterval")
@onready var shortcuts: Control = right_side.get_node("Shortcuts/ShortcutEdit")
@onready var tablet_driver_label: Label = $"%TabletDriverLabel"
@onready var tablet_driver: OptionButton = $"%TabletDriver"
@onready var extensions: BoxContainer = right_side.get_node("Extensions")
@onready var reset_category: VBoxContainer = %Reset
@onready var must_restart: BoxContainer = $"%MustRestart"


class Preference:
	var prop_name: String
	var node_path: String
	var value_type: String
	var default_value
	var require_restart := false
	var callable: Callable
	var default_button: RestoreDefaultButton

	func _init(
		_prop_name: String,
		_node_path: String,
		_value_type: String,
		_default_value = null,
		_require_restart := false,
		_callable := Callable(),
	) -> void:
		prop_name = _prop_name
		node_path = _node_path
		value_type = _value_type
		require_restart = _require_restart
		if _default_value != null:
			default_value = _default_value
		else:
			default_value = Global.get(prop_name)
		callable = _callable


func _ready() -> void:
	Global.font_loaded.connect(_add_fonts)
	Themes.theme_added.connect(_update_themes)
	Themes.theme_removed.connect(_update_themes)
	Themes.theme_switched.connect(_on_theme_switched)
	# Replace OK since preference changes are being applied immediately, not after OK confirmation
	get_ok_button().text = "Close"
	get_ok_button().size_flags_horizontal = Control.SIZE_EXPAND_FILL

	shortcuts.profile_option_button.item_selected.connect(func(_i): Tools.update_hint_tooltips())
	if shortcuts.profile_option_button.selected != 0:
		# Manually update tooltips if the shortcut profile is not the default
		Tools.update_hint_tooltips()
	for child in shortcuts.get_children():
		if not child is AcceptDialog:
			continue
		child.confirmed.connect(Tools.update_hint_tooltips)

	if OS.get_name() == "Web":
		var startup := right_side.get_node(^"Startup")
		right_side.remove_child(startup)
		startup.queue_free()
		right_side.get_node(^"Language").visible = true
		Global.open_last_project = false
		%ClearRecentFiles.hide()
	if OS.get_name() == "Windows":
		tablet_driver_label.visible = true
		tablet_driver.visible = true
		for driver in DisplayServer.tablet_get_driver_count():
			var driver_name := DisplayServer.tablet_get_driver_name(driver)
			tablet_driver.add_item(driver_name, driver)
	else:
		var drivers := right_side.get_node(^"Drivers")
		right_side.remove_child(drivers)
		drivers.queue_free()
	if OS.is_sandboxed():
		get_tree().call_group(&"NoSandbox", &"free")
	if not OS.has_feature("pc"):
		get_tree().call_group(&"DesktopOnly", &"free")
	if not OS.has_feature("mobile"):
		get_tree().call_group(&"MobileOnly", &"free")
	if (
		not DisplayServer.has_feature(DisplayServer.FEATURE_NATIVE_DIALOG_FILE)
		or OS.get_name() == "Android"
	):
		# We want to force all file dialogs to be native in Android to use SAF,
		# to avoid requesting permission, which Google discourages.
		get_tree().call_group(&"NativeFileDialog", &"free")

	if OS.get_name() == "iOS":
		_setup_ipad_settings_pages()
	else:
		for child in right_side.get_children():
			content_list.append(child.name)

	# Create buttons for each language
	var button_group: ButtonGroup = system_language.button_group
	for locale in Global.loaded_locales:  # Create radiobuttons for each language
		var button := CheckBox.new()
		button.text = Global.LANGUAGES_DICT[locale][0] + " [%s]" % [locale]
		button.name = Global.LANGUAGES_DICT[locale][1]
		button.tooltip_text = Global.LANGUAGES_DICT[locale][1]
		button.mouse_default_cursor_shape = Control.CURSOR_POINTING_HAND
		button.button_group = button_group
		button.size_flags_horizontal = Control.SIZE_SHRINK_BEGIN
		if locale == TranslationServer.get_locale():
			button.button_pressed = true
		language.add_child(button)
		button.pressed.connect(_on_language_pressed.bind(button.get_index()))

	_add_fonts()
	_update_themes()

	for pref in preferences:
		if not right_side.has_node(pref.node_path):
			continue
		var node := right_side.get_node(pref.node_path)
		var restore_default_button := RestoreDefaultButton.new()
		restore_default_button.setting_name = pref.prop_name
		restore_default_button.value_type = pref.value_type
		restore_default_button.default_value = pref.default_value
		restore_default_button.require_restart = pref.require_restart
		restore_default_button.node = node
		pref.default_button = restore_default_button
		if pref.node_path in ["%ShrinkSlider", "%FontSizeSlider"]:
			# Add the default button to the shrink slider's grandparent
			var node_position := node.get_parent().get_index()
			node.get_parent().get_parent().add_child(restore_default_button)
			node.get_parent().get_parent().move_child(restore_default_button, node_position)
		else:
			var node_position := node.get_index()
			node.get_parent().add_child(restore_default_button)
			node.get_parent().move_child(restore_default_button, node_position)

		var callable := pref.callable
		if not callable.is_valid():
			callable = _on_Preference_value_changed
		callable = callable.bind(pref, restore_default_button)
		match pref.value_type:
			"button_pressed":
				node.toggled.connect(callable)
			"value":
				node.value_changed.connect(callable)
			"color":
				node.get_picker().presets_visible = false
				node.color_changed.connect(callable)
			"selected":
				node.item_selected.connect(callable)
			"text":
				node.text_changed.connect(callable)

		var value = Global.get(pref.prop_name)
		if node is OptionButton:
			var item_index = node.get_item_index(value)
			node.set(pref.value_type, item_index)
		else:
			node.set(pref.value_type, value)
		var is_default: bool = value == pref.default_value
		# This is needed because color_changed doesn't fire if the color changes in code
		if typeof(value) == TYPE_VECTOR2 or typeof(value) == TYPE_COLOR:
			is_default = value.is_equal_approx(pref.default_value)
		restore_default_button.set_disabled_status(is_default)
	_on_theme_switched()
	_hide_legacy_custom_theme_controls()
	if OS.get_name() == "iOS":
		_hide_ipad_desktop_only_controls()
	SteamManager.set_achievement("ACH_PREFERENCES")


func _on_Preference_value_changed(value, pref: Preference, button: RestoreDefaultButton) -> void:
	var prop := pref.prop_name
	var default_value = pref.default_value
	var node := right_side.get_node(pref.node_path)
	if node is OptionButton:
		value = node.get_item_id(value)
	Global.set(prop, value)
	if prop == "theme_font_index":
		var available_font_names := Global.get_available_font_names()
		if value >= 0 and value < available_font_names.size():
			Global.config_cache.set_value(
				"preferences", "theme_font_name", available_font_names[value]
			)
	if not pref.require_restart:
		Global.config_cache.set_value("preferences", prop, value)
	preference_update(pref.require_restart)
	var disable: bool = Global.get(prop) == default_value
	if typeof(value) == TYPE_COLOR:
		disable = Global.get(prop).is_equal_approx(default_value)
	button.set_disabled_status(disable)


## Add fonts to the font option button.
func _add_fonts() -> void:
	%FontOptionButton.clear()
	for font_name in Global.get_available_font_names():
		%FontOptionButton.add_item(font_name)
	%FontOptionButton.select(Global.theme_font_index)


func _update_themes(_theme: Theme = null) -> void:
	theme_preset_option_button.clear()
	for i in Themes.themes.size():
		if not Themes.is_phosprite_theme_index(i):
			continue
		var theme_var := Themes.themes[i]
		theme_preset_option_button.add_item(tr(theme_var.get_name()), i)
	var idx := theme_preset_option_button.get_item_index(Global.theme_preset_index)
	if idx < 0 and theme_preset_option_button.item_count > 0:
		idx = 0
	if idx >= 0:
		theme_preset_option_button.select(idx)


func _on_theme_switched() -> void:
	_ipad_refresh_pixel_ui_controls()
	if Global.theme_preset_index == Themes.CUSTOM_THEME_INDEX:
		return
	var theme_color_preferences: Array[Preference] = [
		pref_theme_base_color, pref_theme_accent_color, pref_theme_color_contrast
	]
	for pref in theme_color_preferences:
		var value = Global.get(pref.prop_name)
		_on_Preference_value_changed(value, pref, pref.default_button)
		var node := right_side.get_node(pref.node_path)
		pref.default_value = value
		pref.default_button.default_value = pref.default_value
		pref.default_button.set_disabled_status(true)
		if node is ValueSlider:
			node.set_value_no_signal_update_display(value)
		else:
			node.set(pref.value_type, value)


func preference_update(require_restart := false) -> void:
	if require_restart:
		must_restart.visible = true
		return


func _on_PreferencesDialog_about_to_show() -> void:
	add_tabs(false)
	if OS.get_name() != "iOS":
		list.grab_focus.call_deferred()


func add_tabs(changed_language := false) -> void:
	if OS.get_name() == "iOS":
		_filter_ipad_navigation(search_line_edit.text)
		return
	for item in content_list:
		list.add_item(" " + tr(item))

	var language_index := content_list.find("Language")
	list.select(language_index if changed_language else selected_item)
	autosave_interval.suffix = tr("minute(s)")


func _on_PreferencesDialog_visibility_changed() -> void:
	if not visible:
		list.clear()
		Global.dialog_open(false)
		Global.config_cache.save(Global.CONFIG_PATH)


func _on_search_line_edit_text_changed(new_text: String) -> void:
	if OS.get_name() == "iOS":
		_filter_ipad_navigation(new_text)
		return
	if new_text.is_empty():
		# If the text is empty/the search bar gets cleared.
		get_tree().call_group(&"HeaderLabels", &"show")
		for pref in preferences:
			if not right_side.has_node(pref.node_path):
				continue
			var node := right_side.get_node(pref.node_path)
			_show_node_when_searching(node, new_text)
		for pref in grid_options.grid_preferences:
			if not grid_options.has_node(pref.node_path):
				continue
			var node := grid_options.get_node(pref.node_path)
			_show_node_when_searching(node, new_text)
		_show_node_when_searching(grid_options.grids_count_slider, new_text)
		_show_node_when_searching(grid_options.grids_select_container, new_text)
		_on_List_item_selected(selected_item)
		return

	# When the search bar has text, show relevant nodes.
	for child in right_side.get_children():
		child.visible = true
	language.visible = false
	shortcuts.get_parent().visible = false
	extensions.visible = false
	reset_category.visible = false
	get_tree().call_group(&"HeaderLabels", &"hide")
	for pref in preferences:
		if not right_side.has_node(pref.node_path):
			continue
		var node := right_side.get_node(pref.node_path)
		_show_node_when_searching(node, new_text)
	for pref in grid_options.grid_preferences:
		if not grid_options.has_node(pref.node_path):
			continue
		var node := grid_options.get_node(pref.node_path)
		_show_node_when_searching(node, new_text)
	_show_node_when_searching(grid_options.grids_count_slider, new_text)
	_show_node_when_searching(grid_options.grids_select_container, new_text)


func _show_node_when_searching(node: Control, search_text: String) -> void:
	var node_index := node.get_index()
	var node_parent := node.get_parent()
	var default_button := node_parent.get_child(node_index - 1)
	var label := node_parent.get_child(node_index - 2)
	if node_parent.get_child_count() < 3 and label is not Label:
		var node_parent_index := node_parent.get_index()
		node = node_parent
		default_button = node_parent.get_parent().get_child(node_parent_index - 1)
		label = node_parent.get_parent().get_child(node_parent_index - 2)
	var show_node := true
	if not search_text.is_empty():
		var translated_label := tr(label.text) if label is Label else ""
		show_node = (
			_text_matches_search(node.name, search_text)
			or (
				label is Label
				and (
					_text_matches_search(label.text, search_text)
					or _text_matches_search(translated_label, search_text)
				)
			)
		)
	node.visible = show_node
	default_button.visible = node.visible
	label.visible = node.visible


func _on_List_item_selected(index: int) -> void:
	if OS.get_name() == "iOS":
		if index >= 0 and index < _ipad_filtered_categories.size():
			_show_ipad_settings_category(_ipad_filtered_categories[index])
		return
	if not search_line_edit.text.is_empty():
		search_line_edit.clear()
	selected_item = index
	for child in right_side.get_children():
		child.visible = child.name == content_list[index]


## The iPad navigation groups existing preference controls without reparenting them.
## Their node paths remain stable for settings persistence and reset buttons.
func _setup_ipad_settings_pages() -> void:
	size = Vector2i(960, 620)
	# Keep the visual scale control visible above the legacy Interface page.
	# Its preview remains usable while the modal settings window covers the Workspace.
	var pixel_page := _new_ipad_settings_page("iPadPixelUISettings")
	_ipad_add_heading(pixel_page, tr("Pixel UI Thickness"))
	_ipad_pixel_unit_select = OptionButton.new()
	_ipad_pixel_unit_select.name = &"PixelUIUnitOption"
	for unit in [1, 2, 3]:
		_ipad_pixel_unit_select.add_item("%dpx" % unit, unit)
	_ipad_pixel_unit_select.item_selected.connect(_ipad_change_pixel_ui_unit)
	pixel_page.add_child(_ipad_pixel_unit_select)
	var pixel_hint := Label.new()
	pixel_hint.text = tr(
		"Pixel outlines, staircase corners and hard shadows. Phosprite themes only."
	)
	pixel_hint.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	pixel_page.add_child(pixel_hint)
	_ipad_pixel_style_preview = PanelContainer.new()
	_ipad_pixel_style_preview.name = &"PixelUIComparisonPreview"
	_ipad_pixel_style_preview.custom_minimum_size = Vector2(240, 72)
	_ipad_pixel_style_preview_label = Label.new()
	_ipad_pixel_style_preview_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_ipad_pixel_style_preview_label.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	_ipad_pixel_style_preview.add_child(_ipad_pixel_style_preview_label)
	pixel_page.add_child(_ipad_pixel_style_preview)
	_ipad_refresh_pixel_ui_controls()
	var project_page := _new_ipad_settings_page("CurrentProjectSettings")
	_ipad_add_action(project_page, tr("Project Properties"), _ipad_show_project_properties)
	_ipad_add_heading(project_page, tr("Project Color Mode"))
	_ipad_color_mode_select = OptionButton.new()
	_ipad_color_mode_select.add_item("RGBA", 0)
	_ipad_color_mode_select.add_item("Indexed", 1)
	_ipad_color_mode_select.item_selected.connect(_ipad_change_project_color_mode)
	project_page.add_child(_ipad_color_mode_select)

	var canvas_page := _new_ipad_settings_page("iPadCanvasDisplay")
	_ipad_add_heading(canvas_page, tr("Canvas Display"))
	_ipad_add_view_toggle(canvas_page, tr("Show Pixel Indices"), Global.ViewMenu.SHOW_PIXEL_INDICES)
	_ipad_add_view_toggle(
		canvas_page, tr("Show Reference Images"), Global.ViewMenu.SHOW_REFERENCE_IMAGES
	)
	_ipad_add_view_toggle(
		canvas_page, tr("Display Layer Effects"), Global.ViewMenu.DISPLAY_LAYER_EFFECTS
	)
	_ipad_add_action(canvas_page, tr("Tile Mode Offsets"), _ipad_open_tile_offsets)

	var workspace_page := _new_ipad_settings_page("WorkspaceSettings")
	_ipad_add_heading(workspace_page, tr("UI Layout"))
	_ipad_profile_segment = HBoxContainer.new()
	_ipad_profile_segment.name = &"iPadProfileSegment"
	_ipad_profile_segment.add_theme_constant_override(&"separation", 4)
	workspace_page.add_child(_ipad_profile_segment)
	for id in [1, 3, 4]:
		var button := Button.new()
		button.name = StringName("ProfileUI%d" % id)
		button.toggle_mode = true
		button.custom_minimum_size.y = 40.0
		button.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		button.text = _ipad_profile_title(id)
		button.expand_icon = false
		button.pressed.connect(_ipad_change_ui_profile_id.bind(id))
		_ipad_profile_buttons[id] = button
		_ipad_profile_segment.add_child(button)
	_ipad_profile_select = OptionButton.new()
	for id in [1, 3, 4]:
		_ipad_profile_select.add_item("UI%d" % id, id)
	_ipad_profile_select.item_selected.connect(_ipad_change_ui_profile)
	workspace_page.add_child(_ipad_profile_select)
	if not Themes.theme_switched.is_connected(_refresh_ipad_profile_segment):
		Themes.theme_switched.connect(_refresh_ipad_profile_segment)
	if not Global.pixel_ui_unit_changed.is_connected(_refresh_ipad_profile_segment):
		Global.pixel_ui_unit_changed.connect(_refresh_ipad_profile_segment)
	_refresh_ipad_profile_segment()
	_ipad_add_heading(workspace_page, tr("Layout Presets"))
	_ipad_workspace_layouts = MenuButton.new()
	_ipad_workspace_layouts.text = tr("Choose or Manage Layout")
	_ipad_workspace_layouts.get_popup().id_pressed.connect(_ipad_select_layout_preset)
	workspace_page.add_child(_ipad_workspace_layouts)
	_ipad_add_heading(workspace_page, tr("Panels"))
	_ipad_workspace_panels = VBoxContainer.new()
	workspace_page.add_child(_ipad_workspace_panels)

	var help_page := _new_ipad_settings_page("iPadHelp")
	_ipad_add_action(help_page, tr("About Phosprite"), _ipad_show_about)

	_ipad_add_category("Project", ["CurrentProjectSettings", "Attribution"])
	_ipad_add_category("Canvas & Display", ["Canvas", "iPadCanvasDisplay"])
	_ipad_add_category("Workspace & Panels", ["WorkspaceSettings"])
	_ipad_add_category("Tools & Input", ["Tools", "Selection"])
	_ipad_add_category("Animation & Layers", ["Timeline"])
	_ipad_add_category("Interface & Appearance", ["iPadPixelUISettings", "Interface", "Language"])
	_ipad_add_category("Advanced & System", ["Performance", "Reset"])
	_ipad_add_category("Help & About", ["iPadHelp"])
	_disable_ipad_button_focus(right_side)


func _disable_ipad_button_focus(node: Node) -> void:
	for child in node.get_children():
		if child is BaseButton:
			(child as BaseButton).focus_mode = Control.FOCUS_NONE
		_disable_ipad_button_focus(child)


func _new_ipad_settings_page(page_name: String) -> VBoxContainer:
	var page := VBoxContainer.new()
	page.name = page_name
	page.add_theme_constant_override("separation", 12)
	right_side.add_child(page)
	return page


func _ipad_add_heading(page: VBoxContainer, title: String) -> void:
	var heading := Label.new()
	heading.text = title
	page.add_child(heading)


func _ipad_add_action(page: VBoxContainer, label: String, action: Callable) -> void:
	var button := Button.new()
	button.text = label
	button.size_flags_horizontal = Control.SIZE_SHRINK_BEGIN
	button.custom_minimum_size.y = 40.0
	button.pressed.connect(action)
	page.add_child(button)


func _ipad_add_view_toggle(page: VBoxContainer, title: String, id: int) -> void:
	var toggle := CheckBox.new()
	toggle.text = title
	toggle.toggled.connect(_ipad_change_view_setting.bind(id))
	_ipad_view_toggles[id] = toggle
	page.add_child(toggle)


func _ipad_change_view_setting(_enabled: bool, id: int) -> void:
	_ipad_invoke_top_menu(&"view_menu_id_pressed", id)
	_refresh_ipad_canvas_settings()


func _refresh_ipad_canvas_settings() -> void:
	var states := {
		Global.ViewMenu.SHOW_PIXEL_INDICES: Global.show_pixel_indices,
		Global.ViewMenu.SHOW_REFERENCE_IMAGES: Global.show_reference_images,
		Global.ViewMenu.DISPLAY_LAYER_EFFECTS: Global.display_layer_effects,
	}
	for id in states:
		var toggle := _ipad_view_toggles.get(id) as CheckBox
		if toggle != null:
			toggle.set_pressed_no_signal(states[id])


func _ipad_open_tile_offsets() -> void:
	_ipad_invoke_top_menu(&"view_menu_id_pressed", Global.ViewMenu.TILE_MODE_OFFSETS)


func _ipad_change_pixel_ui_unit(index: int) -> void:
	if not is_instance_valid(_ipad_pixel_unit_select):
		return
	Global.pixel_ui_unit = _ipad_pixel_unit_select.get_item_id(index)
	Global.config_cache.set_value("preferences", "pixel_ui_unit", Global.pixel_ui_unit)
	Global.config_cache.save(Global.CONFIG_PATH)
	_ipad_refresh_pixel_ui_controls()


func _ipad_refresh_pixel_ui_controls() -> void:
	if not is_instance_valid(_ipad_pixel_unit_select):
		return
	var index := _ipad_pixel_unit_select.get_item_index(Global.pixel_ui_unit)
	if index >= 0:
		_ipad_pixel_unit_select.select(index)
	if not is_instance_valid(_ipad_pixel_style_preview):
		return
	var mode := PixelTokens.detect_mode(Global.theme_base_color, Global.theme_accent_color)
	if mode == PixelTokens.LEGACY:
		mode = PixelTokens.SUNNY
	var style := PixelStyle.make_style(
		PixelTokens.TIER_L,
		PixelTokens.color(mode, &"panel_surface"),
		PixelTokens.color(mode, &"outline_ink"),
		PixelTokens.color(mode, &"pixel_shadow"),
		true,
		Global.pixel_ui_unit
	)
	if style != null:
		_ipad_pixel_style_preview.add_theme_stylebox_override(&"panel", style)
	_ipad_pixel_style_preview_label.text = "%dpx  ·  Aa 123 中文" % Global.pixel_ui_unit


func _ipad_add_category(title: String, pages: Array[String]) -> void:
	_ipad_categories.append({"title": title, "pages": pages})
	content_list.append(title)


func _filter_ipad_navigation(query: String) -> void:
	list.clear()
	_ipad_filtered_categories.clear()
	for index in _ipad_categories.size():
		var category := _ipad_categories[index]
		var title := str(category["title"])
		var matches := _ipad_category_matches_query(category, query)
		if matches:
			_ipad_filtered_categories.append(index)
			list.add_item(" " + tr(title))
	if not _ipad_filtered_categories.is_empty():
		var filtered_index := _ipad_filtered_categories.find(selected_item)
		if filtered_index < 0:
			filtered_index = 0
		list.select(filtered_index)
		_show_ipad_settings_category(_ipad_filtered_categories[filtered_index])
	else:
		for child in right_side.get_children():
			child.visible = false


static func _text_matches_search(haystack: String, needle: String) -> bool:
	var clean_needle := needle.strip_edges()
	if clean_needle.is_empty():
		return true
	if haystack.is_empty():
		return false
	return haystack.containsn(clean_needle) or clean_needle.is_subsequence_ofn(haystack)


func _control_tree_matches_search(root: Node, needle: String) -> bool:
	if not is_instance_valid(root):
		return false
	if root is Control and not (root as Control).visible:
		return false
	if root is Label:
		var lbl_text := (root as Label).text
		if _text_matches_search(lbl_text, needle) or _text_matches_search(tr(lbl_text), needle):
			return true
	if root is Button:
		var btn_text := (root as Button).text
		if _text_matches_search(btn_text, needle) or _text_matches_search(tr(btn_text), needle):
			return true
	if root is OptionButton:
		var opt := root as OptionButton
		for item_idx in range(opt.item_count):
			var item_text := opt.get_item_text(item_idx)
			if (
				_text_matches_search(item_text, needle)
				or _text_matches_search(tr(item_text), needle)
			):
				return true
	for child in root.get_children():
		if _control_tree_matches_search(child, needle):
			return true
	return false


func _ipad_category_matches_query(category: Dictionary, query: String) -> bool:
	var clean_query := query.strip_edges()
	if clean_query.is_empty():
		return true
	var title := str(category.get("title", ""))
	if _text_matches_search(title, clean_query) or _text_matches_search(tr(title), clean_query):
		return true
	var synonyms: Array = IPAD_SEARCH_SYNONYMS.get(title, [])
	for keyword in synonyms:
		if _text_matches_search(str(keyword), clean_query):
			return true
	var pages: Array = category.get("pages", [])
	for pref in preferences:
		if not right_side.has_node(pref.node_path):
			continue
		var pref_node := right_side.get_node(pref.node_path) as Control
		if pref_node != null and not pref_node.visible:
			continue
		for page_name in pages:
			if pref.node_path.begins_with(str(page_name) + "/"):
				if _text_matches_search(pref.prop_name, clean_query):
					return true
				break
	for page_name in pages:
		var page_node := right_side.get_node_or_null(NodePath(str(page_name)))
		if page_node != null:
			# 临时评估分类下页面控件：页面可能因当前未选中分类而 visible=false，但内部已隐藏桌面子项仍保持 false
			for child in page_node.get_children():
				if _control_tree_matches_search(child, clean_query):
					return true
	return false


func _show_ipad_settings_category(index: int) -> void:
	if index < 0 or index >= _ipad_categories.size():
		return
	selected_item = index
	var pages: Array = _ipad_categories[index]["pages"]
	for child in right_side.get_children():
		child.visible = child.name in pages
	if index == 0:
		_refresh_ipad_project_settings()
	elif index == 1:
		_refresh_ipad_canvas_settings()
	elif index == 2:
		_refresh_ipad_workspace_settings()


func _ipad_top_menu() -> Control:
	return Global.top_menu_container as Control


func _ipad_invoke_top_menu(method: StringName, id: int) -> void:
	var top := _ipad_top_menu()
	if is_instance_valid(top):
		top.call(method, id)


func _ipad_show_project_properties() -> void:
	_ipad_invoke_top_menu(&"project_menu_id_pressed", Global.ProjectMenu.PROJECT_PROPERTIES)


func _ipad_change_project_color_mode(index: int) -> void:
	var top := _ipad_top_menu()
	if is_instance_valid(top) and Global.current_project != null:
		top.call(&"_color_mode_submenu_id_pressed", _ipad_color_mode_select.get_item_id(index))


func _refresh_ipad_project_settings() -> void:
	if Global.current_project != null and is_instance_valid(_ipad_color_mode_select):
		_ipad_color_mode_select.select(1 if Global.current_project.is_indexed() else 0)


func _ipad_profile_title(id: int) -> String:
	match id:
		1:
			return tr("Classic Split")
		3:
			return tr("Minimal Touch")
		4:
			return tr("U-Frame Dock")
		_:
			return "UI%d" % id


func _refresh_ipad_profile_segment() -> void:
	if not is_instance_valid(_ipad_profile_segment) or not is_instance_valid(_ipad_profile_select):
		return
	var mode := Stage2Chrome.active_mode()
	var is_pixel := mode != PixelTokens.LEGACY
	_ipad_profile_segment.visible = is_pixel
	_ipad_profile_select.visible = not is_pixel
	for id in _ipad_profile_buttons:
		var button := _ipad_profile_buttons[id] as Button
		if is_pixel:
			Stage2Chrome.style_button(button, mode)
			button.text = _ipad_profile_title(id)
		else:
			Stage2Chrome.clear_button(button)
	_refresh_ipad_profile_selected_state()


func _refresh_ipad_profile_selected_state() -> void:
	if not is_instance_valid(_ipad_profile_select):
		return
	var top := _ipad_top_menu()
	if not is_instance_valid(top):
		return
	var ui: Node = top.get("main_ui")
	if ui == null:
		return
	var controller: Node = ui.get_parent().get("workspace_ui_profile_controller")
	if controller == null:
		return
	var layout_store := controller.get("store") as WorkspaceLayoutStore
	if layout_store == null:
		return
	var active_id := layout_store.get_active_layout_slot()
	var index := _ipad_profile_select.get_item_index(active_id)
	if index >= 0:
		_ipad_profile_select.select(index)
	for id in _ipad_profile_buttons:
		(_ipad_profile_buttons[id] as Button).set_pressed_no_signal(id == active_id)


func _ipad_change_ui_profile_id(id: int) -> void:
	var top := _ipad_top_menu()
	if not is_instance_valid(top):
		return
	var menu := top.get("ui_menu") as PopupMenu
	if menu != null:
		menu.id_pressed.emit(id)
	_refresh_ipad_profile_selected_state()
	_refresh_ipad_workspace_settings.call_deferred()


func _ipad_change_ui_profile(index: int) -> void:
	_ipad_change_ui_profile_id(_ipad_profile_select.get_item_id(index))


func _ipad_select_layout_preset(id: int) -> void:
	var top := _ipad_top_menu()
	if not is_instance_valid(top):
		return
	var menu := top.get("layouts_submenu") as PopupMenu
	if menu != null:
		menu.id_pressed.emit(id)
	_refresh_ipad_workspace_settings.call_deferred()


func _ipad_workspace_migration() -> WorkspaceEditorMigration:
	var top := _ipad_top_menu()
	if not is_instance_valid(top):
		return null
	var legacy := top.get("main_ui") as Node
	if legacy == null or legacy.get_parent() == null:
		return null
	return legacy.get_parent().get("workspace_migration") as WorkspaceEditorMigration


func _ipad_toggle_panel(enabled: bool, module_id: StringName) -> void:
	var migration := _ipad_workspace_migration()
	if migration != null:
		migration.set_panel_visible(module_id, enabled)
	# Restore the checkmark if the operation was rejected (e.g. by UI3).
	_ipad_update_panel_checkbox(
		module_id, migration != null and migration.is_panel_visible(module_id)
	)


func _ipad_update_panel_checkbox(module_id: StringName, visible: bool) -> void:
	for child in _ipad_workspace_panels.get_children():
		if child is CheckBox and child.get_meta(&"module_id", &"") == module_id:
			(child as CheckBox).set_pressed_no_signal(visible)
			return


func _on_ipad_panel_visibility_changed(module_id: StringName, visible: bool) -> void:
	_ipad_update_panel_checkbox(module_id, visible)


func _refresh_ipad_workspace_settings() -> void:
	var top := _ipad_top_menu()
	if not is_instance_valid(top):
		return
	var ui: Node = top.get("main_ui")
	if ui == null:
		return
	var profile_controller: Node = ui.get_parent().get("workspace_ui_profile_controller")
	if profile_controller != null:
		_refresh_ipad_profile_selected_state()
	var layouts := top.get("layouts_submenu") as PopupMenu
	var layout_target := _ipad_workspace_layouts.get_popup()
	if layouts != null:
		top.call(&"_copy_ipad_source_menu", layouts, layout_target)
	for child in _ipad_workspace_panels.get_children():
		_ipad_workspace_panels.remove_child(child)
		child.queue_free()
	var panels := top.get("panels_submenu") as PopupMenu
	var migration := _ipad_workspace_migration()
	if panels == null or migration == null:
		return
	if not migration.panel_visibility_changed.is_connected(_on_ipad_panel_visibility_changed):
		migration.panel_visibility_changed.connect(_on_ipad_panel_visibility_changed)
	for i in panels.item_count:
		if panels.is_item_separator(i):
			continue
		var module_id := panels.get_item_metadata(i) as StringName
		if module_id == &"":
			continue
		var toggle := CheckBox.new()
		toggle.focus_mode = Control.FOCUS_NONE
		toggle.text = panels.get_item_text(i)
		toggle.set_meta(&"module_id", module_id)
		toggle.set_pressed_no_signal(migration.is_panel_visible(module_id))
		toggle.toggled.connect(_ipad_toggle_panel.bind(module_id))
		_ipad_workspace_panels.add_child(toggle)


func _ipad_show_about() -> void:
	_ipad_invoke_top_menu(&"help_menu_id_pressed", Global.HelpMenu.ABOUT_PIXELORAMA)


func _hide_grid_preference_row(control_rel_path: String) -> void:
	var node := right_side.get_node_or_null(NodePath(control_rel_path)) as Control
	if node == null:
		return
	var parent := node.get_parent()
	var index := node.get_index()
	if index > 0 and parent.get_child(index - 1) is RestoreDefaultButton:
		(parent.get_child(index - 1) as Control).hide()
		if index >= 2 and parent.get_child(index - 2) is Control:
			(parent.get_child(index - 2) as Control).hide()
	elif index > 0 and parent.get_child(index - 1) is Control:
		(parent.get_child(index - 1) as Control).hide()
	node.hide()
	if index + 1 < parent.get_child_count() and parent.get_child(index + 1) is RestoreDefaultButton:
		(parent.get_child(index + 1) as Control).hide()


func _hide_legacy_custom_theme_controls() -> void:
	for rel_path in [
		"Interface/ThemeOptions/BaseColor",
		"Interface/ThemeOptions/AccentColor",
		"Interface/ThemeOptions/ContrastSlider",
	]:
		_hide_grid_preference_row(rel_path)


func _hide_ipad_desktop_only_controls() -> void:
	# Startup, Backup, Image, Extensions, and Shortcuts are hidden on iPad.
	for hidden_page in ["Startup", "Backup", "Image", "Extensions", "Shortcuts"]:
		var page_node := right_side.get_node_or_null(NodePath(hidden_page)) as Control
		if page_node != null:
			page_node.hide()
	for rel_path in [
		"Interface/InterfaceOptions/CollapseMainMenu",
		"Interface/InterfaceOptions/NativeFileDialogs",
		"Interface/InterfaceOptions/SingleWindowMode",
		"Interface/InterfaceOptions/ToolButtonSizeOptionButton",
		"Tools/ToolOptions/SingleToolModeCheckBox",
		"Tools/ToolOptions/ShareOptionsCheckBox",
		"Tools/ToolOptions/ResetSwapCheckBox",
		"Tools/ToolOptions/SwapColorWithToolCheckBox",
		"Tools/ToolOptions/LeftToolColorButton",
		"Tools/ToolOptions/RightToolColorButton",
		"Performance/PerformanceContainer/PauseAppFocus",
		"Performance/PerformanceContainer/SetFPSLimit",
		"Performance/PerformanceContainer/WindowTransparency",
		"Performance/PerformanceContainer/DummyAudioDriver",
	]:
		_hide_grid_preference_row(rel_path)
	_hide_legacy_custom_theme_controls()
	for reset_child in ["RemoveAllExtensions", "RemoveAllBackups", "ClearRecentFiles"]:
		var checkbox := right_side.get_node_or_null(NodePath("Reset/" + reset_child)) as Control
		if checkbox != null:
			checkbox.hide()


func _on_shrink_apply_button_pressed() -> void:
	Global.control.set_display_scale()
	Global.control.set_mobile_fullscreen_safe_area()
	hide()
	popup_centered_clamped(Vector2(600, 400))
	Global.dialog_open(true)
	await get_tree().process_frame
	Global.camera.fit_to_frame(Global.current_project.size)


func _on_font_size_apply_button_pressed() -> void:
	if is_instance_valid(Global.control) and Global.control.theme != null:
		Global.control.theme.default_font_size = Global.font_size
		Global.control.theme.set_font_size("font_size", "HeaderSmall", Global.font_size + 2)
	Global.config_cache.set_value("preferences", "font_size", Global.font_size)
	Global.font_size_changed.emit(Global.font_size)


func _on_language_pressed(index: int) -> void:
	var locale := OS.get_locale()
	if index > 1:
		locale = Global.loaded_locales[index - 2]
	Global.set_locale(locale)
	Global.config_cache.set_value("preferences", "locale", TranslationServer.get_locale())
	Global.config_cache.save(Global.CONFIG_PATH)

	# Update some UI elements with the new translations
	Tools.update_hint_tooltips()
	list.clear()
	add_tabs(true)


func _on_reset_button_pressed() -> void:
	$ResetOptionsConfirmation.popup_centered_clamped()


func _on_reset_options_confirmation_confirmed() -> void:
	# Clear preferences
	if %ResetPreferences.button_pressed:
		system_language.button_pressed = true
		_on_language_pressed(0)
		for pref in preferences:
			var property_name := pref.prop_name
			var default_value = pref.default_value
			if right_side.has_node(pref.node_path):
				var node := right_side.get_node(pref.node_path)
				if is_instance_valid(node):
					node.set(pref.value_type, default_value)
			Global.set(property_name, default_value)
		_on_shrink_apply_button_pressed()
		_on_font_size_apply_button_pressed()
		Global.config_cache.erase_section("preferences")
	# Clear timeline options
	if %ResetTimelineOptions.button_pressed:
		Global.animation_timeline.reset_settings()
		Global.config_cache.erase_section("timeline")
	# Clear tool options
	if %ResetAllToolOptions.button_pressed:
		Global.config_cache.erase_section("color_picker")
		Global.config_cache.erase_section("tools")
		Global.config_cache.erase_section("left_tool")
		Global.config_cache.erase_section("right_tool")
		Tools.options_reset.emit()
	# Remove all extensions
	if %RemoveAllExtensions.button_pressed:
		var extensions_node := Global.control.get_node("Extensions") as Extensions
		var extensions_list := extensions_node.extensions.duplicate()
		for extension in extensions_list:
			extensions_node.uninstall_extension(extension)
		Global.config_cache.erase_section("extensions")
	# Remove all backups
	if %RemoveAllBackups.button_pressed:
		for session_folder in DirAccess.get_directories_at(OpenSave.BACKUPS_DIRECTORY):
			var folder_path := OpenSave.BACKUPS_DIRECTORY.path_join(session_folder)
			for file in DirAccess.get_files_at(folder_path):
				var file_path := folder_path.path_join(file)
				DirAccess.remove_absolute(file_path)
			DirAccess.remove_absolute(folder_path)
	# Clear recent files list
	if %ClearRecentFiles.button_pressed:
		Global.config_cache.erase_section_key("data", "last_project_path")
		Global.config_cache.erase_section_key("data", "recent_projects")
		Global.top_menu_container.recent_projects_submenu.clear()

	Global.config_cache.save(Global.CONFIG_PATH)


func _on_theme_color_changed(value, pref: Preference, button: RestoreDefaultButton) -> void:
	Global.theme_preset_index = Themes.CUSTOM_THEME_INDEX
	Global.config_cache.set_value("preferences", "theme_preset_index", Global.theme_preset_index)
	var idx := theme_preset_option_button.get_item_index(Global.theme_preset_index)
	theme_preset_option_button.select(idx)
	_on_Preference_value_changed(value, pref, button)
