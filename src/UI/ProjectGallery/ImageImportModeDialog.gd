class_name ImageImportModeDialog
extends PopupPanel

signal layer_requested
signal reference_requested
signal dismissed

var apply_to_remaining := false
var _choice_made := false
var _batch_index := 0
var _batch_total := 0

@onready var title_label := $Margin/Content/Title as Label
@onready var layer_button := $Margin/Content/Layer as Button
@onready var reference_button := $Margin/Content/Reference as Button
@onready var apply_all_checkbox := %ApplyAll as CheckBox


func _ready() -> void:
	popup_hide.connect(_on_popup_hide)
	_apply_localized_texts()


func _notification(what: int) -> void:
	if what == NOTIFICATION_TRANSLATION_CHANGED and is_node_ready():
		_apply_localized_texts()


func popup_for_image(batch_index := 0, batch_total := 0, _file_name := "") -> void:
	_choice_made = false
	apply_to_remaining = false
	_batch_index = batch_index
	_batch_total = batch_total
	if is_instance_valid(apply_all_checkbox):
		apply_all_checkbox.visible = batch_total > 1
		apply_all_checkbox.button_pressed = false
	_apply_localized_texts()
	var target_height := 218 if batch_total > 1 else 168
	size = Vector2i(360, target_height)
	popup_centered()


func should_apply_to_remaining() -> bool:
	return apply_to_remaining


func _apply_localized_texts() -> void:
	if is_instance_valid(title_label):
		if _batch_total > 1:
			title_label.text = (tr("导入图片（第 %d/%d 张）") % [maxi(_batch_index, 1), _batch_total])
		else:
			title_label.text = tr("导入图片")
	if is_instance_valid(layer_button):
		layer_button.text = tr("作为图层")
	if is_instance_valid(reference_button):
		reference_button.text = tr("作为参考图")
	if is_instance_valid(apply_all_checkbox):
		apply_all_checkbox.text = tr("对剩余图片应用相同模式")


func _on_layer_pressed() -> void:
	apply_to_remaining = (
		is_instance_valid(apply_all_checkbox)
		and apply_all_checkbox.visible
		and apply_all_checkbox.button_pressed
	)
	_choice_made = true
	layer_requested.emit()
	hide()


func _on_reference_pressed() -> void:
	apply_to_remaining = (
		is_instance_valid(apply_all_checkbox)
		and apply_all_checkbox.visible
		and apply_all_checkbox.button_pressed
	)
	_choice_made = true
	reference_requested.emit()
	hide()


func _on_popup_hide() -> void:
	if not _choice_made:
		apply_to_remaining = false
		dismissed.emit()
