extends Control

## Needed because it is not possible to detect if a native file dialog is open or not.
signal save_file_dialog_opened(opened: bool)
signal editor_mount_completed

## The three ways a project can be saved. They cannot be told apart by
## [member Project.save_path]: a first Save, a Save As and a quit Save all reach
## the same entry point, but only the quit Save acts on a project other than the
## current one, and only Save As asks the user for a file name.
enum SaveIntent { SAVE, SAVE_AS, QUIT_SAVE }

const SPLASH_DIALOG_SCENE_PATH := "res://src/UI/Dialogs/SplashDialog.tscn"
const DEFERRED_EDITOR_BUNDLE_PATH := "res://src/UI/DeferredEditorBundle.tscn"
const DEFERRED_EDITOR_PREWARM_PATHS: PackedStringArray = [
	"res://src/UI/TopMenuContainer/TopMenuContainer.tscn",
	"res://src/UI/3DObjectTree.tscn",
	"res://src/UI/UI.tscn",
	"res://src/UI/Dialogs/ExportDialog.tscn",
]

## Platform policy for where .pxo files live; see the script for the iPad rules.
const STORAGE_POLICY := preload("res://src/PlatformServices/StoragePolicy.gd")
const PROJECT_SAVE_COORDINATOR := preload("res://src/ProjectLibrary/ProjectSaveCoordinator.gd")
const APP_SHELL_CONTROLLER := preload("res://src/AppShell/AppShellController.gd")
const IOS_DOCUMENT_BRIDGE := preload("res://src/PlatformServices/IOSDocumentBridge.gd")
const PROJECT_EXPORT_COORDINATOR := preload("res://src/ProjectLibrary/ProjectExportCoordinator.gd")
const TOUCH_UI_BEHAVIOR := preload("res://src/InputAdapter/TouchUIBehavior.gd")
const TOUCH_POINTER_TRACKER := preload("res://src/InputAdapter/TouchPointerTracker.gd")

var opensprite_file_selected := false
var redone := false
var is_quitting_on_save := false
var is_writing_text := false
var changed_projects_on_quit: Array[Project]
var cursor_image := preload("res://assets/graphics/cursor.png")
## Used to download an image when dragged and dropped directly from a browser into Pixelorama
var url_to_download := ""
var splash_dialog: AcceptDialog:
	get:
		if not is_instance_valid(_splash_dialog):
			_splash_dialog = load(SPLASH_DIALOG_SCENE_PATH).instantiate()
			add_child(_splash_dialog)
		return _splash_dialog
var project_save_coordinator: ProjectSaveCoordinator
var app_shell_controller: AppShellController
var ios_document_bridge: IOSDocumentBridge
var project_export_coordinator: ProjectExportCoordinator
var touch_ui_behavior: TouchUIBehavior
var touch_pointer_tracker: TouchPointerTracker
var is_editor_mounted := false
var _owns_touch_pointer_tracker := false
var _last_session_last_project := ""
var _splash_dialog: AcceptDialog
var _editor_nodes_attached := false
var _prewarmed_editor_resources: Array[Resource] = []
var _editor_mounting_in_progress := false

@onready var project_gallery_root := $ProjectGalleryRoot as ProjectGallery
@onready var dialogs_container := $Dialogs as Control
@onready var editor_root := get_node_or_null(^"MenuAndUI") as Control
@onready var top_menu_container := get_node_or_null(^"MenuAndUI/TopMenuContainer") as Panel
@onready var main_ui := get_node_or_null(^"MenuAndUI/UI/DockableContainer") as DockableContainer
## Dialog used to open images and project (.pxo) files.
@onready var open_sprite_dialog := get_node_or_null(^"Dialogs/OpenSprite") as FileDialog
## Dialog used to save project (.pxo) files.
@onready var save_sprite_dialog := get_node_or_null(^"Dialogs/SaveSprite") as FileDialog
@onready var save_sprite_html5 := get_node_or_null(^"Dialogs/SaveSpriteHTML5") as ConfirmationDialog
@onready var tile_mode_offsets_dialog := (
	get_node_or_null(^"Dialogs/TileModeOffsetsDialog") as ConfirmationDialog
)
@onready var quit_dialog: ConfirmationDialog = $Dialogs/QuitDialog
@onready var quit_and_save_dialog: ConfirmationDialog = $Dialogs/QuitAndSaveDialog
@onready var restore_session_confirmation_dialog := (
	$Dialogs/RestoreSessionConfirmationDialog as ConfirmationDialog
)
@onready var project_recovery_dialog := $Dialogs/ProjectRecoveryDialog as ConfirmationDialog
@onready var new_project_dialog := $Dialogs/NewProjectDialog as NewProjectDialog
@onready var import_source_dialog := $Dialogs/ImportSourceDialog as ImportSourceDialog
@onready var image_import_mode_dialog := $Dialogs/ImageImportModeDialog as ImageImportModeDialog
@onready var export_dialog := get_node_or_null(^"Dialogs/ExportDialog") as ConfirmationDialog
@onready var download_confirmation := $Dialogs/DownloadImageConfirmationDialog as ConfirmationDialog
@onready var image_request := $ImageRequest as HTTPRequest


