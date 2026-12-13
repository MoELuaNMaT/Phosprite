class_name CanvasInputAdapter
extends RefCounted

## iPad-first input arbitration for the canvas.
##
## Physical input is normalized here before it reaches the legacy left/right tool slots.
## Individual tools must not need to know whether an event came from Pencil, finger or mouse.

enum PointerKind { UNKNOWN, PENCIL, DIRECT, INDIRECT }
enum FingerPolicy { UNRESTRICTED, FINGER_NAVIGATION_ONLY, PENCIL_PRIORITY }

const COLOR_SAMPLING := preload("res://src/Tools/UtilityTools/ColorSampling.gd")
const LONG_PRESS_COLOR_INDICATOR := preload("res://src/UI/Canvas/LongPressColorIndicator.gd")
const TOUCH_TRANSFORM_HANDLE_ROUTER := preload(
	"res://src/InputAdapter/TouchTransformHandleRouter.gd"
)
const STAGE4_CHROME := preload("res://src/UI/DesignSystem/PhospriteStage4Chrome.gd")
const POINTER_IDENTITY_SINGLETON := &"PhospritePointerIdentity"
const CANVAS_TOUCH_BLOCKER_GROUP := &"CanvasTouchBlockers"
const POINTER_INGESTED_META := &"_phosprite_pointer_ingested"
const NATIVE_CANCELED_META := &"_phosprite_native_canceled"
const NATIVE_ALL_CLEARED_META := &"_phosprite_native_all_cleared"
const PREFERENCE_SECTION := "preferences"
const FINGER_POLICY_KEY := "finger_policy"
const TWO_FINGER_UNDO_REDO_KEY := "ios_two_finger_undo_redo_enabled"
const FINGER_LONG_PRESS_PICK_KEY := "ios_finger_long_press_color_pick_enabled"
const DEFAULT_FINGER_POLICY := FingerPolicy.PENCIL_PRIORITY
const GESTURE_HUD_CANVAS_LAYER := 98
const GESTURE_HUD_DURATION_SECONDS := 1.1
const TWO_FINGER_EPSILON := 0.01
const FINGER_LONG_PRESS_ANIMATION_DELAY_SECONDS := 0.2
const FINGER_LONG_PRESS_SECONDS := 0.5
const FINGER_LONG_PRESS_SLOP_PX := 12.0
const FINGER_LONG_PRESS_CANCEL_SECONDS := 0.2
const LONG_PRESS_INDICATOR_CANVAS_LAYER := 100
const TWO_FINGER_TAP_MAX_MS := 450
const TWO_FINGER_TAP_SLOP_PX := 24.0
const THREE_FINGER_TAP_MAX_MS := 450
const THREE_FINGER_TAP_SLOP_PX := 24.0
const NAVIGATION_TAP_BREAKOUT_PX := 8.0
const NAVIGATION_PINCH_TAP_BREAKOUT_PX := 16.0
const TWO_FINGER_CHORD_JOIN_GRACE_MS := 140
const TWO_FINGER_CHORD_PRE_DRAG_SLOP_PX := 10.0
const PENCIL_COOLDOWN_MSEC := 500
const IMMEDIATE_FINGER_TOOLS: Array[StringName] = [
	&"ColorPicker",
	&"Pan",
	&"Zoom",
	&"Move",
	&"Crop",
	&"CropTool",
	&"Eraser",
	&"RectSelect",
	&"EllipseSelect",
	&"PolygonSelect",
	&"Lasso",
	&"MagicWand",
	&"ColorSelect",
	&"PaintSelect",
	&"3DShapeEdit",
]

# P1-C2 uses small acquisition-only dead zones. Once a degree of freedom activates,
# navigation is direct from the fixed pair baseline: no inertia, no smoothing tween
# and no incremental accumulation from the previous drag event.
const NAVIGATION_PAN_DEAD_ZONE_PX := 0.75
const NAVIGATION_PINCH_DEAD_ZONE_FRACTION := 0.005

static var _touch_color_sampler_requested := false
static var _shared_pencil_touch_id := -1
static var _shared_last_pencil_msec := -1
static var _shared_touch_meta: Dictionary = {}
static var _shared_active_touches: Dictionary = {}
static var _shared_pointer_identity_bridge_override: Object

var _touches: Dictionary = {}
var _content_touch_id := -1
var _pencil_touch_id := -1
var _touch_generation := 0
var _navigation_ids := PackedInt32Array()
var _navigation_baseline_centroid := Vector2.ZERO
var _navigation_baseline_distance := 0.0
var _navigation_baseline_zoom := Vector2.ONE
var _navigation_baseline_offset := Vector2.ZERO
var _navigation_baseline_camera_angle := 0.0
var _navigation_anchor_canvas := Vector2.ZERO
var _navigation_camera_baseline_valid := false
var _navigation_pan_active := false
var _navigation_pinch_active := false
var _navigation_soft_tap_breakout := false
var _two_finger_tap_ids := PackedInt32Array()
var _two_finger_tap_released_ids := PackedInt32Array()
var _two_finger_tap_started_ms := 0
var _two_finger_tap_valid := false
var _three_finger_tap_ids := PackedInt32Array()
var _three_finger_tap_released_ids := PackedInt32Array()
var _three_finger_tap_started_ms := 0
var _three_finger_tap_valid := false
var _chord_max_direct_touches := 0
var _chord_navigation_moved := false
var _chord_had_active_content := false
var _clock_override_ms := -1
# Kept as pair-begin snapshots for P1-C1 compatibility/debugging. C2 never accumulates from them.
var _last_navigation_centroid := Vector2.ZERO
var _last_navigation_distance := 0.0
var _finger_policy := DEFAULT_FINGER_POLICY
var _two_finger_undo_redo_enabled := true
var _finger_long_press_pick_enabled := true
var _initialized := false
var _long_press_indicator_layer: CanvasLayer
var _long_press_indicator: Node2D
var _gesture_hud_layer: CanvasLayer
var _gesture_hud_panel: PanelContainer
var _gesture_hud_label: Label
var _gesture_hud_tween: Tween
var _gesture_hud_generation := 0
var _pointer_identity_bridge_override: Object


static func request_touch_color_sample() -> void:
	_touch_color_sampler_requested = true


static func is_pencil_active() -> bool:
	return _shared_pencil_touch_id != -1


static func is_in_pencil_cooldown(now_msec: int, cooldown_msec: int = PENCIL_COOLDOWN_MSEC) -> bool:
	if _shared_pencil_touch_id != -1:
		return true
	if _shared_last_pencil_msec < 0 or now_msec < _shared_last_pencil_msec:
		return false
	return now_msec - _shared_last_pencil_msec <= cooldown_msec


static func get_shared_active_touch_count() -> int:
	return _shared_active_touches.size()


static func _get_shared_pointer_identity_bridge() -> Object:
	if is_instance_valid(_shared_pointer_identity_bridge_override):
		return _shared_pointer_identity_bridge_override
	if Engine.has_singleton(POINTER_IDENTITY_SINGLETON):
		return Engine.get_singleton(POINTER_IDENTITY_SINGLETON)
	return null


static func _release_shared_pointer_meta_static(touch_id: int) -> void:
	_shared_touch_meta.erase(touch_id)
	if _shared_pencil_touch_id == touch_id:
		_shared_pencil_touch_id = -1
		_shared_last_pencil_msec = Time.get_ticks_msec()


## 由最前端 TouchPointerTracker 在每个 ScreenTouch 抵达任意业务节点之前调用一次，
## 统一消费原生 pointer identity 队列与取消标志并同步全局活跃触点表。
static func ingest_global_screen_touch(event: InputEventScreenTouch) -> void:
	if event == null or bool(event.get_meta(POINTER_INGESTED_META, false)):
		return
	event.set_meta(POINTER_INGESTED_META, true)
	var bridge := _get_shared_pointer_identity_bridge()
	var native_canceled := false
	var all_cleared := false
	if not event.pressed or event.canceled:
		if bridge != null and bridge.has_method(&"consume_canceled_touch"):
			native_canceled = bool(bridge.call(&"consume_canceled_touch", event.index))
		if (
			event.canceled
			or (not event.pressed and event.position == Vector2(-1, -1))
			or native_canceled
		):
			if bridge != null and bridge.has_method(&"consume_all_touches_cleared"):
				all_cleared = bool(bridge.call(&"consume_all_touches_cleared"))
		event.set_meta(NATIVE_CANCELED_META, native_canceled)
		event.set_meta(NATIVE_ALL_CLEARED_META, all_cleared)

	var is_canceled := (
		event.canceled
		or (not event.pressed and event.position == Vector2(-1, -1))
		or native_canceled
	)
	if is_canceled:
		if all_cleared or (not event.pressed and event.position == Vector2(-1, -1)):
			_shared_active_touches.clear()
			_shared_touch_meta.clear()
			if _shared_pencil_touch_id != -1:
				_shared_pencil_touch_id = -1
				_shared_last_pencil_msec = Time.get_ticks_msec()
		else:
			_shared_active_touches.erase(event.index)
			_release_shared_pointer_meta_static(event.index)
		return

	if event.pressed:
		var dict := {}
		if bridge != null and bridge.has_method(&"consume_begin_info"):
			var result: Variant = bridge.call(&"consume_begin_info", event.index)
			if result is Dictionary:
				dict = result as Dictionary
		if not dict.is_empty():
			_shared_touch_meta[event.index] = dict.duplicate()
			if int(dict.get("kind", PointerKind.UNKNOWN)) == PointerKind.PENCIL:
				_shared_pencil_touch_id = event.index
				_shared_last_pencil_msec = Time.get_ticks_msec()
			elif _shared_pencil_touch_id == event.index:
				_shared_pencil_touch_id = -1
		else:
			_shared_touch_meta.erase(event.index)
			if _shared_pencil_touch_id == event.index:
				_shared_pencil_touch_id = -1
		_shared_active_touches[event.index] = true
		return

	_shared_active_touches.erase(event.index)
	_release_shared_pointer_meta_static(event.index)


