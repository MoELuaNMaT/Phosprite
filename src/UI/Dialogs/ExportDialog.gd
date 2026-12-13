extends ConfirmationDialog

## Called when user resumes export after filename collision
signal resume_export_function
signal about_to_preview(dict: Dictionary)
signal gallery_profile_confirmed(profile: ExportProfile)
signal configured_export_finished(success: bool, project: Project)
signal configured_export_canceled(project: Project)

const SHARE_SERVICE := preload("res://src/PlatformServices/ShareService.gd")
const EXPORT_PROFILE := preload("res://src/ProjectLibrary/ExportProfile.gd")
const TRANSPARENT_CHECKER := preload("res://src/UI/Nodes/TransparentChecker.gd")
const CANVAS_VISUAL_POLICY := preload("res://src/UI/Canvas/CanvasVisualPolicy.gd")
const PREVIEW_DOCUMENT_SIZE_META := &"phosprite_export_preview_document_size"

var preview_current_frame := 0
var preview_frames: Array[Texture2D] = []

# Allow custom exporters to be added
var image_exports: Array[Export.FileFormat] = [
	Export.FileFormat.PNG,
	Export.FileFormat.WEBP,
	Export.FileFormat.JPEG,
	Export.FileFormat.SVG,
	Export.FileFormat.EXR,
	Export.FileFormat.GIF,
	Export.FileFormat.ASE,
	Export.FileFormat.APNG,
	Export.FileFormat.MP4,
	Export.FileFormat.AVI,
	Export.FileFormat.OGV,
	Export.FileFormat.MKV,
	Export.FileFormat.WEBM,
]
var spritesheet_exports: Array[Export.FileFormat] = [
	Export.FileFormat.PNG,
	Export.FileFormat.WEBP,
	Export.FileFormat.JPEG,
	Export.FileFormat.SVG,
	Export.FileFormat.EXR,
]

var _preview_images: Array[Export.ProcessedImage]
var _configured_project: Project
var _profile_only := false
var _is_initializing_export_settings := false
var _is_exporting := false
var _options_scroll: ScrollContainer
var _batch_hint_label: Label
var _ios_format_hint_label: Label
var _error_dialog: AcceptDialog
var last_export_outcome := {"ok": false, "status": "", "message": ""}
var _force_share_export_platform_for_test := false
var _share_outcome_runner: Callable

@onready var tabs: TabBar = $VBoxContainer/TabBar
@onready var previews: GridContainer = $"%Previews"

@onready var spritesheet_orientation: OptionButton = $"%Orientation"
@onready var spritesheet_lines_count: SpinBox = $"%LinesCount"
@onready var spritesheet_lines_count_label: Label = $"%LinesCountLabel"
@onready var spritesheet_layers_as_separate_files: CheckBox = %LayersAsSeparateFiles

@onready var frames_option_button: OptionButton = $"%Frames"
@onready var layers_option_button: OptionButton = $"%Layers"
@onready var options_resize: ValueSlider = $"%Resize"
@onready var dimension_label: Label = $"%DimensionLabel"
@onready var crop_image_option: OptionButton = %CropImages
@onready var erase_outside_selection: CheckBox = %EraseOutsideSelection

@onready var directory_path_label: Label = %DirectoryPathLabel
@onready var path_line_edit: LineEdit = $"%PathLineEdit"
@onready var file_format_options: OptionButton = $"%FileFormat"
@onready var options_interpolation: OptionButton = $"%Interpolation"
@onready var options_container := $VBoxContainer/VSplitContainer/VBoxContainer as VBoxContainer
@onready var preview_panel := $VBoxContainer/VSplitContainer/PreviewPanel as Panel
@onready
var file_path_container := $VBoxContainer/VSplitContainer/VBoxContainer/FilePath as HBoxContainer
@onready var file_path_label := $VBoxContainer/VSplitContainer/VBoxContainer/FilePath/Label as Label
@onready
var path_button := $VBoxContainer/VSplitContainer/VBoxContainer/FilePath/PathButton as Button
@onready var split_layers_checkbox := (
	$VBoxContainer/VSplitContainer/VBoxContainer/GridContainer/LayersContainer/SplitLayers
	as CheckBox
)
@onready var include_tags_checkbox := (
	$VBoxContainer/VSplitContainer/VBoxContainer/AdvancedOptions/GridContainer/IncludeTagsInFilename
	as CheckBox
)
@onready var multiple_dirs_checkbox := (
	get_node_or_null(
		NodePath(
			(
				"VBoxContainer/VSplitContainer/VBoxContainer/"
				+ "AdvancedOptions/GridContainer/MultipleAnimationsDirectories"
			)
		)
	)
	as CheckBox
)

@onready var file_exists_alert_popup: AcceptDialog = $FileExistsAlert
@onready var path_validation_alert_popup: AcceptDialog = $PathValidationAlert
@onready var path_dialog_popup: FileDialog = $PathDialog
@onready var export_progress_popup: Window = $ExportProgressBar
@onready var export_progress_bar := %ProgressBar as ProgressBar
@onready var frame_timer: Timer = $FrameTimer
@onready var aseprite_convert_info: ConfirmationDialog = %AsepriteConvertInfo
@onready var export_json_checkbox := %ExportJSON as CheckBox
@onready var quality_label := %QualityLabel as Label
@onready var quality_slider := %Quality as Control