class CLI:
	static var args_list := {
		["rel-dir="]:
		[dummy, "(Default='PWD') The directory using which relative paths are resolved."],
		["--version", "--pixelorama-version"]:
		[CLI.print_version, "Prints current Phosprite version"],
		["--size"]: [CLI.print_project_size, "Prints size of the given project"],
		["--framecount"]: [CLI.print_frame_count, "Prints total frames in the current project"],
		["--export", "-e"]: [CLI.enable_export, "Indicates given project should be exported"],
		["--spritesheet", "-s"]:
		[CLI.enable_spritesheet, "Indicates given project should be exported as spritesheet"],
		["--output", "-o"]: [CLI.set_output, "[path] Name of output file (with extension)"],
		["--scale"]: [CLI.set_export_scale, "[integer] Scales up the export image by a number"],
		["--frames", "-f"]: [CLI.set_frames, "[integer-integer] Used to specify frame range"],
		["--direction", "-d"]: [CLI.set_direction, "[0, 1, 2] Specifies direction"],
		["--json"]: [CLI.set_json, "Export the JSON data of the project"],
		["--split-layers"]: [CLI.set_split_layers, "Each layer exports separately"],
		["--sheet_layers_as_separate_files"]:
		[
			CLI.set_sheet_layers_as_separate_files,
			"Spritesheets in split layer mode will export multiple files for each layer."
		],
		["--help", "-h", "-?"]: [CLI.generate_help, "Displays this help page"],
		["--scene"]: [CLI.dummy, "Used internally by Godot."]
	}

	static func generate_help(_project: Project, _next_arg: String):
		# gdlint: ignore=max-line-length
		var win_path_msg := "NOTE: If your files are using relative paths (e.g. example.pxo instead of path/to/example.pxo) it is recommended to set [color=green]rel-dir='%CD%'[/color] (for Windows).\n"
		var help := str(
			(
				"""
 =========================================================================\n
Help for Phosprite's CLI.

Usage:
\t[b]%s[/b] [color=orange][SYSTEM OPTIONS][/color] -- [color=green][USER OPTIONS][/color] [FILES]...

Use -h in place of [SYSTEM OPTIONS] to see [SYSTEM OPTIONS].
Or use -h in place of [USER OPTIONS] to see [USER OPTIONS].

some useful [b][SYSTEM OPTIONS][/b] are:
[color=orange]--headless[/color]     Run in headless mode.
[color=orange]--quit[/color]         Close Phosprite after current command.


[b][USER OPTIONS][/b]:\n
(The terms in [ ] reflect the valid type for corresponding argument).
%s
"""
				% [
					OS.get_executable_path().get_file(),
					win_path_msg if OS.get_name() == "Windows" else ""
				]
			)
		)
		for command_group: Array in args_list.keys():
			help += str(
				"[color=green][b]",
				var_to_str(command_group).replace("[", "").replace("]", "").replace('"', ""),
				"[/b][/color]",
				"\t\t".c_unescape(),
				args_list[command_group][1],
				"\n".c_unescape()
			)
		help += "========================================================================="
		print_rich(help)

	## Dedicated place for command line args callables
	static func print_version(_project: Project, _next_arg: String) -> void:
		print(Global.current_version)

	static func print_project_size(project: Project, _next_arg: String) -> void:
		print(project.size)

	static func print_frame_count(project: Project, _next_arg: String) -> void:
		print(project.frames.size())

	static func enable_export(_project: Project, _next_arg: String):
		return true

	static func enable_spritesheet(project: Project, _next_arg: String):
		project.export_profile.current_tab = Export.ExportTab.SPRITESHEET
		return true

	static func set_output(project: Project, next_arg: String) -> void:
		if not next_arg.is_empty():
			project.file_name = next_arg.get_file().get_basename()
			var directory_path = next_arg.get_base_dir()
			if directory_path != ".":
				project.export_directory_path = directory_path
			var extension := next_arg.get_extension()
			project.file_format = Export.get_file_format_from_extension(extension)

	static func set_export_scale(project: Project, next_arg: String) -> void:
		if not next_arg.is_empty():
			if next_arg.is_valid_float():
				project.export_profile.resize = next_arg.to_float() * 100

	static func set_frames(project: Project, next_arg: String) -> void:
		if not next_arg.is_empty():
			if next_arg.contains("-"):
				var frame_numbers := next_arg.split("-")
				if frame_numbers.size() > 1:
					project.selected_cels.clear()
					var frame_number_1 := 0
					if frame_numbers[0].is_valid_int():
						frame_number_1 = frame_numbers[0].to_int() - 1
					frame_number_1 = clampi(frame_number_1, 0, project.frames.size() - 1)
					var frame_number_2 := project.frames.size() - 1
					if frame_numbers[1].is_valid_int():
						frame_number_2 = frame_numbers[1].to_int() - 1
					frame_number_2 = clampi(frame_number_2, 0, project.frames.size() - 1)
					for frame in range(frame_number_1, frame_number_2 + 1):
						project.selected_cels.append([frame, project.current_layer])
						project.change_cel(frame)
						project.export_profile.frame_current_tag = (
							Export.ExportFrames.SELECTED_FRAMES
						)
			elif next_arg.is_valid_int():
				var frame_number := next_arg.to_int() - 1
				frame_number = clampi(frame_number, 0, project.frames.size() - 1)
				project.selected_cels = [[frame_number, project.current_layer]]
				project.change_cel(frame_number)
				project.export_profile.frame_current_tag = Export.ExportFrames.SELECTED_FRAMES

	static func set_direction(project: Project, next_arg: String) -> void:
		if not next_arg.is_empty():
			next_arg = next_arg.to_lower()
			if next_arg == "0" or next_arg.contains("forward"):
				project.export_profile.direction = Export.AnimationDirection.FORWARD
			elif next_arg == "1" or next_arg.contains("backward"):
				project.export_profile.direction = Export.AnimationDirection.BACKWARDS
			elif next_arg == "2" or next_arg.contains("ping"):
				project.export_profile.direction = Export.AnimationDirection.PING_PONG
			else:
				print(Export.AnimationDirection.keys()[project.export_profile.direction])
		else:
			print(Export.AnimationDirection.keys()[project.export_profile.direction])

	static func set_json(project: Project, _next_arg: String) -> void:
		project.export_profile.export_json = true

	static func set_split_layers(project: Project, _next_arg: String) -> void:
		project.export_profile.split_layers = true

	static func set_sheet_layers_as_separate_files(project: Project, _next_arg: String) -> void:
		project.export_profile.sheet_layers_as_separate_files = true

	static func dummy(_project: Project, _next_arg: String) -> void:
		pass


func _init() -> void:
	Global.project_switched.connect(_project_switched)
	if not DirAccess.dir_exists_absolute(OpenSave.BACKUPS_DIRECTORY):
		DirAccess.make_dir_recursive_absolute(OpenSave.BACKUPS_DIRECTORY)
	Global.shrink = _get_auto_display_scale()
	Global.auto_content_scale_factor = _get_auto_display_scale()
	_handle_layout_files()
	Applinks.data_received.connect(_on_applinks_data_received)
	# Load dither matrix images.
	var dither_matrices_path := "user://dither_matrices"
	if DirAccess.dir_exists_absolute(dither_matrices_path):
		for file_name in DirAccess.get_files_at(dither_matrices_path):
			var file_path := dither_matrices_path.path_join(file_name)
			ShaderLoader.load_dither_matrix_from_file(file_path)


func _ready() -> void:
	var root_window := get_tree().root
	var existing_tracker := (
		root_window.get_node_or_null(^"PhospriteTouchPointerTracker") as TouchPointerTracker
		if is_instance_valid(root_window)
		else null
	)
	if is_instance_valid(existing_tracker):
		touch_pointer_tracker = existing_tracker
	elif is_instance_valid(root_window):
		touch_pointer_tracker = TOUCH_POINTER_TRACKER.new()
		touch_pointer_tracker.name = &"PhospriteTouchPointerTracker"
		root_window.add_child.call_deferred(touch_pointer_tracker)
		_owns_touch_pointer_tracker = true
		touch_pointer_tracker.setup.call_deferred()
	touch_ui_behavior = TOUCH_UI_BEHAVIOR.new()
	touch_ui_behavior.name = &"TouchUIBehavior"
	add_child(touch_ui_behavior)
	touch_ui_behavior.setup(get_tree(), self)
	if Global.control != self and not Global.headless_test_mode:
		if Global.defer_editor_boot:
			Global.control = self
			Global.error_dialog = get_node_or_null(^"Dialogs/ErrorDialog") as AcceptDialog
		else:
			_attach_initial_editor_bundle_safely()

	get_tree().set_auto_accept_quit(false)
	if (
		OS.has_feature("mobile")
		and not get_window().size_changed.is_connected(_on_mobile_window_size_changed)
	):
		get_window().size_changed.connect(_on_mobile_window_size_changed)
	var managed_storage := STORAGE_POLICY.uses_managed_project_storage()
	project_save_coordinator = PROJECT_SAVE_COORDINATOR.new()
	project_save_coordinator.configure(managed_storage, STORAGE_POLICY.PROJECTS_DIRECTORY)
	add_child(project_save_coordinator)
	Global.project_switch_guard = project_save_coordinator.can_switch_project

	if not managed_storage:
		ensure_editor_nodes_attached()
		_refresh_editor_node_refs()

	app_shell_controller = APP_SHELL_CONTROLLER.new()
	app_shell_controller.ensure_editor_ready_callback = ensure_editor_mounted_sync
	add_child(app_shell_controller)
	app_shell_controller.configure(
		managed_storage,
		editor_root,
		project_gallery_root,
		project_recovery_dialog,
		project_save_coordinator,
		new_project_dialog,
		import_source_dialog,
		image_import_mode_dialog
	)
	if managed_storage:
		project_export_coordinator = PROJECT_EXPORT_COORDINATOR.new()
		if is_instance_valid(export_dialog):
			project_export_coordinator.configure(export_dialog)
		add_child(project_export_coordinator)
		if is_instance_valid(project_gallery_root):
			if not project_export_coordinator.batch_started.is_connected(
				project_gallery_root.begin_batch_export_progress
			):
				project_export_coordinator.batch_started.connect(
					project_gallery_root.begin_batch_export_progress
				)
			if not project_export_coordinator.batch_progress.is_connected(
				project_gallery_root.update_batch_export_progress
			):
				project_export_coordinator.batch_progress.connect(
					project_gallery_root.update_batch_export_progress
				)
			if not project_export_coordinator.batch_finished.is_connected(
				project_gallery_root.finish_batch_export_progress
			):
				project_export_coordinator.batch_finished.connect(
					project_gallery_root.finish_batch_export_progress
				)
		if not project_gallery_root.export_projects_requested.is_connected(
			_on_gallery_export_projects_requested
		):
			project_gallery_root.export_projects_requested.connect(
				_on_gallery_export_projects_requested
			)

		ios_document_bridge = IOS_DOCUMENT_BRIDGE.new()
		ios_document_bridge.configure(app_shell_controller)
		add_child(ios_document_bridge)
		if not project_gallery_root.reveal_in_files_requested.is_connected(
			_on_gallery_reveal_in_files_requested
		):
			project_gallery_root.reveal_in_files_requested.connect(
				_on_gallery_reveal_in_files_requested
			)

	get_window().title = tr("untitled") + " - " + Global.PRODUCT_NAME + " " + Global.current_version
	quit_and_save_dialog.add_button("Exit without saving", false, "ExitWithoutSaving")
	_last_session_last_project = get_last_project_path()

	if _editor_nodes_attached:
		_initialize_attached_editor(managed_storage)
		is_editor_mounted = true

	if not managed_storage:
		await _handle_cmdline_arguments()
	get_tree().root.files_dropped.connect(_on_files_dropped)
	if OS.get_name() == "Android":
		var intent_data: String = Applinks.get_data()
		if not intent_data.is_empty():
			_on_applinks_data_received(intent_data)

	# Desktop keeps the legacy Pixelorama startup flow. Managed iPad storage starts
	# in the Project Gallery and defers recovery decisions until that project is opened.
	if (
		not managed_storage
		and Global.session_crashed_last_time()
		and OpenSave.had_backups_on_startup
	):
		restore_session_confirmation_dialog.popup_centered_clamped()
	if not managed_storage:
		await get_tree().process_frame
	if not managed_storage and Global.open_last_project:
		load_last_project(true)
	Themes.ensure_initial_theme_applied()
	_setup_application_window_size()
	if managed_storage:
		app_shell_controller.startup()
		if is_instance_valid(ios_document_bridge):
			ios_document_bridge.start()
	else:
		_show_splash_screen()
	if is_editor_mounted:
		Global.pixelorama_has_loaded = true
		Global.pixelorama_opened.emit()
	else:
		_schedule_background_editor_mount.call_deferred()
	print("Time Phosprite gallery ready: %sms" % Time.get_ticks_msec())
	if OS.get_cmdline_user_args().has("--phosprite-managed-ui3-smoke"):
		_run_managed_ui3_smoke.call_deferred()


