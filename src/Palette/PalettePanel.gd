class_name PalettePanel
extends Container
# search for palette_focus_local
const CREATE_PALETTE_SCENE_PATH := "res://src/Palette/CreatePaletteDialog.tscn"
const ProjectFactoryScript := preload("res://src/ProjectLibrary/ProjectFactory.gd")
const EDIT_PALETTE_SCENE_PATH := "res://src/Palette/EditPaletteDialog.tscn"
const Tokens := preload("res://src/UI/DesignSystem/PhospriteTokens.gd")
const Stage4 := preload("res://src/UI/DesignSystem/PhospriteStage4Chrome.gd")
const QIcons := preload("res://src/UI/DesignSystem/PhospriteQIcons.gd")
const ShareService := preload("res://src/PlatformServices/ShareService.gd")
const LEGACY_PAL_TEX := &"phosprite_legacy_pal_tex"
const LEGACY_PAL_MOD := &"phosprite_legacy_pal_mod"

enum SwatchDropMode { SWAP, INSERT, COPY }

var palettes_name_id := {}
var palettes_id_name := {}

var edited_swatch_index := -1
var edited_swatch_color := Color.TRANSPARENT
var pending_add_mouse_button := -1
var sort_submenu := PopupMenu.new()

var create_palette_dialog: ConfirmationDialog:
	get:
		if not is_instance_valid(create_palette_dialog):
			create_palette_dialog = load(CREATE_PALETTE_SCENE_PATH).instantiate()
			create_palette_dialog.saved.connect(_on_create_palette_dialog_saved)
			add_child(create_palette_dialog)
		return create_palette_dialog
var edit_palette_dialog: ConfirmationDialog:
	get:
		if not is_instance_valid(edit_palette_dialog):
			edit_palette_dialog = load(EDIT_PALETTE_SCENE_PATH).instantiate()
			edit_palette_dialog.deleted.connect(_on_edit_palette_dialog_deleted)
			edit_palette_dialog.exported.connect(_on_edit_palette_dialog_exported)
			edit_palette_dialog.saved.connect(_on_edit_palette_dialog_saved)
			edit_palette_dialog.sync_requested.connect(_on_edit_palette_dialog_sync_requested)
			add_child(edit_palette_dialog)
			_apply_ios_edit_palette_policy(edit_palette_dialog)
		return edit_palette_dialog
var auto_add_colors_button: Button
var swatch_drag_mode_button: MenuButton
var swatch_drop_mode: SwatchDropMode = SwatchDropMode.SWAP
var _force_ios_palette_mode := false

@onready var palette_select := $"%PaletteSelect" as OptionButton
@onready var palette_grid := $"%PaletteGrid" as PaletteGrid

@onready var add_color_button := $"%AddColor"
@onready var delete_color_button := $"%DeleteColor"
@onready var sort_button := %Sort as MenuButton
@onready var sort_button_popup := sort_button.get_popup()
@onready var lock_grid: Button = %LockGrid

## This color picker button itself is hidden, but its popup is used to edit color swatches.
@onready var hidden_color_picker := $"%HiddenColorPickerButton" as ColorPickerButton


func _ready() -> void:
	sort_button_popup.add_check_item("Auto add new colors", 0)
	sort_submenu.add_check_item("Create a new palette", Palettes.SortOptions.NEW_PALETTE)
	sort_submenu.set_item_checked(Palettes.SortOptions.NEW_PALETTE, true)
	sort_submenu.add_item("Reverse colors", Palettes.SortOptions.REVERSE)
	sort_submenu.add_separator()
	sort_submenu.add_item("Sort by hue", Palettes.SortOptions.HUE)
	sort_submenu.add_item("Sort by saturation", Palettes.SortOptions.SATURATION)
	sort_submenu.add_item("Sort by value", Palettes.SortOptions.VALUE)
	sort_submenu.add_separator()
	sort_submenu.add_item("Sort by lightness", Palettes.SortOptions.LIGHTNESS)
	sort_submenu.add_separator()
	sort_submenu.add_item("Sort by red", Palettes.SortOptions.RED)
	sort_submenu.add_item("Sort by green", Palettes.SortOptions.GREEN)
	sort_submenu.add_item("Sort by blue", Palettes.SortOptions.BLUE)
	sort_submenu.add_item("Sort by alpha", Palettes.SortOptions.ALPHA)
	sort_button_popup.add_child(sort_submenu)
	sort_button_popup.add_submenu_node_item("Palette Sort", sort_submenu)
	lock_grid.button_pressed = Global.config_cache.get_value(
		"palettes", "palette_locked", palette_grid.grid_locked
	)

	Palettes.auto_add_colors = bool(
		Global.config_cache.get_value("palettes", "auto_add_colors", Palettes.auto_add_colors)
	)
	sort_button_popup.set_item_checked(0, Palettes.auto_add_colors)
	_install_auto_add_colors_button()
	_install_swatch_drag_mode_button()

	Palettes.palette_selected.connect(select_palette)
	Palettes.new_palette_created.connect(_new_palette_created)
	Palettes.palette_removed.connect(setup_palettes_selector)
	Palettes.new_palette_imported.connect(setup_palettes_selector)
	Global.project_switched.connect(_project_switched)
	Global.palette_panel_updated.connect(redraw_current_palette)
	Global.palette_panel_updated.connect(toggle_add_delete_buttons)
	sort_submenu.id_pressed.connect(sort_pressed)
	sort_button_popup.id_pressed.connect(
		func(id: int):
			if id == 0:
				_set_auto_add_colors(not Palettes.auto_add_colors)
	)

	setup_palettes_selector()
	redraw_current_palette()

	# Hide presets from color picker
	hidden_color_picker.get_picker().presets_visible = false
	hidden_color_picker.get_picker().visibility_changed.connect(_on_colorpicker_visibility_changed)
	if not Themes.theme_switched.is_connected(_refresh_stage4_palette_chrome):
		Themes.theme_switched.connect(_refresh_stage4_palette_chrome)
	if not Global.pixel_ui_unit_changed.is_connected(_refresh_stage4_palette_chrome):
		Global.pixel_ui_unit_changed.connect(_refresh_stage4_palette_chrome)
	_refresh_stage4_palette_chrome()


