class_name TouchPointerTracker
extends Node

## 最前端原生触控身份与活跃触点生命周期追踪器。
##
## 挂载于 SceneTree.root 末尾，确保在 Godot 4 逆序 `_input()` 中早于所有编辑器面板
## （WorkspaceInteractionController、Timeline、Palette、Canvas 等）执行一次且仅一次
## 原生 pointer identity 队列消费与释放，避免上游拦截 `set_input_as_handled()` 后
## 导致原生 FIFO 队列滞后错位、`_shared_pencil_touch_id` 泄漏或僵尸触点残留。

var enabled := false

var _tree: SceneTree
var _reordering_to_end := false


func setup(force_enabled := false) -> bool:
	enabled = force_enabled or OS.get_name() == "iOS"
	set_process_input(enabled)
	_tree = get_tree()
	if _tree != null and not _tree.node_added.is_connected(_on_tree_node_added):
		_tree.node_added.connect(_on_tree_node_added)
	if enabled:
		call_deferred(&"_move_to_root_end")
	return true


func _exit_tree() -> void:
	if _tree != null and _tree.node_added.is_connected(_on_tree_node_added):
		_tree.node_added.disconnect(_on_tree_node_added)
	_tree = null


func _input(event: InputEvent) -> void:
	if not enabled:
		return
	if event is InputEventScreenTouch:
		# 仅同步消费并更新共享指针身份状态，绝不调用 set_input_as_handled() 吞掉事件。
		CanvasInputAdapter.ingest_global_screen_touch(event as InputEventScreenTouch)


func _on_tree_node_added(node: Node) -> void:
	if not enabled or _tree == null or not is_inside_tree():
		return
	if node == self or node.get_parent() != _tree.root:
		return
	if not _reordering_to_end:
		_reordering_to_end = true
		call_deferred(&"_move_to_root_end")


func _move_to_root_end() -> void:
	_reordering_to_end = false
	if _tree == null or not is_inside_tree():
		return
	var root := _tree.root
	if is_instance_valid(root) and get_parent() == root:
		var last_index := root.get_child_count() - 1
		if get_index() != last_index:
			root.move_child(self, last_index)
