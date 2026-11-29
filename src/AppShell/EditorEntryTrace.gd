extends RefCounted

## A small durable breadcrumb for native iPad crashes that stop GDScript before it
## can print a stack trace. No project name, document path, or user data is stored.
const TRACE_PATH := "user://editor_entry_phase.txt"
const IDLE := "idle"
const STABLE := "editor_stable"


static func record(phase: String, trace_path := TRACE_PATH, force_non_ios := false) -> void:
	if OS.get_name() != "iOS" and not force_non_ios:
		return
	var file := FileAccess.open(trace_path, FileAccess.WRITE)
	if file == null:
		return
	file.store_string(phase)
	file.flush()


static func clear_in_progress_on_background(
	trace_path := TRACE_PATH, force_non_ios := false
) -> bool:
	if (OS.get_name() != "iOS" and not force_non_ios) or not FileAccess.file_exists(trace_path):
		return false
	var file := FileAccess.open(trace_path, FileAccess.READ)
	if file == null:
		return false
	var phase := file.get_as_text().strip_edges()
	file.close()
	if phase.is_empty() or phase == IDLE or phase == STABLE:
		return false
	record(IDLE, trace_path, force_non_ios)
	return true


static func consume_interrupted_phase(trace_path := TRACE_PATH, force_non_ios := false) -> String:
	if (OS.get_name() != "iOS" and not force_non_ios) or not FileAccess.file_exists(trace_path):
		return ""
	var file := FileAccess.open(trace_path, FileAccess.READ)
	if file == null:
		return ""
	var phase := file.get_as_text().strip_edges()
	file.close()
	record(IDLE, trace_path, force_non_ios)
	if phase.is_empty() or phase == IDLE or phase == STABLE:
		return ""
	return phase
