class_name ImportSourceDialog
extends PopupPanel

signal files_requested
signal photos_requested
signal dismissed

var _choice_made := false

@onready var title_label := $Margin/Content/Title as Label
@onready var files_button := $Margin/Content/Files as Button
@onready var photos_button := $Margin/Content/Photos as Button


func _ready() -> void:
	popup_hide.connect(_on_popup_hide)
	_apply_localized_texts()


func _notification(what: int) -> void:
	if what == NOTIFICATION_TRANSLATION_CHANGED and is_node_ready():
		_apply_localized_texts()


func _apply_localized_texts() -> void:
	if is_instance_valid(title_label):
		title_label.text = tr("导入")
	if is_instance_valid(files_button):
		files_button.text = tr("文件")
	if is_instance_valid(photos_button):
		photos_button.text = tr("照片")


func popup_for_import() -> void:
	_choice_made = false
	popup_centered()


func _on_files_pressed() -> void:
	_choice_made = true
	files_requested.emit()
	hide()


func _on_photos_pressed() -> void:
	_choice_made = true
	photos_requested.emit()
	hide()


func _on_popup_hide() -> void:
	if not _choice_made:
		dismissed.emit()
