extends "res://tests/test_base.gd"

const TOUCH_POINTER_TRACKER_SCRIPT := preload("res://src/InputAdapter/TouchPointerTracker.gd")
const WORKSPACE_CONTROLLER_SCRIPT := preload(
	"res://src/UI/Workspace/WorkspaceInteractionController.gd"
)
const TIMELINE_TOUCH_SELECTION_SCRIPT := preload(
	"res://src/UI/Timeline/TimelineTouchSelectionManager.gd"
)
const FRAME_SCROLL_CONTAINER_SCRIPT := preload("res://src/UI/Timeline/FrameScrollContainer.gd")
const COLOR_PICKER_SCENE := preload("res://src/Tools/UtilityTools/ColorPicker.tscn")


class TestableCanvasInputAdapter:
	extends CanvasInputAdapter

	func is_enabled() -> bool:
		return true


class FakeAdapterCanvas:
	extends Node2D

	var selection: Object = null
	var crop_rect: Object = null
	var dispatched_events: Array[InputEvent] = []
	var preview_active := false
	var indicators: Node2D
	var previews_sprite: Sprite2D
	var current_pixel := Vector2.ZERO

	func _init() -> void:
		indicators = Node2D.new()
		previews_sprite = Sprite2D.new()
		add_child(indicators)
		add_child(previews_sprite)

	func set_adapter_tool_preview_active(active: bool) -> void:
		preview_active = active

	func handle_adapter_tool_event(_viewport_position: Vector2, event: InputEvent) -> void:
		dispatched_events.append(event)

	func update_selected_cels_textures(_project: Project = Global.current_project) -> void:
		pass

	func set_preview_only_layer(_layer_index: int, _owner: Object) -> void:
		pass

	func clear_preview_only_layer(_owner: Object) -> void:
		pass


class FifoPointerBridge:
	extends RefCounted

	var queues: Dictionary = {}
	var canceled_ids: Dictionary = {}
	var all_cleared := false

	func enqueue(touch_id: int, kind: int) -> void:
		var q: Array = queues.get(touch_id, [])
		q.append({"kind": kind})
		queues[touch_id] = q
		canceled_ids.erase(touch_id)

	func consume_begin_info(touch_id: int) -> Dictionary:
		var q: Array = queues.get(touch_id, [])
		if q.is_empty():
			return {}
		var info: Dictionary = q.pop_front()
		queues[touch_id] = q
		return info

	func peek_begin_info(touch_id: int) -> Dictionary:
		var q: Array = queues.get(touch_id, [])
		if q.is_empty():
			return {}
		return (q[0] as Dictionary).duplicate()

	func consume_canceled_touch(touch_id: int) -> bool:
		if not canceled_ids.has(touch_id):
			return false
		var flag := bool(canceled_ids[touch_id])
		canceled_ids.erase(touch_id)
		return flag

	func consume_all_touches_cleared() -> bool:
		var flag := all_cleared
		all_cleared = false
		return flag


class DummyToolNode:
	extends Control

	var is_moving := false
	var cursor_text := ""

	func cancel_tool() -> void:
		pass


class UndoSpyProject:
	extends Project

	var undos := 0
	var redos := 0

	func commit_undo() -> void:
		undos += 1

	func commit_redo() -> void:
		redos += 1


func _create_undo_spy_project(canvas_size := Vector2i(320, 320)) -> UndoSpyProject:
	var project := UndoSpyProject.new([], "undo_spy", canvas_size, true)
	project.can_undo = true
	return project


func _dispose_spy_project(project: Project) -> void:
	if project != null and is_instance_valid(project.undo_redo):
		project.undo_redo.free()


func _reset_shared_adapter_state(bridge: Object = null) -> void:
	CanvasInputAdapter._shared_touch_meta.clear()
	CanvasInputAdapter._shared_active_touches.clear()
	CanvasInputAdapter._shared_pencil_touch_id = -1
	CanvasInputAdapter._shared_last_pencil_msec = -1
	CanvasInputAdapter._touch_color_sampler_requested = false
	CanvasInputAdapter._shared_pointer_identity_bridge_override = bridge


