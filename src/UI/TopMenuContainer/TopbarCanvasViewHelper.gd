extends RefCounted

## 顶栏画布视图与参考图导入辅助类（拆出以保持 TopMenuContainer.gd 体积精简）。

const CANVAS_VIEW_TOPBAR_ICON := preload("res://assets/graphics/ui/tabler/grid-3x3.svg")
const IMPORT_REFERENCE_ID := 20001


static func create_canvas_view_button(
	on_id_pressed: Callable, on_about_to_popup: Callable
) -> MenuButton:
	var btn := MenuButton.new()
	btn.name = &"CanvasViewButton"
	btn.focus_mode = Control.FOCUS_ALL
	btn.mouse_default_cursor_shape = Control.CURSOR_POINTING_HAND
	btn.tooltip_text = TranslationServer.translate("Canvas View")
	var popup := btn.get_popup()
	popup.hide_on_checkable_item_selection = false
	populate_canvas_view_popup(popup)
	popup.id_pressed.connect(on_id_pressed)
	popup.about_to_popup.connect(on_about_to_popup)
	return btn


static func style_canvas_view_button(
	button: MenuButton,
	ipad_editor: bool,
	icon_size: Vector2,
	stage2_mode: bool,
	q_icon: Texture2D = null,
) -> void:
	if not is_instance_valid(button):
		return
	if stage2_mode:
		button.icon = q_icon if q_icon != null else CANVAS_VIEW_TOPBAR_ICON
		return
	button.text = "" if ipad_editor else TranslationServer.translate("Canvas View")
	button.icon = CANVAS_VIEW_TOPBAR_ICON if ipad_editor else null
	button.icon_alignment = HORIZONTAL_ALIGNMENT_CENTER
	button.flat = ipad_editor
	button.tooltip_text = TranslationServer.translate("Canvas View")
	button.custom_minimum_size = icon_size if ipad_editor else Vector2.ZERO


static func ensure_reference_import_menu(
	host: Node, existing: PopupMenu, on_selected: Callable
) -> PopupMenu:
	if is_instance_valid(existing):
		return existing
	var menu := PopupMenu.new()
	menu.name = &"TopbarReferenceImportMenu"
	menu.add_item(TranslationServer.translate("Files"), 0)
	menu.add_item(TranslationServer.translate("Photos"), 1)
	host.add_child(menu)
	menu.id_pressed.connect(on_selected)
	return menu


static func populate_canvas_view_popup(popup: PopupMenu) -> void:
	popup.clear()
	popup.add_check_item(TranslationServer.translate("Show Grid"), Global.ViewMenu.SHOW_GRID)
	popup.add_check_item(
		TranslationServer.translate("Show Pixel Grid"), Global.ViewMenu.SHOW_PIXEL_GRID
	)
	popup.add_check_item(TranslationServer.translate("Mirror View"), Global.ViewMenu.MIRROR_VIEW)
	popup.add_check_item(
		TranslationServer.translate("Grayscale View"), Global.ViewMenu.GREYSCALE_VIEW
	)
	popup.add_separator()
	popup.add_check_item(TranslationServer.translate("Show Rulers"), Global.ViewMenu.SHOW_RULERS)
	popup.add_check_item(TranslationServer.translate("Show Guides"), Global.ViewMenu.SHOW_GUIDES)
	(
		popup
		. add_check_item(
			TranslationServer.translate("Show Reference Images"),
			Global.ViewMenu.SHOW_REFERENCE_IMAGES,
		)
	)
	popup.add_separator()
	popup.add_item(TranslationServer.translate("Import Reference…"), IMPORT_REFERENCE_ID)


static func is_view_option_checked(item_id: int) -> bool:
	match item_id:
		Global.ViewMenu.SHOW_GRID:
			return Global.draw_grid
		Global.ViewMenu.SHOW_PIXEL_GRID:
			return Global.draw_pixel_grid
		Global.ViewMenu.MIRROR_VIEW:
			return Global.mirror_view
		Global.ViewMenu.GREYSCALE_VIEW:
			return Global.greyscale_view
		Global.ViewMenu.SHOW_RULERS:
			return Global.show_rulers
		Global.ViewMenu.SHOW_GUIDES:
			return Global.show_guides
		Global.ViewMenu.SHOW_REFERENCE_IMAGES:
			return Global.show_reference_images
	return false