static func peek_touch_pointer_info(touch_id: int) -> Dictionary:
	var bridge := _get_shared_pointer_identity_bridge()
	if bridge != null and bridge.has_method(&"peek_begin_info"):
		var result: Variant = bridge.call(&"peek_begin_info", touch_id)
		if result is Dictionary and not (result as Dictionary).is_empty():
			var live_info := (result as Dictionary).duplicate()
			_shared_touch_meta[touch_id] = live_info.duplicate()
			if int(live_info.get("kind", PointerKind.UNKNOWN)) == PointerKind.PENCIL:
				_shared_pencil_touch_id = touch_id
				_shared_last_pencil_msec = Time.get_ticks_msec()
			elif _shared_pencil_touch_id == touch_id:
				# 仅清除陈旧的 Pencil 占用标记，严禁刷新收笔时间戳，避免把新手指误判在冷却期内。
				_shared_pencil_touch_id = -1
			return live_info
	if _shared_touch_meta.has(touch_id):
		return (_shared_touch_meta[touch_id] as Dictionary).duplicate()
	return {}


static func direct_content_allowed(policy: int, pencil_active: bool) -> bool:
	if pencil_active:
		return false
	match policy:
		FingerPolicy.UNRESTRICTED:
			return true
		FingerPolicy.FINGER_NAVIGATION_ONLY:
			return false
		FingerPolicy.PENCIL_PRIORITY:
			return true
	return false


## 即使在仅手指导航模式下，显式切换到 ColorPicker 吸管或发起单次吸色请求时仍允许单指吸色。
static func direct_color_pick_allowed(
	_policy: int, pencil_active: bool, primary_tool_name: StringName, one_shot_requested: bool
) -> bool:
	if pencil_active:
		return false
	return one_shot_requested or primary_tool_name == &"ColorPicker"


## PENCIL_PRIORITY 模式下，收笔冷却期内的单指触控视为手掌残留，拦截普通绘制避免误触编辑。
static func should_reject_palm_edit_in_pencil_cooldown(
	policy: int, in_cooldown: bool, hits_handle: bool, is_color_pick: bool
) -> bool:
	if policy != FingerPolicy.PENCIL_PRIORITY or not in_cooldown:
		return false
	return not hits_handle and not is_color_pick


static func direct_content_navigation_takeover_allowed(
	content_kind: int, pencil_active: bool, navigation_active: bool, direct_touch_count: int
) -> bool:
	return (
		content_kind == PointerKind.DIRECT
		and not pencil_active
		and not navigation_active
		and direct_touch_count >= 2
	)


static func should_defer_finger_content_for_long_press(primary_tool_name: StringName) -> bool:
	# Non-coloring interaction tools (Color Picker, Pan/Zoom/Move/Crop, Eraser and Selection tools)
	# begin immediately; painting, fill, gradient, shape and text tools defer for long-press pick.
	return primary_tool_name not in IMMEDIATE_FINGER_TOOLS


static func long_press_motion_exceeds_slop(origin: Vector2, current: Vector2) -> bool:
	return origin.distance_to(current) >= FINGER_LONG_PRESS_SLOP_PX


static func two_finger_tap_motion_within_slop(origin: Vector2, current: Vector2) -> bool:
	return origin.distance_to(current) <= TWO_FINGER_TAP_SLOP_PX


static func two_finger_tap_within_duration(started_ms: int, ended_ms: int) -> bool:
	return ended_ms >= started_ms and ended_ms - started_ms <= TWO_FINGER_TAP_MAX_MS


static func three_finger_tap_motion_within_slop(origin: Vector2, current: Vector2) -> bool:
	return origin.distance_to(current) <= THREE_FINGER_TAP_SLOP_PX


static func three_finger_tap_within_duration(started_ms: int, ended_ms: int) -> bool:
	return ended_ms >= started_ms and ended_ms - started_ms <= THREE_FINGER_TAP_MAX_MS


static func navigation_tap_breakout_exceeded(
	baseline_centroid: Vector2,
	current_centroid: Vector2,
	baseline_distance: float,
	current_distance: float
) -> bool:
	return (
		baseline_centroid.distance_to(current_centroid) >= NAVIGATION_TAP_BREAKOUT_PX
		or absf(current_distance - baseline_distance) >= NAVIGATION_PINCH_TAP_BREAKOUT_PX
	)


static func navigation_pair_geometry(
	first_position: Vector2, second_position: Vector2
) -> Dictionary:
	var delta := second_position - first_position
	return {
		"centroid": (first_position + second_position) * 0.5,
		"distance": delta.length(),
		"angle": delta.angle(),
	}


static func navigation_scale_ratio(baseline_distance: float, current_distance: float) -> float:
	if baseline_distance <= TWO_FINGER_EPSILON or current_distance <= TWO_FINGER_EPSILON:
		return 1.0
	return current_distance / baseline_distance


static func navigation_pan_exceeds_dead_zone(
	baseline_centroid: Vector2, current_centroid: Vector2
) -> bool:
	return baseline_centroid.distance_to(current_centroid) >= NAVIGATION_PAN_DEAD_ZONE_PX


static func navigation_pinch_exceeds_dead_zone(
	baseline_distance: float, current_distance: float
) -> bool:
	var ratio := navigation_scale_ratio(baseline_distance, current_distance)
	var upper_ratio := 1.0 + NAVIGATION_PINCH_DEAD_ZONE_FRACTION
	return ratio >= upper_ratio or ratio <= 1.0 / upper_ratio


static func navigation_zoom_from_ratio(
	baseline_zoom: Vector2,
	scale_ratio: float,
	integer_zoom: bool,
	zoom_out_max: Vector2,
	zoom_in_max: Vector2
) -> Vector2:
	var target_scalar := baseline_zoom.x * maxf(scale_ratio, TWO_FINGER_EPSILON)
	if integer_zoom:
		target_scalar = maxf(1.0, roundf(target_scalar))
	target_scalar = clampf(target_scalar, zoom_out_max.x, zoom_in_max.x)
	return Vector2.ONE * target_scalar


static func screen_to_canvas_point(
	viewport_position: Vector2,
	viewport_size: Vector2,
	zoom: Vector2,
	offset: Vector2,
	camera_angle: float
) -> Vector2:
	return offset + ((viewport_position - viewport_size * 0.5) / zoom).rotated(camera_angle)


static func navigation_offset_for_anchor(
	anchor_canvas: Vector2,
	centroid: Vector2,
	viewport_size: Vector2,
	target_zoom: Vector2,
	camera_angle: float
) -> Vector2:
	return anchor_canvas - ((centroid - viewport_size * 0.5) / target_zoom).rotated(camera_angle)


static func viewport_position_inside_size(
	viewport_position: Vector2, viewport_size: Vector2
) -> bool:
	return Rect2(Vector2.ZERO, viewport_size).has_point(viewport_position)


static func screen_position_inside_rect(screen_position: Vector2, viewport_rect: Rect2) -> bool:
	return viewport_rect.has_point(screen_position)


func initialize() -> void:
	if _initialized:
		return
	_initialized = true
	_finger_policy = int(
		Global.config_cache.get_value(PREFERENCE_SECTION, FINGER_POLICY_KEY, DEFAULT_FINGER_POLICY)
	)
	if _finger_policy < FingerPolicy.UNRESTRICTED or _finger_policy > FingerPolicy.PENCIL_PRIORITY:
		_finger_policy = DEFAULT_FINGER_POLICY
	_two_finger_undo_redo_enabled = bool(
		Global.config_cache.get_value(PREFERENCE_SECTION, TWO_FINGER_UNDO_REDO_KEY, true)
	)
	_finger_long_press_pick_enabled = bool(
		Global.config_cache.get_value(PREFERENCE_SECTION, FINGER_LONG_PRESS_PICK_KEY, true)
	)


func is_two_finger_undo_redo_enabled() -> bool:
	return _two_finger_undo_redo_enabled


func set_two_finger_undo_redo_enabled(enabled: bool, persist := true) -> void:
	_two_finger_undo_redo_enabled = enabled
	if not enabled:
		_clear_two_finger_tap_candidate()
		_clear_three_finger_tap_candidate()
	if persist and Global.config_cache != null:
		Global.config_cache.set_value(PREFERENCE_SECTION, TWO_FINGER_UNDO_REDO_KEY, enabled)
		Global.config_cache.save(Global.CONFIG_PATH)


func is_finger_long_press_pick_enabled() -> bool:
	return _finger_long_press_pick_enabled


func set_finger_long_press_pick_enabled(enabled: bool, persist := true) -> void:
	_finger_long_press_pick_enabled = enabled
	if persist and Global.config_cache != null:
		Global.config_cache.set_value(PREFERENCE_SECTION, FINGER_LONG_PRESS_PICK_KEY, enabled)
		Global.config_cache.save(Global.CONFIG_PATH)


func is_enabled() -> bool:
	return OS.get_name() == "iOS"


func handle_event(canvas: Node2D, event: InputEvent) -> bool:
	if not is_enabled():
		return false
	if not _initialized:
		initialize()

	if event is InputEventScreenTouch:
		_handle_touch(canvas, event as InputEventScreenTouch)
		return true
	if event is InputEventScreenDrag:
		_handle_drag(canvas, event as InputEventScreenDrag)
		return true
	if event is InputEventGesture:
		# iPad navigation is derived from raw ScreenTouch/ScreenDrag. Do not let an
		# additional gesture event cancel an active tool, double-navigate or move the cursor.
		return true
	if event is InputEventMouseButton or event is InputEventMouseMotion:
		# Godot marks touch-generated mouse events with DEVICE_ID_EMULATION (-1).
		# Filter them only on the Canvas path; GUI Controls keep the global setting.
		return _is_emulated_touch_mouse(event)
	return false


func install_preferences_ui(scene_root: Node) -> void:
	if not is_enabled() or not is_instance_valid(scene_root):
		return
	if not _initialized:
		initialize()
	var preferences_dialog := scene_root.find_child("PreferencesDialog", true, false)
	if not is_instance_valid(preferences_dialog):
		return
	var options := preferences_dialog.find_child("ToolOptions", true, false) as GridContainer
	if not is_instance_valid(options):
		return
	_install_finger_policy_preference(options)
	_install_gesture_toggle_preferences(options)
	reorder_ipad_touch_preferences_to_top(options)


