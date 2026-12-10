extends PanelContainer

const Tokens := preload("res://src/UI/DesignSystem/PhospriteTokens.gd")
const Stage4 := preload("res://src/UI/DesignSystem/PhospriteStage4Chrome.gd")
const QIcons := preload("res://src/UI/DesignSystem/PhospriteQIcons.gd")
const LEGACY_GTO_TEX := &"phosprite_legacy_gto_tex"
const LEGACY_GTO_MOD := &"phosprite_legacy_gto_mod"
const LEGACY_GTO_EXP := &"phosprite_legacy_gto_exp"
const LEGACY_GTO_STR := &"phosprite_legacy_gto_str"
const Q_ACTIVE_META := &"phosprite_q_icon_active"

@onready var grid_container: GridContainer = find_child("GridContainer")
@onready var horizontal_mirror: BaseButton = grid_container.get_node("Horizontal")
@onready var vertical_mirror: BaseButton = grid_container.get_node("Vertical")
@onready var diagonal_xy_mirror: BaseButton = grid_container.get_node("DiagonalXY")
@onready var diagonal_x_minus_y_mirror: BaseButton = grid_container.get_node("DiagonalXMinusY")
@onready var mirror_options: MenuButton = %MirrorOptions
@onready var pixel_perfect: BaseButton = grid_container.get_node("PixelPerfect")
@onready var alpha_lock: BaseButton = grid_container.get_node("AlphaLock")
@onready var dynamics: Button = $"%Dynamics"
@onready var dynamics_panel: PopupPanel = $DynamicsPanel


func _ready() -> void:
	Tools.options_reset.connect(reset_options)
	mirror_options.get_popup().id_pressed.connect(_on_mirror_options_id_pressed)
	# Timeline header now keeps only the mirror tools. The other draw settings
	# are shown in Pencil Tool Options, while their original handlers stay live.
	horizontal_mirror.button_pressed = Tools.horizontal_mirror
	vertical_mirror.button_pressed = Tools.vertical_mirror
	diagonal_xy_mirror.button_pressed = Tools.diagonal_xy_mirror
	diagonal_x_minus_y_mirror.button_pressed = Tools.diagonal_x_minus_y_mirror
	pixel_perfect.button_pressed = Tools.pixel_perfect
	alpha_lock.button_pressed = Tools.alpha_locked
	if not Themes.theme_switched.is_connected(_refresh_phosprite_global_options):
		Themes.theme_switched.connect(_refresh_phosprite_global_options)
	if not Global.pixel_ui_unit_changed.is_connected(_refresh_phosprite_global_options):
		Global.pixel_ui_unit_changed.connect(_refresh_phosprite_global_options)
	_refresh_phosprite_global_options.call_deferred()


func _unhandled_key_input(event: InputEvent) -> void:
	# The original shortcuts must keep working even after their timeline
	# buttons are hidden and Pencil exposes the visible controls instead.
	if event.is_action_pressed(&"pixel_perfect"):
		pixel_perfect.button_pressed = not pixel_perfect.button_pressed
		get_viewport().set_input_as_handled()
	elif event.is_action_pressed(&"alpha_lock"):
		alpha_lock.button_pressed = not alpha_lock.button_pressed
		get_viewport().set_input_as_handled()


func reset_options() -> void:
	horizontal_mirror.button_pressed = false
	vertical_mirror.button_pressed = false
	pixel_perfect.button_pressed = false
	alpha_lock.button_pressed = false
	Tools.dynamics_enabled = false
	Global.config_cache.set_value("tools", "dynamics_enabled", false)
	hide_dynamics()
	Tools.draw_options_changed.emit()


func _on_resized() -> void:
	if is_instance_valid(grid_container):
		grid_container.columns = 5


func _on_Horizontal_toggled(toggled_on: bool) -> void:
	Tools.horizontal_mirror = toggled_on
	Global.config_cache.set_value("tools", "horizontal_mirror", toggled_on)
	Global.show_y_symmetry_axis = toggled_on
	Global.current_project.y_symmetry_axis.visible = (
		Global.show_y_symmetry_axis and Global.show_guides
	)

	var texture_button: TextureRect = horizontal_mirror.get_node("TextureRect")
	var file_name := "horizontal_mirror_on.png"
	if not toggled_on:
		file_name = "horizontal_mirror_off.png"
	Global.change_button_texturerect(texture_button, file_name)
	_refresh_phosprite_global_options()


