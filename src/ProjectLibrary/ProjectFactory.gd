class_name ProjectFactory
extends RefCounted

const StoragePolicy := preload("res://src/PlatformServices/StoragePolicy.gd")
const TimelineProjectStateScript := preload("res://src/UI/Timeline/TimelineProjectState.gd")
const StarterPalettesScript := preload("res://src/Palette/StarterPalettes.gd")

const DEFAULT_SIZE := Vector2i(64, 64)
const UNTITLED_PREFIX := StoragePolicy.UNTITLED_PREFIX
const LEGACY_UNTITLED_PREFIX := StoragePolicy.LEGACY_UNTITLED_PREFIX
const PLACEHOLDER_META := &"phosprite_managed_placeholder"
const MAX_CANVAS_SIDE := 16384
const MAX_CANVAS_PIXELS := 4096 * 4096
const DEFAULT_PROJECT_PALETTE_PATHS: Array[String] = [
	"res://pixelorama_data/ProjectPalettes/endesga-32.gpl",
	"res://pixelorama_data/ProjectPalettes/resurrect-64.gpl",
	"res://pixelorama_data/ProjectPalettes/lospec500.gpl",
]

const SQUARE_PRESETS: Array[Vector2i] = [
	Vector2i(16, 16),
	Vector2i(32, 32),
	Vector2i(64, 64),
	Vector2i(128, 128),
	Vector2i(256, 256),
	Vector2i(512, 512),
]
const FOUR_THREE_PRESETS: Array[Vector2i] = [
	Vector2i(21, 16),
	Vector2i(43, 32),
	Vector2i(85, 64),
	Vector2i(171, 128),
	Vector2i(341, 256),
	Vector2i(683, 512),
]
const SIXTEEN_NINE_PRESETS: Array[Vector2i] = [
	Vector2i(28, 16),
	Vector2i(57, 32),
	Vector2i(114, 64),
	Vector2i(228, 128),
	Vector2i(455, 256),
	Vector2i(910, 512),
]


static func is_canvas_size_supported(canvas_size: Vector2i) -> bool:
	if canvas_size.x < 1 or canvas_size.y < 1:
		return false
	if canvas_size.x > MAX_CANVAS_SIDE or canvas_size.y > MAX_CANVAS_SIDE:
		return false
	return int(canvas_size.x) * int(canvas_size.y) <= MAX_CANVAS_PIXELS


static func canvas_size_limit_message(canvas_size: Vector2i) -> String:
	if canvas_size.x < 1 or canvas_size.y < 1:
		return "Width and height must each be at least 1 px."
	if canvas_size.x > MAX_CANVAS_SIDE or canvas_size.y > MAX_CANVAS_SIDE:
		return "Width and height must each be %d px or less." % MAX_CANVAS_SIDE
	if int(canvas_size.x) * int(canvas_size.y) > MAX_CANVAS_PIXELS:
		return (
			"Canvas is too large. Maximum total area is %d pixels (for example 4096 × 4096)."
			% MAX_CANVAS_PIXELS
		)
	return ""


static func all_presets() -> Array[Vector2i]:
	var presets: Array[Vector2i] = []
	presets.append_array(SQUARE_PRESETS)
	presets.append_array(FOUR_THREE_PRESETS)
	presets.append_array(SIXTEEN_NINE_PRESETS)
	return presets


static func resolve_project_name(project_name: String, date_time := {}) -> String:
	var safe_name := StoragePolicy.sanitize_project_name(project_name)
	if StoragePolicy.is_untitled_placeholder_name(safe_name):
		return make_untitled_name(date_time)
	return safe_name


static func create_project_shell(
	frames: Array[Frame] = [], project_name := "", canvas_size := DEFAULT_SIZE, transient := false
) -> Project:
	var resolved_name := project_name if transient else resolve_project_name(project_name)
	return Project.new(frames, resolved_name, canvas_size, transient)


static func create_blank_project(
	project_name: String, canvas_size: Vector2i, transient := false
) -> Project:
	if not is_canvas_size_supported(canvas_size):
		return null
	var project := create_project_shell([], project_name, canvas_size, transient)
	project.layers.append(PixelLayer.new(project))
	project.frames.append(project.new_empty_frame())
	ensure_default_project_palettes(project)
	TimelineProjectStateScript.initialize_new_project(project)
	return project


## Creates an uncommitted in-memory editor sentinel that keeps editor UI nodes
## valid while in ProjectGallery without ever being persisted to disk.
static func create_placeholder_project(canvas_size: Vector2i = DEFAULT_SIZE) -> Project:
	var project := create_blank_project(make_untitled_name(), canvas_size)
	if project != null:
		mark_placeholder_project(project, true)
		project.has_changed = false
	return project


static func mark_placeholder_project(project: Project, is_placeholder: bool) -> void:
	if project == null:
		return
	if is_placeholder:
		project.set_meta(PLACEHOLDER_META, true)
	elif project.has_meta(PLACEHOLDER_META):
		project.remove_meta(PLACEHOLDER_META)


static func is_placeholder_project(project: Project) -> bool:
	return project != null and bool(project.get_meta(PLACEHOLDER_META, false))


static func ensure_default_project_palettes(project: Project) -> bool:
	if project == null:
		return false
	var added := false
	for entry in StarterPalettesScript.ENTRIES:
		var source_name := str(entry.get("file_name", ""))
		var text := str(entry.get("text", ""))
		var palette := Palettes.load_palette_from_gpl_text(source_name, text)
		if not is_instance_valid(palette):
			continue
		if _project_has_palette_base_name(project, palette.name):
			continue
		palette.name = Palettes.get_valid_name(palette.name, project)
		palette.is_project_palette = true
		project.palettes[palette.name] = palette
		if project.project_current_palette_name.is_empty():
			project.project_current_palette_name = palette.name
		added = true
	return added


static func _project_has_palette_base_name(project: Project, base_name: String) -> bool:
	for palette_name in project.palettes:
		if Palettes.get_name_without_suffix(str(palette_name)) == base_name:
			return true
	return false


static func is_generated_untitled_name(project_name: String) -> bool:
	return StoragePolicy.is_generated_untitled_name(project_name)


static func make_untitled_name(date_time := {}) -> String:
	return StoragePolicy.make_untitled_name(date_time)


static func allocate_untitled_project_target(
	directory := StoragePolicy.PROJECTS_DIRECTORY, date_time := {}
) -> Dictionary:
	return StoragePolicy.allocate_untitled_project_target(directory, date_time)


static func allocate_project_target(
	preferred_name: String, directory := StoragePolicy.PROJECTS_DIRECTORY, date_time := {}
) -> Dictionary:
	return StoragePolicy.allocate_project_target(preferred_name, directory, date_time)


static func make_unique_project_path(
	base_name: String, directory := StoragePolicy.PROJECTS_DIRECTORY, date_time := {}
) -> String:
	return str(StoragePolicy.allocate_project_target(base_name, directory, date_time)["path"])