## returns same palette back if it's local, otherwise attempt to make local copy
func undo_redo_get_or_create_local_version(palette: Palette, undo_redo: UndoRedo) -> Palette:
	if not palette.is_project_palette:
		var project_palette = palette.duplicate()
		project_palette.source_palette_name = palette.name
		Palettes.undo_redo_add_palette(project_palette, false)
		undo_redo.add_do_property(
			palette_grid, "grid_window_origin", palette_grid.grid_window_origin
		)
		return project_palette
	return palette


func undo_redo_make_palette_local(palette: Palette, undo_redo: UndoRedo) -> void:
	palette.is_project_palette = true
	Palettes.undo_redo_add_palette(palette, false)
	undo_redo.add_undo_method(Palettes.palette_delete_and_reselect.bind(true, palette))


## Setup palettes selector with available palettes
func setup_palettes_selector() -> void:
	var project: Project = Global.current_project
	if project and ProjectFactoryScript.ensure_default_project_palettes(project):
		project.has_changed = true
	# Clear selector
	palettes_name_id.clear()
	palettes_id_name.clear()
	palette_select.clear()

	var overridden_global_palettes := {}
	if project:
		for project_palette in project.palettes.values():
			if not project_palette.source_palette_name.is_empty():
				overridden_global_palettes[project_palette.source_palette_name] = true

	var id := 0
	for palette_name in Palettes.palettes:
		if overridden_global_palettes.has(palette_name):
			continue
		# Add palette selector item
		palette_select.add_item(Palettes.palettes[palette_name].name, id)

		# Map palette name to item id's and otherwise
		palettes_name_id[palette_name] = id
		palettes_id_name[id] = palette_name
		id += 1
	if project:
		if project.palettes.size() > 0:
			palette_select.add_separator("")
			id += 1
		for palette_name in project.palettes:
			# Add palette selector item
			var project_palette := project.palettes[palette_name]
			var disp_name := project_palette.source_palette_name
			if disp_name.is_empty():
				disp_name = Palettes.get_name_without_suffix(project_palette.name, true)
			palette_select.add_item("%s (project palette)" % disp_name, id)

			# Map palette name to item id's and otherwise
			palettes_name_id[palette_name] = id
			palettes_id_name[id] = palette_name
			id += 1
		if not project.project_current_palette_name.is_empty():
			Palettes.select_palette(project.project_current_palette_name)


func select_palette(palette_name: String) -> void:
	var palette_id = palettes_name_id.get(palette_name)
	if palette_id != null:
		palette_select.selected = palette_id
	toggle_add_delete_buttons()


## Select and display current palette
func redraw_current_palette() -> void:
	if is_instance_valid(Palettes.current_palette):
		Palettes.select_palette(Palettes.current_palette.name)


func get_used_color_content_height() -> float:
	var scroll_container := %ScrollContainer as ScrollContainer
	var grid_top := scroll_container.position.y
	var last_color_bottom := 0.0
	for swatch in palette_grid.swatches:
		if not is_instance_valid(swatch) or swatch.empty:
			continue
		last_color_bottom = maxf(last_color_bottom, swatch.position.y + swatch.size.y)
	if last_color_bottom <= 0.0:
		last_color_bottom = minf(palette_grid.swatch_size.y, palette_grid.size.y)
	return grid_top + last_color_bottom


func toggle_add_delete_buttons() -> void:
	if not is_instance_valid(Palettes.current_palette):
		return
	add_color_button.disabled = Palettes.current_palette.is_full()
	if add_color_button.disabled:
		add_color_button.mouse_default_cursor_shape = CURSOR_FORBIDDEN
	else:
		add_color_button.mouse_default_cursor_shape = CURSOR_POINTING_HAND
	delete_color_button.disabled = Palettes.current_palette.is_empty()
	sort_button_popup.set_item_disabled(1, Palettes.current_palette.is_empty())
	if delete_color_button.disabled:
		delete_color_button.mouse_default_cursor_shape = CURSOR_FORBIDDEN
	else:
		delete_color_button.mouse_default_cursor_shape = CURSOR_POINTING_HAND


