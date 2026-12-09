extends Node

signal theme_added(theme: Theme)
signal theme_removed(theme: Theme)
## Emitted when the theme is switched. Unlike [signal Control.theme_changed],
## this doesn't get emitted when a stylebox of a control changes, only when the
## main theme gets switched to another.
signal theme_switched

const MAIN_THEME := preload("uid://dog5j8wjiwikc")
const PixelTokens := preload("res://src/UI/DesignSystem/PhospriteTokens.gd")
const PixelThemeBridge := preload("res://src/UI/DesignSystem/PhospriteThemeBridge.gd")
const CUSTOM_THEME_INDEX := -99999

var system_base_color := Color(DisplayServer.get_base_color(), 1.0)
var system_accent_color := Color(DisplayServer.get_accent_color(), 1.0)
var system_theme := ThemeVariation.new(MAIN_THEME, "System", system_base_color, system_accent_color)
var system_theme_index := -1
var sunny_theme_index := -1
var twilight_theme_index := -1
var themes: Array[ThemeVariation] = [
	ThemeVariation.new(MAIN_THEME, "Dark"),
	system_theme,
	ThemeVariation.new(MAIN_THEME, "Light", Color("e7f1f7"), Color("484b68")),
	ThemeVariation.new(MAIN_THEME, "Black (OLED)", Color.BLACK, Color("7c8dbf"), 0.0),
	ThemeVariation.new(MAIN_THEME, "Gray", Color("333333"), Color("a7b2ea")),
	ThemeVariation.new(MAIN_THEME, "Blue", Color("47526e"), Color("92a8e0")),
	ThemeVariation.new(MAIN_THEME, "Caramel", Color("b16832"), Color("ffcd86")),
	ThemeVariation.new(MAIN_THEME, "Purple", Color("433057"), Color("d093dd")),
	ThemeVariation.new(MAIN_THEME, "Rose", Color("a53753"), Color("f69bb2")),
]
var _initial_theme_applied := false
var _suppress_config_save := false


class ThemeVariation:
	var theme: Theme
	var name := ""
	var base_color: Color
	var accent_color: Color
	var contrast := 0.3

	func _init(
		_theme: Theme,
		_name: String,
		_base_color := Color.TRANSPARENT,
		_accent_color := Color.TRANSPARENT,
		_contrast := 0.3
	) -> void:
		theme = _theme
		name = _name
		base_color = _base_color
		accent_color = _accent_color
		contrast = _contrast

	func get_name() -> String:
		if name.is_empty():
			return theme.resource_name
		return name

	func get_base_color() -> Color:
		if base_color.is_equal_approx(Color.TRANSPARENT):
			var panel_stylebox := theme.get_stylebox(&"panel", &"Panel")
			if panel_stylebox is StyleBoxFlat:
				return Color(panel_stylebox.bg_color, 1.0)
			elif panel_stylebox is StyleBoxTexture:
				var sub_region := (panel_stylebox as StyleBoxTexture).region_rect
				var image := (panel_stylebox as StyleBoxTexture).texture.get_image()
				image = image.get_region(sub_region)
				return Color(image.get_pixel(0, 0), 1.0)
		return base_color

	func get_accent_color() -> Color:
		if accent_color.is_equal_approx(Color.TRANSPARENT):
			var button_stylebox := theme.get_stylebox(&"pressed", &"Button")
			if button_stylebox is StyleBoxFlat:
				return button_stylebox.border_color
			elif button_stylebox is StyleBoxTexture:
				var sub_region := (button_stylebox as StyleBoxTexture).region_rect
				var image := (button_stylebox as StyleBoxTexture).texture.get_image()
				image = image.get_region(sub_region)
				return image.get_pixel(0, 0)
		return accent_color

	func has_custom_colors() -> bool:
		return not (
			base_color.is_equal_approx(Color.TRANSPARENT)
			or accent_color.is_equal_approx(Color.TRANSPARENT)
		)


