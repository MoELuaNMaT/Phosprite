class_name ProjectRecoveryStore
extends RefCounted

const ProjectIdentityScript := preload("res://src/ProjectLibrary/ProjectIdentity.gd")

const DIRECTORY_NAME := "projects"
const RECOVERY_DIRECTORY := "user://backups/projects"
const PROJECT_EXTENSION := ".pxo"
const STAGING_SUFFIX := ".staging"
const PREVIOUS_SUFFIX := ".previous"

const _ZIP_EOCD_SIGNATURE := 0x06054b50
const _ZIP_CD_SIGNATURE := 0x02014b50
const _ZIP_LOCAL_HEADER_MIN_SIZE := 30
const _ZIP_CD_HEADER_MIN_SIZE := 46
const _ZIP_EOCD_MIN_SIZE := 22
const _ZIP_EOCD_MAX_SEARCH := 65557
const _ZIP64_U16_SENTINEL := 0xFFFF
const _ZIP64_U32_SENTINEL := 0xFFFFFFFF

static var snapshot_validation_count := 0


static func reset_validation_count() -> void:
	snapshot_validation_count = 0


static func ensure_directory() -> Error:
	if DirAccess.dir_exists_absolute(RECOVERY_DIRECTORY):
		return OK
	return DirAccess.make_dir_recursive_absolute(RECOVERY_DIRECTORY)


static func recovery_path(project_uuid: String) -> String:
	if not ProjectIdentityScript.is_valid_uuid(project_uuid):
		return ""
	return RECOVERY_DIRECTORY.path_join(project_uuid + PROJECT_EXTENSION)


static func staging_path(project_uuid: String) -> String:
	var path := recovery_path(project_uuid)
	return "" if path.is_empty() else path + STAGING_SUFFIX


## The most recent verified project file is preserved outside the commit slot.
static func previous_path(project_uuid: String) -> String:
	var path := recovery_path(project_uuid)
	return "" if path.is_empty() else path + PREVIOUS_SUFFIX


static func has_pending_recovery(project_uuid: String) -> bool:
	var path := recovery_path(project_uuid)
	return not path.is_empty() and FileAccess.file_exists(path)


static func validate_snapshot(path: String, expected_uuid := "") -> bool:
	snapshot_validation_count += 1
	return _validate_snapshot_internal(path, expected_uuid, true)


static func _validate_snapshot_internal(
	path: String, expected_uuid := "", spot_check_first_cel := true
) -> bool:
	if path.is_empty() or not FileAccess.file_exists(path):
		return false
	var reader := ZIPReader.new()
	if reader.open(path) != OK:
		return false
	if not reader.file_exists("data.json"):
		reader.close()
		return false
	var parser := JSON.new()
	var parse_error := parser.parse(reader.read_file("data.json").get_string_from_utf8())
	if parse_error != OK or not parser.data is Dictionary:
		reader.close()
		return false
	var data := parser.data as Dictionary
	var project_uuid := str(data.get("project_uuid", ""))
	var entry_sizes := _read_zip_central_directory_sizes(path)
	var valid := (
		ProjectIdentityScript.is_valid_uuid(project_uuid)
		and (expected_uuid.is_empty() or project_uuid == expected_uuid)
		and _validate_snapshot_contents(reader, data, entry_sizes, spot_check_first_cel)
	)
	reader.close()
	return valid