func _on_Vertical_toggled(toggled_on: bool) -> void:
	Tools.vertical_mirror = toggled_on
	Global.config_cache.set_value("tools", "vertical_mirror", toggled_on)
	Global.show_x_symmetry_axis = toggled_on
	# If the button is not pressed but another button is, keep the symmetry guide visible
	Global.current_project.x_symmetry_axis.visible = (
		Global.show_x_symmetry_axis and Global.show_guides
	)

	var texture_button: TextureRect = vertical_mirror.get_node("TextureRect")
	var file_name := "vertical_mirror_on.png"
	if not toggled_on:
		file_name = "vertical_mirror_off.png"
	Global.change_button_texturerect(texture_button, file_name)
	_refresh_phosprite_global_options()


func _on_diagonal_xy_toggled(toggled_on: bool) -> void:
	Tools.diagonal_xy_mirror = toggled_on
	Global.config_cache.set_value("tools", "diagonal_xy_mirror", toggled_on)
	Global.show_xy_symmetry_axis = toggled_on
	# If the button is not pressed but another button is, keep the symmetry guide visible
	Global.current_project.diagonal_xy_symmetry_axis.visible = (
		Global.show_xy_symmetry_axis and Global.show_guides
	)

	var texture_button: TextureRect = diagonal_xy_mirror.get_node("TextureRect")
	var file_name := "xy_mirror_on.png"
	if not toggled_on:
		file_name = "xy_mirror_off.png"
	Global.change_button_texturerect(texture_button, file_name)


func _on_diagonal_x_minus_y_toggled(toggled_on: bool) -> void:
	Tools.diagonal_x_minus_y_mirror = toggled_on
	Global.config_cache.set_value("tools", "diagonal_x_minus_y_mirror", toggled_on)
	Global.show_x_minus_y_symmetry_axis = toggled_on
	# If the button is not pressed but another button is, keep the symmetry guide visible
	Global.current_project.diagonal_x_minus_y_symmetry_axis.visible = (
		Global.show_x_minus_y_symmetry_axis and Global.show_guides
	)

	var texture_button: TextureRect = diagonal_x_minus_y_mirror.get_node("TextureRect")
	var file_name := "x_minus_y_mirror_on.png"
	if not toggled_on:
		file_name = "x_minus_y_mirror_off.png"
	Global.change_button_texturerect(texture_button, file_name)


func _on_PixelPerfect_toggled(button_pressed: bool) -> void:
	Tools.pixel_perfect = button_pressed
	Global.config_cache.set_value("tools", "pixel_perfect", button_pressed)
	var texture_button: TextureRect = pixel_perfect.get_node("TextureRect")
	var file_name := "pixel_perfect_on.png"
	if !button_pressed:
		file_name = "pixel_perfect_off.png"
	Global.change_button_texturerect(texture_button, file_name)
	_refresh_phosprite_global_options()
	Tools.draw_options_changed.emit()


func _on_alpha_lock_toggled(toggled_on: bool) -> void:
	Tools.alpha_locked = toggled_on
	Global.config_cache.set_value("tools", "alpha_locked", toggled_on)
	var texture_button: TextureRect = alpha_lock.get_node("TextureRect")
	var file_name := "alpha_lock_on.png"
	if not toggled_on:
		file_name = "alpha_lock_off.png"
	Global.change_button_texturerect(texture_button, file_name)
	_refresh_phosprite_global_options()
	Tools.draw_options_changed.emit()


func _on_Dynamics_pressed() -> void:
	show_dynamics_at(dynamics)


## Keep using the existing pressure/velocity/stabilizer dialog, but anchor it
## to the Pencil settings button rather than the hidden timeline action.
func show_dynamics_at(anchor: Control) -> void:
	if anchor is BaseButton:
		BaseTool.bind_option_popup_toggle(anchor as BaseButton, dynamics_panel)
		if BaseTool.should_close_or_suppress_option_popup(dynamics_panel, anchor as BaseButton):
			return
	elif dynamics_panel.visible:
		dynamics_panel.hide()
		return
	var rect := BaseTool.compute_option_popup_rect(dynamics_panel, anchor)
	dynamics_panel.popup_on_parent(rect)


func hide_dynamics() -> void:
	if is_instance_valid(dynamics_panel) and dynamics_panel.visible:
		dynamics_panel.hide()