func _reparent_bundle_nodes_to_main(bundle: Node) -> void:
	var dialogs_node := get_node_or_null(^"Dialogs") as Control
	var editor_dialogs := bundle.get_node_or_null(^"EditorDialogs")
	if editor_dialogs != null and dialogs_node != null:
		for child in editor_dialogs.get_children():
			child.owner = null
			editor_dialogs.remove_child(child)
			dialogs_node.add_child(child)
			child.owner = self
	var menu_and_ui := bundle.get_node_or_null(^"MenuAndUI") as Control
	if menu_and_ui != null:
		for subchild in menu_and_ui.get_children():
			subchild.owner = null
		menu_and_ui.owner = null
		bundle.remove_child(menu_and_ui)
		add_child(menu_and_ui)
		move_child(menu_and_ui, mini(1, get_child_count() - 1))
		menu_and_ui.owner = self
		for subchild in menu_and_ui.get_children():
			subchild.owner = self
	var extensions := bundle.get_node_or_null(^"Extensions")
	if extensions != null:
		extensions.owner = null
		bundle.remove_child(extensions)
		add_child(extensions)
		extensions.owner = self


func _attach_initial_editor_bundle_safely() -> void:
	if not _editor_nodes_attached:
		var packed := load(DEFERRED_EDITOR_BUNDLE_PATH) as PackedScene
		if packed != null:
			var bundle := packed.instantiate()
			var menu_and_ui := bundle.get_node_or_null(^"MenuAndUI") as Control
			var editor_dialogs := bundle.get_node_or_null(^"EditorDialogs")
			Global.bind_detached_editor_nodes(self, menu_and_ui, editor_dialogs)
			Global.bootstrap_first_project()
			if Global.current_project != null and Global.current_project.layers.is_empty():
				Global.current_project.layers.append(PixelLayer.new(Global.current_project))
				Global.current_project.frames.append(Global.current_project.new_empty_frame())
			if menu_and_ui != null:
				Tools.prepare_editor_tools_sync(menu_and_ui)
			Palettes.initialize_palettes_if_needed()
			_reparent_bundle_nodes_to_main(bundle)
			bundle.free()
			_editor_nodes_attached = true
			_refresh_editor_node_refs()
			_connect_editor_dialog_signals()
	Global.bind_ui_nodes(self)
	if Global.projects.is_empty():
		Global.bootstrap_first_project()
	Tools.finalize_editor_tools_async()


func ensure_editor_nodes_attached(bundle_packed: PackedScene = null) -> void:
	if _editor_nodes_attached:
		return
	var packed := (
		bundle_packed if bundle_packed != null else load(DEFERRED_EDITOR_BUNDLE_PATH) as PackedScene
	)
	if packed == null:
		return
	var bundle := packed.instantiate()
	_reparent_bundle_nodes_to_main(bundle)
	bundle.free()
	_editor_nodes_attached = true
	_refresh_editor_node_refs()
	_connect_editor_dialog_signals()


func ensure_editor_mounted_sync() -> void:
	if is_editor_mounted or _editor_mounting_in_progress:
		return
	if not is_inside_tree():
		ensure_editor_nodes_attached()
		return
	_editor_mounting_in_progress = true
	var packed := load(DEFERRED_EDITOR_BUNDLE_PATH) as PackedScene
	_mount_live_editor_bundle(packed)
	_prewarmed_editor_resources.clear()


func _schedule_background_editor_mount() -> void:
	if is_editor_mounted:
		return
	# 等待冷启动像素汇聚开屏完全结束后再预热挂载编辑器，避免主线程抢占导致动画中途卡顿
	if is_instance_valid(app_shell_controller) and app_shell_controller.is_launch_intro_active():
		await app_shell_controller.launch_intro_finished
		if is_editor_mounted or not is_inside_tree():
			return
		await get_tree().process_frame
	# Let ProjectGallery paint cleanly on screen first before background editor loading starts.
	await get_tree().process_frame
	await get_tree().process_frame
	if is_editor_mounted or not is_inside_tree():
		return
	for prewarm_path in DEFERRED_EDITOR_PREWARM_PATHS:
		if is_editor_mounted or not is_inside_tree():
			_prewarmed_editor_resources.clear()
			return
		var res := load(prewarm_path)
		if res != null:
			_prewarmed_editor_resources.append(res)
		await get_tree().process_frame
	if is_editor_mounted or not is_inside_tree():
		_prewarmed_editor_resources.clear()
		return
	var packed := load(DEFERRED_EDITOR_BUNDLE_PATH) as PackedScene
	await get_tree().process_frame
	if not is_editor_mounted and is_inside_tree():
		_editor_mounting_in_progress = true
		_mount_live_editor_bundle(packed)
	_prewarmed_editor_resources.clear()