## Check actual assets referenced by data.json before promoting a recovery file.
## A parseable header is insufficient: the project could have lost its cels.
static func _validate_snapshot_contents(
	reader: ZIPReader, data: Dictionary, entry_sizes: Dictionary = {}, spot_check_first_cel := true
) -> bool:
	if not data.has("layers") or not data["layers"] is Array:
		return false
	if not data.has("frames") or not data["frames"] is Array:
		return false
	var layers := data["layers"] as Array
	var frames := data["frames"] as Array
	var width := int(data.get("size_x", 0))
	var height := int(data.get("size_y", 0))
	if width < 1 or height < 1 or layers.is_empty() or frames.is_empty():
		return false
	# Do not allocate a large array based on untrusted file dimensions.
	if width > 16384 or height > 16384 or int(width) * int(height) > 4096 * 4096:
		return false
	var format_code := int(data.get("color_mode", Image.FORMAT_RGBA8))
	if format_code == -1:
		format_code = Image.FORMAT_RGBA8
	var probe_image := Image.create_empty(1, 1, false, format_code as Image.Format)
	if not is_instance_valid(probe_image):
		return false
	var bytes_per_pixel := probe_image.get_data_size()
	if bytes_per_pixel <= 0:
		return false
	var expected_bytes := width * height * bytes_per_pixel
	var use_cd_sizes := not entry_sizes.is_empty()
	var existing_entries := {}
	if not use_cd_sizes:
		for file_path in reader.get_files():
			existing_entries[file_path] = true
	var spot_checked := not spot_check_first_cel

	for frame_index in frames.size():
		var frame: Variant = frames[frame_index]
		if not frame is Dictionary or not frame.has("cels") or not frame["cels"] is Array:
			return false
		if frame["cels"].size() != layers.size():
			return false
		for layer_index in layers.size():
			var layer: Variant = layers[layer_index]
			var cel: Variant = frame["cels"][layer_index]
			if not layer is Dictionary or not cel is Dictionary:
				return false
			# The PXO deserializer reads these fields without a default.
			if not cel.has("opacity"):
				return false
			if int(layer.get("type", -1)) == 0 and not layer.has("new_cels_linked"):
				return false
			if int(layer.get("type", -1)) != 0:
				continue  # Group, tile map, audio and 3D layer payloads differ.
			var image_path := "image_data/frames/%d/layer_%d" % [frame_index + 1, layer_index + 1]
			if use_cd_sizes:
				if (
					not entry_sizes.has(image_path)
					or int(entry_sizes[image_path]) != expected_bytes
				):
					return false
				if not spot_checked:
					spot_checked = true
					if reader.read_file(image_path).size() != expected_bytes:
						return false
			else:
				if not existing_entries.has(image_path):
					return false
				if reader.read_file(image_path).size() != expected_bytes:
					return false
			if int(data.get("color_mode", Image.FORMAT_RGBA8)) == -1:
				var index_path := (
					"image_data/frames/%d/indices_layer_%d" % [frame_index + 1, layer_index + 1]
				)
				if use_cd_sizes:
					if (
						not entry_sizes.has(index_path)
						or int(entry_sizes[index_path]) != width * height
					):
						return false
				else:
					if not existing_entries.has(index_path):
						return false
					if reader.read_file(index_path).size() != width * height:
						return false
	var scene_index := 0
	var audio_index := 0
	var project_script: Script = load("res://src/Classes/Project.gd")
	var compact_audio := bool(project_script.call(&"uses_compact_audio_entries", layers, reader))
	for layer: Dictionary in layers:
		var asset := ""
		match int(layer.get("type", -1)):
			Global.LayerTypes.THREE_D:
				asset = "scene/%d" % scene_index
				scene_index += 1
			Global.LayerTypes.AUDIO:
				if not str(layer.get("audio_type", "")).is_empty():
					asset = "audio/%d" % audio_index
					audio_index += 1
				elif not compact_audio:
					audio_index += 1
		if not asset.is_empty():
			if use_cd_sizes:
				if int(entry_sizes.get(asset, 0)) <= 0:
					return false
			elif not existing_entries.has(asset) or reader.read_file(asset).is_empty():
				return false
	var brushes: Variant = data.get("brushes", [])
	var references: Variant = data.get("reference_images", [])
	if not brushes is Array or not references is Array:
		return false
	for index in brushes.size():
		var brush_path := "image_data/brushes/brush_%d" % index
		if use_cd_sizes:
			if not entry_sizes.has(brush_path) or int(entry_sizes[brush_path]) <= 0:
				return false
		elif not existing_entries.has(brush_path) or reader.read_file(brush_path).is_empty():
			return false
	for index in references.size():
		var reference_path := "image_data/reference_images/reference_%d" % index
		if use_cd_sizes:
			if not entry_sizes.has(reference_path) or int(entry_sizes[reference_path]) <= 0:
				return false
		elif (
			not existing_entries.has(reference_path) or reader.read_file(reference_path).is_empty()
		):
			return false
	return true


