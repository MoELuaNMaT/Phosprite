class_name ProjectImportService
extends RefCounted

enum ImageMode { LAYER, REFERENCE }
enum ImportKind { UNKNOWN, PXO, ASEPRITE, GIF, APNG, PSD, KRA, ORA, IMAGE }

const StoragePolicy := preload("res://src/PlatformServices/StoragePolicy.gd")
const ProjectFactoryScript := preload("res://src/ProjectLibrary/ProjectFactory.gd")
const ProjectLibraryScript := preload("res://src/ProjectLibrary/ProjectLibrary.gd")
const ProjectIdentityScript := preload("res://src/ProjectLibrary/ProjectIdentity.gd")
const TrashStoreScript := preload("res://src/ProjectLibrary/ProjectTrashStore.gd")
const CanvasSizeResolverScript := preload("res://src/ProjectLibrary/CanvasSizeResolver.gd")

const DOCUMENT_EXTENSIONS: PackedStringArray = [
	"ase",
	"aseprite",
	"gif",
	"apng",
	"psd",
	"kra",
	"ora",
]

const IMAGE_EXTENSIONS: PackedStringArray = [
	"png",
	"bmp",
	"hdr",
	"jpg",
	"jpeg",
	"svg",
	"tga",
	"webp",
	"exr",
]

var save_coordinator: ProjectSaveCoordinator
var projects_directory := StoragePolicy.PROJECTS_DIRECTORY
var last_error := ""


func configure(
	coordinator: ProjectSaveCoordinator, directory := StoragePolicy.PROJECTS_DIRECTORY
) -> void:
	save_coordinator = coordinator
	projects_directory = directory


func classify_path(source_path: String) -> ImportKind:
	var extension := source_path.get_extension().to_lower()
	if extension == StoragePolicy.PROJECT_EXTENSION.trim_prefix("."):
		return ImportKind.PXO
	match extension:
		"ase", "aseprite":
			return ImportKind.ASEPRITE
		"gif":
			return ImportKind.GIF
		"apng":
			return ImportKind.APNG
		"psd":
			return ImportKind.PSD
		"kra":
			return ImportKind.KRA
		"ora":
			return ImportKind.ORA
	if extension in IMAGE_EXTENSIONS:
		return ImportKind.IMAGE
	return ImportKind.UNKNOWN


func load_image(source_path: String) -> Image:
	last_error = ""
	if not FileAccess.file_exists(source_path):
		last_error = "Source file does not exist."
		return null
	var image := Image.load_from_file(source_path)
	if not is_instance_valid(image) or image.is_empty():
		last_error = "Image could not be decoded."
		return null
	return image


func import_pxo(source_path: String) -> Project:
	last_error = ""
	if not _prepare_import_directory():
		return null
	if not FileAccess.file_exists(source_path):
		last_error = "Source project does not exist."
		return null

	var source_name := source_path.uri_decode().get_file().get_basename()
	var reserved_uuids := _managed_uuid_set()
	var allocation := ProjectFactoryScript.allocate_project_target(source_name, projects_directory)
	var target_path := str(allocation["path"])
	var resolved_name := str(allocation["name"])
	var copy_error := DirAccess.copy_absolute(source_path, target_path)
	if copy_error != OK:
		last_error = "Project copy failed: %s" % error_string(copy_error)
		return null

	var previous_index := Global.current_project_index
	var project_count := Global.projects.size()
	OpenSave.open_pxo_file(target_path, false, false)
	var project := _capture_imported_project(project_count)
	if project == null:
		DirAccess.remove_absolute(target_path)
		last_error = "Copied PXO could not be opened."
		return null

	_avoid_managed_uuid_collision(project, reserved_uuids)
	_assign_project_identity_names(project, resolved_name)
	project.has_changed = true
	if not save_coordinator.flush_project(project, "import_pxo", target_path):
		_rollback_import(project, target_path, previous_index)
		last_error = "Managed PXO commit failed."
		return null
	return project


