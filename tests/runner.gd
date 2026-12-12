extends SceneTree

## Phosprite headless regression runner.
##
## Usage:
##   godot --headless --path . --script res://tests/runner.gd -- --phosprite-test-runner
##
## The trailing `-- --phosprite-test-runner` flag tells Global._ready() that it is
## running under the regression runner and must not initialize the UI project.
##
## Discovers test scripts under tests/unit and tests/integration, runs every
## method whose name starts with "test_", and exits with a non-zero code when
## any assertion fails.
##
## Unit suites run with only autoloads present. Integration suites run after the
## runner instantiates Main.tscn, because Project/OpenSave reach into UI nodes.

const UNIT_DIR := "res://tests/unit"
const INTEGRATION_DIR := "res://tests/integration"
const EDITOR_SCENE := "res://src/Main.tscn"

# Collected assertion failures for the currently running test file.
var _failures: Array[String] = []
# Name of the test script currently executing, used in failure messages.
var _current_file := ""
# Running totals reported at the end of the run.
var _total_tests := 0
var _total_failures := 0
var _failed_files: Array[String] = []
var _error_logger: _RunnerErrorLogger


class _RunnerErrorLogger:
	extends Logger

	var script_errors: Array[String] = []
	var capturing := false

	func clear() -> void:
		script_errors.clear()

	func _log_error(
		function: String,
		file: String,
		line: int,
		code: String,
		rationale: String,
		_editor_notify: bool,
		error_type: int,
		_script_backtraces: Array[ScriptBacktrace]
	) -> void:
		if not capturing or error_type != Logger.ERROR_TYPE_SCRIPT:
			return
		var detail := rationale if not rationale.is_empty() else code
		script_errors.append("%s:%d (%s): %s" % [file, line, function, detail])


## Entry point. Autoload singletons are not registered yet while SceneTree._init()
## runs, so suites that transitively reference `Global` would fail to compile.
## Defer the actual run to the first process frame, when autoloads exist.
func _init() -> void:
	_run_all.call_deferred()


## Runs every discovered suite and quits with the aggregate result.
##
## Unit suites run first, with no Main.tscn loaded. Integration suites then run
## against a live editor scene, because Project and OpenSave reach into UI nodes
## (Global.tabs, Global.canvas, Themes) and cannot function without one.
func _run_all() -> void:
	print("=== Phosprite regression runner ===")
	_error_logger = _RunnerErrorLogger.new()
	OS.add_logger(_error_logger)
	var suites := _discover_suites()
	if suites.is_empty():
		print("No test suites found.")
		_cleanup_error_logger()
		quit(1)
		return

	var filter := _resolve_suite_filter()
	if not filter.is_empty():
		suites = suites.filter(func(p: String): return p.contains(filter))
		if suites.is_empty():
			print("No test suites matched filter: %s" % filter)
			_cleanup_error_logger()
			quit(1)
			return

	var unit_suites := suites.filter(func(p: String): return p.begins_with(UNIT_DIR))
	var integration_suites := suites.filter(func(p: String): return p.begins_with(INTEGRATION_DIR))

	for script_path: String in unit_suites:
		await _run_suite(script_path)

	if not integration_suites.is_empty():
		_error_logger.clear()
		_error_logger.capturing = true
		var scene := await _load_editor_scene()
		_error_logger.capturing = false
		if not _error_logger.script_errors.is_empty():
			for err in _error_logger.script_errors:
				print("  FAIL %s (SCRIPT ERROR: %s)" % [EDITOR_SCENE, err])
			_total_failures += _error_logger.script_errors.size()
			if not _failed_files.has(EDITOR_SCENE):
				_failed_files.append(EDITOR_SCENE)
			_error_logger.clear()
		if scene == null or scene.get_script() == null:
			push_error("Failed to load or compile %s for integration suites." % EDITOR_SCENE)
			_total_failures += 1
			if not _failed_files.has(EDITOR_SCENE):
				_failed_files.append(EDITOR_SCENE)
		else:
			for script_path: String in integration_suites:
				await _run_suite(script_path)
		if scene != null:
			scene.queue_free()
			await process_frame

	if _total_tests == 0:
		push_error("No tests were executed.")
		_total_failures += 1
		if _failed_files.is_empty():
			_failed_files.append("<no-tests-executed>")

	print("")
	print("=== Summary ===")
	print("Tests: %d, Failures: %d" % [_total_tests, _total_failures])
	_cleanup_error_logger()
	if _total_failures > 0:
		print("FAILED suites:")
		for f: String in _failed_files:
			print("  - ", f)
		print("RESULT: FAIL")
		quit(1)
	else:
		print("RESULT: PASS")
		quit(0)


func _cleanup_error_logger() -> void:
	if _error_logger != null:
		_error_logger.capturing = false
		OS.remove_logger(_error_logger)
		_error_logger = null


func _resolve_suite_filter() -> String:
	for arg in OS.get_cmdline_user_args():
		if arg.begins_with("--filter="):
			return arg.trim_prefix("--filter=")
	return ""