## Parses the PKZIP Central Directory to obtain exact uncompressed byte sizes and
## verify physical payload bounds without inflating every cel buffer into memory.
## Returns an empty Dictionary on ZIP64 or non-standard layouts so callers fall back
## to ZIPReader.read_file().
static func _read_zip_central_directory_sizes(path: String) -> Dictionary:
	var file := FileAccess.open(path, FileAccess.READ)
	if file == null:
		return {}
	var file_len := file.get_length()
	if file_len < _ZIP_EOCD_MIN_SIZE:
		file.close()
		return {}

	var search_len := mini(file_len, _ZIP_EOCD_MAX_SEARCH)
	var search_start := file_len - search_len
	file.seek(search_start)
	var tail := file.get_buffer(search_len)
	if tail.size() != search_len:
		file.close()
		return {}

	var eocd_rel := -1
	var cursor := search_len - _ZIP_EOCD_MIN_SIZE
	while cursor >= 0:
		if tail.decode_u32(cursor) == _ZIP_EOCD_SIGNATURE:
			var comment_len := tail.decode_u16(cursor + 20)
			if cursor + _ZIP_EOCD_MIN_SIZE + comment_len == search_len:
				eocd_rel = cursor
				break
		cursor -= 1
	if eocd_rel < 0:
		file.close()
		return {}

	var disk_num := tail.decode_u16(eocd_rel + 4)
	var cd_start_disk := tail.decode_u16(eocd_rel + 6)
	var disk_entries := tail.decode_u16(eocd_rel + 8)
	var total_entries := tail.decode_u16(eocd_rel + 10)
	var cd_size := tail.decode_u32(eocd_rel + 12)
	var cd_offset := tail.decode_u32(eocd_rel + 16)
	var eocd_offset := search_start + eocd_rel

	if (
		disk_num != 0
		or cd_start_disk != 0
		or disk_entries != total_entries
		or total_entries == _ZIP64_U16_SENTINEL
		or cd_size == _ZIP64_U32_SENTINEL
		or cd_offset == _ZIP64_U32_SENTINEL
		or cd_offset + cd_size > eocd_offset
	):
		file.close()
		return {}

	file.seek(cd_offset)
	var cd_buf := file.get_buffer(cd_size)
	file.close()
	if cd_buf.size() != cd_size:
		return {}

	var sizes := {}
	var pos := 0
	for _i in total_entries:
		if pos + _ZIP_CD_HEADER_MIN_SIZE > cd_size:
			return {}
		if cd_buf.decode_u32(pos) != _ZIP_CD_SIGNATURE:
			return {}
		var compression_method := cd_buf.decode_u16(pos + 10)
		var compressed_size := cd_buf.decode_u32(pos + 20)
		var uncompressed_size := cd_buf.decode_u32(pos + 24)
		var name_len := cd_buf.decode_u16(pos + 28)
		var extra_len := cd_buf.decode_u16(pos + 30)
		var comment_len := cd_buf.decode_u16(pos + 32)
		var local_header_offset := cd_buf.decode_u32(pos + 42)
		var header_end := pos + _ZIP_CD_HEADER_MIN_SIZE + name_len + extra_len + comment_len
		if header_end > cd_size:
			return {}
		if (
			compressed_size == _ZIP64_U32_SENTINEL
			or uncompressed_size == _ZIP64_U32_SENTINEL
			or local_header_offset == _ZIP64_U32_SENTINEL
		):
			return {}
		if (
			local_header_offset + _ZIP_LOCAL_HEADER_MIN_SIZE + name_len + compressed_size
			> cd_offset
		):
			return {}
		if uncompressed_size > 0 and compressed_size == 0:
			return {}
		if compression_method == 0 and compressed_size != uncompressed_size:
			return {}
		var entry_name := (
			cd_buf
			. slice(pos + _ZIP_CD_HEADER_MIN_SIZE, pos + _ZIP_CD_HEADER_MIN_SIZE + name_len)
			. get_string_from_utf8()
		)
		sizes[entry_name] = uncompressed_size
		pos = header_end

	if pos != cd_size:
		return {}
	return sizes


static func install_staging(project_uuid: String, already_validated := false) -> Error:
	var staged := staging_path(project_uuid)
	var recovery := recovery_path(project_uuid)
	if staged.is_empty() or recovery.is_empty():
		return ERR_INVALID_PARAMETER
	if already_validated:
		if not FileAccess.file_exists(staged):
			return ERR_FILE_CORRUPT
	elif not validate_snapshot(staged, project_uuid):
		return ERR_FILE_CORRUPT
	var err := DirAccess.rename_absolute(staged, recovery)
	if err != OK:
		return err
	return OK


static func commit_to_project(
	project_uuid: String, project_path: String, already_validated := false
) -> Error:
	var recovery := recovery_path(project_uuid)
	if recovery.is_empty() or project_path.is_empty():
		return ERR_INVALID_PARAMETER
	if already_validated:
		if not FileAccess.file_exists(recovery):
			return ERR_FILE_CORRUPT
	elif not validate_snapshot(recovery, project_uuid):
		return ERR_FILE_CORRUPT
	# Retain the last verified formal file, so an apparently successful update
	# cannot be the only surviving version if a later load fails.
	if (
		FileAccess.file_exists(project_path)
		and _validate_snapshot_internal(project_path, project_uuid, false)
	):
		var old_version := previous_path(project_uuid)
		var copy_error := DirAccess.copy_absolute(project_path, old_version)
		if copy_error != OK:
			return copy_error
	return DirAccess.rename_absolute(recovery, project_path)


static func restore_to_project(project_uuid: String, project_path: String) -> Error:
	return commit_to_project(project_uuid, project_path)


static func discard(project_uuid: String, remove_previous := false) -> Error:
	var recovery := recovery_path(project_uuid)
	if recovery.is_empty():
		return ERR_INVALID_PARAMETER
	if FileAccess.file_exists(recovery):
		var error := DirAccess.remove_absolute(recovery)
		if error != OK:
			return error
	# Dismissing a recovery prompt keeps the last verified version. Explicit
	# project deletion can remove it using remove_previous.
	if remove_previous:
		var saved_previous := previous_path(project_uuid)
		if FileAccess.file_exists(saved_previous):
			return DirAccess.remove_absolute(saved_previous)
	return OK


static func remove_staging(project_uuid: String) -> void:
	var staged := staging_path(project_uuid)
	if not staged.is_empty() and FileAccess.file_exists(staged):
		DirAccess.remove_absolute(staged)