func import_aseprite(source_path: String) -> Project:
	last_error = ""
	if not _prepare_import_directory():
		return null
	if not FileAccess.file_exists(source_path):
		last_error = "Aseprite source does not exist."
		return null

	var previous_index := Global.current_project_index
	var project_count := Global.projects.size()
	if not AsepriteParser.open_aseprite_file(source_path):
		last_error = "Aseprite file could not be parsed."
		return null
	var project := _capture_imported_project(project_count)
	if project == null:
		last_error = "Aseprite file could not be parsed."
		return null

	var allocation := ProjectFactoryScript.allocate_project_target(
		source_path.uri_decode().get_file().get_basename(), projects_directory
	)
	var target_path := str(allocation["path"])
	var resolved_name := str(allocation["name"])
	if project.palettes.is_empty():
		ProjectFactoryScript.ensure_default_project_palettes(project)
	_assign_project_identity_names(project, resolved_name)
	project.has_changed = true
	if not save_coordinator.flush_project(project, "import_aseprite", target_path):
		_rollback_import(project, target_path, previous_index)
		last_error = "Converted Aseprite project could not be committed."
		return null
	return project


func import_document(source_path: String) -> Project:
	match classify_path(source_path):
		ImportKind.ASEPRITE:
			return import_aseprite(source_path)
		ImportKind.GIF:
			return import_gif(source_path)
		ImportKind.APNG:
			return import_apng(source_path)
		ImportKind.PSD:
			return import_psd(source_path)
		ImportKind.KRA:
			return import_kra(source_path)
		ImportKind.ORA:
			return import_ora(source_path)
		_:
			last_error = "Unsupported document format."
			return null


func import_gif(source_path: String) -> Project:
	last_error = ""
	if not _prepare_import_directory():
		return null
	if not FileAccess.file_exists(source_path):
		last_error = "GIF source does not exist."
		return null
	var previous_index := Global.current_project_index
	var project_count := Global.projects.size()
	if not OpenSave.open_gif_file(source_path):
		last_error = "GIF file could not be parsed."
		return null
	return _commit_parsed_project(
		_capture_imported_project(project_count), source_path, previous_index, "import_gif"
	)


func import_apng(source_path: String) -> Project:
	last_error = ""
	if not _prepare_import_directory():
		return null
	if not FileAccess.file_exists(source_path):
		last_error = "APNG source does not exist."
		return null

	var previous_index := Global.current_project_index
	var apng_res := AImgIOAPNGImporter.load_from_file(source_path)
	if apng_res[0] == null and apng_res[1] is Array:
		var aimg_frames: Array = apng_res[1]
		if aimg_frames.is_empty() or not is_instance_valid(aimg_frames[0].content):
			last_error = "APNG file contains no valid frames."
			return null
		var first_size: Vector2i = aimg_frames[0].content.get_size()
		if not ProjectFactoryScript.is_canvas_size_supported(first_size):
			last_error = ProjectFactoryScript.canvas_size_limit_message(first_size)
			return null
		var source_name := source_path.uri_decode().get_file().get_basename()
		var project := ProjectFactoryScript.create_project_shell([], source_name, first_size)
		project.layers.append(PixelLayer.new(project))
		project.fps = 1.0
		var first_duration: float = aimg_frames[0].duration
		var frames_agree := true
		for item in aimg_frames:
			var aimg_frame: AImgIOFrame = item
			if aimg_frame.duration != first_duration:
				frames_agree = false
				break
		if frames_agree and first_duration > 0.0:
			project.fps = 1.0 / first_duration
		for item in aimg_frames:
			var aimg_frame: AImgIOFrame = item
			var frame := Frame.new()
			if not frames_agree:
				frame.set_duration_in_seconds(aimg_frame.duration, project.fps)
			var content := aimg_frame.content.duplicate()
			content.convert(project.get_image_format())
			var image_extended := ImageExtended.new()
			image_extended.copy_from_custom(content)
			frame.cels.append(PixelCel.new(image_extended, 1.0))
			project.frames.append(frame)
		project.order_layers()
		Global.projects.append(project)
		return _commit_parsed_project(project, source_path, previous_index, "import_apng")

	# Fallback for single-frame PNG files saved with a .apng extension.
	var fallback_image := Image.load_from_file(source_path)
	if not is_instance_valid(fallback_image) or fallback_image.is_empty():
		last_error = "APNG file could not be decoded."
		return null
	return import_image(source_path, fallback_image, ImageMode.LAYER, fallback_image.get_size())


