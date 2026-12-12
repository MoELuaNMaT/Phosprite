extends AcceptDialog

enum Tabs { GENERAL, TILESETS, AUTHOR }

const StoragePolicy := preload("res://src/PlatformServices/StoragePolicy.gd")
const SAVE_TEXTURE := preload("uid://cvc120a27s57m")
const DUPLICATE_TEXTURE := preload("res://assets/graphics/timeline/copy_frame.png")
const REMOVE_TEXTURE := preload("res://assets/graphics/misc/close.png")

var _selected_tileset: TileSetCustom
var _current_tileset_name_filter: String
var _is_populating_fields := false
var _force_managed_mode_for_test := false

@onready var list := $HSplitContainer/List as ItemList
@onready var general_container := %GeneralContainer as VBoxContainer
@onready var size_value_label := %SizeValueLabel as Label
@onready var color_mode_value_label := %ColorModeValueLabel as Label
@onready var frames_value_label := %FramesValueLabel as Label
@onready var layers_value_label := %LayersValueLabel as Label
@onready var name_line_edit := %NameLineEdit as LineEdit
@onready var license_text_edit := %LicenseTextEdit as TextEdit
@onready var user_data_text_edit := %UserDataTextEdit as TextEdit

@onready var tilesets_container := %TilesetsContainer as VBoxContainer
@onready var tilesets_list := %TilesetsList as Tree
@onready var filter_by_name_edit := %FilterByNameEdit as LineEdit

@onready var author_container := %AuthorContainer as VBoxContainer
@onready var display_name_value_label := %DisplayNameValueLabel as Label
@onready var real_name_value_label := %RealNameValueLabel as Label
@onready var contact_value_label := %ContactValueLabel as Label
@onready var company_studio_value_label := %CompanyStudioValueLabel as Label
@onready
var export_tileset_confirmation_dialog: ConfirmationDialog = $ExportTilesetConfirmationDialog


func _ready() -> void:
	list.select(0)


func _is_managed_project_storage() -> bool:
	return _force_managed_mode_for_test or StoragePolicy.uses_managed_project_storage()


func _on_visibility_changed() -> void:
	Global.dialog_open(visible)
	var project: Project = Global.current_project
	size_value_label.text = str(project.size)
	if project.get_image_format() == Image.FORMAT_RGBA8:
		color_mode_value_label.text = "RGBA8"
	else:
		color_mode_value_label.text = str(project.get_image_format())
	if project.is_indexed():
		color_mode_value_label.text += " (%s)" % tr("Indexed")
	frames_value_label.text = str(project.frames.size())
	layers_value_label.text = str(project.layers.size())
	var managed := _is_managed_project_storage()
	_is_populating_fields = true
	name_line_edit.text = project.name
	name_line_edit.editable = not managed
	name_line_edit.tooltip_text = (
		tr("Rename managed projects from the Project Gallery.") if managed else ""
	)
	license_text_edit.text = project.license
	user_data_text_edit.text = project.user_data
	filter_by_name_edit.text = ""
	_is_populating_fields = false
	display_name_value_label.text = project.author_display_name
	real_name_value_label.text = project.author_real_name
	contact_value_label.text = project.author_contact
	company_studio_value_label.text = project.author_company
	_rebuild_tilesets_list()


func _on_list_item_selected(index: int) -> void:
	general_container.hide()
	tilesets_container.hide()
	author_container.hide()
	match index:
		Tabs.GENERAL:
			general_container.show()
		Tabs.TILESETS:
			tilesets_container.show()
		Tabs.AUTHOR:
			author_container.show()


func _on_filter_by_name_line_edit_text_changed(new_text: String) -> void:
	_current_tileset_name_filter = new_text.strip_edges()
	apply_search_filters()