## Whether the export path field holds a bare file name instead of a full path.
## Mirrors Project._uses_user_directory() so the dialog and the project agree on
## which platforms keep their documents in user://.
func _uses_bare_file_name() -> bool:
	return Project._uses_user_directory()


func _ready() -> void:
	aseprite_convert_info.confirmed.connect(_on_aseprite_convert_confirmed)
	get_ok_button().size_flags_horizontal = Control.SIZE_EXPAND_FILL
	get_cancel_button().size_flags_horizontal = Control.SIZE_EXPAND_FILL
	crop_image_option.add_item("None", Export.CropMode.NONE)
	crop_image_option.add_item("Content", Export.CropMode.CONTENT)
	crop_image_option.add_item("Selection", Export.CropMode.SELECTION)
	tabs.add_tab("Image")
	tabs.add_tab("Spritesheet")
	if OS.get_name() == "Windows":
		file_exists_alert_popup.add_button("Cancel Export", true, "cancel")
	else:
		file_exists_alert_popup.add_button("Cancel Export", false, "cancel")
		if SHARE_SERVICE.is_share_export_platform():
			# iPad chooses its destination in the native Share Sheet. Keep the
			# filename/format controls, but never expose a sandbox path or Browse.
			file_path_label.text = tr("File name:")
			path_button.hide()
			directory_path_label.hide()
			file_format_options.show()
			if is_instance_valid(export_json_checkbox):
				export_json_checkbox.disabled = true
				export_json_checkbox.text = tr("JSON unavailable for single-file sharing")
		elif OS.get_name() == "Android":
			path_dialog_popup.file_mode = FileDialog.FILE_MODE_OPEN_DIR
			directory_path_label.visible = true
		elif OS.get_name() == "Web":
			file_format_options.show()
	# TODO: Remove the loop when https://github.com/godotengine/godot/issues/92848 gets fixed.
	for dialog_child in path_dialog_popup.find_children("", "Window", true, false):
		if dialog_child is Window:
			dialog_child.always_on_top = path_dialog_popup.always_on_top
	if not canceled.is_connected(_on_dialog_canceled):
		canceled.connect(_on_dialog_canceled)
	if not path_line_edit.text_submitted.is_connected(_on_path_line_edit_submitted):
		path_line_edit.text_submitted.connect(_on_path_line_edit_submitted)
	_wrap_options_in_scroll_container()
	_ensure_status_hints()


static func compute_responsive_dialog_size(viewport_size: Vector2) -> Vector2i:
	if viewport_size.x <= 0.0 or viewport_size.y <= 0.0:
		return Vector2i(700, 626)
	return Vector2i(
		clampi(int(viewport_size.x * 0.90), 340, 720), clampi(int(viewport_size.y * 0.86), 420, 680)
	)


static func replace_export_extension(path: String, ext_string: String) -> String:
	var trimmed := path.strip_edges()
	var normalized_ext := (
		ext_string if ext_string.is_empty() or ext_string.begins_with(".") else "." + ext_string
	)
	if trimmed.is_empty():
		return normalized_ext
	var file_name := trimmed.get_file()
	var dot_idx := file_name.rfind(".")
	if dot_idx > 0:
		var dir_prefix := trimmed.substr(0, trimmed.length() - file_name.length())
		return dir_prefix + file_name.substr(0, dot_idx) + normalized_ext
	if trimmed.ends_with("."):
		return trimmed.left(-1) + normalized_ext
	return trimmed + normalized_ext


func _wrap_options_in_scroll_container() -> void:
	if is_instance_valid(_options_scroll) or not is_instance_valid(options_container):
		return
	var split := options_container.get_parent() as VSplitContainer
	if split == null:
		return
	if is_instance_valid(preview_panel):
		preview_panel.custom_minimum_size.y = maxf(preview_panel.custom_minimum_size.y, 120.0)
	var index := options_container.get_index()
	_options_scroll = ScrollContainer.new()
	_options_scroll.name = &"OptionsScroll"
	_options_scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	_options_scroll.vertical_scroll_mode = ScrollContainer.SCROLL_MODE_AUTO
	_options_scroll.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_options_scroll.size_flags_vertical = Control.SIZE_EXPAND_FILL
	split.remove_child(options_container)
	split.add_child(_options_scroll)
	split.move_child(_options_scroll, index)
	options_container.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_options_scroll.add_child(options_container)


func _ensure_status_hints() -> void:
	if not is_instance_valid(options_container) or is_instance_valid(_batch_hint_label):
		return
	_batch_hint_label = Label.new()
	_batch_hint_label.name = &"BatchExportHint"
	_batch_hint_label.visible = false
	_batch_hint_label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_batch_hint_label.add_theme_color_override(&"font_color", Color(0.68, 0.78, 0.94, 1.0))

	_ios_format_hint_label = Label.new()
	_ios_format_hint_label.name = &"IOSFormatHint"
	_ios_format_hint_label.visible = false
	_ios_format_hint_label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_ios_format_hint_label.add_theme_color_override(&"font_color", Color(1.0, 0.72, 0.36, 1.0))

	var insert_idx := (
		file_path_container.get_index() + 1
		if is_instance_valid(file_path_container)
		else options_container.get_child_count()
	)
	options_container.add_child(_batch_hint_label)
	options_container.move_child(_batch_hint_label, insert_idx)
	options_container.add_child(_ios_format_hint_label)
	options_container.move_child(_ios_format_hint_label, insert_idx + 1)