func is_phosprite_theme_index(index: int) -> bool:
	if index < 0 or index >= themes.size():
		return false
	var theme_var := themes[index]
	return (
		PixelTokens.detect_mode(theme_var.get_base_color(), theme_var.get_accent_color())
		!= PixelTokens.LEGACY
	)


func default_phosprite_theme_index() -> int:
	if sunny_theme_index >= 0 and sunny_theme_index < themes.size():
		return sunny_theme_index
	for i in themes.size():
		if is_phosprite_theme_index(i):
			return i
	return 0


func _ready() -> void:
	DisplayServer.set_system_theme_change_callback(_on_set_system_theme_changed)
	Global.pixel_ui_unit = Global.config_cache.get_value("preferences", "pixel_ui_unit", 2)
	if not Global.pixel_ui_unit_changed.is_connected(_on_pixel_ui_unit_changed):
		Global.pixel_ui_unit_changed.connect(_on_pixel_ui_unit_changed)
	system_theme_index = themes.find(system_theme)
	sunny_theme_index = themes.size()
	add_theme(MAIN_THEME, "Warm Paper (Phosprite)", Color("F2EFE9"), Color("E85D3F"))
	twilight_theme_index = themes.size()
	add_theme(MAIN_THEME, "Dark Cartridge (Phosprite)", Color("242220"), Color("F06D4F"))
	var theme_id: int = Global.config_cache.get_value("preferences", "theme_preset_index", -1)
	if not is_phosprite_theme_index(theme_id):
		theme_id = sunny_theme_index
	# Seed anchor colors before Main/ProjectGallery _ready() so cold-launch Frame 0
	# resolves Warm Paper / Dark Cartridge immediately with zero dark flash.
	var initial_var := themes[theme_id]
	Global.theme_base_color = initial_var.get_base_color()
	Global.theme_accent_color = initial_var.get_accent_color()
	Global.theme_color_contrast = initial_var.contrast
	Global.theme_preset_index = theme_id
	if not Global.pixelorama_has_loaded:
		await Global.pixelorama_opened
	ensure_initial_theme_applied()


func ensure_initial_theme_applied() -> void:
	if _initial_theme_applied or not is_instance_valid(Global.control):
		return
	_initial_theme_applied = true
	_suppress_config_save = true
	if not is_phosprite_theme_index(Global.theme_preset_index):
		Global.theme_preset_index = sunny_theme_index
	else:
		change_theme(Global.theme_preset_index)
	_suppress_config_save = false


func add_theme(
	theme: Theme,
	theme_name := "",
	base_color := Color.TRANSPARENT,
	accent_color := Color.TRANSPARENT,
	contrast := 0.3
) -> void:
	var theme_var := ThemeVariation.new(theme, theme_name, base_color, accent_color, contrast)
	themes.append(theme_var)
	theme_added.emit(theme)


func remove_theme(theme: Theme) -> void:
	for i in themes.size():
		var theme_var := themes[i]
		if theme_var.theme == theme:
			if i == Global.theme_preset_index:
				Global.theme_preset_index = default_phosprite_theme_index()
			themes.erase(theme_var)
	theme_removed.emit(theme)


func change_theme(id: int) -> void:
	if id != CUSTOM_THEME_INDEX and id >= 0 and id < themes.size():
		var theme_var := themes[id]
		Global.theme_base_color = theme_var.get_base_color()
		Global.theme_accent_color = theme_var.get_accent_color()
		Global.theme_color_contrast = theme_var.contrast
		apply_theme(theme_var)
	else:
		var fallback := themes[default_phosprite_theme_index()]
		Global.theme_base_color = fallback.get_base_color()
		Global.theme_accent_color = fallback.get_accent_color()
		Global.theme_color_contrast = fallback.contrast
		apply_theme(fallback)