## Instantiates Main.tscn so integration suites have real editor nodes.
## Returns the added scene, or null when it could not be created.
func _load_editor_scene() -> Node:
	var packed: PackedScene = load(EDITOR_SCENE)
	if packed == null:
		print("WARNING: could not load %s; integration suites will fail." % EDITOR_SCENE)
		return null
	var scene: Node = packed.instantiate()

	var global: Node = root.get_node_or_null("Global")
	if global == null:
		print("WARNING: Global autoload missing; integration suites will fail.")
		root.add_child(scene)
		current_scene = scene
		return scene

	# The editor's UI scripts and Main._ready() read Global.current_project, so the
	# project must exist before the scene's _ready cascade runs. Bind the UI and
	# create the project while the scene is still detached, then hand the scene to
	# the engine through change_scene_to_node(): it installs the scene as
	# current_scene before the node enters the tree, which is what Tabs.gd resolves
	# against, and its _ready cascade then appends the first layer and frame.
	global.call("bind_ui_nodes", scene)
	global.call("bootstrap_first_project")
	var current_project: Variant = global.get("current_project")
	if current_project != null and current_project.get("layers") is Array and (current_project.get("layers") as Array).is_empty():
		var pixel_layer_script: Script = load("res://src/Classes/Layers/PixelLayer.gd")
		if pixel_layer_script != null:
			(current_project.get("layers") as Array).append(pixel_layer_script.new(current_project))
			(current_project.get("frames") as Array).append(current_project.call("new_empty_frame"))
	var tools: Node = root.get_node_or_null("Tools")
	var palettes: Node = root.get_node_or_null("Palettes")
	if tools != null:
		tools.call("prepare_editor_tools_sync", scene)
	if palettes != null:
		palettes.call("initialize_palettes_if_needed")
	change_scene_to_node(scene)
	if tools != null:
		tools.call("finalize_editor_tools_async")

	# Let the editor settle: the scene's own _ready cascade plus any deferred
	# autoload callbacks that react to the freshly created project.
	await process_frame
	await process_frame
	return scene


## Returns sorted paths of every .gd test script under the unit and integration dirs.
func _discover_suites() -> Array[String]:
	var suites: Array[String] = []
	for dir: String in [UNIT_DIR, INTEGRATION_DIR]:
		_collect_scripts(dir, suites)
	suites.sort()
	return suites


## Recursively appends .gd files under [param dir] to [param out].
func _collect_scripts(dir: String, out: Array[String]) -> void:
	var da := DirAccess.open(dir)
	if da == null:
		return
	da.list_dir_begin()
	var name := da.get_next()
	while name != "":
		if name.begins_with("."):
			name = da.get_next()
			continue
		var path := dir.path_join(name)
		if da.current_is_dir():
			_collect_scripts(path, out)
		elif name.ends_with(".gd"):
			out.append(path)
		name = da.get_next()
	da.list_dir_end()


## Instantiates [param script_path], invokes every test_ method on it, and reports.
## Tests may be coroutines (they `await get_tree().process_frame`); the returned
## state is awaited so assertions made after an await still count.
func _run_suite(script_path: String) -> void:
	var script: GDScript = load(script_path)
	if script == null or not script.can_instantiate():
		push_error("Failed to load or compile test script: %s" % script_path)
		_total_failures += 1
		_failed_files.append(script_path)
		print("  FAIL %s (script failed to load or compile)" % script_path.get_file())
		return

	var suite: Object = script.new()
	if suite == null:
		push_error("Failed to instantiate test script: %s" % script_path)
		_total_failures += 1
		_failed_files.append(script_path)
		print("  FAIL %s (script failed to instantiate)" % script_path.get_file())
		return

	# Suites are RefCounted, so they cannot call get_tree(); hand them the tree
	# they need for scene loading and frame awaits.
	suite.set("tree", self)
	_current_file = script_path
	_failures.clear()
	var suite_failures := 0
	var method_names: Array[String] = []
	for m: Dictionary in suite.get_method_list():
		var method_name: String = m["name"]
		if method_name.begins_with("test_") and not method_names.has(method_name):
			method_names.append(method_name)
	method_names.sort()
	if method_names.is_empty():
		push_error("No test_* methods found in suite: %s" % script_path)
		_total_failures += 1
		_failed_files.append(script_path)
		print("  FAIL %s (no test_* methods found)" % script_path.get_file())
		return

	for method_name: String in method_names:
		_total_tests += 1
		# Reset per-test scratch space; suites expose it as `failures`.
		if suite.has_method("reset"):
			suite.call("reset")
		suite.set("failures", _failures)
		if _error_logger != null:
			_error_logger.clear()
			_error_logger.capturing = true
		var result: Variant = suite.call(method_name)
		# The call hands back a GDScriptFunctionState for a test that suspends, not a
		# Signal, so testing for a Signal here cut every coroutine test off at its
		# first await and silently discarded the assertions that followed. Awaiting
		# a plain value returns it unchanged, so every result is awaited.
		await result
		if _error_logger != null:
			_error_logger.capturing = false
			for err in _error_logger.script_errors:
				_failures.append("SCRIPT ERROR: %s" % err)
			_error_logger.clear()
		# A method body aborted by a runtime error returns the same value as a
		# passing one, so a test that dies before its first check would be
		# reported as ok while nothing was ever verified.
		if int(suite.get("assertions")) == 0:
			_failures.append("the test body reached no check, so nothing was verified")
		if _failures.is_empty():
			print("  ok   %s::%s" % [script_path.get_file(), method_name])
		else:
			suite_failures += _failures.size()
			_total_failures += _failures.size()
			print("  FAIL %s::%s" % [script_path.get_file(), method_name])
			for f: String in _failures:
				print("       ", f)
			_failures.clear()

	# Suites may hold Node/Resource references that need explicit cleanup.
	if suite.has_method("teardown"):
		if _error_logger != null:
			_error_logger.clear()
			_error_logger.capturing = true
		suite.call("teardown")
		if _error_logger != null:
			_error_logger.capturing = false
			if not _error_logger.script_errors.is_empty():
				suite_failures += _error_logger.script_errors.size()
				_total_failures += _error_logger.script_errors.size()
				print("  FAIL %s::teardown" % script_path.get_file())
				for err in _error_logger.script_errors:
					print("       SCRIPT ERROR: %s" % err)
				_error_logger.clear()

	if suite_failures > 0:
		_failed_files.append(script_path)
	suite = null