func _process(_delta: float) -> void:
	if not visible:
		return
	if not DisplayServer.has_feature(DisplayServer.FEATURE_VIRTUAL_KEYBOARD):
		return
	var keyboard_height := DisplayServer.virtual_keyboard_get_height()
	if keyboard_height <= 0:
		return
	var parent_viewport: Viewport = (
		get_parent().get_viewport() if is_instance_valid(get_parent()) else null
	)
	if not is_instance_valid(parent_viewport):
		return
	var vp_size := Vector2i(parent_viewport.get_visible_rect().size)
	if vp_size.x <= 0 or vp_size.y <= 0:
		return
	var root_window := get_tree().root if get_tree() != null else null
	var scale := root_window.content_scale_factor if is_instance_valid(root_window) else 1.0
	position = ProjectGallery.dialog_position_above_virtual_keyboard(
		vp_size, size, keyboard_height, scale
	)


func configure_for_project(project: Project, profile_only := false) -> void:
	_configured_project = project
	_profile_only = profile_only


func clear_configured_project() -> void:
	_configured_project = null
	_profile_only = false
	path_line_edit.editable = true
	if is_instance_valid(file_path_label):
		file_path_label.visible = true
	path_line_edit.visible = true
	if is_instance_valid(_batch_hint_label):
		_batch_hint_label.visible = false
	if is_instance_valid(_ios_format_hint_label):
		_ios_format_hint_label.visible = false


func _target_project() -> Project:
	if _configured_project != null:
		return _configured_project
	return Global.current_project


func show_tab() -> void:
	get_tree().call_group("ExportImageOptions", "hide")
	get_tree().call_group("ExportSpritesheetOptions", "hide")
	set_file_format_selector()
	create_frame_tag_list()
	frames_option_button.select(_target_project().export_profile.frame_current_tag)
	create_layer_list()
	layers_option_button.select(_target_project().export_profile.export_layers)
	var project := _target_project()
	match _target_project().export_profile.current_tab:
		Export.ExportTab.IMAGE:
			Export.process_animation(project)
			get_tree().call_group("ExportImageOptions", "show")
			get_tree().set_group(
				"ExportMultipleFilesOptions",
				"disabled",
				Export.is_single_file_format(_target_project())
			)
			get_tree().set_group(
				"ExportMultipleFilesEditableOptions",
				"editable",
				!Export.is_single_file_format(_target_project())
			)
		Export.ExportTab.SPRITESHEET:
			frame_timer.stop()
			Export.process_spritesheet(project)
			spritesheet_orientation.selected = _target_project().export_profile.orientation
			spritesheet_lines_count.max_value = _target_project().export_profile.number_of_frames
			spritesheet_lines_count.value = _target_project().export_profile.lines_count
			spritesheet_layers_as_separate_files.disabled = !(
				_target_project().export_profile.split_layers
			)
			get_tree().call_group("ExportSpritesheetOptions", "show")
			_handle_orientation_ui()
	set_preview()
	update_dimensions_label()
	tabs.current_tab = _target_project().export_profile.current_tab
	if OS.get_name() == "Web":
		get_tree().call_group("NotHTML5", "hide")
	elif OS.get_name() == "Android":
		get_tree().call_group("NotAndroid", "hide")
	elif SHARE_SERVICE.is_share_export_platform():
		_apply_ios_single_file_option_visibility(project)
	_update_export_mode_hints(project)


func _apply_ios_single_file_option_visibility(project: Project) -> void:
	for control: Control in [
		split_layers_checkbox,
		spritesheet_layers_as_separate_files,
		include_tags_checkbox,
		multiple_dirs_checkbox,
	]:
		if is_instance_valid(control):
			control.hide()
	if is_instance_valid(split_layers_checkbox):
		split_layers_checkbox.set_pressed_no_signal(false)
	if is_instance_valid(spritesheet_layers_as_separate_files):
		spritesheet_layers_as_separate_files.set_pressed_no_signal(false)
	if project != null and project.export_profile != null:
		project.export_profile.split_layers = false
		project.export_profile.sheet_layers_as_separate_files = false
		project.export_profile.include_tag_in_filename = false
		project.export_profile.new_dir_for_each_frame_tag = false


func _update_export_mode_hints(project: Project) -> void:
	var is_ios := SHARE_SERVICE.is_share_export_platform()
	if is_instance_valid(_batch_hint_label):
		_batch_hint_label.visible = _profile_only
		if _profile_only:
			_batch_hint_label.text = (
				tr("Batch export uses each project's name and shares one ZIP archive.")
				if is_ios
				else tr("Batch export uses each selected project's original name.")
			)
	if is_instance_valid(_ios_format_hint_label):
		var show_multi_frame_warn := (
			is_ios and project != null and not _supports_single_share_artifact(project)
		)
		_ios_format_hint_label.visible = show_multi_frame_warn
		if show_multi_frame_warn:
			_ios_format_hint_label.text = tr(
				"This project has multiple frames. Switch to GIF, APNG, WebP, or Spritesheet."
			)