func _on_AddPalette_pressed() -> void:
	create_palette_dialog.open(Palettes.current_palette)


func _is_ios_palette_mode() -> bool:
	return _force_ios_palette_mode or OS.get_name() == "iOS"


func _apply_ios_edit_palette_policy(dialog: ConfirmationDialog) -> void:
	if not _is_ios_palette_mode() or not is_instance_valid(dialog):
		return
	var path_field := dialog.get_node_or_null(^"VBoxContainer/PaletteMetadata/Path") as Control
	var path_label := dialog.get_node_or_null(^"VBoxContainer/PaletteMetadata/PathLabel") as Control
	if is_instance_valid(path_field):
		path_field.visible = false
	if is_instance_valid(path_label):
		path_label.visible = false
	var trash_btn := dialog.get(&"trash_button") as Control
	if is_instance_valid(trash_btn):
		trash_btn.visible = false
	var export_dialog := dialog.get(&"export_file_dialog") as Window
	if is_instance_valid(export_dialog) and export_dialog.visible:
		export_dialog.hide()
	var legacy_handler := Callable(dialog, &"_on_EditPaletteDialog_custom_action")
	if dialog.custom_action.is_connected(legacy_handler):
		dialog.custom_action.disconnect(legacy_handler)
	var ios_handler := _on_ios_edit_palette_custom_action.bind(dialog)
	if not dialog.custom_action.is_connected(ios_handler):
		dialog.custom_action.connect(ios_handler)


func _on_ios_edit_palette_custom_action(action: StringName, dialog: ConfirmationDialog) -> void:
	if action == &"export":
		_share_current_palette_ios()
		return
	if is_instance_valid(dialog) and dialog.has_method(&"_on_EditPaletteDialog_custom_action"):
		dialog.call(&"_on_EditPaletteDialog_custom_action", action)


func _share_current_palette_ios() -> bool:
	if not is_instance_valid(Palettes.current_palette):
		return false
	if ShareService.reset_staging_directory() != OK:
		Global.popup_error(tr("Could not prepare palette share file."))
		return false
	var safe_name := Palettes.current_palette.name.validate_filename()
	if safe_name.is_empty():
		safe_name = "palette"
	var staged_path := ShareService.STAGING_DIRECTORY.path_join(safe_name + ".png")
	var image := Palettes.current_palette.convert_to_image()
	if image == null or image.is_empty() or image.save_png(staged_path) != OK:
		Global.popup_error(tr("Could not export palette image."))
		return false
	if not ShareService.share_file(staged_path, Palettes.current_palette.name):
		Global.popup_error(tr("Palette sharing is unavailable on this device."))
		return false
	return true


func _on_EditPalette_pressed() -> void:
	edit_palette_dialog.open(Palettes.current_palette)
	_apply_ios_edit_palette_policy(edit_palette_dialog)


func _on_PaletteSelect_item_selected(index: int) -> void:
	Palettes.select_palette(palettes_id_name.get(index))


func _on_AddColor_gui_input(event: InputEvent) -> void:
	if Palettes.is_any_palette_selected():
		if (
			event is InputEventMouseButton
			and event.pressed
			and (
				event.button_index == MOUSE_BUTTON_LEFT or event.button_index == MOUSE_BUTTON_RIGHT
			)
		):
			# Gets the grid index that corresponds to the top left of current grid window
			# Color will be added at the start of the currently scrolled part of palette
			# - not the absolute beginning of palette
			var start_index := palette_grid.convert_grid_index_to_palette_index(0)
			var new_color := Tools.get_assigned_color(event.button_index)
			_current_palette_add_color(new_color, start_index)


func _on_DeleteColor_gui_input(event: InputEvent) -> void:
	if Palettes.is_any_palette_selected():
		if event is InputEventMouseButton and event.pressed:
			var selected_color_index := Palettes.current_palette_get_selected_color_index(
				event.button_index
			)

			if selected_color_index != -1:
				_current_palette_undo_redo_remove_color(selected_color_index)