func _mount_live_editor_bundle(packed: PackedScene) -> void:
	if packed == null:
		_editor_mounting_in_progress = false
		return
	if _editor_nodes_attached:
		_refresh_editor_node_refs()
		_initialize_attached_editor(uses_managed_storage())
		is_editor_mounted = true
		_editor_mounting_in_progress = false
		Global.pixelorama_has_loaded = true
		Global.pixelorama_opened.emit()
		editor_mount_completed.emit()
		return

	var managed := uses_managed_storage()
	var bundle := packed.instantiate()
	var menu_and_ui := bundle.get_node(^"MenuAndUI") as Control
	var editor_dialogs := bundle.get_node(^"EditorDialogs")
	if is_instance_valid(app_shell_controller) and app_shell_controller.is_gallery():
		menu_and_ui.visible = false

	Global.bind_detached_editor_nodes(self, menu_and_ui, editor_dialogs)
	Global.bootstrap_first_project()
	Tools.prepare_editor_tools_sync(menu_and_ui)
	Palettes.initialize_palettes_if_needed()

	_reparent_bundle_nodes_to_main(bundle)
	bundle.free()

	_editor_nodes_attached = true
	_refresh_editor_node_refs()
	_connect_editor_dialog_signals()
	Global.bind_ui_nodes(self)
	_initialize_attached_editor(managed)
	if is_instance_valid(project_export_coordinator) and is_instance_valid(export_dialog):
		project_export_coordinator.configure(export_dialog)
	if is_instance_valid(app_shell_controller):
		app_shell_controller.attach_editor_root(editor_root)
	_apply_mobile_safe_area_now()

	is_editor_mounted = true
	_editor_mounting_in_progress = false
	Tools.finalize_editor_tools_async()
	Global.pixelorama_has_loaded = true
	Global.pixelorama_opened.emit()
	editor_mount_completed.emit()
	print("Time Phosprite background editor mounted: %sms" % Time.get_ticks_msec())


func _refresh_editor_node_refs() -> void:
	editor_root = get_node_or_null(^"MenuAndUI") as Control
	top_menu_container = get_node_or_null(^"MenuAndUI/TopMenuContainer") as Panel
	main_ui = get_node_or_null(^"MenuAndUI/UI/DockableContainer") as DockableContainer
	open_sprite_dialog = get_node_or_null(^"Dialogs/OpenSprite") as FileDialog
	save_sprite_dialog = get_node_or_null(^"Dialogs/SaveSprite") as FileDialog
	save_sprite_html5 = get_node_or_null(^"Dialogs/SaveSpriteHTML5") as ConfirmationDialog
	tile_mode_offsets_dialog = (
		get_node_or_null(^"Dialogs/TileModeOffsetsDialog") as ConfirmationDialog
	)
	export_dialog = get_node_or_null(^"Dialogs/ExportDialog") as ConfirmationDialog


func _connect_editor_dialog_signals() -> void:
	if is_instance_valid(open_sprite_dialog):
		if not open_sprite_dialog.files_selected.is_connected(_on_OpenSprite_files_selected):
			open_sprite_dialog.files_selected.connect(_on_OpenSprite_files_selected)
		if not open_sprite_dialog.visibility_changed.is_connected(
			_on_open_sprite_visibility_changed
		):
			open_sprite_dialog.visibility_changed.connect(_on_open_sprite_visibility_changed)
	if is_instance_valid(save_sprite_dialog):
		if not save_sprite_dialog.canceled.is_connected(_on_save_sprite_canceled):
			save_sprite_dialog.canceled.connect(_on_save_sprite_canceled)
		if not save_sprite_dialog.file_selected.is_connected(_on_SaveSprite_file_selected):
			save_sprite_dialog.file_selected.connect(_on_SaveSprite_file_selected)
		if not save_sprite_dialog.visibility_changed.is_connected(_can_draw_true):
			save_sprite_dialog.visibility_changed.connect(_can_draw_true)
	if is_instance_valid(save_sprite_html5):
		if not save_sprite_html5.confirmed.is_connected(save_project):
			save_sprite_html5.confirmed.connect(save_project.bind(""))
		if not save_sprite_html5.visibility_changed.is_connected(_can_draw_true):
			save_sprite_html5.visibility_changed.connect(_can_draw_true)
	if is_instance_valid(export_dialog):
		if not export_dialog.visibility_changed.is_connected(_can_draw_true):
			export_dialog.visibility_changed.connect(_can_draw_true)


func _initialize_attached_editor(managed_storage: bool) -> void:
	if Global.current_project != null and Global.current_project.layers.is_empty():
		Global.current_project.layers.append(PixelLayer.new(Global.current_project))
		Global.current_project.frames.append(Global.current_project.new_empty_frame())
	if not Brushes.is_ipad_brush_mode():
		Import.import_brushes(Global.path_join_array(Global.data_directories, "Brushes"))
	Import.import_patterns(Global.path_join_array(Global.data_directories, "Patterns"))
	if is_instance_valid(top_menu_container):
		if top_menu_container.has_method("set_return_home_visible"):
			top_menu_container.set_return_home_visible(managed_storage)
		if (
			top_menu_container.has_signal("return_home_requested")
			and not top_menu_container.return_home_requested.is_connected(_on_return_home_requested)
		):
			top_menu_container.return_home_requested.connect(_on_return_home_requested)
	if (
		is_instance_valid(save_sprite_dialog)
		and not DisplayServer.has_feature(DisplayServer.FEATURE_NATIVE_DIALOG_FILE_EXTRA)
	):
		save_sprite_dialog.option_count = 0


func _run_managed_ui3_smoke() -> void:
	# Unlike tests/runner.gd, do not set Global.headless_test_mode: this
	# exercises the real Gallery-First startup, deferred editor mount, and UI3 transitions.
	if is_editor_mounted:
		_fail_managed_ui3_smoke("Gallery-First startup mounted heavy editor before Frame 1")
		return
	await get_tree().process_frame
	if not is_instance_valid(app_shell_controller) or not app_shell_controller.is_gallery():
		_fail_managed_ui3_smoke("startup did not enter the managed gallery")
		return
	# Allow background threaded load to complete naturally first
	var wait_frames := 0
	while not is_editor_mounted and wait_frames < 180:
		await get_tree().process_frame
		wait_frames += 1
	if not is_editor_mounted:
		_fail_managed_ui3_smoke("background editor bundle did not finish mounting")
		return
	if not Tools.is_runtime_ready():
		await Tools.runtime_ready
	if not app_shell_controller.create_new_project(Vector2i(32, 32)):
		_fail_managed_ui3_smoke("creating a project did not enter the editor")
		return
	await get_tree().process_frame
	await get_tree().process_frame
	if app_shell_controller.is_gallery() or Global.current_project == null:
		_fail_managed_ui3_smoke("new project did not activate")
		return
	var ui3 := find_child("WorkspaceUIProfile3", true, false) as WorkspaceUIProfile3
	if ui3 == null or not ui3.active:
		_fail_managed_ui3_smoke("UI3 profile was not activated")
		return
	if not is_instance_valid(ui3._taskbar) or ui3._taskbar.get_child_count() < 3:
		_fail_managed_ui3_smoke("UI3 taskbar did not create all primary buttons")
		return
	if not is_instance_valid(ui3.left_tool_options):
		_fail_managed_ui3_smoke("UI3 tool options did not initialize")
		return
	var saved_path := (Global.current_project as Project).save_path
	if saved_path.is_empty():
		_fail_managed_ui3_smoke("new project was not saved")
		return
	if not app_shell_controller.return_home():
		_fail_managed_ui3_smoke("could not return to gallery")
		return
	if not app_shell_controller.open_project_path(saved_path):
		_fail_managed_ui3_smoke("could not reopen the project from gallery")
		return
	await get_tree().process_frame
	await get_tree().process_frame
	if app_shell_controller.is_gallery() or Global.current_project.save_path != saved_path:
		_fail_managed_ui3_smoke("existing project did not activate")
		return
	print("[MANAGED-UI3-SMOKE] PASS")
	get_tree().quit(0)


func _fail_managed_ui3_smoke(reason: String) -> void:
	push_error("[MANAGED-UI3-SMOKE] FAIL: " + reason)
	get_tree().quit(1)