func _set_project_export_settings(
	directory_path: String, file_name: String, file_format: Export.FileFormat
) -> void:
	var project := _target_project()
	var settings_changed := (
		project.export_directory_path != directory_path
		or project.file_name != file_name
		or project.file_format != file_format
	)
	project.export_directory_path = directory_path
	project.file_name = file_name
	project.file_format = file_format
	if settings_changed and not _is_initializing_export_settings and not project.is_transient:
		project.has_changed = true


func set_preview() -> void:
	_preview_images = Export.processed_images
	if _preview_images.is_empty():
		remove_previews()
		preview_frames.clear()
		return
	var preview_data := {
		"exporter_id": _target_project().file_format,
		"export_tab": _target_project().export_profile.current_tab,
		"preview_images": _preview_images,
	}
	about_to_preview.emit(preview_data)
	remove_previews()
	if _preview_images.size() == 1:
		previews.columns = 1
		add_image_preview(_preview_images[0].image)
	else:
		if Export.is_single_file_format(_target_project()):
			previews.columns = 1
			add_animated_preview()
		else:
			previews.columns = ceili(sqrt(_preview_images.size()))
			for i in range(_preview_images.size()):
				add_image_preview(_preview_images[i].image, i + 1)


func add_image_preview(image: Image, canvas_number: int = -1) -> void:
	var container := create_preview_container()
	var texture := ImageTexture.create_from_image(image)
	var preview_surface := create_preview_surface(texture, image.get_size())
	container.add_child(preview_surface)

	if canvas_number != -1:
		var label := Label.new()
		label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
		label.text = str(canvas_number)
		container.add_child(label)

	previews.add_child(container)


func add_animated_preview() -> void:
	preview_current_frame = 0
	preview_frames = []

	for processed_image in _preview_images:
		var texture := ImageTexture.create_from_image(processed_image.image)
		preview_frames.push_back(texture)

	var container := create_preview_container()
	container.name = "PreviewContainer"
	var preview_surface := create_preview_surface(
		preview_frames[preview_current_frame],
		_preview_images[preview_current_frame].image.get_size()
	)
	preview_surface.name = "PreviewSurface"
	container.add_child(preview_surface)

	previews.add_child(container)
	frame_timer.set_one_shot(true)  # wait_time can't change correctly if the timer is playing
	frame_timer.wait_time = _preview_images[preview_current_frame].duration
	frame_timer.start()


func create_preview_container() -> VBoxContainer:
	var container := VBoxContainer.new()
	container.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	container.size_flags_vertical = Control.SIZE_EXPAND_FILL
	container.custom_minimum_size = Vector2(0, 128)
	return container


func create_preview_surface(texture: Texture2D, document_size: Vector2i) -> Control:
	var surface := Control.new()
	surface.name = "PreviewSurface"
	surface.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	surface.size_flags_vertical = Control.SIZE_EXPAND_FILL
	surface.custom_minimum_size = Vector2(0, 128)
	surface.set_meta(PREVIEW_DOCUMENT_SIZE_META, document_size)

	var checker := TRANSPARENT_CHECKER.new() as TransparentChecker
	checker.name = "TransparentChecker"
	surface.add_child(checker)

	var preview := create_preview_rect()
	preview.name = "Preview"
	preview.texture = texture
	surface.add_child(preview)

	surface.resized.connect(_layout_preview_surface.bind(surface))
	surface.ready.connect(_layout_preview_surface.bind(surface), CONNECT_ONE_SHOT)
	return surface


func create_preview_rect() -> TextureRect:
	var preview := TextureRect.new()
	preview.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	preview.mouse_filter = Control.MOUSE_FILTER_IGNORE
	# The display rect already owns aspect fitting; fill it exactly so image and checker share bounds.
	preview.stretch_mode = TextureRect.STRETCH_SCALE
	return preview


static func _fit_preview_rect(available_size: Vector2, document_size: Vector2i) -> Rect2:
	if (
		available_size.x <= 0.0
		or available_size.y <= 0.0
		or document_size.x <= 0
		or document_size.y <= 0
	):
		return Rect2()
	var scale_factor := minf(
		available_size.x / float(document_size.x), available_size.y / float(document_size.y)
	)
	var fitted_size := Vector2(document_size) * scale_factor
	return Rect2((available_size - fitted_size) * 0.5, fitted_size)


static func _preview_checker_cell_size(display_size: Vector2, document_size: Vector2i) -> float:
	if display_size.x <= 0.0 or document_size.x <= 0:
		return 0.0
	return CANVAS_VISUAL_POLICY.DOCUMENT_CHECKER_SIZE * display_size.x / float(document_size.x)