func _make_touch(
	index: int, pressed: bool, pos: Vector2, canceled := false
) -> InputEventScreenTouch:
	var ev := InputEventScreenTouch.new()
	ev.index = index
	ev.pressed = pressed
	ev.position = pos
	ev.canceled = canceled
	return ev


func _make_drag(index: int, pos: Vector2) -> InputEventScreenDrag:
	var ev := InputEventScreenDrag.new()
	ev.index = index
	ev.position = pos
	return ev


func test_touch_pointer_tracker_prevents_fifo_lag_and_stale_cooldown() -> void:
	var bridge := FifoPointerBridge.new()
	_reset_shared_adapter_state(bridge)

	# 1) 第一笔：UI 面板吞掉了手指触控，全局预摄入在 UI 拦截前消费掉 FIFO 队列项。
	bridge.enqueue(0, CanvasInputAdapter.PointerKind.DIRECT)
	var swallowed_ui_press := _make_touch(0, true, Vector2(10, 10))
	CanvasInputAdapter.ingest_global_screen_touch(swallowed_ui_press)
	check_eq(
		CanvasInputAdapter.get_shared_active_touch_count(),
		1,
		"全局预摄入在 UI 拦截前正确记录活跃触点数",
	)
	check_eq(bridge.queues[0].size(), 0, "UI 吞掉 press 时原生 FIFO 队列也已同步弹出")

	var swallowed_ui_release := _make_touch(0, false, Vector2(10, 10))
	CanvasInputAdapter.ingest_global_screen_touch(swallowed_ui_release)
	check_eq(CanvasInputAdapter.get_shared_active_touch_count(), 0, "抬起后全局活跃触点数归零")

	# 2) Pencil 落笔后被 UI 吞掉 release：全局追踪必须在 release 时释放 _shared_pencil_touch_id
	bridge.enqueue(0, CanvasInputAdapter.PointerKind.PENCIL)
	var pencil_press := _make_touch(0, true, Vector2(50, 50))
	CanvasInputAdapter.ingest_global_screen_touch(pencil_press)
	check_true(CanvasInputAdapter.is_pencil_active(), "Pencil 落笔后全局激活标记开启")

	var pencil_release_consumed_by_ui := _make_touch(0, false, Vector2(50, 50))
	CanvasInputAdapter.ingest_global_screen_touch(pencil_release_consumed_by_ui)
	check_true(
		not CanvasInputAdapter.is_pencil_active(),
		"即使 Pencil 抬起被上游 UI 吞掉，全局追踪仍清除 _shared_pencil_touch_id",
	)

	# 3) peek_touch_pointer_info 清理陈旧的 _shared_pencil_touch_id 时不得刷新收笔时间戳
	CanvasInputAdapter._shared_pencil_touch_id = 3
	CanvasInputAdapter._shared_last_pencil_msec = 100
	bridge.enqueue(3, CanvasInputAdapter.PointerKind.DIRECT)
	var peeked := CanvasInputAdapter.peek_touch_pointer_info(3)
	check_eq(
		int(peeked.get("kind", -1)),
		CanvasInputAdapter.PointerKind.DIRECT,
		"peek 返回最新触控类型 DIRECT",
	)
	check_eq(
		CanvasInputAdapter._shared_pencil_touch_id,
		-1,
		"peek 发现同一 touch_id 变为 DIRECT 后清除了陈旧的 Pencil 标记",
	)
	check_eq(
		CanvasInputAdapter._shared_last_pencil_msec,
		100,
		"peek 清理陈旧 Pencil 标记不得刷新 _shared_last_pencil_msec（防止虚假冷却期）",
	)

	# 4) 验证 TouchPointerTracker 节点安装后打上已摄入标记
	var tracker := TOUCH_POINTER_TRACKER_SCRIPT.new()
	tree.root.add_child(tracker)
	check_true(tracker.setup(true), "TouchPointerTracker.setup(true) 成功")
	await tree.process_frame
	bridge.enqueue(2, CanvasInputAdapter.PointerKind.DIRECT)
	var routed_ev := _make_touch(2, true, Vector2(20, 20))
	tracker._input(routed_ev)
	check_true(
		bool(routed_ev.get_meta(CanvasInputAdapter.POINTER_INGESTED_META, false)),
		"TouchPointerTracker._input 为触控打上已预摄入标记",
	)
	tracker.queue_free()
	await tree.process_frame
	_reset_shared_adapter_state(null)


