class_name TimelineEffectsButton
extends Button


func _ready() -> void:
	tooltip_text = tr("Effects")
	if not pressed.is_connected(_on_pressed):
		pressed.connect(_on_pressed)


func _notification(what: int) -> void:
	if what == NOTIFICATION_TRANSLATION_CHANGED:
		tooltip_text = tr("Effects")


func _on_pressed() -> void:
	var top_menu := Global.top_menu_container
	if is_instance_valid(top_menu) and top_menu.has_method(&"popup_effects_menu"):
		top_menu.call(&"popup_effects_menu", self)