func _layout_preview_surface(surface: Control) -> void:
	if not is_instance_valid(surface):
		return
	var document_size: Vector2i = surface.get_meta(PREVIEW_DOCUMENT_SIZE_META, Vector2i.ZERO)
	var display_rect := _fit_preview_rect(surface.size, document_size)
	var checker := surface.get_node_or_null("TransparentChecker") as TransparentChecker
	var preview := surface.get_node_or_null("Preview") as TextureRect
	if not is_instance_valid(checker) or not is_instance_valid(preview):
		return

	checker.position = display_rect.position
	checker.size = display_rect.size
	preview.position = display_rect.position
	preview.size = display_rect.size

	var checker_material := checker.material as ShaderMaterial
	if checker_material == null:
		return
	checker_material.set_shader_parameter(
		&"size", _preview_checker_cell_size(display_rect.size, document_size)
	)
	checker_material.set_shader_parameter(&"alpha", 1.0)
	checker_material.set_shader_parameter(&"color1", Global.checker_color_1)
	checker_material.set_shader_parameter(&"color2", Global.checker_color_2)
	checker_material.set_shader_parameter(&"offset", Vector2.ZERO)
	checker_material.set_shader_parameter(&"scale", Vector2.ONE)
	checker_material.set_shader_parameter(&"rect_size", display_rect.size)
	checker_material.set_shader_parameter(&"follow_movement", false)
	checker_material.set_shader_parameter(&"follow_scale", false)


func _set_preview_surface_texture(
	surface: Control, texture: Texture2D, document_size: Vector2i
) -> void:
	if not is_instance_valid(surface):
		return
	var preview := surface.get_node_or_null("Preview") as TextureRect
	if not is_instance_valid(preview):
		return
	preview.texture = texture
	surface.set_meta(PREVIEW_DOCUMENT_SIZE_META, document_size)
	_layout_preview_surface(surface)


func remove_previews() -> void:
	for child in previews.get_children():
		child.free()


func set_file_format_selector() -> void:
	match _target_project().export_profile.current_tab:
		Export.ExportTab.IMAGE:
			_set_file_format_selector_suitable_file_formats(image_exports)
		Export.ExportTab.SPRITESHEET:
			_set_file_format_selector_suitable_file_formats(spritesheet_exports)


## Updates the suitable list of file formats. First is preferred.
## Note that if the current format is in the list, it stays for consistency.
func _set_file_format_selector_suitable_file_formats(formats: Array[Export.FileFormat]) -> void:
	var project := _target_project()
	file_format_options.clear()
	path_dialog_popup.clear_filters()
	var ffmpeg_installed := Export.is_ffmpeg_installed()
	var needs_update := true
	for i in formats:
		if i == Export.FileFormat.EXR:
			if OS.get_name() == "Android" or OS.get_name() == "Web":
				continue
		if project.file_format == i:
			needs_update = false
		if not ffmpeg_installed:
			if i in Export.ffmpeg_formats:
				continue
		var label := Export.file_format_string(i) + "; " + Export.file_format_description(i)
		file_format_options.add_item(label, i)
		if OS.get_name() != "Android":
			path_dialog_popup.add_filter(
				"*" + Export.file_format_string(i), Export.file_format_description(i)
			)
	if needs_update:
		_set_project_export_settings(project.export_directory_path, project.file_name, formats[0])
	file_format_options.selected = file_format_options.get_item_index(project.file_format)
	if OS.get_name() == "Android":
		var file_ext_str := "*" + Export.file_format_string(project.file_format)
		var file_format_description := Export.file_format_description(project.file_format)
		path_dialog_popup.add_filter(file_ext_str, file_format_description)


func create_frame_tag_list() -> void:
	# Clear existing tag list from entry if it exists
	frames_option_button.clear()
	# Re-add removed items
	frames_option_button.add_item("All frames", 0)
	frames_option_button.add_item("Selected frames", 1)

	# Repopulate list with current tag list
	for item in _target_project().animation_tags:
		frames_option_button.add_item(item.name)


func create_layer_list() -> void:
	# Clear existing tag list from entry if it exists
	layers_option_button.clear()
	# Re-add removed items
	layers_option_button.add_item("Visible layers", 0)
	layers_option_button.add_item("Selected layers", 1)

	# Repopulate list with current tag list
	for layer in _target_project().layers:
		var layer_name := tr("Pixel layer:")
		if layer is GroupLayer:
			layer_name = tr("Group layer:")
		elif layer is Layer3D:
			layer_name = tr("3D layer:")
		elif layer is LayerTileMap:
			layer_name = tr("Tilemap layer:")
		layer_name += " %s" % layer.get_layer_path()
		layers_option_button.add_item(layer_name)


func update_dimensions_label() -> void:
	if _preview_images.size() > 0:
		var new_size: Vector2i = (
			_preview_images[0].image.get_size() * (_target_project().export_profile.resize / 100.0)
		)
		dimension_label.text = str(new_size.x, "×", new_size.y)


func open_path_validation_alert_popup(path_or_name: int = -1) -> void:
	# 0 is invalid path, 1 is invalid name
	var error_text := "Directory path and file name are not valid!"
	if path_or_name == 0:
		error_text = "Directory path is not valid!"
	elif path_or_name == 1:
		error_text = "File name is not valid!"

	path_validation_alert_popup.dialog_text = error_text
	print(error_text)
	path_validation_alert_popup.popup_centered_clamped()


func open_file_exists_alert_popup(text: String) -> void:
	var file_exists_label := file_exists_alert_popup.get_node(^"ScrollContainer/Label") as Label
	file_exists_label.text = text
	file_exists_alert_popup.popup_centered_clamped()


func toggle_export_progress_popup(open: bool) -> void:
	if open:
		export_progress_popup.popup_centered_clamped()
	else:
		export_progress_popup.hide()


func set_export_progress_bar(value: float) -> void:
	export_progress_bar.value = value