func test_workspace_and_timeline_native_all_cleared_prevents_zombie_touches() -> void:
	var bridge := FifoPointerBridge.new()
	_reset_shared_adapter_state(bridge)

	var controller := WORKSPACE_CONTROLLER_SCRIPT.new()
	tree.root.add_child(controller)
	await tree.process_frame

	# 先模拟手指 0 与手指 1 按下并记录
	var press0 := _make_touch(0, true, Vector2(30, 30))
	CanvasInputAdapter.ingest_global_screen_touch(press0)
	controller._track_touch_and_cancel_unsafe_timeline(press0)
	var press1 := _make_touch(1, true, Vector2(60, 30))
	CanvasInputAdapter.ingest_global_screen_touch(press1)
	controller._track_touch_and_cancel_unsafe_timeline(press1)
	controller._timeline_touch_blocked = true
	check_eq(controller._active_touch_indices.size(), 2, "双指按下后记录 2 个活跃触点")

	# 原生 touchesCancelled 上报 all_touches_cleared=true，但仅派发 index 0 且 position != (-1, -1)
	bridge.canceled_ids[0] = true
	bridge.all_cleared = true
	var native_cancel_ev := _make_touch(0, false, Vector2(30, 30), true)
	CanvasInputAdapter.ingest_global_screen_touch(native_cancel_ev)
	controller._track_touch_and_cancel_unsafe_timeline(native_cancel_ev)

	check_true(
		bool(native_cancel_ev.get_meta(CanvasInputAdapter.NATIVE_ALL_CLEARED_META, false)),
		"全局预摄入为原生全清事件注入 NATIVE_ALL_CLEARED_META",
	)
	check_eq(
		controller._active_touch_indices.size(),
		0,
		"WorkspaceInteractionController 收到 NATIVE_ALL_CLEARED_META 后清空所有残留触点",
	)
	check_true(
		not controller._timeline_touch_blocked,
		"清空残留触点后 _timeline_touch_blocked 解除锁定",
	)

	controller.queue_free()
	await tree.process_frame

	# 验证 TimelineTouchSelectionManager 与 TouchUIBehavior 的活跃触控/悬停保护逻辑
	var touch_ui_behavior := load("res://src/InputAdapter/TouchUIBehavior.gd")
	var now_ms := Time.get_ticks_msec()
	check_true(
		not touch_ui_behavior.should_restore_pointer_mode(0, true, now_ms, now_ms),
		"活跃触控手势期间收到 device=0 鼠标事件不得恢复指针 UI 模式",
	)
	check_true(
		not touch_ui_behavior.should_restore_pointer_mode(0, false, now_ms + 100, now_ms),
		"触控防抖冷却期内收到非触控合成鼠标事件不得重置 UI 模式",
	)
	check_true(
		touch_ui_behavior.should_restore_pointer_mode(0, false, now_ms + 600, now_ms),
		"无活跃手势且超出冷却期后，真实外接鼠标事件正常恢复指针 UI 模式",
	)

	var manager := TIMELINE_TOUCH_SELECTION_SCRIPT.new()
	var dummy_btn := Button.new()
	manager._suppressed_controls.append(dummy_btn)
	manager._touch_candidates[0] = {"key": "c:0:0", "reordering": true}
	manager._active_reorder_touch = 0
	manager._restore_pointer_timeline_ui()
	check_eq(
		manager._active_reorder_touch,
		0,
		"存在活跃重排/触控候选时，_restore_pointer_timeline_ui 不中断 _active_reorder_touch",
	)
	check_eq(
		manager._suppressed_controls.size(),
		1,
		"存在活跃重排/触控候选时，_restore_pointer_timeline_ui 不清理受抑制控件",
	)
	manager._touch_candidates.clear()
	manager._active_reorder_touch = -1
	manager._restore_pointer_timeline_ui()
	check_eq(
		manager._suppressed_controls.size(),
		0,
		"无活跃手势时，_restore_pointer_timeline_ui 正常恢复指针控件抑制状态",
	)
	dummy_btn.free()
	manager.free()
	_reset_shared_adapter_state(null)


