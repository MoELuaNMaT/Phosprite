class_name ProjectTrashDialog
extends AcceptDialog

## 作品库“最近删除”30 天回收箱弹窗，支持恢复、单项永久删除与清空回收箱。

signal restore_requested(trash_id: String)
signal permanent_delete_requested(trash_id: String)
signal empty_trash_requested

const ROW_MIN_HEIGHT := 52.0
const BUTTON_MIN_HEIGHT := 44.0

var _hint_label: Label
var _list_container: VBoxContainer
var _empty_label: Label
var _empty_trash_button: Button
var _confirm_dialog: ConfirmationDialog
var _error_dialog: AcceptDialog
var _pending_action := &""
var _pending_trash_id := ""
var _items_cache: Array[Dictionary] = []


func _init() -> void:
	title = tr("Recently Deleted")
	ok_button_text = tr("Close")
	dialog_hide_on_ok = true
	_build_ui()


func show_items(items: Array[Dictionary], viewport_size: Vector2) -> void:
	_items_cache = items.duplicate(true)
	_refresh_rows()
	var dialog_w := clampi(int(viewport_size.x * 0.85), 340, 620)
	var dialog_h := clampi(int(viewport_size.y * 0.72), 340, 560)
	size = Vector2i(dialog_w, dialog_h)
	Global.dialog_open(true)
	popup_centered_clamped(Vector2i(dialog_w, dialog_h))


func update_items(items: Array[Dictionary]) -> void:
	_items_cache = items.duplicate(true)
	_refresh_rows()


func _build_ui() -> void:
	var root := VBoxContainer.new()
	root.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	root.size_flags_vertical = Control.SIZE_EXPAND_FILL
	root.add_theme_constant_override(&"separation", 10)
	add_child(root)

	_hint_label = Label.new()
	_hint_label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_hint_label.text = tr("Deleted projects stay here for 30 days before permanent removal.")
	root.add_child(_hint_label)

	var scroll := ScrollContainer.new()
	scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	scroll.vertical_scroll_mode = ScrollContainer.SCROLL_MODE_AUTO
	scroll.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	scroll.size_flags_vertical = Control.SIZE_EXPAND_FILL
	root.add_child(scroll)

	_list_container = VBoxContainer.new()
	_list_container.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_list_container.add_theme_constant_override(&"separation", 8)
	scroll.add_child(_list_container)

	_empty_label = Label.new()
	_empty_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_empty_label.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	_empty_label.size_flags_vertical = Control.SIZE_EXPAND_FILL
	_empty_label.text = tr("Recently Deleted is empty.")
	_list_container.add_child(_empty_label)

	var footer := HBoxContainer.new()
	footer.alignment = BoxContainer.ALIGNMENT_END
	root.add_child(footer)

	_empty_trash_button = Button.new()
	_empty_trash_button.custom_minimum_size = Vector2(130.0, BUTTON_MIN_HEIGHT)
	_empty_trash_button.focus_mode = Control.FOCUS_NONE
	_empty_trash_button.text = tr("Empty Trash")
	apply_danger_button_style(_empty_trash_button)
	_empty_trash_button.pressed.connect(_on_empty_trash_pressed)
	footer.add_child(_empty_trash_button)

	_confirm_dialog = ConfirmationDialog.new()
	_confirm_dialog.title = tr("Confirm Permanent Delete")
	_confirm_dialog.ok_button_text = tr("Delete Forever")
	_confirm_dialog.cancel_button_text = tr("Cancel")
	apply_danger_button_style(_confirm_dialog.get_ok_button())
	_confirm_dialog.confirmed.connect(_on_permanent_confirm)
	_confirm_dialog.canceled.connect(_on_permanent_cancel)
	add_child(_confirm_dialog)

	_error_dialog = AcceptDialog.new()
	_error_dialog.title = tr("Error")
	_error_dialog.ok_button_text = tr("OK")
	_error_dialog.dialog_hide_on_ok = true
	add_child(_error_dialog)

	confirmed.connect(func() -> void: Global.dialog_open(false))
	canceled.connect(func() -> void: Global.dialog_open(false))


func show_error(message: String) -> void:
	if not is_instance_valid(_error_dialog):
		Global.popup_error(message)
		return
	_error_dialog.dialog_text = message
	_error_dialog.popup_centered_clamped()