func reset(canvas: Node2D) -> void:
	if _content_touch_id != -1:
		_cancel_active_tool()
		_refresh_canceled_canvas(canvas)
	_content_touch_id = -1
	_pencil_touch_id = -1
	if _shared_pencil_touch_id != -1:
		_shared_last_pencil_msec = _now_ms()
	_shared_pencil_touch_id = -1
	_shared_touch_meta.clear()
	_shared_active_touches.clear()
	_touch_color_sampler_requested = false
	_touches.clear()
	_reset_chord_state()
	_clear_navigation()
	_clear_two_finger_tap_candidate()
	_clear_three_finger_tap_candidate()
	_clear_pointer_identity_pending()
	_dismiss_long_press_indicator()
	if is_instance_valid(_gesture_hud_layer):
		_gesture_hud_layer.visible = false
	if is_instance_valid(canvas):
		canvas.set_adapter_tool_preview_active(false)
		canvas.queue_redraw()


func _now_ms() -> int:
	return _clock_override_ms if _clock_override_ms >= 0 else Time.get_ticks_msec()


func _reset_chord_state() -> void:
	_chord_max_direct_touches = 0
	_chord_navigation_moved = false
	_chord_had_active_content = false


func _install_finger_policy_preference(options: GridContainer) -> void:
	if options.has_node("FingerPolicyLabel"):
		return

	var label := Label.new()
	label.name = "FingerPolicyLabel"
	label.text = str(TranslationServer.translate("Finger input mode"))
	label.tooltip_text = str(
		TranslationServer.translate(
			"Controls whether direct touch can edit the canvas when using iPad."
		)
	)
	label.size_flags_horizontal = Control.SIZE_EXPAND_FILL

	# Preferences uses a three-column grid after it inserts restore buttons. This spacer keeps
	# the input preference aligned while persisting through the same config cache as other prefs.
	var spacer := Control.new()
	spacer.name = "FingerPolicySpacer"

	var option := OptionButton.new()
	option.name = "FingerPolicyOptionButton"
	option.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	option.mouse_default_cursor_shape = Control.CURSOR_POINTING_HAND
	option.tooltip_text = str(
		(
			TranslationServer
			. translate(
				(
					"Unrestricted allows direct touch editing. Navigation only reserves fingers for canvas "
					+ "navigation. Pencil priority allows finger editing while Pencil is idle. While Pencil "
					+ "owns the canvas, direct touches are ignored until they are released."
				)
			)
		)
	)
	option.add_item(str(TranslationServer.translate("Unrestricted")), FingerPolicy.UNRESTRICTED)
	option.add_item(
		str(TranslationServer.translate("Finger navigation only")),
		FingerPolicy.FINGER_NAVIGATION_ONLY
	)
	option.add_item(
		str(TranslationServer.translate("Pencil priority")), FingerPolicy.PENCIL_PRIORITY
	)
	option.select(option.get_item_index(_finger_policy))
	option.item_selected.connect(_on_finger_policy_selected.bind(option))

	options.add_child(label)
	options.add_child(spacer)
	options.add_child(option)


func _install_gesture_toggle_preferences(options: GridContainer) -> void:
	if not options.has_node("TwoFingerUndoRedoCheckBox"):
		var undo_label := Label.new()
		undo_label.name = "TwoFingerUndoRedoLabel"
		undo_label.text = TranslationServer.translate("双指撤销 / 三指重做")
		undo_label.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		var undo_spacer := Control.new()
		undo_spacer.name = "TwoFingerUndoRedoSpacer"
		var undo_check := CheckBox.new()
		undo_check.name = "TwoFingerUndoRedoCheckBox"
		undo_check.text = TranslationServer.translate("启用轻点手势")
		undo_check.focus_mode = Control.FOCUS_NONE
		undo_check.button_pressed = _two_finger_undo_redo_enabled
		undo_check.toggled.connect(
			func(pressed: bool) -> void: set_two_finger_undo_redo_enabled(pressed, true)
		)
		options.add_child(undo_label)
		options.add_child(undo_spacer)
		options.add_child(undo_check)

	if not options.has_node("FingerLongPressPickCheckBox"):
		var pick_label := Label.new()
		pick_label.name = "FingerLongPressPickLabel"
		pick_label.text = TranslationServer.translate("单指长按吸色")
		pick_label.tooltip_text = TranslationServer.translate("关闭后，手指使用画笔等工具按下即立即落点，不再等待长按吸色。")
		pick_label.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		var pick_spacer := Control.new()
		pick_spacer.name = "FingerLongPressPickSpacer"
		var pick_check := CheckBox.new()
		pick_check.name = "FingerLongPressPickCheckBox"
		pick_check.text = TranslationServer.translate("启用长按吸色")
		pick_check.focus_mode = Control.FOCUS_NONE
		pick_check.button_pressed = _finger_long_press_pick_enabled
		pick_check.toggled.connect(
			func(pressed: bool) -> void: set_finger_long_press_pick_enabled(pressed, true)
		)
		options.add_child(pick_label)
		options.add_child(pick_spacer)
		options.add_child(pick_check)


## 将 iPad 核心手势与指触开关置于 Tools & Input 顶部，避免被桌面残余项挤到最底。
func reorder_ipad_touch_preferences_to_top(options: GridContainer) -> void:
	if not is_instance_valid(options):
		return
	var ordered_names: Array[String] = [
		"FingerPolicyLabel",
		"FingerPolicySpacer",
		"FingerPolicyOptionButton",
		"TwoFingerUndoRedoLabel",
		"TwoFingerUndoRedoSpacer",
		"TwoFingerUndoRedoCheckBox",
		"FingerLongPressPickLabel",
		"FingerLongPressPickSpacer",
		"FingerLongPressPickCheckBox",
	]
	var target_index := 0
	for node_name in ordered_names:
		var child := options.get_node_or_null(NodePath(node_name))
		if is_instance_valid(child) and child.get_parent() == options:
			options.move_child(child, target_index)
			target_index += 1


func _screen_position_inside_main_viewport(viewport_position: Vector2) -> bool:
	if not is_instance_valid(Global.main_viewport):
		return false
	if not Global.main_viewport.is_visible_in_tree():
		return false
	# Canvas._input() runs inside the embedded SubViewport. Godot has already
	# transformed ScreenTouch/ScreenDrag positions into that viewport's local
	# coordinates, so comparing them against a root/global Control rect rejects
	# the top strip by exactly the editor toolbar offset.
	var root_position := Global.main_viewport.get_global_transform_with_canvas() * viewport_position
	var tree := Global.main_viewport.get_tree()
	if tree != null:
		for blocker_node in tree.get_nodes_in_group(CANVAS_TOUCH_BLOCKER_GROUP):
			var blocker := blocker_node as Control
			if (
				is_instance_valid(blocker)
				and blocker.is_visible_in_tree()
				and blocker.get_global_rect().has_point(root_position)
			):
				return false
	return viewport_position_inside_size(viewport_position, Global.main_viewport.size)


func _hits_active_transform_handle(canvas: Node2D, viewport_position: Vector2) -> bool:
	return TOUCH_TRANSFORM_HANDLE_ROUTER.hits_transform_handle(canvas, viewport_position)


func _has_active_transform_handle(canvas: Node2D) -> bool:
	if not is_instance_valid(canvas) or not is_instance_valid(canvas.selection):
		return false
	var handles = canvas.selection.transformation_handles
	return is_instance_valid(handles) and is_instance_valid(handles.active_handle)


func _viewport_position_inside_document(canvas: Node2D, viewport_position: Vector2) -> bool:
	if Global.current_project == null:
		return true
	var canvas_position := (
		canvas.get_global_transform_with_canvas().affine_inverse() * viewport_position
	)
	return Tools.is_position_inside_document(Vector2i(canvas_position.floor()))


func _viewport_position_can_start_primary_tool(canvas: Node2D, viewport_position: Vector2) -> bool:
	if _hits_active_transform_handle(canvas, viewport_position):
		return true
	var canvas_position := (
		canvas.get_global_transform_with_canvas().affine_inverse() * viewport_position
	)
	return Tools.can_start_tool_at(Vector2i(canvas_position.floor()), MOUSE_BUTTON_LEFT)


func _viewport_position_allows_active_tool_motion(
	canvas: Node2D, viewport_position: Vector2
) -> bool:
	var active_slot := Tools.active_button if Tools.active_button != -1 else MOUSE_BUTTON_LEFT
	if Tools.tool_allows_outside_document(active_slot):
		return true
	return _viewport_position_inside_document(canvas, viewport_position)


func _is_touch_canceled(event: InputEventScreenTouch) -> bool:
	if event.pressed and not event.canceled:
		return false
	var native_canceled := (
		bool(event.get_meta(NATIVE_CANCELED_META, false))
		if event.has_meta(NATIVE_CANCELED_META)
		else _consume_native_canceled_touch(event.index)
	)
	return (
		event.canceled
		or (not event.pressed and event.position == Vector2(-1, -1))
		or native_canceled
	)


func _release_shared_pointer_meta(touch_id: int) -> void:
	_shared_active_touches.erase(touch_id)
	_shared_touch_meta.erase(touch_id)
	if _shared_pencil_touch_id == touch_id:
		_shared_pencil_touch_id = -1
		_shared_last_pencil_msec = _now_ms()


func _handle_touch(canvas: Node2D, event: InputEventScreenTouch) -> void:
	if not event.pressed:
		# Always purge shared pointer metadata before checking _touches so UI contacts
		# that started outside the Main Canvas viewport never leak _shared_pencil_touch_id.
		_release_shared_pointer_meta(event.index)
	if _is_touch_canceled(event):
		_release_shared_pointer_meta(event.index)
		var all_cleared := (
			bool(event.get_meta(NATIVE_ALL_CLEARED_META, false))
			if event.has_meta(NATIVE_ALL_CLEARED_META)
			else _consume_native_all_touches_cleared()
		)
		_cancel_touch(canvas, event.index, all_cleared)
		return
	if event.pressed:
		_begin_touch(canvas, event)
	else:
		_end_touch(canvas, event)


