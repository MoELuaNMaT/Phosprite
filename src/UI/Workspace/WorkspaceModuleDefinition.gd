class_name WorkspaceModuleDefinition
extends Resource

## Stable metadata and capability contract for a workspace module.
##
## A zero maximum on either axis means that axis is unbounded. Most modules own
## a PackedScene, while P2-G can mark an editor panel as externally supplied so
## Workspace adopts the already-running Control instead of instantiating a copy.

const ALLOWED_ID_CHARACTERS := "abcdefghijklmnopqrstuvwxyz0123456789._-"

@export_group("Identity")
@export var module_id: StringName = &""
@export var display_name := ""
@export var content_scene: PackedScene
@export var uses_external_content := false

@export_group("Size Constraints")
@export var minimum_size := Vector2(120.0, 80.0)
@export var preferred_size := Vector2(280.0, 220.0)
@export var maximum_size := Vector2.ZERO

@export_group("Capabilities")
@export var can_dock := true
@export var can_float := true
@export var can_collapse := true

var _base_captured := false
var _base_minimum_size := Vector2.ZERO
var _base_preferred_size := Vector2.ZERO
var _base_maximum_size := Vector2.ZERO
var _size_policies: Dictionary = {}


func get_validation_errors() -> PackedStringArray:
	var errors := PackedStringArray()
	var id_text := String(module_id)
	if not _is_valid_module_id(id_text):
		errors.append(
			"module_id must be lowercase and use only a-z, 0-9, '.', '_' or '-': %s" % id_text
		)
	if content_scene == null and not uses_external_content:
		errors.append("content_scene is required for workspace module '%s'" % id_text)
	if content_scene != null and uses_external_content:
		errors.append("workspace module '%s' cannot use both scene and external content" % id_text)
	if minimum_size.x < 0.0 or minimum_size.y < 0.0:
		errors.append("minimum_size cannot contain negative values")
	if preferred_size.x < 0.0 or preferred_size.y < 0.0:
		errors.append("preferred_size cannot contain negative values")
	if maximum_size.x < 0.0 or maximum_size.y < 0.0:
		errors.append("maximum_size cannot contain negative values")
	if maximum_size.x > 0.0 and maximum_size.x < minimum_size.x:
		errors.append("maximum_size.x cannot be smaller than minimum_size.x")
	if maximum_size.y > 0.0 and maximum_size.y < minimum_size.y:
		errors.append("maximum_size.y cannot be smaller than minimum_size.y")
	return errors


func is_valid() -> bool:
	return get_validation_errors().is_empty()


func get_constrained_size(requested_size: Vector2) -> Vector2:
	var constrained := Vector2(
		maxf(requested_size.x, minimum_size.x), maxf(requested_size.y, minimum_size.y)
	)
	if maximum_size.x > 0.0:
		constrained.x = minf(constrained.x, maximum_size.x)
	if maximum_size.y > 0.0:
		constrained.y = minf(constrained.y, maximum_size.y)
	return constrained


func is_horizontal_resize_locked() -> bool:
	return maximum_size.x > 0.0 and is_equal_approx(minimum_size.x, maximum_size.x)


func get_constrained_preferred_size() -> Vector2:
	return get_constrained_size(preferred_size)


func get_base_minimum_size() -> Vector2:
	return _base_minimum_size if _base_captured else minimum_size


func get_base_preferred_size() -> Vector2:
	return _base_preferred_size if _base_captured else preferred_size


func get_base_maximum_size() -> Vector2:
	return _base_maximum_size if _base_captured else maximum_size


func has_size_policy(policy_id: StringName) -> bool:
	return _size_policies.has(policy_id)


## 对模块尺寸施加带标识的临时覆写策略，始终从只读基线重算而不永久篡改原始定义。
func set_size_policy(policy_id: StringName, overrides: Dictionary) -> void:
	if not _base_captured:
		_base_minimum_size = minimum_size
		_base_preferred_size = preferred_size
		_base_maximum_size = maximum_size
		_base_captured = true
	_size_policies[policy_id] = overrides.duplicate()
	_recompute_effective_sizes()


func clear_size_policy(policy_id: StringName) -> void:
	if not _size_policies.has(policy_id):
		return
	_size_policies.erase(policy_id)
	_recompute_effective_sizes()


func clear_all_size_policies() -> void:
	if _size_policies.is_empty():
		return
	_size_policies.clear()
	_recompute_effective_sizes()


func _recompute_effective_sizes() -> void:
	if not _base_captured:
		return
	var min_sz := _base_minimum_size
	var pref_sz := _base_preferred_size
	var max_sz := _base_maximum_size
	for policy_key in _size_policies.keys():
		var policy := _size_policies[policy_key] as Dictionary
		if policy.has(&"minimum_x"):
			min_sz.x = float(policy[&"minimum_x"])
		elif policy.has("minimum_x"):
			min_sz.x = float(policy["minimum_x"])
		if policy.has(&"minimum_y"):
			min_sz.y = float(policy[&"minimum_y"])
		elif policy.has("minimum_y"):
			min_sz.y = float(policy["minimum_y"])
		if policy.has(&"preferred_x"):
			pref_sz.x = float(policy[&"preferred_x"])
		elif policy.has("preferred_x"):
			pref_sz.x = float(policy["preferred_x"])
		if policy.has(&"preferred_y"):
			pref_sz.y = float(policy[&"preferred_y"])
		elif policy.has("preferred_y"):
			pref_sz.y = float(policy["preferred_y"])
		if policy.has(&"maximum_x"):
			max_sz.x = float(policy[&"maximum_x"])
		elif policy.has("maximum_x"):
			max_sz.x = float(policy["maximum_x"])
		if policy.has(&"maximum_y"):
			max_sz.y = float(policy[&"maximum_y"])
		elif policy.has("maximum_y"):
			max_sz.y = float(policy["maximum_y"])
	minimum_size = min_sz
	preferred_size = pref_sz
	maximum_size = max_sz


func get_resolved_display_name() -> String:
	if not display_name.strip_edges().is_empty():
		return display_name
	return String(module_id)


func _is_valid_module_id(id_text: String) -> bool:
	if id_text.is_empty():
		return false
	for index in range(id_text.length()):
		if ALLOWED_ID_CHARACTERS.find(id_text.substr(index, 1)) == -1:
			return false
	return true