func _on_gallery_export_projects_requested(paths: PackedStringArray) -> void:
	ensure_editor_mounted_sync()
	if not is_instance_valid(project_export_coordinator):
		Global.popup_error(tr("Project export is unavailable."))
		return
	if not project_export_coordinator.begin_export(paths):
		Global.popup_error(tr("Could not start project export."))


func _on_gallery_reveal_in_files_requested(path: String) -> void:
	if not is_instance_valid(ios_document_bridge) or not ios_document_bridge.reveal_in_files(path):
		Global.popup_error(tr("Could not show this project in Files."))


func _input(event: InputEvent) -> void:
	if is_instance_valid(app_shell_controller) and app_shell_controller.is_gallery():
		return
	if event.is_action_pressed(&"layer_visibility"):
		for selected_cel in Global.current_project.selected_cels:
			var layer := (Global.current_project as Project).layers[selected_cel[1]]
			layer.visible = not layer.visible
		Global.canvas.update_all_layers = true
		Global.canvas.queue_redraw()
	if event.is_action_pressed(&"layer_lock"):
		for selected_cel in Global.current_project.selected_cels:
			var layer := (Global.current_project as Project).layers[selected_cel[1]]
			layer.locked = not layer.locked
		Global.canvas.update_all_layers = true
		Global.canvas.queue_redraw()
	if is_writing_text and event is InputEventKey and is_instance_valid(Global.main_viewport):
		Global.main_viewport.get_child(0).push_input(event)


func _on_return_home_requested() -> void:
	if is_instance_valid(app_shell_controller):
		app_shell_controller.return_home()


func _project_switched() -> void:
	if Global.current_project == null:
		return
	if Global.current_project.export_directory_path != "":
		if is_instance_valid(open_sprite_dialog):
			open_sprite_dialog.current_dir = Global.current_project.export_directory_path
		if is_instance_valid(save_sprite_dialog):
			save_sprite_dialog.current_dir = Global.current_project.export_directory_path


# Taken from
# https://github.com/godotengine/godot/blob/master/editor/settings/editor_settings.cpp#L1801
func _get_auto_display_scale() -> float:
	return Global._get_auto_display_scale()


func uses_managed_storage() -> bool:
	if OS.get_name() == "iOS" or STORAGE_POLICY.uses_managed_project_storage():
		return true
	if is_instance_valid(app_shell_controller):
		if bool(app_shell_controller.get(&"managed_mode")):
			return true
		if bool(app_shell_controller.get(&"managed_storage_enabled")):
			return true
	return false


func _handle_layout_files() -> void:
	if not DirAccess.dir_exists_absolute(Global.LAYOUT_DIR):
		DirAccess.make_dir_absolute(Global.LAYOUT_DIR)
	var dir := DirAccess.open(Global.LAYOUT_DIR)
	var files := dir.get_files()
	if files.size() == 0:
		for layout: DockableLayout in Global.default_layouts:
			var file_name := layout.resource_path.get_basename().get_file() + ".tres"
			var new_layout := layout.clone()
			new_layout.layout_reset_path = layout.resource_path
			ResourceSaver.save(new_layout, Global.LAYOUT_DIR.path_join(file_name))
		files = dir.get_files()
	for file in files:
		var layout := ResourceLoader.load(Global.LAYOUT_DIR.path_join(file))
		if layout is DockableLayout:
			if layout.layout_reset_path.is_empty():
				if file == "Default.tres":
					layout.layout_reset_path = Global.default_layouts[0].resource_path
				elif file == "Tallscreen.tres":
					layout.layout_reset_path = Global.default_layouts[1].resource_path
			Global.layouts.append(layout)
			# Save the layout every time it changes
			layout.save_on_change = true


func _setup_application_window_size() -> void:
	if DisplayServer.get_name() == "headless":
		return
	set_display_scale()
	if Global.font_size != theme.default_font_size:
		theme.default_font_size = Global.font_size
		theme.set_font_size("font_size", "HeaderSmall", Global.font_size + 2)

	if OS.get_name() == "Web":
		return

	_handle_window_config()


func _handle_window_config(is_mobile: bool = OS.has_feature("mobile")) -> void:
	if is_mobile or OS.get_name() == "iOS":
		set_mobile_fullscreen_safe_area()
		return
	# Restore the window position/size if values are present in the configuration cache
	if Global.config_cache.has_section_key("window", "screen"):
		# Restore the window configuration if the screen in cache is not available
		if (
			DisplayServer.get_screen_count()
			< (Global.config_cache.get_value("window", "screen") + 1)
		):
			return
		get_window().current_screen = Global.config_cache.get_value("window", "screen")
	if Global.config_cache.has_section_key("window", "maximized"):
		get_window().mode = (
			Window.MODE_MAXIMIZED
			if (Global.config_cache.get_value("window", "maximized"))
			else Window.MODE_WINDOWED
		)

	if !(get_window().mode == Window.MODE_MAXIMIZED):
		if Global.config_cache.has_section_key("window", "position"):
			get_window().position = Global.config_cache.get_value("window", "position")
		if Global.config_cache.has_section_key("window", "size"):
			get_window().size = Global.config_cache.get_value("window", "size")
	set_mobile_fullscreen_safe_area()


func set_display_scale() -> void:
	var root := get_window()
	root.content_scale_aspect = Window.CONTENT_SCALE_ASPECT_IGNORE
	root.content_scale_mode = Window.CONTENT_SCALE_MODE_DISABLED
	# Set a minimum window size to prevent UI elements from collapsing on each other.
	root.min_size = Vector2(320, 200)
	root.content_scale_factor = Global.shrink
	set_custom_cursor()


func _on_mobile_window_size_changed() -> void:
	# iPad sensor rotation changes the safe area independently of the P3 shell
	# Controls, which are intentionally anchored TOP_LEFT while fullscreen.
	# Re-resolve it after the Window reports its new geometry.
	set_mobile_fullscreen_safe_area()


static func compute_mobile_safe_shell_rect(
	viewport_size: Vector2, window_rect: Rect2i, safe_area: Rect2i, scale_factor: float
) -> Rect2:
	if viewport_size.x <= 0.0 or viewport_size.y <= 0.0:
		return Rect2()
	if not safe_area.has_area() or not window_rect.has_area():
		return Rect2(Vector2.ZERO, viewport_size)
	var scale := maxf(0.01, scale_factor)
	var local_window := Rect2i(Vector2i.ZERO, window_rect.size)
	var local_safe_px: Rect2i
	if window_rect.position == Vector2i.ZERO or local_window.encloses(safe_area):
		local_safe_px = local_window.intersection(safe_area)
	else:
		var clipped := window_rect.intersection(safe_area)
		local_safe_px = Rect2i(clipped.position - window_rect.position, clipped.size)
	if not local_safe_px.has_area():
		return Rect2(Vector2.ZERO, viewport_size)
	var pos := Vector2(local_safe_px.position) / scale
	pos.x = clampf(pos.x, 0.0, viewport_size.x)
	pos.y = clampf(pos.y, 0.0, viewport_size.y)
	var max_shell := Vector2(maxf(0.0, viewport_size.x - pos.x), maxf(0.0, viewport_size.y - pos.y))
	var shell_size := Vector2(local_safe_px.size) / scale
	shell_size.x = clampf(shell_size.x, 0.0, max_shell.x)
	shell_size.y = clampf(shell_size.y, 0.0, max_shell.y)
	return Rect2(pos, shell_size)