func _begin_touch(canvas: Node2D, event: InputEventScreenTouch) -> void:
	# Canvas._input() receives raw iOS touches globally, including touches that start
	# over Workspace panels. Consume the native pointer identity first so its queue
	# stays aligned, but only acquire canvas ownership when the contact actually
	# begins inside the visible Main Canvas viewport.
	var info := (
		(_shared_touch_meta.get(event.index, {}) as Dictionary).duplicate()
		if bool(event.get_meta(POINTER_INGESTED_META, false))
		else _consume_pointer_info(event.index)
	)
	# Menu taps must not create a drawing gesture; GUI receives the same touch.
	if (
		is_instance_valid(canvas.selection)
		and canvas.selection.is_selection_menu_point(event.position)
	):
		return
	var crop_rect: Variant = canvas.get("crop_rect")
	if is_instance_valid(crop_rect) and crop_rect.is_crop_menu_point(event.position):
		return
	if Tools.is_active_tool_overlay_point(event.position):
		return
	if not _screen_position_inside_main_viewport(event.position):
		return
	if _touches.is_empty():
		_reset_chord_state()
	var kind := int(info.get("kind", PointerKind.UNKNOWN))
	if kind == PointerKind.UNKNOWN:
		# The production iOS build supplies formal UITouch.type identity. Keeping
		# UNKNOWN as direct touch makes editor/development builds usable without it.
		kind = PointerKind.DIRECT
	_touch_generation += 1
	var state := {
		"kind": kind,
		"position": event.position,
		"previous_position": event.position,
		"suppressed": false,
		"content_pending": false,
		"content_started": false,
		"long_press_pick": false,
		"direct_color_pick": false,
		"color_pick_mode": COLOR_SAMPLING.TOP_COLOR,
		"one_shot_color_pick": false,
		"content_origin": event.position,
		"touch_started_ms": _now_ms(),
		"generation": _touch_generation,
	}
	_touches[event.index] = state

	# A touch that does not acquire content ownership must not inherit a stale PC-style
	# hover preview from Godot's emulated mouse stream.
	if _content_touch_id == -1:
		canvas.set_adapter_tool_preview_active(false)

	if kind == PointerKind.PENCIL:
		_clear_two_finger_tap_candidate()
		_clear_three_finger_tap_candidate()
		if not _viewport_position_can_start_primary_tool(canvas, event.position):
			return
		_begin_pencil_ownership(canvas, event.index)
		_start_content(canvas, event.index, event.position)
		return
	if kind != PointerKind.DIRECT:
		return

	if _pencil_touch_id != -1:
		# Pencil has exclusive canvas ownership. A direct touch that begins during
		# that ownership stays suppressed until its own release; it is never revived mid-contact.
		state["suppressed"] = true
		_touches[event.index] = state
		return

	_chord_max_direct_touches = maxi(_chord_max_direct_touches, _eligible_direct_touch_ids().size())
	if _chord_max_direct_touches > 3:
		_clear_three_finger_tap_candidate()

	# Once a navigation pair owns the canvas, additional fingers stay unowned. They may
	# become a replacement member only after one of the active pair members is released.
	if _navigation_ids.size() == 2:
		_two_finger_tap_valid = false
		_try_begin_three_finger_tap_candidate()
		return

	if _content_touch_id != -1:
		# In Unrestricted/Pencil Priority the first direct touch may legitimately begin
		# editing. A second direct touch upgrades that interaction to navigation by
		# cancelling (not committing) the in-progress tool operation and pairing both touches.
		_try_promote_direct_content_to_navigation(canvas)
		return

	# When the first finger begins outside the document with a normal editing tool it
	# intentionally stays unowned. If a second finger arrives, preserve two-finger
	# navigation instead of letting that second contact unexpectedly start a stroke.
	if _eligible_direct_touch_ids().size() >= 2:
		_try_begin_navigation()
		if _eligible_direct_touch_ids().size() == 3:
			_two_finger_tap_valid = false
			_try_begin_three_finger_tap_candidate()
		return

	if direct_content_allowed(_finger_policy, false):
		var is_explicit_color_pick := (
			_touch_color_sampler_requested or _primary_tool_name() == &"ColorPicker"
		)
		var hits_handle := _hits_active_transform_handle(canvas, event.position)
		if (
			bool(event.get_meta(POINTER_INGESTED_META, false))
			and _shared_active_touches.size() >= 2
			and not hits_handle
			and not is_explicit_color_pick
		):
			# 已有另一根手指按在画布外 UI 区域时，新落指不启动单指绘制，防止跨区双指误落笔。
			_try_begin_navigation()
			return
		if should_reject_palm_edit_in_pencil_cooldown(
			_finger_policy, is_in_pencil_cooldown(_now_ms()), hits_handle, is_explicit_color_pick
		):
			_try_begin_navigation()
			return
		if not _viewport_position_can_start_primary_tool(canvas, event.position):
			_try_begin_navigation()
			return
		if hits_handle:
			_start_content(canvas, event.index, event.position)
		elif _touch_color_sampler_requested:
			_start_direct_color_pick(
				canvas, event.index, event.position, COLOR_SAMPLING.TOP_COLOR, true
			)
		elif _primary_tool_name() == &"ColorPicker":
			_start_direct_color_pick(
				canvas, event.index, event.position, _primary_color_picker_mode(), false
			)
		elif (
			_finger_long_press_pick_enabled
			and should_defer_finger_content_for_long_press(_primary_tool_name())
		):
			_start_pending_content(canvas, event.index, event.position)
		else:
			_start_content(canvas, event.index, event.position)
	else:
		if (
			direct_color_pick_allowed(
				_finger_policy, false, _primary_tool_name(), _touch_color_sampler_requested
			)
			and _viewport_position_can_start_primary_tool(canvas, event.position)
		):
			if _touch_color_sampler_requested:
				_start_direct_color_pick(
					canvas, event.index, event.position, COLOR_SAMPLING.TOP_COLOR, true
				)
			else:
				_start_direct_color_pick(
					canvas, event.index, event.position, _primary_color_picker_mode(), false
				)
			return
		_try_begin_navigation()


func _release_shared_touch_tracking(touch_id: int) -> void:
	_release_shared_pointer_meta(touch_id)
	if _pencil_touch_id == touch_id:
		_pencil_touch_id = -1


func _refresh_canceled_canvas(canvas: Node2D) -> void:
	if is_instance_valid(Global.canvas):
		if Global.current_project != null:
			Global.canvas.update_selected_cels_textures()
		Global.canvas.queue_redraw()
	if is_instance_valid(canvas) and canvas != Global.canvas:
		if Global.current_project != null and canvas.has_method(&"update_selected_cels_textures"):
			canvas.call(&"update_selected_cels_textures")
		canvas.queue_redraw()


func _cancel_single_touch(canvas: Node2D, touch_id: int) -> void:
	if touch_id in _two_finger_tap_ids:
		_clear_two_finger_tap_candidate()
	if touch_id in _three_finger_tap_ids:
		_clear_three_finger_tap_candidate()
	var state: Dictionary = _touches.get(touch_id, {})
	if _content_touch_id == touch_id:
		if bool(state.get("content_pending", false)):
			# Silently discard pending palm/finger touch without synthesizing a tap stroke.
			_cancel_long_press_indicator()
			_dismiss_long_press_indicator()
		elif bool(state.get("direct_color_pick", false)):
			if bool(state.get("one_shot_color_pick", false)):
				_touch_color_sampler_requested = false
		elif bool(state.get("long_press_pick", false)):
			_dismiss_long_press_indicator()
		else:
			_cancel_active_tool(canvas)
			_dismiss_long_press_indicator()
			_refresh_canceled_canvas(canvas)
		Tools.pen_inverted = false
		_content_touch_id = -1
		if is_instance_valid(canvas):
			canvas.set_adapter_tool_preview_active(false)

	_release_shared_touch_tracking(touch_id)
	_touches.erase(touch_id)
	if _touches.is_empty():
		_reset_chord_state()
	if touch_id in _navigation_ids:
		_rebase_navigation()


func _cancel_touch(canvas: Node2D, touch_id: int, clear_all_touches: bool) -> void:
	_cancel_single_touch(canvas, touch_id)
	if not clear_all_touches:
		return
	var remaining_ids := _touches.keys()
	for remaining_id_variant in remaining_ids:
		_cancel_single_touch(canvas, int(remaining_id_variant))
	_touches.clear()
	_reset_chord_state()
	_shared_touch_meta.clear()
	_shared_active_touches.clear()
	if _pencil_touch_id != -1:
		_pencil_touch_id = -1
	if _shared_pencil_touch_id != -1:
		_shared_pencil_touch_id = -1
		_shared_last_pencil_msec = _now_ms()
	_clear_navigation()
	_clear_two_finger_tap_candidate()
	_clear_three_finger_tap_candidate()
	_clear_pointer_identity_pending()


func _end_touch(canvas: Node2D, event: InputEventScreenTouch) -> void:
	var state: Dictionary = _touches.get(event.index, {})
	if state.is_empty():
		_release_shared_touch_tracking(event.index)
		return

	_finish_two_finger_tap_release(event.index, event.position, canvas)
	_finish_three_finger_tap_release(event.index, event.position, canvas)
	if _content_touch_id == event.index:
		_end_content(canvas, event.index, event.position)
	_release_shared_touch_tracking(event.index)

	_touches.erase(event.index)
	if event.index in _navigation_ids:
		_rebase_navigation()
	if _touches.is_empty():
		_reset_chord_state()