func test_frame_scroll_container_deadzone_and_time_since_motion() -> void:
	var scroll := FRAME_SCROLL_CONTAINER_SCRIPT.new()
	scroll.custom_minimum_size = Vector2(200, 100)
	scroll.size = Vector2(200, 100)
	var content := Control.new()
	content.custom_minimum_size = Vector2(800, 100)
	scroll.add_child(content)
	tree.root.add_child(scroll)
	await tree.process_frame

	check_true(
		scroll.deadzone >= 6.0,
		"FrameScrollContainer 配置了至少 6px 的防抖 deadzone（实际 %s）" % scroll.deadzone,
	)

	if DisplayServer.is_touchscreen_available():
		# 模拟按下后明显偏向垂直方向的拖拽 -> 主动放弃水平拖拽控制权，让外层纵向列表/时间轴响应
		var press := InputEventMouseButton.new()
		press.button_index = MOUSE_BUTTON_LEFT
		press.pressed = true
		press.position = Vector2(50, 50)
		scroll._gui_input(press)
		check_true(scroll.drag_touching, "左键按下开启时间轴横向拖拽跟踪")

		var vertical_drag := InputEventMouseMotion.new()
		vertical_drag.relative = Vector2(1.0, 20.0)
		scroll._gui_input(vertical_drag)
		check_true(
			not scroll.drag_touching,
			"明显垂直拖拽意图在死区内触发 _cancel_drag()，不吞掉纵向手势",
		)
	else:
		# 桌面无触摸屏环境下，直接验证状态清理与垂直偏移保护字段存在
		scroll.drag_touching = true
		scroll.drag_accum_y = 20.0
		scroll._cancel_drag()
		check_true(not scroll.drag_touching, "_cancel_drag 正确重置 drag_touching")
		check_almost_eq(scroll.drag_accum_y, 0.0, 0.001, "_cancel_drag 正确归零 drag_accum_y")

	# 验证源码包含 time_since_motion 累计与释放兜底自愈
	var src := FileAccess.get_file_as_string("res://src/UI/Timeline/FrameScrollContainer.gd")
	check_has(
		src, "time_since_motion += frame_delta", "FrameScrollContainer 在内部处理中累计 time_since_motion"
	)
	check_has(
		src,
		"absf(drag_accum_y) > deadzone and absf(drag_accum_y) > absf(drag_accum) * 1.25",
		"FrameScrollContainer 具备死区内的垂直拖拽让渡分支",
	)
	check_has(
		src,
		"if not Input.is_mouse_button_pressed(MOUSE_BUTTON_LEFT):",
		"FrameScrollContainer 具备丢失释放事件的按键兜底自愈",
	)

	scroll.queue_free()
	await tree.process_frame