func _apply_mobile_safe_area_now() -> void:
	if not is_inside_tree():
		return
	var window := get_window()
	var safe_rect := compute_mobile_safe_shell_rect(
		get_viewport_rect().size,
		Rect2i(window.position, window.size),
		DisplayServer.get_display_safe_area(),
		window.content_scale_factor
	)
	if not safe_rect.has_area():
		return
	var shell_roots: Array[Control] = [editor_root, project_gallery_root]
	for shell_root: Control in shell_roots:
		if not is_instance_valid(shell_root):
			continue
		shell_root.set_anchors_preset(Control.PRESET_TOP_LEFT)
		shell_root.position = safe_rect.position
		shell_root.size = safe_rect.size
	if is_instance_valid(project_gallery_root):
		project_gallery_root.call_deferred("_update_layout")


func set_mobile_fullscreen_safe_area() -> void:
	if not OS.has_feature("mobile") and OS.get_name() != "iOS":
		return
	_apply_mobile_safe_area_now()
	await get_tree().process_frame
	_apply_mobile_safe_area_now()


func set_custom_cursor() -> void:
	if Global.native_cursors:
		return
	if Global.shrink == 1.0:
		Input.set_custom_mouse_cursor(cursor_image, Input.CURSOR_CROSS, Vector2(15, 15))
	else:
		var cursor_data := cursor_image.get_image()
		var cursor_size := cursor_data.get_size() * Global.shrink
		cursor_data.resize(cursor_size.x, cursor_size.y, Image.INTERPOLATE_NEAREST)
		var cursor_tex := ImageTexture.create_from_image(cursor_data)
		Input.set_custom_mouse_cursor(
			cursor_tex, Input.CURSOR_CROSS, Vector2(15, 15) * Global.shrink
		)


func _show_splash_screen() -> void:
	pass


func _handle_cmdline_arguments() -> void:
	# Under the headless regression runner the command line carries `--script
	# res://tests/runner.gd`, which is not a project file to open. Skip entirely.
	if Global.headless_test_mode or OS.get_cmdline_user_args().has("--phosprite-managed-ui3-smoke"):
		return
	var args := OS.get_cmdline_args()
	var working_directory := ""
	var wdir_searching := false
	args.append_array(OS.get_cmdline_user_args())
	if args.is_empty():
		return
	# Load the files first
	for arg in args:
		if arg.begins_with("lospec-palette://"):
			Palettes.import_lospec_palette(arg)
			break
		if arg.begins_with("rel-dir=") or wdir_searching:
			working_directory = arg.trim_prefix("rel-dir=")
			if not DirAccess.dir_exists_absolute(working_directory):
				wdir_searching = true
				working_directory = ""
			else:
				wdir_searching = false
			continue
		var file_path := arg
		# if we think the file could be a potential relative path it can mean two things:
		# 1. The file is relative to executable
		# 2. The file is relative to the working directory.
		if file_path.is_relative_path():
			# we first try to convert it to be relative to executable
			file_path = OS.get_executable_path().get_base_dir().path_join(arg)
			if !FileAccess.file_exists(file_path):
				# it is not relative to executable so we have to convert it to an
				# absolute path instead (this is when file is relative to working directory)
				var pwd := OS.get_environment("PWD")
				if not working_directory.is_empty():
					pwd = working_directory
				file_path = pwd.path_join(arg)
		# Do one last failsafe to see everything is in order.
		if FileAccess.file_exists(file_path):
			# If a last session is being opened through command line then clear it
			if _last_session_last_project == file_path:  # Pixelorama project file
				_last_session_last_project = ""
			OpenSave.handle_loading_file(file_path)

	var project: Project = Global.current_project
	# True when exporting from the CLI.
	# Exporting should be done last, this variable helps with that
	var should_export := false

	var parse_dic := {}
	for command_group: Array in CLI.args_list.keys():
		for command: String in command_group:
			parse_dic[command] = CLI.args_list[command_group][0]
	for i in args.size():  # Handle the rest of the CLI arguments
		var arg := args[i]
		var next_argument := ""
		if i + 1 < args.size():
			next_argument = args[i + 1]
		if arg.begins_with("-") or arg.begins_with("--"):
			if arg in parse_dic.keys():
				var callable: Callable = parse_dic[arg]
				var output = callable.call(project, next_argument)
				if typeof(output) == TYPE_BOOL:
					should_export = output
			else:
				print("==========")
				print("Unknown option: %s" % arg)
				for compare_arg in parse_dic.keys():
					if arg.similarity(compare_arg) >= 0.4:
						print("Similar option: %s" % compare_arg)
				print("==========")
				should_export = false
				get_tree().quit()
				break
	if should_export:
		await Export.external_export(project)


func _on_applinks_data_received(uri: String) -> void:
	if uri.begins_with("lospec-palette://"):
		Palettes.import_lospec_palette(uri)
	elif uri.begins_with("content://"):
		var path = Applinks.get_file_from_content_uri(uri)
		if path:
			if uses_managed_storage():
				_forward_external_paths_to_managed_shell(PackedStringArray([path]))
			else:
				OpenSave.handle_loading_file(path)
	elif uri.begins_with("file://"):
		var path := uri.trim_prefix("file://")
		if uses_managed_storage():
			_forward_external_paths_to_managed_shell(PackedStringArray([path]))
		else:
			OpenSave.handle_loading_file(path)


func _notification(what: int) -> void:
	if not is_inside_tree():
		return
	match what:
		NOTIFICATION_WM_CLOSE_REQUEST:
			if _flush_managed_projects("exit"):
				show_quit_dialog()
		NOTIFICATION_WM_GO_BACK_REQUEST:
			var subwindows := get_window().get_embedded_subwindows()
			if subwindows.is_empty():
				if _flush_managed_projects("go_back"):
					show_quit_dialog()
			else:
				if subwindows[-1] == save_sprite_dialog:
					_on_save_sprite_canceled()
				subwindows[-1].hide()
		# If the mouse exits the window and another application has the focus,
		# pause the application
		NOTIFICATION_APPLICATION_FOCUS_OUT:
			_flush_managed_projects("background")
			if (
				is_instance_valid(app_shell_controller)
				and app_shell_controller.has_method(&"cancel_pending_entry_trace")
			):
				app_shell_controller.cancel_pending_entry_trace()
			if Global.pause_when_unfocused:
				get_tree().paused = true
		NOTIFICATION_APPLICATION_PAUSED:
			_flush_managed_projects("paused")
			if (
				is_instance_valid(app_shell_controller)
				and app_shell_controller.has_method(&"cancel_pending_entry_trace")
			):
				app_shell_controller.cancel_pending_entry_trace()
		NOTIFICATION_WM_MOUSE_EXIT:
			# Do not pause the application if the mouse leaves the main window
			# but there are child subwindows opened, because that makes them unresponsive.
			var window_count := DisplayServer.get_window_list().size()
			if not get_window().has_focus() and window_count == 1 and Global.pause_when_unfocused:
				get_tree().paused = true
		# Unpause it when the mouse enters the window or when it gains focus
		NOTIFICATION_WM_MOUSE_ENTER:
			get_tree().paused = false
		NOTIFICATION_APPLICATION_FOCUS_IN:
			get_tree().paused = false
			if Tools.is_runtime_ready():
				Tools.quick_assign_tool_revert(MOUSE_BUTTON_RIGHT)
				Tools.quick_assign_tool_revert(MOUSE_BUTTON_LEFT)


func flush_before_home() -> bool:
	if not is_instance_valid(project_save_coordinator):
		return true
	return project_save_coordinator.flush_before_leaving_editor()


func _flush_managed_projects(reason: String) -> bool:
	if not is_instance_valid(project_save_coordinator):
		return true
	return project_save_coordinator.flush_all(reason)