func import_psd(source_path: String) -> Project:
	last_error = ""
	if not _prepare_import_directory():
		return null
	if not FileAccess.file_exists(source_path):
		last_error = "PSD source does not exist."
		return null
	var previous_index := Global.current_project_index
	var project_count := Global.projects.size()
	PhotoshopParser.open_photoshop_file(source_path)
	var project := _capture_imported_project(project_count)
	if project == null:
		last_error = "PSD file could not be parsed."
		return null
	return _commit_parsed_project(project, source_path, previous_index, "import_psd")


func import_kra(source_path: String) -> Project:
	last_error = ""
	if not _prepare_import_directory():
		return null
	if not FileAccess.file_exists(source_path):
		last_error = "Krita source does not exist."
		return null
	var previous_index := Global.current_project_index
	var project_count := Global.projects.size()
	KritaParser.open_kra_file(source_path)
	var project := _capture_imported_project(project_count)
	if project == null:
		last_error = "Krita file could not be parsed."
		return null
	return _commit_parsed_project(project, source_path, previous_index, "import_kra")


func import_ora(source_path: String) -> Project:
	last_error = ""
	if not _prepare_import_directory():
		return null
	if not FileAccess.file_exists(source_path):
		last_error = "OpenRaster source does not exist."
		return null
	var previous_index := Global.current_project_index
	var project_count := Global.projects.size()
	if not OpenSave.open_ora_file(source_path):
		last_error = "OpenRaster file could not be parsed."
		return null
	return _commit_parsed_project(
		_capture_imported_project(project_count), source_path, previous_index, "import_ora"
	)


func _commit_parsed_project(
	project: Project, source_path: String, previous_index: int, flush_reason: String
) -> Project:
	if project == null:
		if last_error.is_empty():
			last_error = "Document file could not be parsed."
		return null
	if (
		project.layers.is_empty()
		or project.frames.is_empty()
		or not ProjectFactoryScript.is_canvas_size_supported(project.size)
	):
		_rollback_import(project, "", previous_index)
		last_error = "Imported document has invalid layers or canvas dimensions."
		return null
	if project.palettes.is_empty():
		ProjectFactoryScript.ensure_default_project_palettes(project)
	var allocation := ProjectFactoryScript.allocate_project_target(
		source_path.uri_decode().get_file().get_basename(), projects_directory
	)
	var target_path := str(allocation["path"])
	var resolved_name := str(allocation["name"])
	_assign_project_identity_names(project, resolved_name)
	project.has_changed = true
	if not save_coordinator.flush_project(project, flush_reason, target_path):
		_rollback_import(project, target_path, previous_index)
		last_error = "Converted project could not be committed."
		return null
	return project


func import_image(
	source_path: String, image: Image, image_mode: ImageMode, canvas_size: Vector2i
) -> Project:
	last_error = ""
	if not _prepare_import_directory():
		return null
	if not is_instance_valid(image) or image.is_empty():
		last_error = "Image is empty."
		return null
	if not ProjectFactoryScript.is_canvas_size_supported(canvas_size):
		last_error = ProjectFactoryScript.canvas_size_limit_message(canvas_size)
		return null

	var source_basename := StoragePolicy.sanitize_project_name(
		source_path.uri_decode().get_file().get_basename()
	)
	var allocation := ProjectFactoryScript.allocate_project_target(
		source_basename, projects_directory
	)
	var project_name := str(allocation["name"])
	var target_path := str(allocation["path"])
	var project := ProjectFactoryScript.create_blank_project(project_name, canvas_size)
	if project == null:
		last_error = ProjectFactoryScript.canvas_size_limit_message(canvas_size)
		return null
	var layer_label := (
		source_basename
		if not StoragePolicy.is_untitled_placeholder_name(source_basename)
		else project_name
	)
	if image_mode == ImageMode.LAYER:
		_apply_image_layer(project, image, layer_label)
	else:
		_apply_reference_image(project, image)

	_assign_project_identity_names(project, project_name)
	Global.projects.append(project)
	project.has_changed = true
	if not save_coordinator.flush_project(project, "import_image", target_path):
		_rollback_import(project, target_path, Global.current_project_index)
		last_error = "Imported image project could not be committed."
		return null
	return project