static func sync_view_popup_checks(popup: PopupMenu) -> void:
	if not is_instance_valid(popup):
		return
	for item_id in [
		Global.ViewMenu.SHOW_GRID,
		Global.ViewMenu.SHOW_PIXEL_GRID,
		Global.ViewMenu.MIRROR_VIEW,
		Global.ViewMenu.GREYSCALE_VIEW,
		Global.ViewMenu.SHOW_RULERS,
		Global.ViewMenu.SHOW_GUIDES,
		Global.ViewMenu.SHOW_REFERENCE_IMAGES,
	]:
		var idx := popup.get_item_index(item_id)
		if idx >= 0:
			popup.set_item_checked(idx, is_view_option_checked(item_id))
	var import_idx := popup.get_item_index(IMPORT_REFERENCE_ID)
	if import_idx >= 0:
		popup.set_item_disabled(import_idx, Global.current_project == null)


static func populate_ipad_canvas_aids(popup: PopupMenu) -> void:
	popup.add_check_item(TranslationServer.translate("Show Grid"), Global.ViewMenu.SHOW_GRID)
	popup.add_check_item(
		TranslationServer.translate("Show Pixel Grid"), Global.ViewMenu.SHOW_PIXEL_GRID
	)
	popup.add_check_item(TranslationServer.translate("Mirror View"), Global.ViewMenu.MIRROR_VIEW)
	popup.add_check_item(
		TranslationServer.translate("Grayscale View"), Global.ViewMenu.GREYSCALE_VIEW
	)
	popup.add_separator()
	popup.add_check_item(TranslationServer.translate("Show Rulers"), Global.ViewMenu.SHOW_RULERS)
	popup.add_check_item(TranslationServer.translate("Show Guides"), Global.ViewMenu.SHOW_GUIDES)
	(
		popup
		. add_check_item(
			TranslationServer.translate("Show Reference Images"),
			Global.ViewMenu.SHOW_REFERENCE_IMAGES,
		)
	)
	popup.add_separator()
	popup.add_item(TranslationServer.translate("Import Reference…"), IMPORT_REFERENCE_ID)


static func populate_ipad_select_actions(
	select_sub: PopupMenu, modify_sub: PopupMenu, on_select: Callable, on_modify: Callable
) -> void:
	for entry in [
		[Global.SelectMenu.SELECT_ALL, "All"],
		[Global.SelectMenu.CLEAR, "Clear"],
		[Global.SelectMenu.RESELECT, "Reselect"],
		[Global.SelectMenu.INVERT, "Invert"],
		[Global.SelectMenu.SELECT_CEL_AREA, "Select cel area"],
	]:
		select_sub.add_item(TranslationServer.translate(entry[1]), entry[0])
	select_sub.id_pressed.connect(on_select)
	modify_sub.add_item(TranslationServer.translate("Expand"), 0)
	modify_sub.add_item(TranslationServer.translate("Shrink"), 1)
	modify_sub.add_item(TranslationServer.translate("Border"), 2)
	modify_sub.add_item(TranslationServer.translate("Center"), 3)
	modify_sub.id_pressed.connect(on_modify)


static func sync_ipad_select_actions(ipad_select: PopupMenu, source_select: PopupMenu) -> void:
	if not is_instance_valid(ipad_select) or not is_instance_valid(source_select):
		return
	for sel_id in [Global.SelectMenu.CLEAR, Global.SelectMenu.RESELECT]:
		var s_idx := ipad_select.get_item_index(sel_id)
		var orig_idx := source_select.get_item_index(sel_id)
		if s_idx >= 0 and orig_idx >= 0:
			ipad_select.set_item_disabled(s_idx, source_select.is_item_disabled(orig_idx))


static func popup_reference_source_menu(menu: PopupMenu, anchor: Control) -> void:
	if is_instance_valid(anchor) and anchor.is_inside_tree():
		menu.reset_size()
		var min_sz := menu.get_contents_minimum_size()
		var desired := Vector2i(maxi(120, ceili(min_sz.x)), maxi(44, ceili(min_sz.y)))
		var safe := TimelineHeaderControls.resolve_control_safe_bounds(anchor)
		var clamped := TimelineHeaderControls.clamp_anchored_popup_rect(
			anchor.get_global_rect(), desired, safe, false
		)
		menu.popup_on_parent(Rect2i(clamped.position, Vector2i.ONE))
		menu.position = clamped.position
	else:
		menu.popup_centered_clamped()


static func copy_source_menu(source: PopupMenu, destination: PopupMenu) -> void:
	if source == null or destination == null:
		return
	destination.clear()
	for i in source.item_count:
		var id := source.get_item_id(i)
		var title := source.get_item_text(i)
		if source.is_item_separator(i):
			destination.add_separator(title, id)
		elif source.is_item_radio_checkable(i):
			destination.add_radio_check_item(title, id)
		elif source.is_item_checkable(i):
			destination.add_check_item(title, id)
		else:
			destination.add_item(title, id)
		var target := destination.item_count - 1
		destination.set_item_checked(target, source.is_item_checked(i))
		destination.set_item_disabled(target, source.is_item_disabled(i))