func _on_about_to_popup() -> void:
	_is_initializing_export_settings = true
	get_ok_button().text = "Export"
	Global.transform_content_confirmed.emit()
	var parent_viewport: Viewport = (
		get_parent().get_viewport() if is_instance_valid(get_parent()) else null
	)
	if is_instance_valid(parent_viewport):
		size = compute_responsive_dialog_size(parent_viewport.get_visible_rect().size)
	var project := _target_project()
	if is_instance_valid(export_json_checkbox):
		export_json_checkbox.set_pressed_no_signal(
			project.export_profile.export_json and not export_json_checkbox.disabled
		)
	path_line_edit.editable = not _profile_only
	if is_instance_valid(file_path_label):
		file_path_label.visible = not _profile_only
	path_line_edit.visible = not _profile_only
	if SHARE_SERVICE.is_share_export_platform():
		# Destination is selected later in iOS Share Sheet. The Pixelorama exporter
		# still needs a real writable directory, so point it at private staging.
		_set_project_export_settings(
			SHARE_SERVICE.STAGING_DIRECTORY, project.file_name, project.file_format
		)
	elif _uses_bare_file_name() and project.export_directory_path.is_empty():
		_set_project_export_settings("user://", project.file_name, project.file_format)

	if project.export_directory_path.is_empty():
		var default_directory_path: String = Global.config_cache.get_value(
			"data", "current_dir", OS.get_system_dir(OS.SYSTEM_DIR_DESKTOP)
		)
		_set_project_export_settings(default_directory_path, project.file_name, project.file_format)

	# If export already occurred - sets GUI to show previous settings
	options_resize.value = _target_project().export_profile.resize
	options_interpolation.selected = _target_project().export_profile.interpolation
	directory_path_label.text = project.export_directory_path
	var file_ext := Export.file_format_string(project.file_format)
	if _uses_bare_file_name():
		path_line_edit.text = project.file_name + file_ext
	else:
		path_line_edit.text = project.export_directory_path.path_join(project.file_name) + file_ext
	if not SHARE_SERVICE.is_share_export_platform():
		path_dialog_popup.current_dir = project.export_directory_path
	Export.cache_blended_frames(project)
	show_tab()
	_is_initializing_export_settings = false


func _on_tab_bar_tab_changed(tab: Export.ExportTab) -> void:
	_target_project().export_profile.current_tab = tab
	show_tab()


func _on_orientation_item_selected(id: Export.Orientation) -> void:
	_target_project().export_profile.orientation = id
	_handle_orientation_ui()
	spritesheet_lines_count.value = Export.frames_divided_by_spritesheet_lines(_target_project())
	Export.process_spritesheet(_target_project())
	update_dimensions_label()
	set_preview()


func _handle_orientation_ui() -> void:
	if _target_project().export_profile.orientation == Export.Orientation.ROWS:
		spritesheet_lines_count_label.visible = true
		spritesheet_lines_count.visible = true
		spritesheet_lines_count_label.text = "Columns:"
	elif _target_project().export_profile.orientation == Export.Orientation.COLUMNS:
		spritesheet_lines_count_label.visible = true
		spritesheet_lines_count.visible = true
		spritesheet_lines_count_label.text = "Rows:"
	else:
		spritesheet_lines_count_label.visible = false
		spritesheet_lines_count.visible = false


func _on_lines_count_value_changed(value: float) -> void:
	_target_project().export_profile.lines_count = value
	Export.process_spritesheet(_target_project())
	update_dimensions_label()
	set_preview()


func _on_direction_item_selected(id: Export.AnimationDirection) -> void:
	_target_project().export_profile.direction = id
	preview_current_frame = 0
	Export.process_data(_target_project())
	set_preview()
	spritesheet_lines_count.max_value = _target_project().export_profile.number_of_frames
	update_dimensions_label()


func _on_repeat_count_changed(value: int) -> void:
	_target_project().export_profile.repeat_count = value
	preview_current_frame = 0
	Export.process_data(_target_project())
	set_preview()
	spritesheet_lines_count.max_value = _target_project().export_profile.number_of_frames
	update_dimensions_label()


func _on_resize_value_changed(value: float) -> void:
	_target_project().export_profile.resize = value
	update_dimensions_label()


func _on_quality_value_changed(value: float) -> void:
	_target_project().export_profile.save_quality = value / 100.0


func _on_interpolation_item_selected(id: Image.Interpolation) -> void:
	_target_project().export_profile.interpolation = id


func _on_confirmed() -> void:
	if _is_exporting:
		return
	var project := _target_project()
	if _profile_only:
		gallery_profile_confirmed.emit(EXPORT_PROFILE.capture(project))
		return
	if project.export_profile.file_format == Export.FileFormat.ASE:
		aseprite_convert_info.popup_centered_clamped()
		return
	await _run_export_and_emit(project)


func _on_aseprite_convert_confirmed() -> void:
	await _run_export_and_emit(_target_project())


func _run_export_and_emit(project: Project) -> void:
	var success := await export()
	if _configured_project != null:
		configured_export_finished.emit(success, project)