func test_two_finger_undo_sensitivity_immediate_tool_and_cross_region_guard() -> void:
	_reset_shared_adapter_state(null)

	var prev_project: Variant = Global.current_project
	var prev_canvas: Variant = Global.canvas
	var prev_viewport: Variant = Global.main_viewport
	var prev_can_draw := Global.can_draw
	var prev_slots := Tools._slots.duplicate()
	var prev_active_button := Tools.active_button

	var spy_project := _create_undo_spy_project(Vector2i(320, 320))
	spy_project.undo_redo.create_action("Draw")
	spy_project.undo_redo.commit_action()
	var viewport_host := SubViewportContainer.new()
	viewport_host.size = Vector2(400, 400)
	tree.root.add_child(viewport_host)
	var fake_canvas := FakeAdapterCanvas.new()
	viewport_host.add_child(fake_canvas)
	await tree.process_frame

	Global.current_project = spy_project
	Global.main_viewport = viewport_host
	Global.canvas = fake_canvas
	Global.can_draw = true
	Tools.active_button = -1

	var test_slot := Tools.Slot.new("Left tool")
	test_slot.button = MOUSE_BUTTON_LEFT
	var eraser_dummy := DummyToolNode.new()
	eraser_dummy.name = "Eraser"
	test_slot.tool_node = eraser_dummy
	Tools._slots[MOUSE_BUTTON_LEFT] = test_slot

	var adapter := TestableCanvasInputAdapter.new()
	adapter._initialized = true
	adapter._finger_policy = CanvasInputAdapter.FingerPolicy.UNRESTRICTED
	adapter._two_finger_undo_redo_enabled = true
	adapter._finger_long_press_pick_enabled = false
	adapter._clock_override_ms = 1000

	# 1) 在即时工具(Eraser) + 关闭长按取色下，第 1 指落在 (200, 200) 并有 5px 轻微偏移，
	# 60ms 后第 2 指落在 (280, 200)；抬起前指腹按扁导致两指间距变化 12px（在 16px 阈值内）-> 触发撤回
	adapter.handle_event(fake_canvas, _make_touch(0, true, Vector2(200, 200)))
	adapter._clock_override_ms = 1040
	adapter.handle_event(fake_canvas, _make_drag(0, Vector2(205, 200)))
	adapter._clock_override_ms = 1060
	adapter.handle_event(fake_canvas, _make_touch(1, true, Vector2(280, 200)))
	adapter._clock_override_ms = 1120
	adapter.handle_event(fake_canvas, _make_drag(1, Vector2(292, 200)))
	adapter._clock_override_ms = 1160
	adapter.handle_event(fake_canvas, _make_touch(0, false, Vector2(205, 200)))
	adapter.handle_event(fake_canvas, _make_touch(1, false, Vector2(292, 200)))

	check_eq(
		spy_project.undos,
		1,
		"即时工具(Eraser)快速落双指且存在12px指腹微小偏移时，成功识别为双指撤回",
	)

	# 2) 跨区域保护：若第 0 指按在画布外，第 1 指落入画布后全局已有 >=2 个活跃触点，不应误触单指画笔绘制
	_reset_shared_adapter_state(null)
	adapter.reset(fake_canvas)
	var outside_touch := _make_touch(0, true, Vector2(10, 10))
	CanvasInputAdapter.ingest_global_screen_touch(outside_touch)
	var second_global_touch := _make_touch(1, true, Vector2(240, 240))
	CanvasInputAdapter.ingest_global_screen_touch(second_global_touch)
	fake_canvas.dispatched_events.clear()
	adapter.handle_event(fake_canvas, second_global_touch)
	check_eq(
		fake_canvas.dispatched_events.size(),
		0,
		"跨区域保护：全局已有 >=2 个活跃触点时，仅第2指落入画布不误触画笔画线",
	)

	# 恢复全局状态
	adapter.reset(fake_canvas)
	eraser_dummy.free()
	viewport_host.queue_free()
	Tools._slots = prev_slots
	Tools.active_button = prev_active_button
	Global.can_draw = prev_can_draw
	Global.main_viewport = prev_viewport
	Global.canvas = prev_canvas
	Global.current_project = prev_project
	_dispose_spy_project(spy_project)
	await tree.process_frame
	_reset_shared_adapter_state(null)