func apply_search_filters() -> void:
	var tree_item: TreeItem = tilesets_list.get_root().get_first_child()
	var results: Array[TreeItem] = []
	var should_reset := _current_tileset_name_filter.is_empty()
	while tree_item != null:  # Loop through Tree's TreeItems.
		if not _current_tileset_name_filter.is_empty():
			if _current_tileset_name_filter.is_subsequence_ofn(tree_item.get_text(0)):
				results.append(tree_item)
		if should_reset:
			tree_item.visible = true
		else:
			tree_item.collapsed = true
			tree_item.visible = false
		tree_item = tree_item.get_next_in_tree()
	var expanded: Array[TreeItem] = []
	for result in results:
		var item: TreeItem = result
		while item.get_parent():
			if expanded.has(item):
				break
			item.collapsed = false
			item.visible = true
			expanded.append(item)
			item = item.get_parent()
	if not results.is_empty():
		tilesets_list.scroll_to_item(results[0])


func _rebuild_tilesets_list() -> void:
	if not is_instance_valid(tilesets_list) or Global.current_project == null:
		return
	tilesets_list.clear()
	var root_item := tilesets_list.create_item()
	for i in Global.current_project.tilesets.size():
		_create_tileset_tree_item(i, root_item)
	apply_search_filters()


func _refresh_tilesets_list_if_visible() -> void:
	if is_instance_valid(self) and visible and Global.current_project != null:
		_rebuild_tilesets_list()


func _resolve_tileset_from_item(item: TreeItem, column := 0) -> TileSetCustom:
	if item == null or Global.current_project == null:
		return null
	var meta: Variant = item.get_metadata(column)
	if not (meta is TileSetCustom):
		return null
	var tileset := meta as TileSetCustom
	if not Global.current_project.tilesets.has(tileset):
		return null
	return tileset


func _create_tileset_tree_item(i: int, root_item: TreeItem) -> void:
	var tileset := (Global.current_project as Project).tilesets[i]
	var tree_item := tilesets_list.create_item(root_item)
	var item_text := tileset.get_text_info(i)
	var using_layers := tileset.find_using_layers(Global.current_project as Project)
	for tile: TileSetCustom.Tile in tileset.tiles:
		var preview: Image = tile.image
		if not preview.get_used_rect().size == Vector2i.ZERO:
			var icon := Image.create_from_data(
				preview.get_width(),
				preview.get_height(),
				preview.has_mipmaps(),
				preview.get_format(),
				preview.get_data()
			)
			var tex := ImageTexture.create_from_image(icon)
			tex.set_size_override(Vector2i(32, 32))
			tree_item.set_icon(0, tex)
			break
	for j in using_layers.size():
		if j == 0:
			item_text += "\n┖╴ Used by: "
		item_text += using_layers[j].name
		if j != using_layers.size() - 1:
			item_text += ", "
	tree_item.set_text(0, item_text)
	tree_item.set_metadata(0, tileset)
	tree_item.add_button(0, SAVE_TEXTURE, -1, false, "Export")
	tree_item.add_button(0, DUPLICATE_TEXTURE, -1, false, "Duplicate")
	tree_item.add_button(0, REMOVE_TEXTURE, -1, using_layers.size() > 0, "Delete")


func _on_tilesets_list_item_activated() -> void:
	var item := tilesets_list.get_selected()
	var tileset := _resolve_tileset_from_item(item)
	if tileset == null:
		return
	# Setting it to editable here shows line edit only on double click
	item.set_editable(0, true)
	# track old name for undo
	item.set_text(0, tileset.name)
	tilesets_list.edit_selected()