func export() -> bool:
	if _is_exporting:
		return false
	last_export_outcome = {"ok": false, "status": "", "message": ""}
	var project := _target_project()
	project.export_overwrite = false
	var share_export := _force_share_export_platform_for_test or SHARE_SERVICE.is_share_export_platform()
	if share_export:
		if not _supports_single_share_artifact(project):
			_show_export_error(
				tr(
					(
						"Share Export currently supports one output file at a time. "
						+ "Use an animated format or a spritesheet when exporting multiple frames/layers."
					)
				)
			)
			return false
		var staging_err := SHARE_SERVICE.reset_staging_directory()
		if staging_err != OK:
			_show_export_error(
				(
					tr("Could not prepare the Share Export folder. Error code %s (%s)")
					% [staging_err, error_string(staging_err)]
				)
			)
			return false
		project.export_directory_path = SHARE_SERVICE.STAGING_DIRECTORY

	_set_export_busy(true)
	var exported_ok := await Export.export_processed_images(false, self, project)
	# Custom extension exporters may run on Export's worker thread; join if started.
	while Export.gif_export_thread.is_alive():
		await get_tree().process_frame
	if Export.gif_export_thread.is_started():
		Export.gif_export_thread.wait_to_finish()
	if not exported_ok:
		_set_export_busy(false)
		return false
	if not share_export:
		_set_export_busy(false)
		last_export_outcome = {"ok": true, "status": "completed", "message": ""}
		hide()
		return true

	var extension := Export.file_format_string(project.file_format, true)
	var artifacts := SHARE_SERVICE.find_staged_files(extension)
	if artifacts.size() != 1 or not _is_non_empty_file(artifacts[0]):
		_set_export_busy(false)
		_show_export_error(
			tr("Share Export expected one finished file, but found %d.") % artifacts.size()
		)
		return false
	var share_outcome := await _await_share_outcome(artifacts[0], tr("Phosprite Export"))
	_set_export_busy(false)
	last_export_outcome = share_outcome
	var share_status := str(share_outcome.get("status", ""))
	if not bool(share_outcome.get("ok", false)):
		if share_status != "canceled":
			var err_msg := str(share_outcome.get("message", ""))
			if err_msg.is_empty():
				err_msg = tr("The iOS Share Sheet is unavailable in this build.")
			_show_export_error(err_msg)
		return false

	# On iOS Export is a share action, not a persistent destination. Do not let
	# Pixelorama's next quick-export bypass the dialog/Share Sheet.
	project.was_exported = false
	if is_instance_valid(Global.top_menu_container):
		Global.top_menu_container.call("_update_file_menu_buttons", project)
	hide()
	return true


func _show_export_error(message: String) -> void:
	if visible:
		if not is_instance_valid(_error_dialog):
			_error_dialog = AcceptDialog.new()
			_error_dialog.title = tr("Error")
			_error_dialog.ok_button_text = tr("OK")
			_error_dialog.dialog_hide_on_ok = true
			_error_dialog.exclusive = true
			_error_dialog.transient = true
			add_child(_error_dialog)
		_error_dialog.dialog_text = message
		_error_dialog.popup_centered_clamped()
		return
	Global.popup_error(message)


func _set_export_busy(busy_state: bool) -> void:
	_is_exporting = busy_state
	if is_instance_valid(get_ok_button()):
		get_ok_button().disabled = busy_state
	if is_instance_valid(get_cancel_button()):
		get_cancel_button().disabled = busy_state


func _await_share_outcome(path: String, title: String) -> Dictionary:
	if _share_outcome_runner.is_valid():
		var injected: Variant = await _share_outcome_runner.call(path, title)
		if injected is Dictionary:
			return injected as Dictionary
		return {"ok": bool(injected), "status": "completed" if bool(injected) else "failed", "message": ""}
	return await SHARE_SERVICE.share_file_with_outcome_and_wait(path, title)


func _supports_single_share_artifact(project: Project) -> bool:
	return Export.is_single_file_format(project) or Export.processed_images.size() == 1


static func _is_non_empty_file(path: String) -> bool:
	var file := FileAccess.open(path, FileAccess.READ)
	if file == null:
		return false
	var length := file.get_length()
	file.close()
	return length > 0


func _on_path_button_pressed() -> void:
	if SHARE_SERVICE.is_share_export_platform():
		return
	path_dialog_popup.popup_centered_clamped()
	path_dialog_popup.current_file = path_line_edit.text.get_file()


func _on_path_line_edit_text_changed(new_text: String) -> void:
	# Where the field holds a bare file name, its base dir is meaningless
	# ("." for a plain name) and must not clobber the resolved export directory.
	var project := _target_project()
	var directory_path := project.export_directory_path
	if not _uses_bare_file_name():
		directory_path = new_text.get_base_dir()
	var file_name := new_text.get_file().get_basename()
	var file_format := Export.get_file_format_from_extension(new_text.get_extension())
	_set_project_export_settings(directory_path, file_name, file_format)
	if not Export.is_single_file_format(_target_project()):
		get_tree().set_group("ExportMultipleFilesOptions", "disabled", false)
		get_tree().set_group("ExportMultipleFilesEditableOptions", "editable", true)
		frame_timer.stop()
	else:
		get_tree().set_group("ExportMultipleFilesOptions", "disabled", true)
		get_tree().set_group("ExportMultipleFilesEditableOptions", "editable", false)

	var show_quality := file_format == Export.FileFormat.JPEG
	if is_instance_valid(quality_label):
		quality_label.visible = show_quality
	if is_instance_valid(quality_slider):
		quality_slider.visible = show_quality
	set_preview()
	_update_export_mode_hints(project)


