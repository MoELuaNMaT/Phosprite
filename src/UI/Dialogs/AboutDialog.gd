extends Window

@export var licenses: PackedStringArray = []
var godot_licenses: Array[String] = []

@onready var credits := $AboutUI/Credits as HSplitContainer
@onready var groups := $AboutUI/Credits/Groups as Tree
@onready var story_container := %AboutStory as ScrollContainer
@onready var story_motivation_heading := %MotivationHeading as Label
@onready var story_motivation_body := %MotivationBody as Label
@onready var story_origin_heading := %OriginHeading as Label
@onready var story_origin_body := %OriginBody as Label
@onready var license_container := %PixeloramaLicense as VBoxContainer
@onready var godot_licenses_container := %GodotLicenses as VBoxContainer
@onready var third_party_licenses_container := %ThirdPartyLicenses as VBoxContainer
@onready var godot_license_tabs := %GodotLicenses/GodotLicenseTabs as TabBar
@onready var godot_license_text := %GodotLicenses/GodotLicenseText as TextEdit
@onready var third_party_license_tabs := %ThirdPartyLicenses/ThirdPartyLicenseTabs as TabBar
@onready var third_party_license_text := %ThirdPartyLicenses/ThirdPartyLicenseText as TextEdit
@onready var app_slogan := %AppSlogan as Label
@onready var made_by_label := $AboutUI/FooterRow/FooterText/MadeBy as Label
@onready var copyright_label := $AboutUI/FooterRow/FooterText/Copyright as Label
@onready var close_button := %CloseAboutButton as Button


func _ready() -> void:
	groups.focus_mode = Control.FOCUS_NONE
	close_button.focus_mode = Control.FOCUS_NONE
	_refresh_texts()
	_refresh_label_colors()
	for godot_license in Engine.get_copyright_info():
		godot_license_tabs.add_tab(godot_license.name)
		var license_text: String = godot_license.name + "\n\n"
		for part in godot_license.parts:
			license_text += "Files:\n"
			for file in part.files:
				license_text += "\t" + file + "\n"
			for copyright in part.copyright:
				license_text += "© " + copyright + "\n"
			var license_name: String = part.get("license", "")
			license_text += "License: " + license_name + "\n\n"
			for license in Engine.get_license_info():
				if license in license_name:
					license_text += Engine.get_license_info()[license] + "\n\n"
		godot_licenses.append(license_text)
	if not godot_licenses.is_empty():
		godot_license_text.text = godot_licenses[0]

	third_party_license_tabs.add_tab("Keychain")
	third_party_license_tabs.add_tab("Roboto font")
	third_party_license_tabs.add_tab("Dockable Container")
	third_party_license_tabs.add_tab("aimgio")
	third_party_license_tabs.add_tab("godot-gdgifexporter")
	third_party_license_tabs.add_tab("cleanEdge")
	third_party_license_tabs.add_tab("OmniScale")
	third_party_license_tabs.add_tab("Material Maker")
	third_party_license_tabs.add_tab("gd-obj")
	if not licenses.is_empty():
		third_party_license_text.text = licenses[0]


func _notification(what: int) -> void:
	if what == NOTIFICATION_THEME_CHANGED and is_node_ready():
		_refresh_label_colors()
	elif what == NOTIFICATION_TRANSLATION_CHANGED and is_node_ready():
		_refresh_texts()


func _refresh_texts() -> void:
	app_slogan.text = tr("Phosprite - Pixel art, reimagined for iPad")
	story_motivation_heading.text = tr("Why Phosprite Was Built")
	story_motivation_body.text = tr(
		# gdlint: ignore=max-line-length
		"Phosprite started from a simple goal: having a free, comfortable pixel art app on iPad. After my subscription to another pixel art app expired, I found it restricted exports to just once per day. I believe an app can earn paid support by offering richer features, rather than crippling basic usability until users are forced to pay."
	)
	story_origin_heading.text = tr("Upstream Origin & MIT Credits")
	story_origin_body.text = tr(
		# gdlint: ignore=max-line-length
		"Phosprite is developed as a fork of Pixelorama by Orama Interactive and its open-source contributors, redesigned for iPad touch and Apple Pencil workflows. Special thanks to Orama Interactive and all upstream contributors under the MIT License."
	)
	made_by_label.text = tr("Built on Pixelorama by Orama Interactive and contributors")
	copyright_label.text = tr("©2019-present by Orama Interactive and contributors")
	close_button.text = tr("Close")


func _refresh_label_colors() -> void:
	var fg := get_theme_color(&"font_color", &"Label")
	if is_instance_valid(app_slogan) and app_slogan.label_settings != null:
		app_slogan.label_settings.font_color = fg
	if is_instance_valid(copyright_label) and copyright_label.label_settings != null:
		copyright_label.label_settings.font_color = fg
	for lbl: Label in [
		story_motivation_heading,
		story_motivation_body,
		story_origin_heading,
		story_origin_body,
		made_by_label,
	]:
		if is_instance_valid(lbl):
			lbl.add_theme_color_override(&"font_color", fg)


func _on_about_to_popup() -> void:
	title = tr("About Phosprite") + " " + Global.current_version
	_refresh_texts()
	_refresh_label_colors()
	groups.clear()
	var groups_root := groups.create_item()
	var story_button := groups.create_item(groups_root)
	var license_button := groups.create_item(groups_root)
	var godot_license_button := groups.create_item(groups_root)
	var third_party_licenses_button := groups.create_item(groups_root)

	story_button.set_text(0, "  " + tr("About & Origin"))
	story_button.set_metadata(0, "Story")
	license_button.set_text(0, "  " + tr("License"))
	license_button.set_metadata(0, "License")
	godot_license_button.set_text(0, "  " + tr("Godot Licenses"))
	godot_license_button.set_metadata(0, "Godot Licenses")
	third_party_licenses_button.set_text(0, "  " + tr("Third-party Licenses"))
	third_party_licenses_button.set_metadata(0, "Third-party Licenses")

	story_button.select(0)
	_on_groups_item_selected()


func _on_visibility_changed() -> void:
	if visible:
		return
	groups.clear()
	Global.dialog_open(false)


func _on_groups_item_selected() -> void:
	for child in credits.get_children():
		if child != groups:
			child.visible = false
	var selected_item := groups.get_selected()
	var selected := str(selected_item.get_metadata(0)) if selected_item != null else "Story"
	if selected == "Story":
		story_container.visible = true
	elif selected == "License":
		license_container.visible = true
	elif selected == "Godot Licenses":
		godot_licenses_container.visible = true
	elif selected == "Third-party Licenses":
		third_party_licenses_container.visible = true


func _on_godot_license_tabs_tab_changed(tab: int) -> void:
	if tab >= 0 and tab < godot_licenses.size():
		godot_license_text.text = godot_licenses[tab]


func _on_third_party_license_tabs_tab_changed(tab: int) -> void:
	if tab >= 0 and tab < licenses.size():
		third_party_license_text.text = licenses[tab]


func _on_close_requested() -> void:
	hide()