func _handle_drag(canvas: Node2D, event: InputEventScreenDrag) -> void:
	if not _touches.has(event.index):
		# A drag without a captured begin should not acquire editing ownership.
		return
	var state: Dictionary = _touches[event.index]
	state["previous_position"] = state["position"]
	state["position"] = event.position
	_touches[event.index] = state

	# Pointer identity is decided only at touch begin by the native UITouch.type bridge.
	# Pressure and tilt are payload for a verified Pencil stroke, never identity heuristics.
	if bool(state["suppressed"]):
		return
	if _three_finger_tap_valid and event.index in _three_finger_tap_ids:
		var trio_origin := Vector2(state.get("content_origin", event.position))
		if not three_finger_tap_motion_within_slop(trio_origin, event.position):
			_three_finger_tap_valid = false
	if _content_touch_id == event.index:
		if bool(state.get("direct_color_pick", false)):
			_sample_active_color(canvas, event.position, int(state["color_pick_mode"]))
			return
		if bool(state.get("long_press_pick", false)):
			_sample_active_color(canvas, event.position, COLOR_SAMPLING.TOP_COLOR)
			_update_long_press_indicator_active(event.position)
			return
		if bool(state.get("content_pending", false)):
			var origin := Vector2(state["content_origin"])
			if long_press_motion_exceeds_slop(origin, event.position):
				state["content_pending"] = false
				_touches[event.index] = state
				_cancel_long_press_indicator()
				_start_content(canvas, event.index, origin)
				_process_active_touch_drag(canvas, event, int(state["kind"]))
			else:
				_update_long_press_indicator_pending(canvas, event.position)
			return
		_process_active_touch_drag(canvas, event, int(state["kind"]))
		return
	if _pencil_touch_id != -1:
		return

	if _navigation_ids.size() < 2:
		_try_begin_navigation()
	if event.index in _navigation_ids:
		_update_navigation()


func _begin_pencil_ownership(canvas: Node2D, touch_id: int) -> void:
	_pencil_touch_id = touch_id
	_shared_pencil_touch_id = touch_id
	_shared_last_pencil_msec = _now_ms()
	_clear_two_finger_tap_candidate()
	_clear_three_finger_tap_candidate()

	# A finger content stroke is never retroactively converted to navigation. Pencil
	# explicitly preempts it; cancel through the existing Tool boundary, then owns content.
	if _content_touch_id != -1 and _content_touch_id != touch_id:
		_cancel_active_tool(canvas)
		_cancel_long_press_indicator()
		_dismiss_long_press_indicator()
		_content_touch_id = -1

	# Pencil takes exclusive canvas ownership. Existing direct touches are suppressed
	# until each one is physically released, so a resting finger/palm cannot immediately
	# reacquire navigation when Pencil starts or stops.
	_suppress_direct_touches_until_release()
	_clear_navigation()
	if is_instance_valid(canvas):
		canvas.queue_redraw()


func _start_pending_content(canvas: Node2D, touch_id: int, screen_position: Vector2) -> void:
	if _content_touch_id != -1 and _content_touch_id != touch_id:
		return
	_content_touch_id = touch_id
	_clear_navigation()
	# Pending means the gesture is not drawing yet. Showing the normal pixel indicator here
	# leaves the last draw cursor frozen during a long press and misrepresents the gesture.
	canvas.set_adapter_tool_preview_active(false)
	if not _touches.has(touch_id):
		return
	var state: Dictionary = _touches[touch_id]
	state["content_pending"] = true
	state["content_started"] = false
	state["long_press_pick"] = false
	state["direct_color_pick"] = false
	state["content_origin"] = screen_position
	_touches[touch_id] = state
	var generation := int(state.get("generation", -1))
	var animation_timer := canvas.get_tree().create_timer(FINGER_LONG_PRESS_ANIMATION_DELAY_SECONDS)
	animation_timer.timeout.connect(
		_try_begin_long_press_indicator.bind(canvas, touch_id, generation)
	)
	var timer := canvas.get_tree().create_timer(FINGER_LONG_PRESS_SECONDS)
	timer.timeout.connect(_try_begin_long_press.bind(canvas, touch_id, generation))


func _try_begin_long_press_indicator(canvas: Node2D, touch_id: int, generation: int) -> void:
	if not _is_pending_long_press_valid(canvas, touch_id, generation):
		return
	var state: Dictionary = _touches[touch_id]
	var screen_position := Vector2(state["position"])
	_begin_long_press_indicator(canvas, screen_position)


func _try_begin_long_press(canvas: Node2D, touch_id: int, generation: int) -> void:
	if not _is_pending_long_press_valid(canvas, touch_id, generation):
		return
	var state: Dictionary = _touches[touch_id]
	state["content_pending"] = false
	state["long_press_pick"] = true
	_touches[touch_id] = state
	canvas.set_adapter_tool_preview_active(false)
	var current := Vector2(state["position"])
	_sample_active_color(canvas, current, COLOR_SAMPLING.TOP_COLOR)
	_activate_long_press_indicator(current)


func _is_pending_long_press_valid(canvas: Node2D, touch_id: int, generation: int) -> bool:
	if not is_instance_valid(canvas) or _content_touch_id != touch_id or not _touches.has(touch_id):
		return false
	if _pencil_touch_id != -1 or _navigation_ids.size() == 2:
		return false
	var state: Dictionary = _touches[touch_id]
	if int(state.get("generation", -1)) != generation:
		return false
	if (
		int(state["kind"]) != PointerKind.DIRECT
		or bool(state["suppressed"])
		or not bool(state.get("content_pending", false))
	):
		return false
	var origin := Vector2(state["content_origin"])
	if not _viewport_position_inside_document(canvas, origin):
		return false
	var current := Vector2(state["position"])
	return not long_press_motion_exceeds_slop(origin, current)


func _start_direct_color_pick(
	canvas: Node2D, touch_id: int, screen_position: Vector2, mode: int, one_shot: bool
) -> void:
	if _content_touch_id != -1 and _content_touch_id != touch_id:
		return
	_content_touch_id = touch_id
	_clear_navigation()
	canvas.set_adapter_tool_preview_active(false)
	if not _touches.has(touch_id):
		return
	var state: Dictionary = _touches[touch_id]
	state["content_pending"] = false
	state["content_started"] = false
	state["long_press_pick"] = false
	state["direct_color_pick"] = true
	state["color_pick_mode"] = mode
	state["one_shot_color_pick"] = one_shot
	_touches[touch_id] = state
	_sample_active_color(canvas, screen_position, mode)


func _start_content(canvas: Node2D, touch_id: int, screen_position: Vector2) -> void:
	if _content_touch_id != -1 and _content_touch_id != touch_id:
		return
	if not _viewport_position_can_start_primary_tool(canvas, screen_position):
		return
	_content_touch_id = touch_id
	_clear_navigation()
	canvas.set_adapter_tool_preview_active(true)
	if _touches.has(touch_id):
		var state: Dictionary = _touches[touch_id]
		state["content_pending"] = false
		state["content_started"] = true
		state["long_press_pick"] = false
		state["direct_color_pick"] = false
		_touches[touch_id] = state
	if Tools.active_button != -1:
		_cancel_active_tool(canvas)
	_dispatch_content_press(canvas, screen_position)


func _dispatch_content_press(canvas: Node2D, screen_position: Vector2) -> void:
	var event := InputEventMouseButton.new()
	event.device = -1
	event.position = screen_position
	event.global_position = screen_position
	event.button_index = MOUSE_BUTTON_LEFT
	event.button_mask = MOUSE_BUTTON_MASK_LEFT
	event.pressed = true
	canvas.handle_adapter_tool_event(screen_position, event)


func _end_content(canvas: Node2D, touch_id: int, screen_position: Vector2) -> void:
	if _content_touch_id != touch_id:
		return
	var state: Dictionary = _touches.get(touch_id, {})
	if bool(state.get("direct_color_pick", false)):
		_sample_active_color(canvas, screen_position, int(state["color_pick_mode"]))
		var should_revert := (
			not bool(state.get("one_shot_color_pick", false))
			and _primary_tool_name() == &"ColorPicker"
			and _primary_color_picker_auto_return()
		)
		if bool(state.get("one_shot_color_pick", false)):
			_touch_color_sampler_requested = false
		_content_touch_id = -1
		canvas.set_adapter_tool_preview_active(false)
		if should_revert:
			Tools.revert_to_previous_tool.call_deferred(MOUSE_BUTTON_LEFT)
		return
	if bool(state.get("long_press_pick", false)):
		# The release position is authoritative even if UIKit did not deliver a final drag event.
		_sample_active_color(canvas, screen_position, COLOR_SAMPLING.TOP_COLOR)
		_update_long_press_indicator_active(screen_position)
		_dismiss_long_press_indicator()
		_content_touch_id = -1
		canvas.set_adapter_tool_preview_active(false)
		return
	if bool(state.get("content_pending", false)):
		# A short stationary finger contact is a normal Primary tap. Resolve it only
		# on release so a future long press never needs to undo an already-mutated stroke.
		_cancel_long_press_indicator()
		screen_position = Vector2(state["content_origin"])
		_start_content(canvas, touch_id, screen_position)

	var event := InputEventMouseButton.new()
	event.device = -1
	event.position = screen_position
	event.global_position = screen_position
	event.button_index = MOUSE_BUTTON_LEFT
	event.button_mask = 0
	event.pressed = false
	canvas.handle_adapter_tool_event(screen_position, event)
	Tools.pen_inverted = false
	_content_touch_id = -1
	canvas.set_adapter_tool_preview_active(false)


func _dispatch_motion(canvas: Node2D, drag: InputEventScreenDrag, kind: int) -> void:
	var event := InputEventMouseMotion.new()
	event.device = -1
	event.position = drag.position
	event.global_position = drag.position
	event.relative = drag.relative
	event.screen_relative = drag.screen_relative
	event.velocity = drag.velocity
	event.screen_velocity = drag.screen_velocity
	event.button_mask = MOUSE_BUTTON_MASK_LEFT
	event.pressure = drag.pressure if kind == PointerKind.PENCIL else 1.0
	event.tilt = drag.tilt if kind == PointerKind.PENCIL else Vector2.ZERO
	event.pen_inverted = drag.pen_inverted if kind == PointerKind.PENCIL else false
	canvas.handle_adapter_tool_event(drag.position, event)


func _process_active_touch_drag(canvas: Node2D, drag: InputEventScreenDrag, kind: int) -> void:
	if _content_touch_id != drag.index:
		return
	# Never synthesize a premature tool release when an active finger/Pencil stroke crosses
	# outside the document boundary. Keep _content_touch_id ownership alive so sliding back
	# inside resumes the stroke, a second finger can still cancel it, and only physical lift
	# dispatches the final release event.
	if (
		_has_active_transform_handle(canvas)
		or _viewport_position_allows_active_tool_motion(canvas, drag.position)
	):
		_dispatch_motion(canvas, drag, kind)