func _refresh_rows() -> void:
	for child in _list_container.get_children():
		if child == _empty_label:
			continue
		_list_container.remove_child(child)
		child.queue_free()

	var has_items := not _items_cache.is_empty()
	_empty_label.visible = not has_items
	_empty_trash_button.disabled = not has_items

	for item in _items_cache:
		var trash_id := str(item.get("trash_id", ""))
		var original_name := str(item.get("original_name", "untitled"))
		var days_left := int(item.get("days_left", 30))
		var raw_size := item.get("canvas_size", [0, 0]) as Array
		var size_text := ""
		if raw_size.size() >= 2 and int(raw_size[0]) > 0 and int(raw_size[1]) > 0:
			size_text = "%d×%d · " % [int(raw_size[0]), int(raw_size[1])]

		var row := PanelContainer.new()
		row.custom_minimum_size.y = ROW_MIN_HEIGHT
		row.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		_list_container.add_child(row)

		var margin := MarginContainer.new()
		for side in [&"margin_left", &"margin_right", &"margin_top", &"margin_bottom"]:
			margin.add_theme_constant_override(side, 8)
		row.add_child(margin)

		var hbox := HBoxContainer.new()
		hbox.add_theme_constant_override(&"separation", 8)
		margin.add_child(hbox)

		var info := VBoxContainer.new()
		info.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		hbox.add_child(info)

		var title_label := Label.new()
		title_label.text = original_name
		title_label.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
		info.add_child(title_label)

		var meta_label := Label.new()
		meta_label.text = "%s%s" % [size_text, tr("%d days left") % days_left]
		meta_label.add_theme_color_override(&"font_color", Color(0.65, 0.68, 0.74, 1.0))
		info.add_child(meta_label)

		var restore_btn := Button.new()
		restore_btn.custom_minimum_size = Vector2(84.0, BUTTON_MIN_HEIGHT)
		restore_btn.focus_mode = Control.FOCUS_NONE
		restore_btn.text = tr("Restore")
		restore_btn.pressed.connect(func() -> void: restore_requested.emit(trash_id))
		hbox.add_child(restore_btn)

		var delete_btn := Button.new()
		delete_btn.custom_minimum_size = Vector2(116.0, BUTTON_MIN_HEIGHT)
		delete_btn.focus_mode = Control.FOCUS_NONE
		delete_btn.text = tr("Delete Forever")
		apply_danger_button_style(delete_btn)
		delete_btn.pressed.connect(_on_item_delete_pressed.bind(trash_id, original_name))
		hbox.add_child(delete_btn)


func _on_item_delete_pressed(trash_id: String, original_name: String) -> void:
	_pending_action = &"single"
	_pending_trash_id = trash_id
	_confirm_dialog.dialog_text = (
		tr('Permanently delete "%s"? This cannot be undone.') % original_name
	)
	_confirm_dialog.popup_centered_clamped()


func _on_empty_trash_pressed() -> void:
	if _items_cache.is_empty():
		return
	_pending_action = &"empty"
	_pending_trash_id = ""
	_confirm_dialog.dialog_text = (
		tr("Permanently delete all %d items in Recently Deleted? This cannot be undone.")
		% _items_cache.size()
	)
	_confirm_dialog.popup_centered_clamped()


func _on_permanent_confirm() -> void:
	var action := _pending_action
	var trash_id := _pending_trash_id
	_pending_action = &""
	_pending_trash_id = ""
	if action == &"single" and not trash_id.is_empty():
		permanent_delete_requested.emit(trash_id)
	elif action == &"empty":
		empty_trash_requested.emit()


func _on_permanent_cancel() -> void:
	_pending_action = &""
	_pending_trash_id = ""


## 为危险操作按钮应用高对比度红色警示样式。
static func apply_danger_button_style(button: Button) -> void:
	if not is_instance_valid(button):
		return
	var normal := StyleBoxFlat.new()
	normal.bg_color = Color(0.76, 0.20, 0.20, 1.0)
	normal.border_color = Color(0.55, 0.12, 0.12, 1.0)
	normal.set_border_width_all(1)
	normal.set_corner_radius_all(4)
	normal.set_content_margin_all(6)

	var pressed := StyleBoxFlat.new()
	pressed.bg_color = Color(0.62, 0.15, 0.15, 1.0)
	pressed.border_color = Color(0.45, 0.10, 0.10, 1.0)
	pressed.set_border_width_all(1)
	pressed.set_corner_radius_all(4)
	pressed.set_content_margin_all(6)

	var disabled := StyleBoxFlat.new()
	disabled.bg_color = Color(0.42, 0.25, 0.25, 0.55)
	disabled.set_corner_radius_all(4)
	disabled.set_content_margin_all(6)

	button.add_theme_stylebox_override(&"normal", normal)
	button.add_theme_stylebox_override(&"hover", normal)
	button.add_theme_stylebox_override(&"pressed", pressed)
	button.add_theme_stylebox_override(&"disabled", disabled)
	button.add_theme_color_override(&"font_color", Color.WHITE)
	button.add_theme_color_override(&"font_hover_color", Color.WHITE)
	button.add_theme_color_override(&"font_pressed_color", Color.WHITE)
	button.add_theme_color_override(&"font_disabled_color", Color(1.0, 1.0, 1.0, 0.55))
