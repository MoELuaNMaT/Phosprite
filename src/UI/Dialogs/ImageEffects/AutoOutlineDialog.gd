extends ConfirmationDialog

## Layer-scoped live Auto Outline configuration dialog.
## Opens without backdrop dimming so the user sees true-color live outline preview
## on the active PixelLayer; Confirm commits UndoRedo, Cancel reverts prior state.
var _auto_outline_color := Color.BLACK
var _auto_outline_width := 1
var _auto_outline_diagonals := false
var _syncing_auto_outline := false
var _observed_layer: BaseLayer
var _session_active := false
var _session_project: Project
var _session_layer: PixelLayer
var _initial_enabled := false
var _initial_color := Color.BLACK
var _initial_width := 1
var _initial_diagonals := false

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
	_disconnect_observed_layer()


func _disconnect_observed_layer() -> void:
	if is_instance_valid(_observed_layer):
		if _observed_layer.auto_outline_changed.is_connected(_sync_auto_outline_ui):
			_observed_layer.auto_outline_changed.disconnect(_sync_auto_outline_ui)
	_observed_layer = null


func _resolve_active_pixel_layer() -> PixelLayer:
	var project: Project = Global.current_project
	if not is_instance_valid(project) or project.layers.is_empty():
		return null
	var idx := clampi(project.current_layer, 0, project.layers.size() - 1)
	var layer := project.layers[idx]
	return layer as PixelLayer


func _populate_shape_options() -> void:
	if not is_instance_valid(shape_option):
		return
	var current_idx := 1 if _auto_outline_diagonals else 0
	shape_option.clear()
	shape_option.add_item(tr("4-way"))
	shape_option.add_item(tr("8-way"))
	shape_option.select(current_idx)


func _on_about_to_popup() -> void:
	_begin_preview_session()


func _on_visibility_changed() -> void:
	if not visible and _session_active:
		call_deferred(&"_finalize_if_dismissed")


func _begin_preview_session() -> void:
	var project: Project = Global.current_project
	var layer := _resolve_active_pixel_layer()
	if not is_instance_valid(project) or not is_instance_valid(layer):
		_session_active = false
		_session_project = null
		_session_layer = null
		_sync_auto_outline_ui()
		return
	_session_project = project
	_session_layer = layer
	_initial_enabled = layer.auto_outline_enabled
	_initial_color = layer.auto_outline_color
	_initial_width = layer.auto_outline_width
	_initial_diagonals = layer.auto_outline_diagonals
	_auto_outline_color = _initial_color
	_auto_outline_width = _initial_width
	_auto_outline_diagonals = _initial_diagonals
	_session_active = true
	# Default to ON immediately so tapping Auto Outline shows live preview right away.
	if not layer.auto_outline_enabled:
		layer.auto_outline_enabled = true
	_sync_auto_outline_ui()


func _on_confirmed() -> void:
	if not _session_active:
		return
	_session_active = false
	if not is_instance_valid(_session_project) or not is_instance_valid(_session_layer):
		_clear_session_refs()
		return
	var target_color := _auto_outline_color
	var target_width := _auto_outline_width
	var target_diagonals := _auto_outline_diagonals
	var changed := (
		not _initial_enabled
		or _initial_color != target_color
		or _initial_width != target_width
		or _initial_diagonals != target_diagonals
	)
	if not changed:
		_session_layer.set_auto_outline_settings(target_color, target_width, target_diagonals)
		_session_layer.auto_outline_enabled = true
		_clear_session_refs()
		return
	if is_instance_valid(_session_project.undo_redo):
		_session_layer.set_auto_outline_settings(_initial_color, _initial_width, _initial_diagonals)
		_session_layer.auto_outline_enabled = _initial_enabled
		_session_project.undo_redo.create_action("Configure Layer Auto Outline")
		_session_project.undo_redo.add_do_method(
			_session_layer.set_auto_outline_settings.bind(
				target_color, target_width, target_diagonals
			)
		)
		_session_project.undo_redo.add_do_property(_session_layer, "auto_outline_enabled", true)
		_session_project.undo_redo.add_undo_method(
			_session_layer.set_auto_outline_settings.bind(
				_initial_color, _initial_width, _initial_diagonals
			)
		)
		_session_project.undo_redo.add_undo_property(
			_session_layer, "auto_outline_enabled", _initial_enabled
		)
		_session_project.undo_redo.add_do_method(Global.undo_or_redo.bind(false))
		_session_project.undo_redo.add_undo_method(Global.undo_or_redo.bind(true))
		_session_project.undo_redo.commit_action()
	else:
		_session_layer.set_auto_outline_settings(target_color, target_width, target_diagonals)
		_session_layer.auto_outline_enabled = true
		_session_project.has_changed = true
	_clear_session_refs()
	_sync_auto_outline_ui()


func _on_canceled() -> void:
	_revert_preview_session()


func _finalize_if_dismissed() -> void:
	if not visible and _session_active:
		_revert_preview_session()


func _revert_preview_session() -> void:
	if not _session_active:
		return
	_session_active = false
	if is_instance_valid(_session_layer):
		_session_layer.set_auto_outline_settings(_initial_color, _initial_width, _initial_diagonals)
		_session_layer.auto_outline_enabled = _initial_enabled
	_clear_session_refs()
	_sync_auto_outline_ui()


func _clear_session_refs() -> void:
	_session_project = null
	_session_layer = null


func _sync_auto_outline_ui() -> void:
	if not is_node_ready():
		return
	_syncing_auto_outline = true
	var target_layer: PixelLayer = (
		_session_layer
		if (_session_active and is_instance_valid(_session_layer))
		else _resolve_active_pixel_layer()
	)
	if _observed_layer != target_layer:
		_disconnect_observed_layer()
		_observed_layer = target_layer
		if is_instance_valid(_observed_layer):
			if not _observed_layer.auto_outline_changed.is_connected(_sync_auto_outline_ui):
				_observed_layer.auto_outline_changed.connect(_sync_auto_outline_ui)
	var has_pixel_layer := is_instance_valid(target_layer)
	color_button.disabled = not has_pixel_layer
	thickness_slider.editable = has_pixel_layer
	shape_option.disabled = not has_pixel_layer
	if has_pixel_layer:
		_auto_outline_color = target_layer.auto_outline_color
		_auto_outline_width = target_layer.auto_outline_width
		_auto_outline_diagonals = target_layer.auto_outline_diagonals
	color_button.color = _auto_outline_color
	thickness_slider.value = _auto_outline_width
	var shape_idx := 1 if _auto_outline_diagonals else 0
	if shape_option.item_count > shape_idx:
		shape_option.select(shape_idx)
	_syncing_auto_outline = false


func _update_auto_outline_preview() -> void:
	if _syncing_auto_outline:
		return
	var target_layer: PixelLayer = (
		_session_layer
		if (_session_active and is_instance_valid(_session_layer))
		else _resolve_active_pixel_layer()
	)
	if not is_instance_valid(target_layer):
		return
	target_layer.set_auto_outline_settings(
		_auto_outline_color, _auto_outline_width, _auto_outline_diagonals
	)
	if not _session_active and is_instance_valid(target_layer.project):
		target_layer.project.has_changed = true


func _on_auto_outline_color_changed(color: Color) -> void:
	_auto_outline_color = color
	_update_auto_outline_preview()


func _on_auto_outline_width_changed(value: float) -> void:
	_auto_outline_width = clampi(roundi(value), 1, 4)
	_update_auto_outline_preview()


func _on_auto_outline_shape_selected(index: int) -> void:
	_auto_outline_diagonals = index == 1
	_update_auto_outline_preview()