func sort_pressed(id: Palettes.SortOptions) -> void:
	var new_palette := sort_submenu.is_item_checked(Palettes.SortOptions.NEW_PALETTE)
	if id == Palettes.SortOptions.NEW_PALETTE:
		sort_submenu.set_item_checked(Palettes.SortOptions.NEW_PALETTE, not new_palette)
		return

	# Make duplicates if required
	var action_name := "Sort Palette"
	var palette_to_sort := Palettes.current_palette
	var undo_redo := (Global.current_project as Project).undo_redo
	var undo_redo_action_created := false
	if new_palette:
		palette_to_sort = palette_to_sort.duplicate()
		if Global.global_palettes_readonly or Palettes.current_palette.is_project_palette:
			undo_redo.create_action(action_name)
			undo_redo_action_created = true
			Palettes.undo_redo_add_palette(palette_to_sort, false)
			undo_redo.add_undo_method(
				Palettes.palette_delete_and_reselect.bind(true, palette_to_sort)
			)
		else:
			Palettes.copy_current_palette()
			# This line is not really needed but it's good to mention current_palette has changed.
			palette_to_sort = Palettes.current_palette

	# Start sorting
	if palette_to_sort.is_project_palette:
		if not undo_redo_action_created:
			# Create action if it wasn't created during previous section.
			undo_redo.create_action(action_name)
		if not new_palette:  # Duplicate project data if we didn't just create palette
			var old_colors := Palette.duplicate_color_data(palette_to_sort.colors)
			undo_redo.add_undo_method(palette_to_sort.set_color_data.bind(old_colors))
			undo_redo.add_undo_method(redraw_current_palette)
		undo_redo.add_do_method(Palettes.sort_colors.bind(id, palette_to_sort))
		undo_redo.add_do_method(redraw_current_palette)
		commit_undo()
	else:
		Palettes.sort_colors(id)
		redraw_current_palette()


func _on_lock_grid_toggled(toggled_on: bool) -> void:
	palette_grid.grid_locked = toggled_on
	var texture_button: TextureRect = lock_grid.get_node("TextureRect")
	var file_name := "lock.png"
	if not toggled_on:
		file_name = "unlock.png"
	Global.change_button_texturerect(texture_button, file_name)
	_refresh_stage4_palette_chrome()
	Global.config_cache.set_value("palettes", "palette_locked", toggled_on)


func _on_create_palette_dialog_saved(
	preset: int,
	palette_name: String,
	comment: String,
	width: int,
	height: int,
	add_alpha_colors: bool,
	colors_from: int,
	is_global: bool
) -> void:
	Palettes.create_new_palette(
		preset, palette_name, comment, width, height, add_alpha_colors, colors_from, is_global
	)


func _on_edit_palette_dialog_saved(
	palette_name: String, comment: String, width: int, height: int, is_global
) -> void:
	Palettes.current_palette_edit(palette_name, comment, width, height, is_global)
	setup_palettes_selector()
	redraw_current_palette()


func _on_PaletteGrid_swatch_double_clicked(_mb: int, index: int, click_position: Vector2) -> void:
	var color := Palettes.current_palette_get_color(index)
	edited_swatch_index = index
	hidden_color_picker.color = color
	hidden_color_picker.color_changed.emit(hidden_color_picker.color)

	# Open color picker popup clamped within the visible viewport safe margins
	var popup := hidden_color_picker.get_popup()
	var popup_size := Vector2(popup.size)
	if popup_size.x <= 1.0 or popup_size.y <= 1.0:
		var min_sz := Vector2(popup.get_contents_minimum_size())
		popup_size = Vector2(maxf(min_sz.x, 300.0), maxf(min_sz.y, 400.0))
	var vp := get_viewport()
	var vp_size := vp.get_visible_rect().size if vp != null else Vector2(1024.0, 768.0)
	var desired := click_position - popup_size
	var clamped_pos := Vector2(
		clampf(desired.x, 8.0, maxf(8.0, vp_size.x - popup_size.x - 8.0)),
		clampf(desired.y, 8.0, maxf(8.0, vp_size.y - popup_size.y - 8.0)),
	)
	popup.popup_on_parent(Rect2i(Vector2i(clamped_pos), Vector2i.ONE))


func _on_PaletteGrid_swatch_dropped(s_index: int, t_index: int) -> void:
	var effective_mode := swatch_drop_mode
	if Input.is_key_pressed(KEY_SHIFT):
		effective_mode = SwatchDropMode.INSERT
	elif Input.is_key_pressed(KEY_CTRL):
		effective_mode = SwatchDropMode.COPY
	apply_swatch_drop(s_index, t_index, effective_mode)


