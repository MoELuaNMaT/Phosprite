extends "res://tests/test_base.gd"

const PENCIL_SOURCE := "res://src/Tools/DesignTools/Pencil.gd"
const PENCIL_SCENE := "res://src/Tools/DesignTools/Pencil.tscn"
const DIALOG_SOURCE := "res://src/UI/Dialogs/ImageEffects/AutoOutlineDialog.gd"
const DIALOG_SCENE := "res://src/UI/Dialogs/ImageEffects/AutoOutlineDialog.tscn"
const TOP_MENU_SOURCE := "res://src/UI/TopMenuContainer/TopMenuContainer.gd"
const COLOR_PICKER_SOURCE := "res://src/UI/ColorPickers/ColorPicker.gd"
const OUTLINE_SHADER := "res://src/Shaders/Effects/AutoOutline.gdshader"


func test_auto_outline_removed_from_pencil_and_moved_to_effects_menu() -> void:
	var pencil := FileAccess.get_file_as_string(PENCIL_SOURCE)
	var pencil_scene := FileAccess.get_file_as_string(PENCIL_SCENE)
	var top_menu := FileAccess.get_file_as_string(TOP_MENU_SOURCE)
	check_true(
		not pencil_scene.contains('name="AutoOutline"'),
		"Pencil options no longer embed the AutoOutline checkbox",
	)
	check_true(
		not pencil_scene.contains('name="AutoOutlineSettings"'),
		"Pencil options no longer embed the expandable AutoOutlineSettings sub-panel",
	)
	check_true(
		not pencil.contains("_sync_auto_outline_ui"),
		"Pencil script delegates Auto Outline UI to Effects menu dialog",
	)
	check_has(
		top_menu,
		'effects_menu.add_check_item(tr("Auto Outline"), EFFECTS_AUTO_OUTLINE_ID)',
		"Effects menu exposes Auto Outline below Re-apply last effect",
	)
	check_has(
		top_menu,
		'"res://src/UI/Dialogs/ImageEffects/AutoOutlineDialog.tscn", false',
		"AutoOutlineDialog opens without dark backdrop dimming",
	)
	check_has(
		top_menu,
		"EFFECTS_AUTO_OUTLINE_SETTINGS_ID",
		"Effects menu separates Auto Outline toggle from its settings dialog entry",
	)


func test_auto_outline_is_layer_scoped_and_persisted_per_layer() -> void:
	var dialog := FileAccess.get_file_as_string(DIALOG_SOURCE)
	var project := FileAccess.get_file_as_string("res://src/Classes/Project.gd")
	var layer := FileAccess.get_file_as_string("res://src/Classes/Layers/BaseLayer.gd")
	check_has(
		dialog,
		'add_do_property(_session_layer, "auto_outline_enabled", true)',
		"confirming AutoOutlineDialog commits layer-scoped UndoRedo state",
	)
	check_has(
		dialog,
		"if not layer.auto_outline_enabled:\n\t\tlayer.auto_outline_enabled = true",
		"opening AutoOutlineDialog defaults active layer outline ON for live preview",
	)
	check_has(
		dialog,
		"_revert_preview_session()",
		"canceling AutoOutlineDialog reverts active layer back to initial outline state",
	)
	check_true(
		not dialog.contains("dialog_open"),
		"AutoOutlineDialog never darkens the workspace backdrop",
	)
	check_has(
		layer,
		'"auto_outline_enabled": auto_outline_enabled',
		"enabled state saved per BaseLayer",
	)
	check_has(
		layer,
		'"auto_outline_color": auto_outline_color.to_html()',
		"outline color saved per BaseLayer",
	)
	check_has(
		layer,
		'"auto_outline_width": auto_outline_width',
		"outline width saved per BaseLayer",
	)
	check_has(
		layer,
		'"auto_outline_diagonals": auto_outline_diagonals',
		"outline neighbor mode saved per BaseLayer",
	)
	check_has(layer, "_apply_layer_auto_outline(image)", "BaseLayer applies layer-bound outline")
	check_has(layer, "self is not PixelLayer", "non-pixel layers are not outlined")
	check_true(
		not project.contains('"auto_outline_enabled": auto_outline_enabled'),
		"new serialized projects store Auto Outline per layer rather than globally",
	)


func test_auto_outline_confirmation_dialog_has_no_inner_checkbox() -> void:
	var scene := FileAccess.get_file_as_string(DIALOG_SCENE)
	check_has(
		scene,
		'[node name="AutoOutlineDialog" type="ConfirmationDialog"]',
		"AutoOutlineDialog provides Confirm and Cancel buttons",
	)
	check_true(
		not scene.contains('type="CheckBox"'),
		"AutoOutlineDialog removes the redundant inner Auto Outline checkbox",
	)
	check_has(scene, 'name="AutoOutlineSettings"', "outline settings grid is present")
	check_has(scene, 'name="Color" type="ColorPickerButton"', "outline color is editable")
	check_has(scene, "max_value = 4.0", "outline width is capped at 4px")
	check_has(scene, 'name="Shape" type="OptionButton"', "neighbor mode is selectable")


func test_legacy_project_and_effect_outlines_migrate_to_pixel_layers() -> void:
	var project := FileAccess.get_file_as_string("res://src/Classes/Project.gd")
	check_has(project, "legacy_project_outline_enabled", "legacy project-wide pxo files migrate")
	check_has(project, 'effect.name != "Auto Outline"', "legacy shader effects are recognized")
	check_has(project, "layer.effects.erase(effect)", "old duplicate outlines are removed")


func test_color_wheel_shader_inherits_backdrop_dim_modulate() -> void:
	var picker_src := FileAccess.get_file_as_string(COLOR_PICKER_SOURCE)
	var checker_shader := FileAccess.get_file_as_string(
		"res://src/Shaders/TransparentChecker.gdshader"
	)
	check_has(
		picker_src,
		"phosprite_vertex_modulate",
		"ColorPicker wheel/circle shaders multiply output by parent modulate when dimmed",
	)
	check_has(
		checker_shader,
		"COLOR *= vertex_modulate;",
		"TransparentChecker respects parent modulate when dialogs dim the workspace",
	)


func test_outline_uses_a_safe_nondestructive_render_path() -> void:
	var shader := FileAccess.get_file_as_string(OUTLINE_SHADER)
	var image_effect := FileAccess.get_file_as_string("res://src/Classes/ShaderImageEffect.gd")
	var renderer := FileAccess.get_file_as_string("res://src/Classes/AutoOutlineRenderer.gd")
	check_has(shader, "COLOR0 = texture(source_texture0, UV);", "GPU fallback copies pixels")
	check_has(image_effect, "AutoOutlineRenderer.apply(img, params)", "CPU renderer is selected")
	check_has(renderer, "var original_alpha := PackedByteArray()", "source alpha is immutable")
	check_has(renderer, "image.set_pixel(nx, ny, color)", "only the outline pixels are changed")