func _sample_active_color(canvas: Node2D, viewport_position: Vector2, mode: int) -> void:
	var canvas_position := (
		canvas.get_global_transform_with_canvas().affine_inverse() * viewport_position
	)
	if not Tools.is_position_inside_document(Vector2i(canvas_position.floor())):
		return
	var target_button := _active_color_target_button()
	COLOR_SAMPLING.pick_color(Vector2i(canvas_position.floor()), target_button, mode)


func _active_color_target_button() -> int:
	var target_button := Tools.picking_color_for
	if target_button not in [MOUSE_BUTTON_LEFT, MOUSE_BUTTON_RIGHT]:
		return MOUSE_BUTTON_LEFT
	return target_button


func _peek_active_color(canvas: Node2D, viewport_position: Vector2, mode: int) -> Color:
	var fallback := Tools.get_assigned_color(_active_color_target_button())
	var canvas_position := (
		canvas.get_global_transform_with_canvas().affine_inverse() * viewport_position
	)
	var pixel := Vector2i(canvas_position.floor())
	if not Tools.is_position_inside_document(pixel):
		return fallback
	var sample: Dictionary = COLOR_SAMPLING.sample_color(pixel, mode)
	if sample.is_empty():
		return fallback
	return sample.get("color", fallback)


func _ensure_long_press_indicator(canvas: Node2D) -> void:
	if is_instance_valid(_long_press_indicator):
		return
	var viewport := canvas.get_viewport()
	if not is_instance_valid(viewport):
		return
	_long_press_indicator_layer = CanvasLayer.new()
	_long_press_indicator_layer.name = "LongPressColorIndicatorLayer"
	_long_press_indicator_layer.layer = LONG_PRESS_INDICATOR_CANVAS_LAYER
	viewport.add_child(_long_press_indicator_layer)
	_long_press_indicator = LONG_PRESS_COLOR_INDICATOR.new()
	_long_press_indicator.name = "LongPressColorIndicator"
	_long_press_indicator_layer.add_child(_long_press_indicator)


func _begin_long_press_indicator(canvas: Node2D, viewport_position: Vector2) -> void:
	_ensure_long_press_indicator(canvas)
	if not is_instance_valid(_long_press_indicator):
		return
	var initial_color := Tools.get_assigned_color(_active_color_target_button())
	var target_color := _peek_active_color(canvas, viewport_position, COLOR_SAMPLING.TOP_COLOR)
	_long_press_indicator.begin(
		viewport_position,
		initial_color,
		target_color,
		FINGER_LONG_PRESS_SECONDS - FINGER_LONG_PRESS_ANIMATION_DELAY_SECONDS
	)


func _update_long_press_indicator_pending(canvas: Node2D, viewport_position: Vector2) -> void:
	if not is_instance_valid(_long_press_indicator):
		return
	_long_press_indicator.update_pending_target(
		_peek_active_color(canvas, viewport_position, COLOR_SAMPLING.TOP_COLOR)
	)


func _activate_long_press_indicator(viewport_position: Vector2) -> void:
	if not is_instance_valid(_long_press_indicator):
		return
	_long_press_indicator.activate(
		viewport_position, Tools.get_assigned_color(_active_color_target_button())
	)


func _update_long_press_indicator_active(viewport_position: Vector2) -> void:
	if not is_instance_valid(_long_press_indicator):
		return
	_long_press_indicator.update_active(
		viewport_position, Tools.get_assigned_color(_active_color_target_button())
	)


func _cancel_long_press_indicator() -> void:
	if is_instance_valid(_long_press_indicator):
		_long_press_indicator.cancel(FINGER_LONG_PRESS_CANCEL_SECONDS)


func _dismiss_long_press_indicator() -> void:
	if is_instance_valid(_long_press_indicator):
		_long_press_indicator.dismiss()


func _primary_color_picker_mode() -> int:
	if not Tools._slots.has(MOUSE_BUTTON_LEFT):
		return COLOR_SAMPLING.TOP_COLOR
	var slot = Tools._slots[MOUSE_BUTTON_LEFT]
	if not is_instance_valid(slot.tool_node):
		return COLOR_SAMPLING.TOP_COLOR
	var config: Dictionary = slot.tool_node.get_config()
	return int(config.get("mode", COLOR_SAMPLING.TOP_COLOR))


func _primary_color_picker_auto_return() -> bool:
	if not Tools._slots.has(MOUSE_BUTTON_LEFT):
		return false
	var slot = Tools._slots[MOUSE_BUTTON_LEFT]
	if not is_instance_valid(slot.tool_node):
		return false
	var config: Dictionary = slot.tool_node.get_config()
	return bool(config.get("auto_return", true))


func _primary_tool_name() -> StringName:
	if not Tools._slots.has(MOUSE_BUTTON_LEFT):
		return &""
	var slot = Tools._slots[MOUSE_BUTTON_LEFT]
	if not is_instance_valid(slot.tool_node):
		return &""
	return StringName(slot.tool_node.name)


func _try_promote_direct_content_to_navigation(canvas: Node2D) -> bool:
	if _content_touch_id == -1 or not _touches.has(_content_touch_id):
		return false
	var direct_ids := _eligible_direct_touch_ids()
	var content_state: Dictionary = _touches[_content_touch_id]
	if not direct_content_navigation_takeover_allowed(
		int(content_state["kind"]),
		_pencil_touch_id != -1,
		_navigation_ids.size() == 2,
		direct_ids.size()
	):
		return false

	var was_pending := bool(content_state.get("content_pending", false))
	var was_long_press_picking := bool(content_state.get("long_press_pick", false))
	var was_direct_color_pick := bool(content_state.get("direct_color_pick", false))
	var had_active_stroke := (
		bool(content_state.get("content_started", false))
		or Tools.active_button != -1
		or _has_active_transform_handle(canvas)
	)
	var first_started_ms := int(content_state.get("touch_started_ms", -1))
	var join_elapsed_ms := _now_ms() - first_started_ms
	var first_origin := Vector2(content_state.get("content_origin", Vector2.ZERO))
	var first_pos := Vector2(content_state.get("position", first_origin))
	var is_instant_chord_join := (
		not was_long_press_picking
		and not was_direct_color_pick
		and not _has_active_transform_handle(canvas)
		and first_started_ms >= 0
		and join_elapsed_ms >= 0
		and join_elapsed_ms <= TWO_FINGER_CHORD_JOIN_GRACE_MS
		and first_origin.distance_to(first_pos) <= TWO_FINGER_CHORD_PRE_DRAG_SLOP_PX
	)
	var suppress_tap_shortcuts := (
		was_long_press_picking
		or was_direct_color_pick
		or (had_active_stroke and not is_instant_chord_join)
	)
	if suppress_tap_shortcuts:
		_chord_had_active_content = true

	if was_direct_color_pick:
		if bool(content_state.get("one_shot_color_pick", false)):
			_touch_color_sampler_requested = false
	elif was_long_press_picking:
		_dismiss_long_press_indicator()
	elif not was_pending or had_active_stroke:
		_cancel_active_tool(canvas)
		_refresh_canceled_canvas(canvas)
	_cancel_long_press_indicator()
	_content_touch_id = -1
	if is_instance_valid(canvas):
		canvas.set_adapter_tool_preview_active(false)
		canvas.queue_redraw()
	_begin_navigation_pair(PackedInt32Array([direct_ids[0], direct_ids[1]]))
	if suppress_tap_shortcuts:
		_two_finger_tap_valid = false
		_clear_three_finger_tap_candidate()
	if direct_ids.size() == 3:
		_two_finger_tap_valid = false
		_try_begin_three_finger_tap_candidate()
	return true


func _try_begin_navigation() -> void:
	# Navigation never coexists with active content ownership. In particular, Pencil
	# takes exclusive canvas ownership and suppresses held direct touches until release.
	if _pencil_touch_id != -1 or _content_touch_id != -1 or _navigation_ids.size() == 2:
		return
	var direct_ids := _eligible_direct_touch_ids()
	if direct_ids.size() < 2:
		return
	_begin_navigation_pair(PackedInt32Array([direct_ids[0], direct_ids[1]]))


func _eligible_direct_touch_ids() -> PackedInt32Array:
	var direct_ids := PackedInt32Array()
	for id: int in _touches:
		var state: Dictionary = _touches[id]
		if int(state["kind"]) == PointerKind.DIRECT and not bool(state["suppressed"]):
			direct_ids.append(id)
	direct_ids.sort()
	return direct_ids


func _begin_navigation_pair(pair_ids: PackedInt32Array) -> void:
	if pair_ids.size() != 2:
		return
	if not _touches.has(pair_ids[0]) or not _touches.has(pair_ids[1]):
		return
	_navigation_ids = PackedInt32Array([pair_ids[0], pair_ids[1]])
	var geometry := _navigation_geometry()
	_set_navigation_geometry_baseline(geometry)
	_capture_navigation_camera_baseline()
	_begin_two_finger_tap_candidate(pair_ids)


func _begin_two_finger_tap_candidate(pair_ids: PackedInt32Array) -> void:
	_clear_two_finger_tap_candidate()
	if not _two_finger_undo_redo_enabled or pair_ids.size() != 2:
		return
	if (
		_chord_max_direct_touches > 2
		or _chord_navigation_moved
		or _chord_had_active_content
		or _three_finger_tap_valid
	):
		return
	var first_state: Dictionary = _touches.get(pair_ids[0], {})
	var second_state: Dictionary = _touches.get(pair_ids[1], {})
	if first_state.is_empty() or second_state.is_empty():
		return
	if (
		int(first_state.get("kind", PointerKind.UNKNOWN)) != PointerKind.DIRECT
		or int(second_state.get("kind", PointerKind.UNKNOWN)) != PointerKind.DIRECT
		or bool(first_state.get("suppressed", false))
		or bool(second_state.get("suppressed", false))
	):
		return
	var first_started := int(first_state.get("touch_started_ms", -1))
	var second_started := int(second_state.get("touch_started_ms", -1))
	if first_started < 0 or second_started < 0:
		return
	var started_ms := mini(first_started, second_started)
	var paired_ms := maxi(first_started, second_started)
	if not two_finger_tap_within_duration(started_ms, paired_ms):
		return
	_two_finger_tap_ids = PackedInt32Array([pair_ids[0], pair_ids[1]])
	_two_finger_tap_started_ms = started_ms
	_two_finger_tap_valid = true