func test_gesture_hud_inherits_project_theme_and_uses_pixel_chrome() -> void:
	_reset_shared_adapter_state(null)
	var prev_control: Variant = Global.control
	var mock_control := Control.new()
	var custom_theme := Theme.new()
	custom_theme.default_font = ThemeDB.get_fallback_font()
	mock_control.theme = custom_theme
	Global.control = mock_control

	var fake_canvas := FakeAdapterCanvas.new()
	tree.root.add_child(fake_canvas)
	await tree.process_frame

	var adapter := TestableCanvasInputAdapter.new()
	adapter.show_gesture_hud(fake_canvas, "撤消: 绘制")

	check_true(
		is_instance_valid(adapter._gesture_hud_layer),
		"show_gesture_hud 创建了 CanvasLayer 容器",
	)
	check_true(
		(
			is_instance_valid(adapter._gesture_hud_panel)
			and is_instance_valid(adapter._gesture_hud_label)
		),
		"show_gesture_hud 创建了面板与标签",
	)
	check_eq(
		adapter._gesture_hud_panel.theme,
		custom_theme,
		"手势 HUD 面板正确继承 Global.control.theme，避免独立 CanvasLayer 缺字体显示方框乱码",
	)
	check_eq(
		adapter._gesture_hud_panel.texture_filter,
		CanvasItem.TEXTURE_FILTER_NEAREST,
		"手势 HUD 启用 TEXTURE_FILTER_NEAREST 像素清晰过滤",
	)
	var sb: StyleBox = adapter._gesture_hud_panel.get_theme_stylebox(&"panel")
	check_true(
		sb is StyleBoxTexture or sb is StyleBoxFlat,
		"手势 HUD 应用了项目级像素/主题 StyleBox",
	)
	if sb is StyleBoxFlat:
		var flat := sb as StyleBoxFlat
		check_eq(
			flat.corner_radius_top_left,
			0,
			"Legacy 回退样式也使用直角矩形而非胶囊圆角",
		)
		check_true(not flat.anti_aliasing, "Legacy 回退样式关闭抗锯齿以保持像素锐利")
	check_eq(adapter._gesture_hud_label.text, "撤消: 绘制", "手势 HUD 显示中文通知文本")

	adapter.reset(fake_canvas)
	if is_instance_valid(adapter._gesture_hud_layer):
		adapter._gesture_hud_layer.queue_free()
	fake_canvas.queue_free()
	mock_control.free()
	Global.control = prev_control
	await tree.process_frame