func _on_mirror_options_id_pressed(id: int) -> void:
	var project: Project = Global.current_project
	if id == 0:
		project.x_symmetry_point = project.size.x - 1
		project.y_symmetry_point = project.size.y - 1
		project.xy_symmetry_point = project.size * 0.5
	elif id == 1:
		project.x_symmetry_point = Global.camera.camera_screen_center.x * 2
		project.y_symmetry_point = Global.camera.camera_screen_center.y * 2
		project.xy_symmetry_point = Global.camera.camera_screen_center
	project.x_minus_y_symmetry_point = project.xy_symmetry_point
	for i in project.y_symmetry_axis.points.size():
		var new_pos := project.y_symmetry_axis.points[i]
		new_pos.x = project.x_symmetry_point / 2 + 0.5
		project.y_symmetry_axis.set_point_position(i, new_pos)
	for i in project.x_symmetry_axis.points.size():
		var new_pos := project.x_symmetry_axis.points[i]
		new_pos.y = project.y_symmetry_point / 2 + 0.5
		project.x_symmetry_axis.set_point_position(i, new_pos)

	project.diagonal_xy_symmetry_axis.set_point_position(0, Vector2(19999, -19999))
	project.diagonal_xy_symmetry_axis.set_point_position(
		1, Vector2(-19999, 19999) + project.xy_symmetry_point * 2.0
	)
	project.diagonal_x_minus_y_symmetry_axis.set_point_position(0, Vector2(-19999, -19999))
	project.diagonal_x_minus_y_symmetry_axis.set_point_position(
		1, Vector2(19999, 19999) + project.x_minus_y_symmetry_point * 2.0
	)


func _refresh_phosprite_global_options() -> void:
	if not is_node_ready():
		return
	var mode := Stage4.active_mode()
	var q_map := {
		horizontal_mirror: &"mirror_h",
		vertical_mirror: &"mirror_v",
		pixel_perfect: &"pixel_perfect",
		alpha_lock: &"alpha_lock",
	}
	for btn in [
		horizontal_mirror,
		vertical_mirror,
		diagonal_xy_mirror,
		diagonal_x_minus_y_mirror,
		mirror_options,
		pixel_perfect,
		alpha_lock,
		dynamics,
	]:
		if btn is Button:
			Stage4.style_button(btn as Button, mode)
		if not q_map.has(btn) or not is_instance_valid(btn):
			continue
		var tex_rect := btn.get_node_or_null(^"TextureRect") as TextureRect
		if tex_rect == null:
			continue
		if mode != Tokens.LEGACY:
			if not tex_rect.has_meta(LEGACY_GTO_TEX):
				tex_rect.set_meta(LEGACY_GTO_TEX, tex_rect.texture)
				tex_rect.set_meta(LEGACY_GTO_MOD, tex_rect.modulate)
				tex_rect.set_meta(LEGACY_GTO_EXP, tex_rect.expand_mode)
				tex_rect.set_meta(LEGACY_GTO_STR, tex_rect.stretch_mode)
			var q_tex := QIcons.standard_icon_1x(q_map[btn])
			if q_tex != null:
				tex_rect.set_meta(Q_ACTIVE_META, true)
				tex_rect.texture = q_tex
				tex_rect.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
				tex_rect.stretch_mode = TextureRect.STRETCH_KEEP_CENTERED
				tex_rect.modulate = Stage4.icon_tint_for_button(mode, btn as Button)
				tex_rect.texture_filter = CanvasItem.TEXTURE_FILTER_NEAREST
		elif tex_rect.has_meta(LEGACY_GTO_TEX):
			tex_rect.texture = tex_rect.get_meta(LEGACY_GTO_TEX) as Texture2D
			tex_rect.modulate = tex_rect.get_meta(LEGACY_GTO_MOD) as Color
			tex_rect.expand_mode = int(tex_rect.get_meta(LEGACY_GTO_EXP))
			tex_rect.stretch_mode = int(tex_rect.get_meta(LEGACY_GTO_STR))
			tex_rect.remove_meta(LEGACY_GTO_TEX)
			tex_rect.remove_meta(LEGACY_GTO_MOD)
			tex_rect.remove_meta(LEGACY_GTO_EXP)
			tex_rect.remove_meta(LEGACY_GTO_STR)
			tex_rect.remove_meta(Q_ACTIVE_META)