func _forward_external_paths_to_managed_shell(paths: PackedStringArray) -> bool:
	if paths.is_empty():
		return false
	if is_instance_valid(app_shell_controller):
		for batch_method in [
			&"_on_native_files_picked",
			&"handoff_import_paths",
			&"import_external_paths",
			&"import_dropped_files",
		]:
			if app_shell_controller.has_method(batch_method):
				app_shell_controller.call(batch_method, paths)
				return true
	if (
		paths.size() > 1
		and is_instance_valid(ios_document_bridge)
		and bool(ios_document_bridge.get(&"active"))
		and ios_document_bridge.has_method(&"enqueue_import_paths")
	):
		ios_document_bridge.enqueue_import_paths(paths)
		return true
	if (
		is_instance_valid(app_shell_controller)
		and app_shell_controller.has_method(&"handoff_import_path")
	):
		for i in paths.size():
			var enter_editor := i == paths.size() - 1
			app_shell_controller.handoff_import_path(paths[i], enter_editor)
		return true
	if (
		is_instance_valid(ios_document_bridge)
		and ios_document_bridge.has_method(&"enqueue_import_paths")
	):
		ios_document_bridge.enqueue_import_paths(paths)
		return true
	return false


func request_managed_project_open() -> bool:
	if not uses_managed_storage():
		return false
	if not _flush_managed_projects("open_shortcut"):
		return false
	if is_instance_valid(app_shell_controller):
		if is_instance_valid(import_source_dialog):
			app_shell_controller._on_import_requested()
			return true
		if is_instance_valid(ios_document_bridge):
			ios_document_bridge._on_files_source_requested()
			return true
	elif is_instance_valid(ios_document_bridge):
		ios_document_bridge._on_files_source_requested()
		return true
	return false


func request_managed_save(project: Project = Global.current_project) -> bool:
	if not uses_managed_storage():
		return false
	var target := project if project != null else (Global.current_project as Project)
	if target == null or ProjectFactory.is_placeholder_project(target):
		return false
	if (
		is_instance_valid(app_shell_controller)
		and app_shell_controller.managed_mode
		and app_shell_controller.is_gallery()
	):
		return false
	if is_instance_valid(project_save_coordinator) and project_save_coordinator.managed_mode:
		if target.save_path.is_empty():
			var initial_path := STORAGE_POLICY.make_initial_project_path(target)
			return project_save_coordinator.flush_project(target, "shortcut_save", initial_path)
		return project_save_coordinator.flush_all("shortcut_save")
	if target.save_path != "":
		save_project(target.save_path, false)
		return true
	_save_to_managed_directory(target)
	return not target.save_path.is_empty()


func _on_files_dropped(files: PackedStringArray) -> void:
	if uses_managed_storage():
		var managed_paths := PackedStringArray()
		for file in files:
			if file.is_empty():
				continue
			if file.begins_with("lospec-palette://"):
				Palettes.import_lospec_palette(file)
			else:
				managed_paths.append(file)
		_forward_external_paths_to_managed_shell(managed_paths)
		return
	for file in files:
		if not FileAccess.file_exists(file):
			# If the file doesn't exist, it could be a URL. This can occur when dragging
			# and dropping an image directly from the browser into Pixelorama.
			# For security reasons, ask the user if they want to confirm the image download.
			download_confirmation.dialog_text = (
				tr("Do you want to download the image from %s?") % file
			)
			download_confirmation.popup_centered_clamped()
			url_to_download = file
		else:
			OpenSave.handle_loading_file(file)
	if is_instance_valid(_splash_dialog) and _splash_dialog.visible:
		_splash_dialog.hide()


func get_last_project_path() -> String:
	# Check if any project was saved or opened last time
	if Global.config_cache.has_section_key("data", "last_project_path"):
		# Check if file still exists on disk
		return Global.config_cache.get_value("data", "last_project_path")
	return ""


func load_last_project(using_previous_session := false) -> void:
	# NOTE: When projects are loaded through CLI, the last_project_path gets overridden, and we
	# have to pass an override path in that scenario.
	if OS.get_name() == "Web":
		return
	# Check if any project was saved or opened last time
	var last_project_path := get_last_project_path()
	if using_previous_session:
		last_project_path = _last_session_last_project
	if not last_project_path.is_empty():
		load_recent_project_file(last_project_path)
		(func(): Global.cel_switched.emit()).call_deferred()


## Import an image into the active project's reference images.
## This must not use the project-gallery import path.
func request_reference_image_import(use_photos := false) -> void:
	if Global.current_project == null:
		return
	if is_instance_valid(app_shell_controller) and app_shell_controller.is_gallery():
		return
	if OS.get_name() == "iOS":
		if (
			not is_instance_valid(ios_document_bridge)
			or not ios_document_bridge.request_reference_image_import(use_photos)
		):
			Global.popup_error(tr("The iOS image picker is unavailable."))
		return
	Global.popup_image_file_dialog(
		func(texture: Texture2D):
			if is_instance_valid(texture):
				var image := texture.get_image()
				if not image.is_empty():
					OpenSave.import_reference_image_from_image(image)
	)


func load_recent_project_file(path: String) -> void:
	if OS.get_name() == "Web":
		return
	# Check if file still exists on disk
	if FileAccess.file_exists(path):  # If yes then load the file
		OpenSave.handle_loading_file(path)
	else:
		# If file doesn't exist on disk then warn user about this
		Global.popup_error("Cannot find project file.")


func _on_OpenSprite_files_selected(paths: PackedStringArray) -> void:
	# Wait for file dialog to close otherwise an "Attempting to make child window exclusive"
	# error will appear
	await get_tree().process_frame
	for path in paths:
		OpenSave.handle_loading_file(path, true)
	save_sprite_dialog.current_dir = paths[0].get_base_dir()


## Saves a project, deciding where it goes from the intent and the project state.
##
## [param target_project] is passed explicitly instead of being read from
## [member Global.current_project]: quitting saves the unsaved projects one at a
## time, so the project being saved is not necessarily the current one.
##
## On platforms where Phosprite manages project storage (iPadOS) a project that
## has no path yet is written straight into the managed directory. Every other
## platform, and Save As everywhere, still opens the file dialog.
func request_save(intent: SaveIntent, target_project: Project) -> void:
	match intent:
		SaveIntent.SAVE_AS:
			_show_save_dialog(target_project, true)
		SaveIntent.SAVE:
			if target_project.save_path != "":
				save_project(target_project.save_path, false)
			elif STORAGE_POLICY.uses_managed_project_storage():
				_save_to_managed_directory(target_project)
			else:
				_show_save_dialog(target_project, false)
		SaveIntent.QUIT_SAVE:
			if not STORAGE_POLICY.uses_managed_project_storage():
				# Other platforms keep asking for a location, as they always have.
				_show_save_dialog(target_project, false)
			elif target_project.save_path != "":
				save_project(target_project.save_path, false)
			else:
				_save_to_managed_directory(target_project)


## Opens the save dialog for [param project].
##
## [param asks_for_new_name] separates Save As from the first save of a project
## that has no path yet. Both reach the dialog, but only Save As asks the user to
## name a new file in the managed directory; on every other platform the dialog
## itself is where the location is chosen, so it always behaves as before.
func _show_save_dialog(project: Project, asks_for_new_name: bool) -> void:
	var confine_to_managed_directory := (
		asks_for_new_name and STORAGE_POLICY.uses_managed_project_storage()
	)
	# Prepare the managed directory before any dialog state changes: the abort
	# path must not leave the UI dimmed for a dialog that never opens.
	if confine_to_managed_directory and _ensure_projects_directory() != OK:
		return
	if uses_managed_storage():
		request_managed_save(project)
		return
	Global.dialog_open(true, true)
	if OS.get_name() == "Web":
		save_sprite_html5.popup_centered_clamped()
		var save_filename_line_edit := save_sprite_html5.get_node("%FileNameLineEdit")
		save_filename_line_edit.text = project.name
	else:
		if confine_to_managed_directory:
			# iPadOS has no user-navigable file system, so Save As is confined to
			# the managed directory instead of exposing the sandbox path.
			save_sprite_dialog.access = FileDialog.ACCESS_USERDATA
			save_sprite_dialog.current_dir = STORAGE_POLICY.PROJECTS_DIRECTORY
		save_sprite_dialog.current_file = project.name + STORAGE_POLICY.PROJECT_EXTENSION
		save_sprite_dialog.popup_centered_clamped()
		# Announced only for the dialog that can actually be answered: the tabs and
		# the File menu are released by its file_selected/canceled signal, which the
		# HTML5 confirmation dialog does not have.
		save_file_dialog_opened.emit(true)