func _two_finger_tap_pair_within_slop() -> bool:
	if not _two_finger_tap_valid or _two_finger_tap_ids.size() != 2:
		return false
	for touch_id: int in _two_finger_tap_ids:
		var state: Dictionary = _touches.get(touch_id, {})
		if state.is_empty():
			continue
		var position := Vector2(state.get("position", Vector2.ZERO))
		var origin := Vector2(state.get("content_origin", position))
		if not two_finger_tap_motion_within_slop(origin, position):
			return false
	return true


func _finish_two_finger_tap_release(
	touch_id: int, release_position: Vector2, canvas: Node2D = null
) -> void:
	if not _two_finger_tap_valid or touch_id not in _two_finger_tap_ids:
		return
	var now_ms := _now_ms()
	if not two_finger_tap_within_duration(_two_finger_tap_started_ms, now_ms):
		_two_finger_tap_valid = false
		return
	var state: Dictionary = _touches.get(touch_id, {})
	var origin := Vector2(state.get("content_origin", release_position))
	if not two_finger_tap_motion_within_slop(origin, release_position):
		_two_finger_tap_valid = false
		return
	if touch_id not in _two_finger_tap_released_ids:
		_two_finger_tap_released_ids.append(touch_id)
	if _two_finger_tap_released_ids.size() < 2:
		return
	var should_undo := _two_finger_tap_valid and _two_finger_undo_redo_enabled
	_clear_two_finger_tap_candidate()
	if should_undo and Global.current_project != null:
		var current_project: Variant = Global.current_project
		var undo_redo: UndoRedo = current_project.get("undo_redo") as UndoRedo
		var had_undo := is_instance_valid(undo_redo) and undo_redo.has_undo()
		var action_name := str(undo_redo.get_current_action_name()) if had_undo else ""
		Global.current_project.commit_undo()
		if had_undo:
			var hud_text: String = (
				str(TranslationServer.translate("Undo"))
				if action_name.is_empty()
				else Global.format_undo_redo_notification(true, action_name)
			)
			show_gesture_hud(canvas, hud_text)


func _clear_two_finger_tap_candidate() -> void:
	_two_finger_tap_ids.clear()
	_two_finger_tap_released_ids.clear()
	_two_finger_tap_started_ms = 0
	_two_finger_tap_valid = false


func _try_begin_three_finger_tap_candidate() -> void:
	if (
		not _two_finger_undo_redo_enabled
		or _pencil_touch_id != -1
		or _chord_max_direct_touches != 3
		or _chord_navigation_moved
		or _chord_had_active_content
		or _navigation_pan_active
		or _navigation_pinch_active
	):
		_clear_three_finger_tap_candidate()
		return
	var direct_ids := _eligible_direct_touch_ids()
	if direct_ids.size() != 3:
		_clear_three_finger_tap_candidate()
		return
	var started_ms := -1
	var latest_ms := -1
	for touch_id: int in direct_ids:
		var state: Dictionary = _touches.get(touch_id, {})
		if state.is_empty():
			_clear_three_finger_tap_candidate()
			return
		var touch_ms := int(state.get("touch_started_ms", -1))
		if touch_ms < 0:
			_clear_three_finger_tap_candidate()
			return
		var position := Vector2(state.get("position", Vector2.ZERO))
		var origin := Vector2(state.get("content_origin", position))
		if not three_finger_tap_motion_within_slop(origin, position):
			_clear_three_finger_tap_candidate()
			return
		started_ms = touch_ms if started_ms < 0 else mini(started_ms, touch_ms)
		latest_ms = touch_ms if latest_ms < 0 else maxi(latest_ms, touch_ms)
	if not three_finger_tap_within_duration(started_ms, latest_ms):
		_clear_three_finger_tap_candidate()
		return
	_three_finger_tap_ids = PackedInt32Array([direct_ids[0], direct_ids[1], direct_ids[2]])
	_three_finger_tap_released_ids.clear()
	_three_finger_tap_started_ms = started_ms
	_three_finger_tap_valid = true


func _three_finger_tap_trio_within_slop() -> bool:
	if not _three_finger_tap_valid or _three_finger_tap_ids.size() != 3:
		return false
	for touch_id: int in _three_finger_tap_ids:
		var state: Dictionary = _touches.get(touch_id, {})
		if state.is_empty():
			continue
		var position := Vector2(state.get("position", Vector2.ZERO))
		var origin := Vector2(state.get("content_origin", position))
		if not three_finger_tap_motion_within_slop(origin, position):
			return false
	return true


func _finish_three_finger_tap_release(
	touch_id: int, release_position: Vector2, canvas: Node2D = null
) -> void:
	if not _three_finger_tap_valid or touch_id not in _three_finger_tap_ids:
		return
	if _chord_max_direct_touches != 3 or _chord_navigation_moved or _chord_had_active_content:
		_clear_three_finger_tap_candidate()
		return
	var now_ms := _now_ms()
	if not three_finger_tap_within_duration(_three_finger_tap_started_ms, now_ms):
		_clear_three_finger_tap_candidate()
		return
	var state: Dictionary = _touches.get(touch_id, {})
	var origin := Vector2(state.get("content_origin", release_position))
	if not three_finger_tap_motion_within_slop(origin, release_position):
		_clear_three_finger_tap_candidate()
		return
	if touch_id not in _three_finger_tap_released_ids:
		_three_finger_tap_released_ids.append(touch_id)
	if _three_finger_tap_released_ids.size() < 3:
		return
	var should_redo := _three_finger_tap_valid and _two_finger_undo_redo_enabled
	_clear_three_finger_tap_candidate()
	if should_redo and Global.current_project != null:
		var current_project: Variant = Global.current_project
		var undo_redo: UndoRedo = current_project.get("undo_redo") as UndoRedo
		var had_redo := is_instance_valid(undo_redo) and undo_redo.has_redo()
		Global.current_project.commit_redo()
		if had_redo:
			var action_name := str(undo_redo.get_current_action_name())
			var hud_text: String = (
				str(TranslationServer.translate("Redo"))
				if action_name.is_empty()
				else Global.format_undo_redo_notification(false, action_name)
			)
			show_gesture_hud(canvas, hud_text)


func show_gesture_hud(
	canvas: Node2D, text: String, duration := GESTURE_HUD_DURATION_SECONDS
) -> void:
	if text.is_empty():
		return
	var host_viewport: Viewport = null
	if is_instance_valid(canvas) and canvas.is_inside_tree():
		host_viewport = canvas.get_viewport()
	elif is_instance_valid(Global.main_viewport) and Global.main_viewport.is_inside_tree():
		host_viewport = Global.main_viewport.get_viewport()
	if not is_instance_valid(host_viewport):
		return
	if not is_instance_valid(_gesture_hud_layer):
		_gesture_hud_layer = CanvasLayer.new()
		_gesture_hud_layer.name = &"GestureUndoRedoHudLayer"
		_gesture_hud_layer.layer = GESTURE_HUD_CANVAS_LAYER
		_gesture_hud_layer.visible = false
		host_viewport.add_child(_gesture_hud_layer)
		var anchor := Control.new()
		anchor.set_anchors_preset(Control.PRESET_TOP_WIDE)
		anchor.offset_top = 52.0
		anchor.offset_bottom = 88.0
		anchor.mouse_filter = Control.MOUSE_FILTER_IGNORE
		_gesture_hud_layer.add_child(anchor)
		var center := CenterContainer.new()
		center.set_anchors_preset(Control.PRESET_FULL_RECT)
		center.mouse_filter = Control.MOUSE_FILTER_IGNORE
		anchor.add_child(center)
		_gesture_hud_panel = PanelContainer.new()
		_gesture_hud_panel.mouse_filter = Control.MOUSE_FILTER_IGNORE
		center.add_child(_gesture_hud_panel)
		_gesture_hud_label = Label.new()
		_gesture_hud_label.mouse_filter = Control.MOUSE_FILTER_IGNORE
		_gesture_hud_panel.add_child(_gesture_hud_label)
	STAGE4_CHROME.style_hud_toast(_gesture_hud_panel, _gesture_hud_label)
	_gesture_hud_generation += 1
	var generation := _gesture_hud_generation
	_gesture_hud_label.text = text
	_gesture_hud_layer.visible = true
	_gesture_hud_panel.modulate = Color(1.0, 1.0, 1.0, 0.0)
	if is_instance_valid(_gesture_hud_tween):
		_gesture_hud_tween.kill()
	_gesture_hud_tween = host_viewport.create_tween()
	_gesture_hud_tween.tween_property(_gesture_hud_panel, "modulate:a", 1.0, 0.1)
	_gesture_hud_tween.tween_interval(maxf(duration, 0.2))
	_gesture_hud_tween.tween_property(_gesture_hud_panel, "modulate:a", 0.0, 0.2)
	_gesture_hud_tween.tween_callback(_hide_gesture_hud_if_current.bind(generation))


func _hide_gesture_hud_if_current(generation: int) -> void:
	if generation != _gesture_hud_generation:
		return
	if is_instance_valid(_gesture_hud_layer):
		_gesture_hud_layer.visible = false


func _clear_three_finger_tap_candidate() -> void:
	_three_finger_tap_ids.clear()
	_three_finger_tap_released_ids.clear()
	_three_finger_tap_started_ms = 0
	_three_finger_tap_valid = false


func _set_navigation_geometry_baseline(geometry: Dictionary) -> void:
	_navigation_baseline_centroid = geometry["centroid"]
	_navigation_baseline_distance = geometry["distance"]
	_last_navigation_centroid = _navigation_baseline_centroid
	_last_navigation_distance = _navigation_baseline_distance
	_navigation_pan_active = false
	_navigation_pinch_active = false
	_navigation_soft_tap_breakout = false