func apply_swatch_drop(
	s_index: int, t_index: int, mode: SwatchDropMode = SwatchDropMode.SWAP
) -> bool:
	if (
		not is_instance_valid(Palettes.current_palette)
		or Global.current_project == null
		or s_index < 0
		or t_index < 0
		or s_index == t_index
	):
		return false
	if Palettes.current_palette.get_color(s_index) == null:
		return false
	var action_name := "Swatch dropped"
	var undo_redo := (Global.current_project as Project).undo_redo
	var palette_in_focus := Palettes.current_palette
	if not palette_in_focus.is_project_palette:
		palette_in_focus = palette_in_focus.duplicate()
		palette_in_focus.source_palette_name = Palettes.current_palette.name
		undo_redo.create_action(action_name)
		Palettes.undo_redo_add_palette(palette_in_focus, false)
	else:
		# It is a project palette, create action for it.
		undo_redo.create_action(action_name)
	var old_h := palette_in_focus.height
	var old_max := palette_in_focus.colors_max
	if mode == SwatchDropMode.INSERT:
		var old_colors := palette_in_focus.get_color_data()
		var old_width := palette_in_focus.width
		undo_redo.add_do_method(Palettes.palette_insert_color.bind(palette_in_focus, s_index, t_index))
		undo_redo.add_undo_method(palette_in_focus.set_color_data.bind(old_colors))
		undo_redo.add_undo_property(palette_in_focus, "width", old_width)
		undo_redo.add_undo_property(palette_in_focus, "height", old_h)
		undo_redo.add_undo_property(palette_in_focus, "colors_max", old_max)
	elif mode == SwatchDropMode.COPY:
		var old_color: Variant = palette_in_focus.get_color(t_index)
		undo_redo.add_do_method(Palettes.palette_copy_colors.bind(palette_in_focus, s_index, t_index))
		if old_color == null:
			undo_redo.add_undo_method(palette_in_focus.remove_color.bind(t_index))
			if t_index >= old_max:
				undo_redo.add_undo_property(palette_in_focus, "height", old_h)
				undo_redo.add_undo_property(palette_in_focus, "colors_max", old_max)
		else:
			undo_redo.add_undo_method(palette_in_focus.set_color.bind(t_index, old_color))
	else:
		undo_redo.add_do_method(Palettes.palette_swap_colors.bind(palette_in_focus, s_index, t_index))
		undo_redo.add_undo_method(Palettes.palette_swap_colors.bind(palette_in_focus, t_index, s_index))
		if maxi(s_index, t_index) >= old_max:
			undo_redo.add_undo_property(palette_in_focus, "height", old_h)
			undo_redo.add_undo_property(palette_in_focus, "colors_max", old_max)
	undo_redo.add_do_method(redraw_current_palette)
	undo_redo.add_undo_method(redraw_current_palette)
	commit_undo()
	return true


func _on_PaletteGrid_swatch_pressed(mouse_button: int, index: int) -> void:
	# NOTE: here index is relative to palette, not the grid
	if not Palettes.is_any_palette_selected():
		return
	var is_empty_swatch = Palettes.current_palette.get_color(index) == null
	if is_empty_swatch:
		if mouse_button != MOUSE_BUTTON_LEFT and mouse_button != MOUSE_BUTTON_RIGHT:
			return
		var new_color := Tools.get_assigned_color(mouse_button)
		# 两段式确认：首次轻点先在空位展示当前颜色与同色虚线描边预览，再次点击同一位置才正式写入
		if (
			palette_grid.pending_empty_palette_index == index
			and pending_add_mouse_button == mouse_button
		):
			palette_grid.clear_pending_empty_swatch()
			pending_add_mouse_button = -1
			_current_palette_add_color(new_color, index, mouse_button)
		else:
			pending_add_mouse_button = mouse_button
			palette_grid.set_pending_empty_swatch(index, new_color)
		return

	palette_grid.clear_pending_empty_swatch()
	pending_add_mouse_button = -1
	var old_index := Palettes.current_palette_get_selected_color_index(mouse_button)
	Palettes.current_palette_select_color(mouse_button, index)
	palette_grid.select_swatch(mouse_button, index, old_index)


func _palette_contains_color(color: Color) -> bool:
	if not is_instance_valid(Palettes.current_palette):
		return false
	for palette_color in Palettes.current_palette.colors.values():
		if palette_color.color == color:
			return true
	return false


func _on_PaletteGrid_swatch_dragged_outside(index: int) -> void:
	if not Palettes.is_any_palette_selected():
		return
	if Palettes.current_palette.get_color(index) == null:
		return
	palette_grid.clear_pending_empty_swatch()
	pending_add_mouse_button = -1
	_current_palette_undo_redo_remove_color(index)


func _on_ColorPicker_color_changed(color: Color) -> void:
	if edited_swatch_index != -1:
		edited_swatch_color = color
		palette_grid.set_swatch_color(edited_swatch_index, color)
		if (
			edited_swatch_index
			== Palettes.current_palette_get_selected_color_index(MOUSE_BUTTON_LEFT)
		):
			Tools.assign_color(color, MOUSE_BUTTON_LEFT)
		if (
			edited_swatch_index
			== Palettes.current_palette_get_selected_color_index(MOUSE_BUTTON_RIGHT)
		):
			Tools.assign_color(color, MOUSE_BUTTON_RIGHT)


func _on_colorpicker_visibility_changed() -> void:
	var undo_redo := (Global.current_project as Project).undo_redo
	if hidden_color_picker.get_picker().is_visible_in_tree():  # Editing started
		undo_redo.create_action("Change swatch color")
		var old_color := Palettes.current_palette_get_color(edited_swatch_index)
		if not Palettes.current_palette.is_project_palette:
			# Make a project-local copy before applying the edited color.
			Palettes.copy_current_palette(false)
		undo_redo.add_undo_method(
			Palettes.current_palette_set_color.bind(edited_swatch_index, old_color)
		)
		undo_redo.add_undo_method(
			palette_grid.set_swatch_color.bind(edited_swatch_index, old_color)
		)
	else:  # Editing finished
		undo_redo.add_do_method(
			Palettes.current_palette_set_color.bind(edited_swatch_index, edited_swatch_color)
		)
		undo_redo.add_do_method(
			palette_grid.set_swatch_color.bind(edited_swatch_index, edited_swatch_color)
		)
		commit_undo()