## Writes [param project] into the managed directory under a fresh name.
##
## Used when there is no dialog to ask for a name — the first Save on a platform
## without a file system, and the save that happens while quitting.
func _save_to_managed_directory(project: Project) -> void:
	if _ensure_projects_directory() != OK:
		return
	save_project(STORAGE_POLICY.make_initial_project_path(project), false)


## Creates the managed project directory, reporting the failure to the user.
## Saving is abandoned on failure rather than falling back to a directory the
## user cannot reach from the Files app.
func _ensure_projects_directory() -> Error:
	var err := STORAGE_POLICY.ensure_projects_directory()
	if err != OK:
		Global.popup_error(
			(
				tr("Could not create the projects folder. Error code %s (%s)")
				% [err, error_string(err)]
			)
		)
	return err


func _on_SaveSprite_file_selected(path: String) -> void:
	save_project(path)
	save_file_dialog_opened.emit(false)


func _on_save_sprite_canceled() -> void:
	save_file_dialog_opened.emit(false)
	is_quitting_on_save = false


func save_project(path: String, through_dialog := true) -> void:
	var project_to_save: Project = Global.current_project
	if is_quitting_on_save:
		project_to_save = changed_projects_on_quit[0]
	var include_blended := false
	if OS.get_name() == "Web":
		if through_dialog:
			var save_filename_line_edit := save_sprite_html5.get_node("%FileNameLineEdit")
			project_to_save.name = save_filename_line_edit.text
		var file_name := project_to_save.name + ".pxo"
		path = "user://".path_join(file_name)
		include_blended = save_sprite_html5.get_node("%IncludeBlended").button_pressed
	else:
		if save_sprite_dialog.get_selected_options().size() > 0:
			include_blended = save_sprite_dialog.get_selected_options()[
				save_sprite_dialog.get_option_name(0)
			]
	var success := OpenSave.save_pxo_file(path, false, include_blended, project_to_save)
	if success:
		open_sprite_dialog.current_dir = path.get_base_dir()
	if is_quitting_on_save:
		if not success:
			is_quitting_on_save = false
			return
		changed_projects_on_quit.pop_front()
		_save_on_quit_confirmation()


func _on_open_sprite_visibility_changed() -> void:
	if !opensprite_file_selected:
		_can_draw_true()


func _can_draw_true() -> void:
	Global.dialog_open(false)


func _on_restore_session_confirmation_dialog_confirmed() -> void:
	$MenuAndUI/TopMenuContainer.backup_dialog.popup()


func show_quit_dialog() -> void:
	changed_projects_on_quit = []
	for project in Global.projects:
		if (
			project != null
			and not project.is_transient
			and not ProjectFactory.is_placeholder_project(project)
			and project.has_changed
		):
			changed_projects_on_quit.append(project)

	if not quit_dialog.visible:
		if changed_projects_on_quit.size() == 0:
			if Global.quit_confirmation:
				quit_dialog.popup_centered_clamped()
			else:
				_quit()
		else:
			quit_and_save_dialog.dialog_text = (
				tr("Project %s has unsaved progress. How do you wish to proceed?")
				% changed_projects_on_quit[0].name
			)
			quit_and_save_dialog.popup_centered_clamped()

	Global.dialog_open(true)


func _save_on_quit_confirmation() -> void:
	if changed_projects_on_quit.size() == 0:
		_quit()
	else:
		quit_and_save_dialog.dialog_text = (
			tr("Project %s has unsaved progress. How do you wish to proceed?")
			% changed_projects_on_quit[0].name
		)
		quit_and_save_dialog.popup_centered_clamped()
		Global.dialog_open(true)


func _on_QuitDialog_confirmed() -> void:
	_quit()


func _on_QuitAndSaveDialog_custom_action(action: String) -> void:
	if action == "ExitWithoutSaving":
		changed_projects_on_quit.pop_front()
		_save_on_quit_confirmation()


func _on_QuitAndSaveDialog_confirmed() -> void:
	is_quitting_on_save = true
	request_save(SaveIntent.QUIT_SAVE, changed_projects_on_quit[0])


func _quit() -> void:
	if not _flush_managed_projects("exit"):
		return
	# Darken the UI to denote that the application is currently exiting
	# (it won't respond to user input in this state).
	modulate = Color(0.5, 0.5, 0.5)
	get_tree().quit()


func _exit_tree() -> void:
	if _owns_touch_pointer_tracker and is_instance_valid(touch_pointer_tracker):
		touch_pointer_tracker.queue_free()
		touch_pointer_tracker = null
		_owns_touch_pointer_tracker = false
	if (
		is_instance_valid(project_save_coordinator)
		and Global.project_switch_guard == project_save_coordinator.can_switch_project
	):
		Global.project_switch_guard = Callable()
	Global.pixelorama_about_to_close.emit()
	for project in Global.projects:
		project.remove()
	if DisplayServer.get_name() == "headless":
		return
	if is_instance_valid(main_ui):
		Global.config_cache.set_value("window", "layout", Global.layouts.find(main_ui.layout))
	Global.config_cache.set_value("window", "screen", get_window().current_screen)
	Global.config_cache.set_value(
		"window",
		"maximized",
		(
			(get_window().mode == Window.MODE_MAXIMIZED)
			|| (
				(get_window().mode == Window.MODE_EXCLUSIVE_FULLSCREEN)
				or (get_window().mode == Window.MODE_FULLSCREEN)
			)
		)
	)
	Global.config_cache.set_value("window", "position", get_window().position)
	Global.config_cache.set_value("window", "size", get_window().size)
	Global.config_cache.set_value("view_menu", "draw_grid", Global.draw_grid)
	Global.config_cache.set_value("view_menu", "draw_pixel_grid", Global.draw_pixel_grid)
	Global.config_cache.set_value("view_menu", "show_pixel_indices", Global.show_pixel_indices)
	Global.config_cache.set_value("view_menu", "show_rulers", Global.show_rulers)
	Global.config_cache.set_value("view_menu", "show_guides", Global.show_guides)
	Global.config_cache.set_value("view_menu", "show_mouse_guides", Global.show_mouse_guides)
	Global.config_cache.set_value(
		"view_menu", "display_layer_effects", Global.display_layer_effects
	)
	Global.config_cache.set_value(
		"view_menu", "snap_to_rectangular_grid_boundary", Global.snap_to_rectangular_grid_boundary
	)
	Global.config_cache.set_value(
		"view_menu", "snap_to_rectangular_grid_center", Global.snap_to_rectangular_grid_center
	)
	Global.config_cache.set_value("view_menu", "snap_to_guides", Global.snap_to_guides)
	Global.config_cache.set_value(
		"view_menu", "snap_to_perspective_guides", Global.snap_to_perspective_guides
	)
	Global.config_cache.set_value("FileDialog", "favourite_paths", FileDialog.get_favorite_list())
	Global.config_cache.set_value("FileDialog", "recent_paths", FileDialog.get_recent_list())
	Global.config_cache.save(Global.CONFIG_PATH)


func _on_download_image_confirmation_dialog_confirmed() -> void:
	image_request.request(url_to_download)


func _on_image_request_request_completed(
	_result: int, _response_code: int, _headers: PackedStringArray, body: PackedByteArray
) -> void:
	var image := OpenSave.load_image_from_buffer(body)
	if image.is_empty():
		return
	OpenSave.handle_loading_image(OS.get_system_dir(OS.SYSTEM_DIR_DESKTOP), image)