func _on_path_dialog_file_selected(path: String) -> void:
	path_line_edit.text = path
	_on_path_line_edit_text_changed(path)
	# Needed because if native file dialogs are enabled
	# the export dialog closes when the path dialog closes
	if not visible:
		show()


func _on_path_dialog_dir_selected(dir: String) -> void:
	directory_path_label.text = dir
	var project := _target_project()
	_set_project_export_settings(dir, project.file_name, project.file_format)


func _on_path_dialog_canceled() -> void:
	# Needed because if native file dialogs are enabled
	# the export dialog closes when the path dialog closes
	if not visible:
		show()


func _on_file_format_item_selected(index: int) -> void:
	var id := file_format_options.get_item_id(index) as Export.FileFormat
	var ext_string := Export.file_format_string(id)
	var path := replace_export_extension(path_line_edit.text, ext_string)
	path_line_edit.text = path
	_on_path_line_edit_text_changed(path)
	_update_export_mode_hints(_target_project())
	if OS.get_name() == "Android":
		path_dialog_popup.clear_filters()
		var file_format_description := Export.file_format_description(id)
		path_dialog_popup.add_filter("*" + ext_string, file_format_description)


## Overwrite existing file
func _on_file_exists_alert_confirmed() -> void:
	var file_exists_label := file_exists_alert_popup.get_node(^"ScrollContainer/Label") as Label
	file_exists_label.text = Export.file_exists_alert
	Export.stop_export = false
	resume_export_function.emit()


func _on_file_exists_alert_custom_action(action: StringName) -> void:
	if action == &"cancel":
		# Cancel export
		var file_exists_label := file_exists_alert_popup.get_node(^"ScrollContainer/Label") as Label
		file_exists_label.text = Export.file_exists_alert
		Export.stop_export = true
		resume_export_function.emit()
		file_exists_alert_popup.hide()


func _on_frame_timer_timeout() -> void:
	var preview_surface := previews.get_node_or_null("PreviewContainer/PreviewSurface") as Control
	if not is_instance_valid(preview_surface):
		return
	_set_preview_surface_texture(
		preview_surface,
		preview_frames[preview_current_frame],
		_preview_images[preview_current_frame].image.get_size()
	)

	if preview_current_frame == preview_frames.size() - 1:
		preview_current_frame = 0
	else:
		preview_current_frame += 1

	frame_timer.wait_time = _preview_images[preview_current_frame - 1].duration
	frame_timer.start()


func _on_path_line_edit_submitted(_new_text: String) -> void:
	path_line_edit.release_focus()


func _on_ExportDialog_visibility_changed() -> void:
	if not visible:
		frame_timer.stop()
		if is_instance_valid(_error_dialog) and _error_dialog.visible:
			_error_dialog.hide()
		var path_picker_open := is_instance_valid(path_dialog_popup) and path_dialog_popup.visible
		if not _is_exporting and not path_picker_open:
			preview_frames.clear()
			_preview_images = []
			remove_previews()
			Export.blended_frames.clear()
			Export.processed_images.clear()


func _on_dialog_canceled() -> void:
	if _configured_project != null:
		configured_export_canceled.emit(_configured_project)


func _on_export_json_toggled(toggled_on: bool) -> void:
	_target_project().export_profile.export_json = toggled_on


func _on_split_layers_toggled(toggled_on: bool) -> void:
	_target_project().export_profile.split_layers = toggled_on
	spritesheet_layers_as_separate_files.disabled = !_target_project().export_profile.split_layers
	Export.process_data(_target_project())
	set_preview()


func _on_layers_as_separate_files_toggled(toggled_on: bool) -> void:
	_target_project().export_profile.sheet_layers_as_separate_files = toggled_on
	Export.process_data(_target_project())
	set_preview()


func _on_include_tags_in_filename_toggled(button_pressed: bool) -> void:
	_target_project().export_profile.include_tag_in_filename = button_pressed


func _on_multiple_animations_directories_toggled(button_pressed: bool) -> void:
	_target_project().export_profile.new_dir_for_each_frame_tag = button_pressed


func _on_crop_image_option_selected(index: int) -> void:
	_target_project().export_profile.crop_mode = index as Export.CropMode
	erase_outside_selection.disabled = index == Export.CropMode.SELECTION
	Export.process_data(_target_project())
	set_preview()


func _on_clip_images_selection_toggled(toggled_on: bool) -> void:
	_target_project().export_profile.erase_unselected_area = toggled_on
	Export.process_data(_target_project())
	set_preview()


func _on_frames_item_selected(id: int) -> void:
	_target_project().export_profile.frame_current_tag = id
	Export.process_data(_target_project())
	set_preview()
	spritesheet_lines_count.max_value = _target_project().export_profile.number_of_frames
	spritesheet_lines_count.value = _target_project().export_profile.lines_count


func _on_layers_item_selected(id: int) -> void:
	_target_project().export_profile.export_layers = id
	Export.cache_blended_frames(_target_project())
	Export.process_data(_target_project())
	set_preview()


func _on_separator_character_text_changed(new_text: String) -> void:
	_target_project().export_profile.separator_character = new_text