func _on_edit_palette_dialog_deleted(permanent: bool) -> void:
	if Palettes.current_palette.is_project_palette:
		var undo_redo = Global.current_project.undo_redo
		undo_redo.create_action("Remove project palette")
		undo_redo.add_do_method(Palettes.palette_delete_and_reselect)
		undo_redo.add_undo_method(
			Palettes.add_palette_as_project_palette.bind(Palettes.current_palette)
		)
		undo_redo.add_do_method(setup_palettes_selector)
		undo_redo.add_do_method(redraw_current_palette)
		undo_redo.add_undo_method(setup_palettes_selector)
		undo_redo.add_undo_method(redraw_current_palette)
		undo_redo.add_undo_method(Global.undo_or_redo.bind(true))
		undo_redo.add_do_method(Global.undo_or_redo.bind(false))
		undo_redo.commit_action()
	else:
		Palettes.palette_delete_and_reselect(permanent)
		setup_palettes_selector()
		redraw_current_palette()


func _project_switched() -> void:
	setup_palettes_selector()
	var proj_palette_name := (Global.current_project as Project).project_current_palette_name
	# Switch to the recent active project palette if it exists
	if proj_palette_name != "":
		Palettes.select_palette(proj_palette_name)
	redraw_current_palette()


func _new_palette_created() -> void:
	setup_palettes_selector()
	redraw_current_palette()


func _on_edit_palette_dialog_sync_requested() -> void:
	if Palettes.sync_project_palette_to_global():
		setup_palettes_selector()
		redraw_current_palette()


func _on_edit_palette_dialog_exported(path := "") -> void:
	var image := Palettes.current_palette.convert_to_image()
	if OS.has_feature("web"):
		JavaScriptBridge.download_buffer(
			image.save_png_to_buffer(), Palettes.current_palette.name, "image/png"
		)
	if _is_ios_palette_mode() and path.is_empty():
		_share_current_palette_ios()
		return
	if path.is_empty():
		return
	var extension := path.get_extension().to_lower()
	match extension:
		"png":
			image.save_png(path)
		"jpg", "jpeg":
			image.save_jpg(path)
		"webp":
			image.save_webp(path)
		"pal":
			Palettes.export_pal_palette(Palettes.current_palette, path)
		"gpl":
			Palettes.export_gpl(Palettes.current_palette, path)
		"json":
			Palettes.current_palette.save_to_file(path)


## Helper methods for undo/redo


func commit_undo() -> void:
	var undo_redo := (Global.current_project as Project).undo_redo
	undo_redo.add_undo_method(Global.general_undo)
	undo_redo.add_do_method(Global.general_redo)
	undo_redo.commit_action()


func _current_palette_add_color(color: Color, start_index := 0, select_mouse_button := -1) -> void:
	var palette_in_focus := Palettes.current_palette
	# Get an estimate of where the color will end up (used for undo)
	var index := start_index
	var was_full := palette_in_focus.is_full()
	var old_height := palette_in_focus.height
	var old_colors_max := palette_in_focus.colors_max
	var cols := maxi(1, palette_in_focus.width)
	var needs_expand := was_full or start_index >= old_colors_max
	var color_max: int = old_colors_max
	# 自动扩充到足以覆盖目标扩展槽位或满表下一行
	if start_index >= old_colors_max:
		@warning_ignore("integer_division")
		color_max = cols * ((start_index / cols) + 1)
	elif was_full:
		color_max = cols * (palette_in_focus.height + 1)
	for i in range(start_index, color_max):
		if not palette_in_focus.colors.has(i):
			index = i
			break
	var undo_redo := (Global.current_project as Project).undo_redo
	# Palette edits are always project-local. The shared palette file changes only via Sync.
	undo_redo.create_action("Add palette color")
	palette_in_focus = undo_redo_get_or_create_local_version(palette_in_focus, undo_redo)
	undo_redo.add_do_method(palette_in_focus.add_color.bind(color, start_index))
	undo_redo.add_undo_method(palette_in_focus.remove_color.bind(index))
	if needs_expand:
		undo_redo.add_undo_property(palette_in_focus, "height", old_height)
		undo_redo.add_undo_property(palette_in_focus, "colors_max", old_colors_max)
	undo_redo.add_do_method(redraw_current_palette)
	undo_redo.add_undo_method(redraw_current_palette)
	undo_redo.add_do_method(toggle_add_delete_buttons)
	undo_redo.add_undo_method(toggle_add_delete_buttons)
	if select_mouse_button == MOUSE_BUTTON_LEFT or select_mouse_button == MOUSE_BUTTON_RIGHT:
		undo_redo.add_do_method(
			Palettes.current_palette_select_color.bind(select_mouse_button, index)
		)
		undo_redo.add_do_method(
			palette_grid.find_and_select_color.bind(
				{"color": color, "index": index}, select_mouse_button
			)
		)
	commit_undo()