func _on_tilesets_list_item_edited() -> void:
	var item := tilesets_list.get_edited()
	var tileset := _resolve_tileset_from_item(item)
	if tileset == null:
		return
	var project: Project = Global.current_project
	var tileset_index := project.tilesets.find(tileset)
	var old_name := tileset.name
	var new_name = item.get_text(0).strip_edges()
	if new_name.is_empty():
		new_name = old_name
	item.set_editable(0, false)
	project.undo_redo.create_action("Rename tileset")
	project.undo_redo.add_do_property(tileset, "name", new_name)
	project.undo_redo.add_do_method(_refresh_tilesets_list_if_visible)
	project.undo_redo.add_undo_property(tileset, "name", old_name)
	project.undo_redo.add_undo_method(_refresh_tilesets_list_if_visible)
	project.undo_redo.add_do_method(Global.undo_or_redo.bind(false))
	project.undo_redo.add_undo_method(Global.undo_or_redo.bind(true))
	project.undo_redo.commit_action()

	# Update the entry in the list
	var item_text := tileset.get_text_info(tileset_index)
	var using_layers := tileset.find_using_layers(Global.current_project as Project)
	for j in using_layers.size():
		if j == 0:
			item_text += "\n┖╴ Used by: "
		item_text += using_layers[j].name
		if j != using_layers.size() - 1:
			item_text += ", "
	item.set_text(0, item_text)


func _on_name_line_edit_text_changed(new_text: String) -> void:
	if _is_populating_fields or _is_managed_project_storage() or Global.current_project == null:
		return
	new_text = new_text.strip_edges()
	if new_text.is_empty() or !new_text.is_valid_filename():
		new_text = tr("untitled")
	Global.current_project.name = new_text


func _on_license_text_edit_text_changed() -> void:
	if _is_populating_fields or Global.current_project == null:
		return
	var next_license := license_text_edit.text
	if Global.current_project.license == next_license:
		return
	Global.current_project.license = next_license
	Global.current_project.has_changed = true


func _on_user_data_text_edit_text_changed() -> void:
	if _is_populating_fields or Global.current_project == null:
		return
	var next_user_data := user_data_text_edit.text
	if Global.current_project.user_data == next_user_data:
		return
	Global.current_project.user_data = next_user_data
	Global.current_project.has_changed = true


func _on_tilesets_list_button_clicked(item: TreeItem, column: int, id: int, _mbi: int) -> void:
	var project: Project = Global.current_project
	var tileset := _resolve_tileset_from_item(item, column)
	if tileset == null or project == null:
		return
	_selected_tileset = tileset
	if id == 0:  # Export
		export_tileset_confirmation_dialog.selected_tileset = _selected_tileset
		export_tileset_confirmation_dialog.popup_centered_clamped()
	elif id == 1:  # Duplicate
		var new_tileset := tileset.duplicate()
		for i in range(1, tileset.tiles.size()):
			var tile := tileset.tiles[i]
			var new_image := Image.new()
			new_image.copy_from(tile.image)
			new_tileset.add_tile(new_image, null)
		project.undo_redo.create_action("Duplicate tileset")
		project.undo_redo.add_do_method(func(): project.tilesets.append(new_tileset))
		project.undo_redo.add_do_method(_refresh_tilesets_list_if_visible)
		project.undo_redo.add_do_method(Global.undo_or_redo.bind(false))
		project.undo_redo.add_undo_method(func(): project.tilesets.erase(new_tileset))
		project.undo_redo.add_undo_method(_refresh_tilesets_list_if_visible)
		project.undo_redo.add_undo_method(Global.undo_or_redo.bind(true))
		project.undo_redo.commit_action()
	elif id == 2:  # Delete
		if tileset.find_using_layers(project).size() > 0:
			return
		var delete_index := project.tilesets.find(tileset)
		project.undo_redo.create_action("Delete tileset")
		project.undo_redo.add_do_method(func(): project.tilesets.erase(tileset))
		project.undo_redo.add_do_method(_refresh_tilesets_list_if_visible)
		project.undo_redo.add_do_method(Global.undo_or_redo.bind(false))
		project.undo_redo.add_undo_method(
			func():
				if not project.tilesets.has(tileset):
					project.tilesets.insert(clampi(delete_index, 0, project.tilesets.size()), tileset)
		)
		project.undo_redo.add_undo_method(_refresh_tilesets_list_if_visible)
		project.undo_redo.add_undo_method(Global.undo_or_redo.bind(true))
		project.undo_redo.commit_action()
