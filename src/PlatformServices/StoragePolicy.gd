extends RefCounted

## Platform policy for where `.pxo` project files live.
##
## iPadOS gives an app no user-navigable file system, so the desktop model of
## "Save As into a directory the user picked" cannot work there: it confronts the
## user with the sandbox path (`/private/...`) and with Unix directories the Files
## app never shows. On iOS Phosprite therefore owns project storage: it chooses a
## path inside its own documents directory and writes there. The file stays an
## ordinary `.pxo` that the Files app can still reach.
##
## This is a pure policy helper: no autoload, no mutable state, and no reading of
## `Global`. Every function that needs a project receives it as an argument,
## because the project being saved is not always the current one; quitting saves
## background projects one at a time.

## Directory holding the project files Phosprite manages itself.
const PROJECTS_DIRECTORY := "user://Projects"
const PROJECT_EXTENSION := ".pxo"
## Unified timestamped untitled prefix (`未命名_YYYY-MM-DD_HH-MM-SS`).
const UNTITLED_PREFIX := "未命名_"
const LEGACY_UNTITLED_PREFIX := "untitled_"
## Name marker recognized as an untitled placeholder before timestamp expansion.
const FALLBACK_NAME := "untitled"


## Whether project files are allocated by the app instead of being chosen by the
## user through a file system dialog.
static func uses_managed_project_storage() -> bool:
	return OS.get_name() == "iOS" or OS.get_cmdline_user_args().has("--phosprite-managed-ui3-smoke")


## Creates the managed project directory when it is missing. Callers must report a
## failure and abort the save: falling back to another directory would put the
## project where the user cannot find it.
static func ensure_projects_directory() -> Error:
	if DirAccess.dir_exists_absolute(PROJECTS_DIRECTORY):
		return OK
	return DirAccess.make_dir_recursive_absolute(PROJECTS_DIRECTORY)


static func make_untitled_name(date_time := {}) -> String:
	var value: Dictionary = date_time
	if value.is_empty():
		value = Time.get_datetime_dict_from_system()
	return (
		(UNTITLED_PREFIX + "%04d-%02d-%02d_%02d-%02d-%02d")
		% [
			int(value.get("year", 0)),
			int(value.get("month", 0)),
			int(value.get("day", 0)),
			int(value.get("hour", 0)),
			int(value.get("minute", 0)),
			int(value.get("second", 0)),
		]
	)


static func is_generated_untitled_name(project_name: String) -> bool:
	var trimmed := project_name.strip_edges()
	if trimmed.begins_with(UNTITLED_PREFIX):
		return true
	return trimmed.to_lower().begins_with(LEGACY_UNTITLED_PREFIX)


static func sanitize_project_name(raw_name: String) -> String:
	var trimmed := raw_name.strip_edges()
	if trimmed.to_lower().ends_with(PROJECT_EXTENSION):
		trimmed = trimmed.substr(0, trimmed.length() - PROJECT_EXTENSION.length()).strip_edges()
	var safe_name := trimmed.validate_filename().strip_edges()
	if safe_name.to_lower().ends_with(PROJECT_EXTENSION):
		safe_name = (
			safe_name.substr(0, safe_name.length() - PROJECT_EXTENSION.length()).strip_edges()
		)
	return safe_name


static func is_untitled_placeholder_name(raw_name: String) -> bool:
	var safe_name := sanitize_project_name(raw_name)
	if safe_name.is_empty():
		return true
	var lowered := safe_name.to_lower()
	return lowered == FALLBACK_NAME or safe_name == "未命名" or lowered == "imported-file"


static func parse_untitled_datetime(project_name: String) -> Dictionary:
	var trimmed := sanitize_project_name(project_name)
	var stamp := ""
	if trimmed.begins_with(UNTITLED_PREFIX):
		stamp = trimmed.substr(UNTITLED_PREFIX.length())
	elif trimmed.to_lower().begins_with(LEGACY_UNTITLED_PREFIX):
		stamp = trimmed.substr(LEGACY_UNTITLED_PREFIX.length())
	else:
		return {}
	var parts := stamp.split("_")
	if parts.size() != 2:
		return {}
	var date_parts := parts[0].split("-")
	var time_parts := parts[1].split("-")
	if date_parts.size() != 3 or time_parts.size() != 3:
		return {}
	for token in date_parts + time_parts:
		if not token.is_valid_int():
			return {}
	return {
		"year": int(date_parts[0]),
		"month": int(date_parts[1]),
		"day": int(date_parts[2]),
		"hour": int(time_parts[0]),
		"minute": int(time_parts[1]),
		"second": int(time_parts[2]),
	}


static func project_path_collides(directory: String, safe_name: String) -> bool:
	var exact_path := directory.path_join(safe_name + PROJECT_EXTENSION)
	if FileAccess.file_exists(exact_path):
		return true
	if not DirAccess.dir_exists_absolute(directory):
		return false
	var target_lower := (safe_name + PROJECT_EXTENSION).to_lower()
	for existing_file in DirAccess.get_files_at(directory):
		if existing_file.to_lower() == target_lower:
			return true
	return false


## Allocates a unique `"未命名_YYYY-MM-DD_HH-MM-SS"` name and path in [param directory].
## Same-second collisions advance the timestamp by +1s so numeric `_1` / `未命名N`
## suffixes are never generated.
static func allocate_untitled_project_target(
	directory := PROJECTS_DIRECTORY, date_time := {}
) -> Dictionary:
	var base_dt: Dictionary = (
		date_time if not date_time.is_empty() else Time.get_datetime_dict_from_system()
	)
	var base_unix := Time.get_unix_time_from_datetime_dict(base_dt)
	var offset_sec := 0
	while true:
		var candidate_dt: Dictionary = (
			base_dt
			if offset_sec == 0
			else Time.get_datetime_dict_from_unix_time(base_unix + offset_sec)
		)
		var candidate_name := make_untitled_name(candidate_dt)
		if not project_path_collides(directory, candidate_name):
			return {
				"name": candidate_name,
				"path": directory.path_join(candidate_name + PROJECT_EXTENSION),
			}
		offset_sec += 1
	return {}


## Preserves [param preferred_name] when non-empty, non-untitled, and non-colliding;
## falls back to incrementing `_1 / _2` suffixes for colliding named imports, and
## reserves timestamped `"未命名_YYYY-MM-DD_HH-MM-SS"` allocation for untitled placeholders.
static func allocate_project_target(
	preferred_name: String, directory := PROJECTS_DIRECTORY, date_time := {}
) -> Dictionary:
	var safe_name := sanitize_project_name(preferred_name)
	if is_untitled_placeholder_name(safe_name):
		return allocate_untitled_project_target(directory, date_time)
	if not project_path_collides(directory, safe_name):
		return {
			"name": safe_name,
			"path": directory.path_join(safe_name + PROJECT_EXTENSION),
		}
	if date_time.is_empty():
		var parsed_dt := parse_untitled_datetime(safe_name)
		if not parsed_dt.is_empty():
			return allocate_untitled_project_target(directory, parsed_dt)
	var suffix := 1
	while true:
		var candidate := "%s_%d" % [safe_name, suffix]
		if not project_path_collides(directory, candidate):
			return {
				"name": candidate,
				"path": directory.path_join(candidate + PROJECT_EXTENSION),
			}
		suffix += 1
	return {}


## Returns the path a project without one should be saved to: its display name
## reduced to a legal file name when free, or a timestamped untitled path on
## empty/untitled/colliding names.
static func make_initial_project_path(project: Project) -> String:
	return str(allocate_project_target(project.name, PROJECTS_DIRECTORY)["path"])