func _current_palette_undo_redo_remove_color(index := 0) -> void:
	var old_color := Palettes.current_palette_get_color(index)
	var palette_in_focus = Palettes.current_palette
	var undo_redo := (Global.current_project as Project).undo_redo
	# Palette edits are always project-local. The shared palette file changes only via Sync.
	undo_redo.create_action("Remove palette color")
	palette_in_focus = undo_redo_get_or_create_local_version(palette_in_focus, undo_redo)
	undo_redo.add_do_method(palette_in_focus.remove_color.bind(index))
	undo_redo.add_undo_method(palette_in_focus.add_color.bind(old_color, index))
	undo_redo.add_do_method(redraw_current_palette)
	undo_redo.add_do_method(toggle_add_delete_buttons)
	undo_redo.add_undo_method(redraw_current_palette)
	undo_redo.add_undo_method(toggle_add_delete_buttons)
	commit_undo()


func _install_auto_add_colors_button() -> void:
	var button_container := get_node_or_null(^"PaletteVBoxContainer/PaletteButtons")
	if not is_instance_valid(button_container) or is_instance_valid(auto_add_colors_button):
		return
	auto_add_colors_button = Button.new()
	auto_add_colors_button.name = &"AutoAddColors"
	auto_add_colors_button.toggle_mode = true
	auto_add_colors_button.focus_mode = Control.FOCUS_NONE
	auto_add_colors_button.mouse_default_cursor_shape = Control.CURSOR_POINTING_HAND
	auto_add_colors_button.custom_minimum_size = Vector2(44.0, 24.0)
	auto_add_colors_button.text = tr("Auto+")
	auto_add_colors_button.tooltip_text = tr("Auto add new colors to palette while drawing")
	auto_add_colors_button.set_pressed_no_signal(Palettes.auto_add_colors)
	auto_add_colors_button.toggled.connect(_set_auto_add_colors)
	button_container.add_child(auto_add_colors_button)
	_update_auto_add_colors_visual()


func _install_swatch_drag_mode_button() -> void:
	var button_container := get_node_or_null(^"PaletteVBoxContainer/PaletteButtons")
	if not is_instance_valid(button_container) or is_instance_valid(swatch_drag_mode_button):
		return
	swatch_drag_mode_button = MenuButton.new()
	swatch_drag_mode_button.name = &"SwatchDragMode"
	swatch_drag_mode_button.flat = false
	swatch_drag_mode_button.focus_mode = Control.FOCUS_NONE
	swatch_drag_mode_button.mouse_default_cursor_shape = Control.CURSOR_POINTING_HAND
	swatch_drag_mode_button.custom_minimum_size = Vector2(52.0, 24.0)
	swatch_drag_mode_button.tooltip_text = tr("Swatch drag action (Swap, Insert, or Copy)")
	var popup := swatch_drag_mode_button.get_popup()
	popup.add_radio_check_item(tr("Swap"), SwatchDropMode.SWAP)
	popup.add_radio_check_item(tr("Insert"), SwatchDropMode.INSERT)
	popup.add_radio_check_item(tr("Copy"), SwatchDropMode.COPY)
	popup.id_pressed.connect(_on_swatch_drag_mode_id_pressed)
	button_container.add_child(swatch_drag_mode_button)
	set_swatch_drop_mode(swatch_drop_mode)


func _on_swatch_drag_mode_id_pressed(id: int) -> void:
	set_swatch_drop_mode(id as SwatchDropMode)


func set_swatch_drop_mode(mode: SwatchDropMode) -> void:
	swatch_drop_mode = mode
	if not is_instance_valid(swatch_drag_mode_button):
		return
	match swatch_drop_mode:
		SwatchDropMode.INSERT:
			swatch_drag_mode_button.text = tr("Insert")
		SwatchDropMode.COPY:
			swatch_drag_mode_button.text = tr("Copy")
		_:
			swatch_drag_mode_button.text = tr("Swap")
	var popup := swatch_drag_mode_button.get_popup()
	for i in popup.item_count:
		popup.set_item_checked(i, popup.get_item_id(i) == int(swatch_drop_mode))
	_update_swatch_drag_mode_visual()


func _update_swatch_drag_mode_visual() -> void:
	if not is_instance_valid(swatch_drag_mode_button):
		return
	var active := swatch_drop_mode != SwatchDropMode.SWAP
	var mode := Stage4.active_mode()
	if mode != Tokens.LEGACY and active:
		swatch_drag_mode_button.modulate = Tokens.color(mode, &"accent_primary").lightened(0.18)
	elif active:
		swatch_drag_mode_button.modulate = Color(0.75, 0.92, 1.0, 1.0)
	else:
		swatch_drag_mode_button.modulate = Color.WHITE