func test_color_picker_auto_return_default_and_revert_behavior() -> void:
	var prev_project: Variant = Global.current_project
	var prev_canvas: Variant = Global.canvas
	var prev_slots := Tools._slots.duplicate()
	var prev_panels := Tools._panels.duplicate()
	var prev_single_tool := Global.single_tool_mode
	var prev_history := Tools._last_assigned_tool_names.duplicate()

	var mock_project := _create_undo_spy_project(Vector2i(320, 320))
	Global.current_project = mock_project
	var fake_canvas := FakeAdapterCanvas.new()
	tree.root.add_child(fake_canvas)
	Global.canvas = fake_canvas
	Global.single_tool_mode = false

	# 1) 验证 ColorPicker.tscn 与脚本默认配置
	var left_slot := Tools.Slot.new("Left tool")
	left_slot.button = MOUSE_BUTTON_LEFT
	var left_panel := Control.new()
	tree.root.add_child(left_panel)
	Tools._slots[MOUSE_BUTTON_LEFT] = left_slot
	Tools._panels[MOUSE_BUTTON_LEFT] = left_panel

	var picker_node := COLOR_PICKER_SCENE.instantiate()
	picker_node.tool_slot = left_slot
	picker_node.name = "ColorPicker"
	tree.root.add_child(picker_node)
	await tree.process_frame

	var checkbox := picker_node.get_node_or_null(^"ColorPicker/AutoReturnCheckBox") as CheckBox
	check_true(checkbox != null, "ColorPicker.tscn 存在 AutoReturnCheckBox 开关")
	if checkbox != null:
		check_true(checkbox.button_pressed, "AutoReturnCheckBox 默认开启")
	var cfg: Dictionary = picker_node.call("get_config")
	check_true(
		bool(cfg.get("auto_return", false)), "ColorPicker.get_config() 默认 auto_return = true"
	)

	picker_node.call("set_config", {"color_slot": 0, "mode": 0, "auto_return": false})
	picker_node.call("update_config")
	if checkbox != null:
		check_true(not checkbox.button_pressed, "set_config(auto_return=false) 同步取消勾选状态")

	picker_node.queue_free()
	await tree.process_frame

	# 2) 验证 Tools.assign_tool 记录上一工具，以及桌面/Pencil draw_end 自动切回 Pencil
	Tools._last_assigned_tool_names.clear()
	Tools.assign_tool("Pencil", MOUSE_BUTTON_LEFT)
	await tree.process_frame
	Tools.assign_tool("ColorPicker", MOUSE_BUTTON_LEFT)
	await tree.process_frame
	check_eq(
		Tools.get_previous_tool_name(MOUSE_BUTTON_LEFT),
		"Pencil",
		"切换到 ColorPicker 后，Tools 正确记录上一工具为 Pencil",
	)

	var left_picker: Node = Tools._slots[MOUSE_BUTTON_LEFT].tool_node
	check_true(
		is_instance_valid(left_picker) and left_picker.name == "ColorPicker",
		"左键当前工具已切换为 ColorPicker",
	)
	if is_instance_valid(left_picker):
		left_picker.call("set_config", {"color_slot": 0, "mode": 0, "auto_return": true})
		left_picker.call("update_config")
		left_picker.set("_picked_in_stroke", true)
		left_picker.call("draw_end", Vector2i.ZERO)
		await tree.process_frame
		await tree.process_frame
		check_eq(
			Tools._slots[MOUSE_BUTTON_LEFT].tool_node.name,
			"Pencil",
			"桌面/Pencil 取色 draw_end 后自动切回上一工具 Pencil",
		)

	# 3) 测试 iOS 手指 direct_color_pick 结束路径：开关开启时自动切回 Pencil，one_shot 或关闭开关时不误切
	Tools.assign_tool("Pencil", MOUSE_BUTTON_LEFT)
	await tree.process_frame
	Tools.assign_tool("ColorPicker", MOUSE_BUTTON_LEFT)
	await tree.process_frame
	left_picker = Tools._slots[MOUSE_BUTTON_LEFT].tool_node
	if is_instance_valid(left_picker):
		left_picker.call("set_config", {"color_slot": 0, "mode": 0, "auto_return": true})
		left_picker.call("update_config")
		var saved_proj_for_ios: Variant = Global.current_project
		Global.current_project = null
		var adapter := TestableCanvasInputAdapter.new()
		adapter._touches[0] = {
			"kind": CanvasInputAdapter.PointerKind.DIRECT,
			"position": Vector2(10, 10),
			"previous_position": Vector2(10, 10),
			"suppressed": false,
			"content_pending": false,
			"content_started": false,
			"long_press_pick": false,
			"direct_color_pick": false,
			"color_pick_mode": 0,
			"one_shot_color_pick": false,
			"content_origin": Vector2(10, 10),
			"touch_started_ms": 1000,
			"generation": 1,
		}
		adapter._start_direct_color_pick(fake_canvas, 0, Vector2(10, 10), 0, false)
		adapter._end_content(fake_canvas, 0, Vector2(10, 10))
		Global.current_project = saved_proj_for_ios
		await tree.process_frame
		await tree.process_frame
		check_eq(
			Tools._slots[MOUSE_BUTTON_LEFT].tool_node.name,
			"Pencil",
			"iOS 手指直接取色抬起后，开启开关时自动切回上一工具 Pencil",
		)

		# 4) 关闭 auto_return 后，取色完成保留在 ColorPicker
		Tools.assign_tool("Pencil", MOUSE_BUTTON_LEFT)
		await tree.process_frame
		Tools.assign_tool("ColorPicker", MOUSE_BUTTON_LEFT)
		await tree.process_frame
		var picker_stay: Node = Tools._slots[MOUSE_BUTTON_LEFT].tool_node
		picker_stay.call("set_config", {"color_slot": 0, "mode": 0, "auto_return": false})
		picker_stay.call("update_config")
		picker_stay.set("_picked_in_stroke", true)
		picker_stay.call("draw_end", Vector2i.ZERO)
		await tree.process_frame
		await tree.process_frame
		check_eq(
			Tools._slots[MOUSE_BUTTON_LEFT].tool_node.name,
			"ColorPicker",
			"关闭取色后自动返回开关时，取色完成后保持留在 ColorPicker",
		)

	# 清理测试创建的工具节点与面板，完整还原全局状态
	if is_instance_valid(left_slot.tool_node) and left_slot.tool_node.get_parent() == left_panel:
		left_panel.remove_child(left_slot.tool_node)
		left_slot.tool_node.queue_free()
	await tree.process_frame
	left_panel.queue_free()
	fake_canvas.queue_free()
	Tools._slots = prev_slots
	Tools._panels = prev_panels
	Tools._last_assigned_tool_names = prev_history
	Global.single_tool_mode = prev_single_tool
	Global.canvas = prev_canvas
	Global.current_project = prev_project
	_dispose_spy_project(mock_project)
	await tree.process_frame
