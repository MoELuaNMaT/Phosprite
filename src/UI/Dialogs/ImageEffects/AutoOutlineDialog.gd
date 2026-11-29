extends AcceptDialog

## Auto Outline belongs to the project, never to the selected layer.
## Project-level rendering also covers layers created after the toggle is enabled.
var _auto_outline_color := Color.BLACK
var _auto_outline_width := 1
var _auto_outline_diagonals := false
var _syncing_auto_outline := false
var _observed_auto_outline_project: Project

@onready var auto_outline_checkbox := %AutoOutline as CheckBox
@onready var color_button := %Color as ColorPickerButton
@onready var thickness_slider := %Thickness as ValueSlider
@onready var shape_option := %Shape as OptionButton


func _ready() -> void:
	_populate_shape_options()
	if not Global.cel_switched.is_connected(_sync_auto_outline_ui):
		Global.cel_switched.connect(_sync_auto_outline_ui)
	if not Global.project_switched.is_connected(_sync_auto_outline_ui):
		Global.project_switched.connect(_sync_auto_outline_ui)
	_sync_auto_outline_ui()


func _notification(what: int) -> void:
	if what == NOTIFICATION_TRANSLATION_CHANGED and is_node_ready():
		_populate_shape_options()
		_sync_auto_outline_ui()


func _exit_tree() -> void:
	if Global.cel_switched.is_connected(_sync_auto_outline_ui):
		Global.cel_switched.disconnect(_sync_auto_outline_ui)
	if Global.project_switched.is_connected(_sync_auto_outline_ui):
		Global.project_switched.disconnect(_sync_auto_outline_ui)
	if is_instance_valid(_observed_auto_outline_project):
		if _observed_auto_outline_project.auto_outline_changed.is_connected(_sync_auto_outline_ui):
			_observed_auto_outline_project.auto_outline_changed.disconnect(_sync_auto_outline_ui)


func _populate_shape_options() -> void:
	if not is_instance_valid(shape_option):
		return
	var current_idx := 1 if _auto_outline_diagonals else 0
	shape_option.clear()
	shape_option.add_item(tr("4-way"))
	shape_option.add_item(tr("8-way"))
	shape_option.select(current_idx)


func _on_about_to_popup() -> void:
	_sync_auto_outline_ui()


func _on_visibility_changed() -> void:
	if not visible:
		Global.dialog_open(false)


func _sync_auto_outline_ui() -> void:
	if not is_node_ready():
		return
	_syncing_auto_outline = true
	var project := Global.current_project
	if _observed_auto_outline_project != project:
		if is_instance_valid(_observed_auto_outline_project):
			if _observed_auto_outline_project.auto_outline_changed.is_connected(
				_sync_auto_outline_ui
			):
				_observed_auto_outline_project.auto_outline_changed.disconnect(
					_sync_auto_outline_ui
				)
		_observed_auto_outline_project = project
		if is_instance_valid(project):
			if not project.auto_outline_changed.is_connected(_sync_auto_outline_ui):
				project.auto_outline_changed.connect(_sync_auto_outline_ui)
	var has_project := is_instance_valid(project)
	var enabled := has_project and project.auto_outline_enabled
	auto_outline_checkbox.disabled = not has_project
	auto_outline_checkbox.set_pressed_no_signal(enabled)
	color_button.disabled = not has_project
	thickness_slider.editable = has_project
	shape_option.disabled = not has_project
	if has_project:
		_auto_outline_color = project.auto_outline_color
		_auto_outline_width = project.auto_outline_width
		_auto_outline_diagonals = project.auto_outline_diagonals
	color_button.color = _auto_outline_color
	thickness_slider.value = _auto_outline_width
	var shape_idx := 1 if _auto_outline_diagonals else 0
	if shape_option.item_count > shape_idx:
		shape_option.select(shape_idx)
	_syncing_auto_outline = false


func _on_auto_outline_toggled(enabled: bool) -> void:
	if _syncing_auto_outline:
		return
	var project := Global.current_project
	if not is_instance_valid(project):
		_sync_auto_outline_ui()
		return
	if project.auto_outline_enabled == enabled:
		_sync_auto_outline_ui()
		return
	if not is_instance_valid(project.undo_redo):
		project.auto_outline_enabled = enabled
		_sync_auto_outline_ui()
		return
	project.undo_redo.create_action("Toggle Project Auto Outline")
	project.undo_redo.add_do_property(project, "auto_outline_enabled", enabled)
	project.undo_redo.add_undo_property(project, "auto_outline_enabled", not enabled)
	project.undo_redo.add_do_method(Global.undo_or_redo.bind(false))
	project.undo_redo.add_undo_method(Global.undo_or_redo.bind(true))
	project.undo_redo.commit_action()
	_sync_auto_outline_ui()


func _update_auto_outline_settings() -> void:
	if _syncing_auto_outline:
		return
	var project := Global.current_project
	if not is_instance_valid(project):
		return
	project.set_auto_outline_settings(
		_auto_outline_color, _auto_outline_width, _auto_outline_diagonals
	)
	project.has_changed = true


func _on_auto_outline_color_changed(color: Color) -> void:
	_auto_outline_color = color
	_update_auto_outline_settings()


func _on_auto_outline_width_changed(value: float) -> void:
	_auto_outline_width = clampi(roundi(value), 1, 4)
	_update_auto_outline_settings()


func _on_auto_outline_shape_selected(index: int) -> void:
	_auto_outline_diagonals = index == 1
	_update_auto_outline_settings()