func _set_auto_add_colors(enabled: bool) -> void:
	Palettes.auto_add_colors = enabled
	if is_instance_valid(sort_button_popup) and sort_button_popup.item_count > 0:
		sort_button_popup.set_item_checked(0, enabled)
	if is_instance_valid(auto_add_colors_button):
		auto_add_colors_button.set_pressed_no_signal(enabled)
		_update_auto_add_colors_visual()
	Global.config_cache.set_value("palettes", "auto_add_colors", enabled)


func _update_auto_add_colors_visual() -> void:
	if not is_instance_valid(auto_add_colors_button):
		return
	var active := Palettes.auto_add_colors
	var mode := Stage4.active_mode()
	if mode != Tokens.LEGACY and active:
		auto_add_colors_button.modulate = Tokens.color(mode, &"accent_primary").lightened(0.18)
	elif active:
		auto_add_colors_button.modulate = Color(0.75, 0.92, 1.0, 1.0)
	else:
		auto_add_colors_button.modulate = Color.WHITE


func _refresh_stage4_palette_chrome() -> void:
	if not is_node_ready():
		return
	var mode := Stage4.active_mode()
	Stage4.style_option(palette_select, mode)
	if is_instance_valid(auto_add_colors_button):
		Stage4.style_button(auto_add_colors_button, mode)
		_update_auto_add_colors_visual()
	if is_instance_valid(swatch_drag_mode_button):
		Stage4.style_button(swatch_drag_mode_button, mode)
		_update_swatch_drag_mode_visual()
	var edit_pal_btn := get_node_or_null(^"PaletteVBoxContainer/PaletteButtons/EditPalette")
	var add_pal_btn := get_node_or_null(^"PaletteVBoxContainer/PaletteButtons/AddPalette")
	var btn_map := {
		add_color_button: &"add_color",
		delete_color_button: &"remove_color",
		sort_button: &"sort_colors",
		lock_grid: &"lock_grid",
		edit_pal_btn: &"edit_palette",
		add_pal_btn: &"add_color",
	}
	for btn in btn_map:
		if not is_instance_valid(btn):
			continue
		Stage4.style_button(btn as Button, mode)
		var tr_node := (btn as Node).get_node_or_null(^"TextureRect") as TextureRect
		if tr_node == null:
			continue
		if mode != Tokens.LEGACY:
			if not tr_node.has_meta(LEGACY_PAL_TEX):
				tr_node.set_meta(LEGACY_PAL_TEX, tr_node.texture)
				tr_node.set_meta(LEGACY_PAL_MOD, tr_node.modulate)
				tr_node.set_meta(&"phosprite_legacy_pal_exp", tr_node.expand_mode)
				tr_node.set_meta(&"phosprite_legacy_pal_str", tr_node.stretch_mode)
			var icon_id: StringName = btn_map[btn]
			if btn == lock_grid and not lock_grid.button_pressed:
				icon_id = &"lock_open"
			if btn == edit_pal_btn or btn == add_pal_btn:
				var min_target := (
					40.0 if (OS.get_name() == "iOS" or _force_ios_palette_mode) else 36.0
				)
				var cur_min := (btn as Control).custom_minimum_size
				(btn as Control).custom_minimum_size = Vector2(
					maxf(cur_min.x, min_target), maxf(cur_min.y, min_target)
				)
			var q_tex := (
				QIcons.tool_icon_1x(&"Pencil")
				if icon_id == &"edit_palette"
				else QIcons.compact_icon_1x(icon_id)
			)
			if q_tex != null:
				tr_node.set_meta(&"phosprite_q_icon_active", true)
				tr_node.texture = q_tex
				tr_node.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
				tr_node.stretch_mode = TextureRect.STRETCH_KEEP_CENTERED
				tr_node.modulate = Stage4.icon_tint_for_button(mode, btn as BaseButton)
				tr_node.texture_filter = CanvasItem.TEXTURE_FILTER_NEAREST
		elif tr_node.has_meta(LEGACY_PAL_TEX):
			tr_node.texture = tr_node.get_meta(LEGACY_PAL_TEX) as Texture2D
			tr_node.modulate = tr_node.get_meta(LEGACY_PAL_MOD) as Color
			tr_node.expand_mode = int(tr_node.get_meta(&"phosprite_legacy_pal_exp"))
			tr_node.stretch_mode = int(tr_node.get_meta(&"phosprite_legacy_pal_str"))
			tr_node.remove_meta(LEGACY_PAL_TEX)
			tr_node.remove_meta(LEGACY_PAL_MOD)
			tr_node.remove_meta(&"phosprite_legacy_pal_exp")
			tr_node.remove_meta(&"phosprite_legacy_pal_str")
			tr_node.remove_meta(&"phosprite_q_icon_active")
	var scroll_container := get_node_or_null(^"%ScrollContainer") as ScrollContainer
	if is_instance_valid(scroll_container):
		var v_bar := scroll_container.get_v_scroll_bar()
		if is_instance_valid(v_bar):
			v_bar.custom_minimum_size.x = 6.0 if mode != PhospriteTokens.LEGACY else 0.0