func _assign_project_identity_names(project: Project, resolved_name: String) -> void:
	project.name = resolved_name
	project.file_name = resolved_name
	project.export_profile.file_name = resolved_name


func _apply_image_layer(project: Project, source_image: Image, layer_name: String) -> void:
	var fitted_size := CanvasSizeResolverScript.fit_layer_size(
		source_image.get_size(), project.size
	)
	var fitted := source_image.duplicate()
	if fitted.get_size() != fitted_size:
		fitted.resize(fitted_size.x, fitted_size.y, Image.INTERPOLATE_NEAREST)
	fitted.convert(project.get_image_format())

	var layer := project.layers[0] as PixelLayer
	layer.name = layer_name
	var cel := project.frames[0].cels[0] as PixelCel
	var destination := cel.get_image()
	destination.fill(Color.TRANSPARENT)
	var offset := CanvasSizeResolverScript.centered_offset(fitted_size, project.size)
	destination.blit_rect(fitted, Rect2i(Vector2i.ZERO, fitted_size), offset)
	cel.update_texture()


func _apply_reference_image(project: Project, source_image: Image) -> void:
	var reference := ReferenceImage.new()
	reference.project = project
	reference.create_from_image(source_image.duplicate())
	Global.canvas.reference_image_container.add_child(reference)
	var scale_factor := CanvasSizeResolverScript.reference_scale(
		source_image.get_size(), project.size
	)
	reference.scale = Vector2.ONE * scale_factor
	reference.position = CanvasSizeResolverScript.reference_position(
		source_image.get_size(), project.size, scale_factor
	)


func _prepare_import_directory() -> bool:
	if save_coordinator == null:
		last_error = "Managed save coordinator is unavailable."
		return false
	if DirAccess.dir_exists_absolute(projects_directory):
		return true
	var error := DirAccess.make_dir_recursive_absolute(projects_directory)
	if error != OK:
		last_error = "Projects directory could not be created: %s" % error_string(error)
		return false
	return true


func _capture_imported_project(previous_count: int) -> Project:
	if Global.projects.size() <= previous_count:
		return null
	return Global.projects[Global.projects.size() - 1]


func _managed_uuid_set() -> Dictionary:
	var reserved: Dictionary = {}
	for entry: ProjectLibraryEntry in ProjectLibraryScript.new(projects_directory).scan(false):
		if not entry.uuid.is_empty():
			reserved[entry.uuid] = true
	var trash_reserved := TrashStoreScript.new(projects_directory).list_reserved_uuids()
	for uuid in trash_reserved:
		reserved[uuid] = true
	return reserved


func _avoid_managed_uuid_collision(project: Project, reserved: Dictionary) -> void:
	if ProjectIdentityScript.is_valid_uuid(project.project_uuid) and not reserved.has(project.project_uuid):
		return
	for _attempt in 16:
		var candidate := ProjectIdentityScript.generate_uuid()
		if not candidate.is_empty() and not reserved.has(candidate):
			project.project_uuid = candidate
			return


func _rollback_import(project: Project, target_path: String, previous_index: int) -> void:
	var project_index := Global.projects.find(project)
	var switch_guard := Global.project_switch_guard
	Global.project_switch_guard = Callable()
	if project_index >= 0 and project_index < Global.tabs.tab_count:
		if (
			Global.tabs.current_tab == project_index
			and previous_index >= 0
			and previous_index < Global.tabs.tab_count
			and previous_index != project_index
		):
			Global.tabs.current_tab = previous_index
		Global.tabs.remove_tab(project_index)
	Global.project_switch_guard = switch_guard
	save_coordinator.forget_project(project, true)
	project.remove()
	if not target_path.is_empty() and FileAccess.file_exists(target_path):
		DirAccess.remove_absolute(target_path)