func _capture_navigation_camera_baseline() -> bool:
	var camera := Global.camera as CanvasCamera
	if not is_instance_valid(camera) or not is_instance_valid(camera.viewport_container):
		_navigation_camera_baseline_valid = false
		return false
	_navigation_baseline_zoom = camera.zoom
	_navigation_baseline_offset = camera.offset
	_navigation_baseline_camera_angle = camera.camera_angle
	_navigation_anchor_canvas = screen_to_canvas_point(
		_navigation_baseline_centroid,
		camera.viewport_container.size,
		_navigation_baseline_zoom,
		_navigation_baseline_offset,
		_navigation_baseline_camera_angle
	)
	_navigation_camera_baseline_valid = true
	return true


func _rebase_navigation() -> void:
	if _pencil_touch_id != -1 or _content_touch_id != -1:
		_clear_navigation()
		return
	var valid_ids := PackedInt32Array()
	for id: int in _navigation_ids:
		if _touches.has(id):
			var state: Dictionary = _touches[id]
			if int(state["kind"]) == PointerKind.DIRECT and not bool(state["suppressed"]):
				valid_ids.append(id)
	if valid_ids.size() == 2:
		# The same active pair must keep its original pair-level baseline unchanged.
		return
	_clear_navigation()
	_try_begin_navigation()


func _update_navigation() -> void:
	if _navigation_ids.size() != 2:
		return
	var camera := Global.camera as CanvasCamera
	if not is_instance_valid(camera) or not is_instance_valid(camera.viewport_container):
		return

	var geometry := _navigation_geometry()
	if not _navigation_camera_baseline_valid:
		# This is only a defensive fallback for a pair captured before the camera was ready.
		# Rebase to the current pair/camera and emit no transform on this frame.
		_set_navigation_geometry_baseline(geometry)
		_capture_navigation_camera_baseline()
		return

	var centroid: Vector2 = geometry["centroid"]
	var distance: float = geometry["distance"]
	if _two_finger_tap_valid or _three_finger_tap_valid:
		var now_ms := _now_ms()
		var breakout := navigation_tap_breakout_exceeded(
			_navigation_baseline_centroid, centroid, _navigation_baseline_distance, distance
		)
		var tap_still_holding := false
		if _two_finger_tap_valid:
			tap_still_holding = (
				two_finger_tap_within_duration(_two_finger_tap_started_ms, now_ms)
				and _two_finger_tap_pair_within_slop()
				and not breakout
			)
		elif _three_finger_tap_valid:
			tap_still_holding = (
				three_finger_tap_within_duration(_three_finger_tap_started_ms, now_ms)
				and _three_finger_tap_trio_within_slop()
				and not breakout
			)
		if tap_still_holding:
			return
		_two_finger_tap_valid = false
		_three_finger_tap_valid = false
		_chord_navigation_moved = true
		if breakout:
			# Preserve the initial touch-down pair baseline so sequential per-finger
			# ScreenDrag events never corrupt baseline distance into a phantom pinch,
			# while subtracting NAVIGATION_TAP_BREAKOUT_PX smoothly with zero jump.
			_navigation_soft_tap_breakout = true
		else:
			_set_navigation_geometry_baseline(geometry)
			_capture_navigation_camera_baseline()

	var nav_centroid := centroid
	var nav_distance := distance
	if _navigation_soft_tap_breakout:
		var soft := _soft_tap_breakout_geometry(centroid, distance)
		nav_centroid = soft["centroid"]
		nav_distance = soft["distance"]

	if not _navigation_pan_active:
		_navigation_pan_active = navigation_pan_exceeds_dead_zone(
			_navigation_baseline_centroid, nav_centroid
		)
	if not _navigation_pinch_active:
		_navigation_pinch_active = navigation_pinch_exceeds_dead_zone(
			_navigation_baseline_distance, nav_distance
		)
	if _navigation_pan_active or _navigation_pinch_active:
		_chord_navigation_moved = true

	var effective_centroid := _navigation_baseline_centroid
	if _navigation_pan_active:
		effective_centroid = nav_centroid
	var scale_ratio := 1.0
	if _navigation_pinch_active:
		scale_ratio = navigation_scale_ratio(_navigation_baseline_distance, nav_distance)

	var target_zoom := navigation_zoom_from_ratio(
		_navigation_baseline_zoom,
		scale_ratio,
		Global.integer_zoom,
		camera.zoom_out_max,
		camera.zoom_in_max
	)
	var target_offset := navigation_offset_for_anchor(
		_navigation_anchor_canvas,
		effective_centroid,
		camera.viewport_container.size,
		target_zoom,
		_navigation_baseline_camera_angle
	)

	# Continuous touch gestures must track the fingers directly. Pixelorama's mouse/wheel
	# smooth-zoom tween is intentionally bypassed here because it adds visible input latency.
	if not camera.zoom.is_equal_approx(target_zoom):
		camera.zoom = target_zoom
	if not camera.offset.is_equal_approx(target_offset):
		camera.offset = target_offset
	camera.update_transparent_checker_offset()


func _navigation_geometry() -> Dictionary:
	var points := _navigation_points()
	return navigation_pair_geometry(points[0], points[1])


func _soft_tap_breakout_geometry(current_centroid: Vector2, current_distance: float) -> Dictionary:
	var centroid_delta := current_centroid - _navigation_baseline_centroid
	var centroid_len := centroid_delta.length()
	var adjusted_centroid := _navigation_baseline_centroid
	if centroid_len > NAVIGATION_TAP_BREAKOUT_PX:
		adjusted_centroid = (
			_navigation_baseline_centroid
			+ centroid_delta * ((centroid_len - NAVIGATION_TAP_BREAKOUT_PX) / centroid_len)
		)
	var distance_diff := current_distance - _navigation_baseline_distance
	var adjusted_distance := _navigation_baseline_distance
	if absf(distance_diff) > NAVIGATION_PINCH_TAP_BREAKOUT_PX:
		adjusted_distance = (
			_navigation_baseline_distance
			+ signf(distance_diff) * (absf(distance_diff) - NAVIGATION_PINCH_TAP_BREAKOUT_PX)
		)
	return {
		"centroid": adjusted_centroid,
		"distance": maxf(adjusted_distance, TWO_FINGER_EPSILON),
	}


func _navigation_points() -> Array[Vector2]:
	var first: Dictionary = _touches[_navigation_ids[0]]
	var second: Dictionary = _touches[_navigation_ids[1]]
	return [first["position"], second["position"]]


func _suppress_direct_touches_until_release() -> void:
	for id: int in _touches:
		var state: Dictionary = _touches[id]
		if int(state["kind"]) != PointerKind.DIRECT:
			continue
		state["suppressed"] = true
		_touches[id] = state


func _clear_navigation() -> void:
	_navigation_ids.clear()
	_navigation_baseline_centroid = Vector2.ZERO
	_navigation_baseline_distance = 0.0
	_navigation_baseline_zoom = Vector2.ONE
	_navigation_baseline_offset = Vector2.ZERO
	_navigation_baseline_camera_angle = 0.0
	_navigation_anchor_canvas = Vector2.ZERO
	_navigation_camera_baseline_valid = false
	_navigation_pan_active = false
	_navigation_pinch_active = false
	_navigation_soft_tap_breakout = false
	_last_navigation_centroid = Vector2.ZERO
	_last_navigation_distance = 0.0


func _get_pointer_identity_bridge() -> Object:
	if is_instance_valid(_pointer_identity_bridge_override):
		return _pointer_identity_bridge_override
	if Engine.has_singleton(POINTER_IDENTITY_SINGLETON):
		return Engine.get_singleton(POINTER_IDENTITY_SINGLETON)
	return null


func _consume_pointer_info(touch_id: int) -> Dictionary:
	var bridge := _get_pointer_identity_bridge()
	if bridge == null or not bridge.has_method(&"consume_begin_info"):
		return {}
	var result: Variant = bridge.call("consume_begin_info", touch_id)
	if result is Dictionary:
		var dict := result as Dictionary
		if not dict.is_empty():
			_shared_touch_meta[touch_id] = dict.duplicate()
			if int(dict.get("kind", PointerKind.UNKNOWN)) == PointerKind.PENCIL:
				_shared_pencil_touch_id = touch_id
				_shared_last_pencil_msec = _now_ms()
			elif _shared_pencil_touch_id == touch_id:
				_shared_pencil_touch_id = -1
				_shared_last_pencil_msec = _now_ms()
		return dict
	return {}


func _consume_native_canceled_touch(touch_id: int) -> bool:
	var bridge := _get_pointer_identity_bridge()
	if bridge == null or not bridge.has_method(&"consume_canceled_touch"):
		return false
	return bool(bridge.call(&"consume_canceled_touch", touch_id))


func _consume_native_all_touches_cleared() -> bool:
	var bridge := _get_pointer_identity_bridge()
	if bridge == null or not bridge.has_method(&"consume_all_touches_cleared"):
		return false
	return bool(bridge.call(&"consume_all_touches_cleared"))


func _clear_pointer_identity_pending() -> void:
	var bridge := _get_pointer_identity_bridge()
	if bridge == null or not bridge.has_method(&"clear_pending"):
		return
	bridge.call("clear_pending")


func _cancel_active_tool(canvas: Node2D = null) -> void:
	var target_canvas := canvas if is_instance_valid(canvas) else (Global.canvas as Canvas)
	if is_instance_valid(target_canvas) and is_instance_valid(target_canvas.selection):
		var handles = target_canvas.selection.transformation_handles
		if is_instance_valid(handles) and is_instance_valid(handles.active_handle):
			handles.active_handle = null
	var button := Tools.active_button
	if button == -1:
		return
	if Tools._slots.has(button) and is_instance_valid(Tools._slots[button].tool_node):
		Tools._slots[button].tool_node.cancel_tool()
	Tools.active_button = -1
	Tools.pen_inverted = false
	Tools.mouse_velocity = 0.0


func _on_finger_policy_selected(index: int, option: OptionButton) -> void:
	_finger_policy = option.get_item_id(index)
	Global.config_cache.set_value(PREFERENCE_SECTION, FINGER_POLICY_KEY, _finger_policy)
	var error := Global.config_cache.save(Global.CONFIG_PATH)
	if error != OK:
		push_warning("Could not save finger input mode: %s" % error_string(error))


func _is_emulated_touch_mouse(event: InputEvent) -> bool:
	return event.device == -1