func apply_theme(base_theme_var: ThemeVariation) -> void:
	var base_theme := base_theme_var.theme
	var theme_var := base_theme_var
	if base_theme == MAIN_THEME:
		theme_var = ThemeVariation.new(
			base_theme,
			"",
			Global.theme_base_color,
			Global.theme_accent_color,
			Global.theme_color_contrast
		)
	var theme := ThemeUtils.generate_theme(theme_var)
	var px_mode := PixelTokens.detect_mode(Global.theme_base_color, Global.theme_accent_color)
	if Global.theme_preset_index != CUSTOM_THEME_INDEX and px_mode != PixelTokens.LEGACY:
		PixelThemeBridge.apply_to_theme(theme, px_mode, Global.pixel_ui_unit)
	if Global.theme_font == null:
		Global.theme_font_index = Global.theme_font_index  # 仅字体缺失时重建回退链
	if theme.default_font != Global.theme_font:
		theme.default_font = Global.theme_font
	theme.default_font_size = Global.font_size
	theme.set_font_size("font_size", "HeaderSmall", Global.font_size + 2)
	var icon_color := theme.get_color("modulate_color", "Icons")
	Global.modulate_icon_color = icon_color

	Global.control.theme = theme
	change_clear_color()
	change_icon_colors()
	if not _suppress_config_save:
		Global.config_cache.save(Global.CONFIG_PATH)
	theme_switched.emit()


func change_clear_color() -> void:
	var clear_color: Color = Global.control.theme.get_color("clear_color", "Misc")
	if not clear_color:
		var panel_stylebox: StyleBox = Global.control.theme.get_stylebox("panel", "PanelContainer")
		if panel_stylebox is StyleBoxFlat:
			clear_color = panel_stylebox.bg_color
		else:
			clear_color = Color.GRAY
	Global.modulate_clear_color = clear_color
	RenderingServer.set_default_clear_color(Global.modulate_clear_color)


func change_icon_colors() -> void:
	for node in get_tree().get_nodes_in_group("UIButtons"):
		if node is TextureRect or node is Sprite2D or node is NinePatchRect:
			node.modulate = (
				Color.WHITE
				if node.has_meta(&"phosprite_precolored_icon")
				else Global.modulate_icon_color
			)
		elif node is TextureButton:
			node.modulate = (
				Color.WHITE
				if node.has_meta(&"phosprite_precolored_icon")
				else Global.modulate_icon_color
			)
			if node.disabled and not node is RestoreDefaultButton:
				node.modulate.a = 0.5
		elif node is Button:
			var texture: TextureRect
			for child in node.get_children():
				if child is TextureRect and child.name != "Background":
					texture = child
					break
			if is_instance_valid(texture):
				if texture.has_meta(&"phosprite_precolored_icon"):
					texture.modulate = Color.WHITE
				else:
					var tint := Global.modulate_icon_color
					if node.toggle_mode and node.button_pressed:
						var mode := PixelTokens.detect_mode(
							Global.theme_base_color, Global.theme_accent_color
						)
						if mode != PixelTokens.LEGACY:
							tint = PixelTokens.color(mode, &"text_on_accent")
					texture.modulate = tint
				if node.disabled:
					texture.modulate.a = 0.5


func get_font() -> Font:
	if Global.control.theme.has_default_font():
		return Global.control.theme.default_font
	return ThemeDB.fallback_font


func get_font_size() -> int:
	if Global.control.theme.has_default_font_size():
		return Global.control.theme.default_font_size
	return ThemeDB.fallback_font_size


func _on_set_system_theme_changed() -> void:
	system_base_color = Color(DisplayServer.get_base_color(), 1.0)
	system_accent_color = Color(DisplayServer.get_accent_color(), 1.0)
	system_theme = ThemeVariation.new(MAIN_THEME, "System", system_base_color, system_accent_color)
	themes[system_theme_index] = system_theme
	if Global.theme_preset_index == system_theme_index:
		change_theme(system_theme_index)


func _on_pixel_ui_unit_changed() -> void:
	if Global.pixelorama_has_loaded:
		change_theme(Global.theme_preset_index)
