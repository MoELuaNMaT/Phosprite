extends "res://tests/test_base.gd"

const UIFont := preload("res://src/UI/DesignSystem/PhospriteUIFont.gd")
const PixelStyle := preload("res://src/UI/DesignSystem/PhospritePixelStyle.gd")
const Stage4Timeline := preload("res://src/UI/DesignSystem/PhospriteStage4Timeline.gd")
const Tokens := preload("res://src/UI/DesignSystem/PhospriteTokens.gd")
const IsoBoxTool := preload("res://src/Tools/DesignTools/IsometricBoxTool.gd")
const GridScript := preload("res://src/UI/Canvas/Grid.gd")
const Resolver := preload("res://src/UI/ProjectGallery/ProjectCardGestureResolver.gd")
const CardScene := preload("res://src/UI/ProjectGallery/ProjectGalleryCard.tscn")
const GalleryScript := preload("res://src/UI/ProjectGallery/ProjectGallery.gd")
const EntryScript := preload("res://src/ProjectLibrary/ProjectLibraryEntry.gd")
const FactoryScript := preload("res://src/ProjectLibrary/ProjectFactory.gd")
const EntryTrace := preload("res://src/AppShell/EditorEntryTrace.gd")
const TouchBehavior := preload("res://src/InputAdapter/TouchUIBehavior.gd")
const PSDParser := preload("res://src/Classes/SoftwareParsers/PhotoshopParser.gd")
const KritaParserScript := preload("res://src/Classes/SoftwareParsers/KritaParser.gd")

const TEST_TRACE_PATH := "user://p2_editor_entry_trace_test.txt"
const TEST_PSD_RLE_PATH := "user://p2_test_psd_rle.bin"


class MockTimelineHeaderTarget:
	extends Control

	var update_global_calls := 0

	func update_global_layer_buttons() -> void:
		update_global_calls += 1


class GridCaptureCanvas:
	extends GridScript

	var captured_points := PackedVector2Array()

	func _ready() -> void:
		pass

	@warning_ignore("native_method_override")
	func draw_multiline(
		points: PackedVector2Array, _color: Color, _width := -1.0, _antialiased := false
	) -> void:
		captured_points = points


func teardown() -> void:
	if FileAccess.file_exists(TEST_TRACE_PATH):
		DirAccess.remove_absolute(TEST_TRACE_PATH)
	if FileAccess.file_exists(TEST_PSD_RLE_PATH):
		DirAccess.remove_absolute(TEST_PSD_RLE_PATH)


func test_p2_01_prepare_ios_font_preserves_custom_user_font_and_defaults_to_pixel() -> void:
	var roboto := load(UIFont.DEFAULT_ROBOTO_PATH) as Font
	var pixel := UIFont.load_bundled_pixel()
	check_true(pixel != null, "FusionPixel12pxProportional.ttf must load")

	# 1. Default startup (use_pixel_default=true) promotes FusionPixel as primary.
	var default_ios := UIFont.prepare_ios_font(roboto, true)
	check_true(default_ios != null, "prepare_ios_font default returns composed Font")
	if pixel != null and default_ios != null:
		check_eq(
			default_ios.get_font_name(),
			pixel.get_font_name(),
			"unmodified default UI font uses FusionPixel on iPad",
		)

	# 2. Explicit user selection of Roboto (use_pixel_default=false) keeps Roboto primary!
	var explicit_roboto := UIFont.prepare_ios_font(roboto, false)
	check_true(explicit_roboto != null, "explicit Roboto font composes cleanly")
	if explicit_roboto != null and roboto != null:
		check_eq(
			explicit_roboto.get_font_name(),
			roboto.get_font_name(),
			"explicitly choosing Roboto in Preferences keeps Roboto as primary font",
		)

	# 3. Custom SystemFont keeps user face primary even with 1-arg prepare_ios_font(custom).
	var custom_sys := SystemFont.new()
	custom_sys.font_names = PackedStringArray(["Courier New"])
	var composed_custom := UIFont.prepare_ios_font(custom_sys)
	check_true(
		composed_custom is SystemFont, "custom SystemFont stays primary instead of being discarded"
	)
	if composed_custom is SystemFont:
		check_eq(
			(composed_custom as SystemFont).font_names,
			PackedStringArray(["Courier New"]),
			"custom SystemFont preserves user-selected font_names",
		)
	if pixel != null and composed_custom != null:
		check_has(
			composed_custom.fallbacks,
			pixel,
			"custom font retains FusionPixel inside its fallback chain",
		)


func test_p2_02_theme_global_icons_bar_u_warm_tokens_and_drag_highlights() -> void:
	# 1. Stage4Timeline.apply refreshes update_global_layer_buttons.
	var prev_project := Global.current_project
	var temp_proj := Project.new([], "p2_02_timeline", Vector2i(8, 8), true)
	Global.current_project = temp_proj
	var mock_timeline := MockTimelineHeaderTarget.new()
	tree.root.add_child(mock_timeline)
	await tree.process_frame
	Stage4Timeline.apply(mock_timeline)
	check_eq(
		mock_timeline.update_global_calls,
		1,
		"PhospriteStage4Timeline.apply must invoke timeline.update_global_layer_buttons()",
	)
	mock_timeline.free()
	Global.current_project = prev_project
	if is_instance_valid(temp_proj.undo_redo):
		temp_proj.undo_redo.free()

	# 2. PhospritePixelStyle BAR_U := 2 matches clamp lower bound (2*11 = 22px, 2*8 = 16px).
	var btn_style := PixelStyle.make_beveled_button_style(
		Color.WHITE, Color.WHITE, Color.GRAY, Color.BLACK, Color.BLACK, true, PixelStyle.BAR_U
	)
	check_eq(
		btn_style.region_rect.size,
		Vector2(PixelStyle.BAR_U * 11, PixelStyle.BAR_U * 11),
		"make_beveled_button_style honors BAR_U=2 without clamping up to 3",
	)
	var bar_style := PixelStyle.make_beveled_dock_bar_style(
		Color.WHITE, Color.WHITE, Color.GRAY, Color.BLACK, Color.BLACK, PixelStyle.BAR_U
	)
	check_eq(
		bar_style.region_rect.size,
		Vector2(PixelStyle.BAR_U * 6, PixelStyle.BAR_U * 8),
		"make_beveled_dock_bar_style honors BAR_U=2 without clamping up to 3",
	)

	# 3. Zero legacy cool-purple hex literals in WorkspaceUIProfile3 & WorkspaceVisualTheme.
	var ui3_src := FileAccess.get_file_as_string("res://src/UI/Workspace/WorkspaceUIProfile3.gd")
	var theme_src := FileAccess.get_file_as_string("res://src/UI/Workspace/WorkspaceVisualTheme.gd")
	for purple_hex in [
		"D8D0E4", "3B3554", "C8C2E6", "E6E2F5", "C4BCE0", "8A7FB5", "C7C3DA", "0D0A1A"
	]:
		check_true(
			not ui3_src.contains(purple_hex) and not theme_src.contains(purple_hex),
			"legacy purple literal %s must be replaced by Warm Cartridge tokens" % purple_hex,
		)

	# 4. AnimationTimeline highlight arrays are never cleared inside draw callbacks.
	var tl_src := FileAccess.get_file_as_string("res://src/UI/Timeline/AnimationTimeline.gd")
	check_true(
		not tl_src.contains("frame_indices.clear()") and not tl_src.contains("cel_coords.clear()"),
		"AnimationTimeline draw callbacks must not mutate or clear highlight arrays on redraw",
	)


func test_p2_03_isometric_box_one_shot_signal_and_grid_single_pass_vertices() -> void:
	var iso_src := FileAccess.get_file_as_string("res://src/Tools/DesignTools/IsometricBoxTool.gd")
	check_has(
		iso_src,
		"CONNECT_ONE_SHOT",
		"IsometricBoxTool must connect _preview_updater with CONNECT_ONE_SHOT",
	)
	check_true(
		not iso_src.contains("measurements.draw.disconnect(_preview_updater)"),
		"IsometricBoxTool must not attempt unbound disconnect of a .bind() callable",
	)

	var grid_src := FileAccess.get_file_as_string("res://src/UI/Canvas/Grid.gd")
	check_true(
		not grid_src.contains("grid_multiline_points.append_array(grid_multiline_points)"),
		"Grid._draw_isometric_grid must not self-append grid_multiline_points",
	)

	# Verify runtime vertex uniqueness (zero duplicate start->end segments).
	if Global.grids.is_empty():
		Global.Grid.new()
	var prev_size: Vector2i = Global.grids[0].grid_size
	Global.grids[0].grid_size = Vector2i(16, 8)
	var capture := GridCaptureCanvas.new()
	capture._draw_isometric_grid(0, Rect2i(0, 0, 64, 32))
	Global.grids[0].grid_size = prev_size
	check_true(capture.captured_points.size() > 0, "isometric grid produces line segments")
	var seen_segments := {}
	var duplicate_segments := 0
	for idx in range(0, capture.captured_points.size(), 2):
		var seg_key := "%s->%s" % [capture.captured_points[idx], capture.captured_points[idx + 1]]
		if seen_segments.has(seg_key):
			duplicate_segments += 1
		seen_segments[seg_key] = true
	check_eq(duplicate_segments, 0, "isometric grid must emit zero duplicate line segments")
	capture.free()


func test_p2_04_gallery_card_touch_index_480ms_long_press_and_inertial_scroll_stop() -> void:
	check_eq(Resolver.LONG_PRESS_MSEC, 480, "Gallery long-press threshold uses 480ms iPadOS timing")
	check_true(
		GalleryScript.should_consume_tap_to_stop_scroll(260.0),
		"fast coasting scroll consumes tap to stop momentum without opening card",
	)
	check_true(
		not GalleryScript.should_consume_tap_to_stop_scroll(40.0),
		"gentle or resting scroll allows normal single-tap project open",
	)

	var card := CardScene.instantiate() as ProjectGalleryCard
	tree.root.add_child(card)
	await tree.process_frame
	var entry := EntryScript.new("user://Projects/touch_idx_test.pxo")
	entry.canvas_size = Vector2i(32, 32)
	card.bind(entry)

	var events: Array[String] = []
	card.pointer_down.connect(
		func(_p: String, _pos: Vector2, _t: int) -> void: events.append("down")
	)
	card.pointer_up.connect(func(_p: String, _pos: Vector2, _t: int) -> void: events.append("up"))
	card.pointer_cancel.connect(func(_p: String) -> void: events.append("cancel"))

	# Finger 0 presses down; stray Finger 1 drags and lifts without interfering.
	var t0_down := InputEventScreenTouch.new()
	t0_down.index = 0
	t0_down.pressed = true
	t0_down.position = Vector2(20.0, 20.0)
	card._gui_input(t0_down)
	check_eq(events, ["down"], "primary touch 0 starts card pointer")

	var t1_down := InputEventScreenTouch.new()
	t1_down.index = 1
	t1_down.pressed = true
	t1_down.position = Vector2(25.0, 25.0)
	card._gui_input(t1_down)

	var t1_drag := InputEventScreenDrag.new()
	t1_drag.index = 1
	t1_drag.position = Vector2(180.0, 180.0)
	card._gui_input(t1_drag)

	var t1_up := InputEventScreenTouch.new()
	t1_up.index = 1
	t1_up.pressed = false
	t1_up.position = Vector2(180.0, 180.0)
	card._gui_input(t1_up)
	check_eq(events, ["down"], "secondary touch 1 drag/release must not interfere with touch 0")

	var t0_up := InputEventScreenTouch.new()
	t0_up.index = 0
	t0_up.pressed = false
	t0_up.position = Vector2(21.0, 21.0)
	card._gui_input(t0_up)
	check_eq(events, ["down", "up"], "releasing primary touch 0 completes tap cleanly")

	# Canceled touch (-1, -1) emits pointer_cancel instead of pointer_up.
	events.clear()
	card._gui_input(t0_down)
	var t0_cancel := InputEventScreenTouch.new()
	t0_cancel.index = 0
	t0_cancel.pressed = false
	t0_cancel.position = Vector2(-1.0, -1.0)
	card._gui_input(t0_cancel)
	check_eq(events, ["down", "cancel"], "canceled touch emits pointer_cancel, never pointer_up")
	card.free()


func test_p2_05_06_native_temp_hygiene_untitled_prefix_and_entry_trace_background_clear() -> void:
	# P2-05: Native temp directory startup purge, symlink-safe cleanup, and Share fallback.
	var native_src := FileAccess.get_file_as_string(
		"res://ios/native_documents_src/phosprite_native_documents.mm"
	)
	check_has(
		native_src,
		"purge_stale_import_temp_directories()",
		"plugin initialization must purge stale temporary import directories on startup",
	)
	check_has(
		native_src,
		"stringByResolvingSymlinksInPath",
		"cleanup_temp_path must resolve symlinks and block root/traversal deletion",
	)
	check_has(
		native_src,
		"canOpenURL:files_url",
		"reveal_in_files guards shareddocuments:// with canOpenURL and Share fallback",
	)

	# P2-06: Unified untitled prefix recognition + EditorEntryTrace background clear.
	var generated_cn := FactoryScript.make_untitled_name(
		{"year": 2026, "month": 11, "day": 28, "hour": 19, "minute": 8, "second": 0}
	)
	check_true(
		FactoryScript.is_generated_untitled_name(generated_cn),
		"ProjectFactory recognizes newly created Chinese untitled timestamp names",
	)
	check_true(
		FactoryScript.is_generated_untitled_name("untitled_2026-11-28_10-00-00"),
		"ProjectFactory also recognizes legacy English untitled_ names",
	)
	check_true(
		not FactoryScript.is_generated_untitled_name("Hero_Knight"),
		"ProjectFactory does not misclassify user-named projects as untitled",
	)

	EntryTrace.record("03_after_deserialize", TEST_TRACE_PATH, true)
	check_true(
		EntryTrace.clear_in_progress_on_background(TEST_TRACE_PATH, true),
		"backgrounding during an incomplete editor entry clears the in-progress checkpoint",
	)
	check_eq(
		EntryTrace.consume_interrupted_phase(TEST_TRACE_PATH, true),
		"",
		"cleared backgrounded entry must not report a false crash on next launch",
	)


func test_p2_07_08_09_touch_subtree_linear_parsers_svg_and_ios_ci_guards() -> void:
	# P2-07: Nested Control subtree visits each Control once (O(N)).
	var host := Control.new()
	tree.root.add_child(host)
	var policy := TouchBehavior.new()
	host.add_child(policy)
	check_true(policy.setup(tree, host, true), "TouchUIBehavior setup")
	var visits_before := policy.get_bind_visit_count()

	var branch_root := VBoxContainer.new()
	var current_parent: Control = branch_root
	for depth in 5:
		var box := HBoxContainer.new()
		var btn := Button.new()
		btn.tooltip_text = "Depth %d" % depth
		box.add_child(btn)
		current_parent.add_child(box)
		current_parent = box
	# Subtree has 1 (branch_root) + 5 * 2 (box + btn) = 11 Controls total.
	host.add_child(branch_root)
	var delta_visits := policy.get_bind_visit_count() - visits_before
	check_eq(
		delta_visits,
		11,
		"mounting an 11-Control subtree invokes _bind_control exactly 11 times (O(N))",
	)
	host.free()

	# P2-08: PSD RLE + channel interleaving, Krita BGRA planar tile decode, and linear SVG export.
	var psd_layer := PSDParser.PhotoshopLayer.new()
	psd_layer.width = 2
	psd_layer.height = 1
	# RLE channel 0 (R = [200, 200] via run-length 255 -> count=2), raw channel 1 (G = [100, 50]),
	# raw channel 2 (B = [10, 20]), raw channel -1 (A = [255, 128]).
	var psd_buf := StreamPeerBuffer.new()
	psd_buf.big_endian = true
	var ch0_offset := psd_buf.get_position()
	psd_buf.put_u16(1)  # RLE compression
	psd_buf.put_u16(2)  # 1 scanline, 2 RLE bytes
	psd_buf.put_u8(255)  # 257 - 255 = 2 repeats
	psd_buf.put_u8(200)
	var ch1_offset := psd_buf.get_position()
	psd_buf.put_u16(0)  # Raw
	psd_buf.put_data(PackedByteArray([100, 50]))
	var ch2_offset := psd_buf.get_position()
	psd_buf.put_u16(0)
	psd_buf.put_data(PackedByteArray([10, 20]))
	var cha_offset := psd_buf.get_position()
	psd_buf.put_u16(0)
	psd_buf.put_data(PackedByteArray([255, 128]))
	psd_layer.channels = [
		{"id": 0, "data_offset": ch0_offset},
		{"id": 1, "data_offset": ch1_offset},
		{"id": 2, "data_offset": ch2_offset},
		{"id": -1, "data_offset": cha_offset},
	]
	var psd_f := FileAccess.open(TEST_PSD_RLE_PATH, FileAccess.WRITE)
	psd_f.store_buffer(psd_buf.data_array)
	psd_f.close()
	var psd_read := FileAccess.open(TEST_PSD_RLE_PATH, FileAccess.READ)
	psd_read.big_endian = true
	var decoded_psd := PSDParser.decode_psd_layer(psd_read, psd_layer, false)
	psd_read.close()
	check_eq(decoded_psd.get_pixel(0, 0).r8, 200, "PSD RLE red channel pixel 0 decoded")
	check_eq(decoded_psd.get_pixel(1, 0).g8, 50, "PSD raw green channel pixel 1 decoded")
	check_eq(decoded_psd.get_pixel(1, 0).a8, 128, "PSD raw alpha channel pixel 1 decoded")

	# Krita 2x1 uncompressed tile (header + raw flag 0 + planar B, G, R, A for 2 pixels).
	var krita_header := "VERSION 2\nTILEWIDTH 2\nTILEHEIGHT 1\nPIXELSIZE 4\nDATA 1\n0,0,9\n"
	var krita_bytes := krita_header.to_ascii_buffer()
	# Flag 0 (uncompressed) + B=[11,22], G=[33,44], R=[55,66], A=[255,200]
	krita_bytes.append_array(PackedByteArray([0, 11, 22, 33, 44, 55, 66, 255, 200]))
	var krita_img := KritaParserScript.read_krita_image(krita_bytes)
	check_eq(krita_img.get_pixel(0, 0).r8, 55, "Krita planar R0 decoded")
	check_eq(krita_img.get_pixel(0, 0).b8, 11, "Krita planar B0 decoded")
	check_eq(krita_img.get_pixel(1, 0).a8, 200, "Krita planar A1 decoded")

	# Export.image_to_svg PackedStringArray join.
	var svg_src := Image.create(2, 2, false, Image.FORMAT_RGBA8)
	svg_src.fill(Color.TRANSPARENT)
	svg_src.set_pixel(1, 0, Color.html("#ff8800"))
	var svg_xml := Export.image_to_svg(svg_src)
	check_has(svg_xml, "<rect x='1.0' y='0.0'", "SVG output contains expected opaque pixel rect")
	check_has(svg_xml, "fill='#ff8800'", "SVG output preserves hex color")

	# P2-09: iOS CI branch wildcards, FusionPixel guard, .framework signing, cache.
	var workflow := FileAccess.get_file_as_string("res://.github/workflows/ios-build.yml")
	check_has(workflow, "'feat/**'", "iOS CI triggers on feat/** branches")
	check_has(
		workflow,
		'b"FusionPixel12pxProportional.ttf"',
		"iOS CI verifies FusionPixel font in exported PCK",
	)
	check_has(
		workflow,
		"FusionPixel-License.txt",
		"iOS CI bundles FusionPixel SIL OFL license into .app",
	)
	check_has(
		workflow,
		"-name '*.framework'",
		"AltServer IPA signs embedded .framework bundles before outer .app",
	)
	check_has(
		workflow,
		"actions/cache@v4",
		"iOS CI caches Godot C++ plugin SDK headers and ccache",
	)
	var pack_verifier := FileAccess.get_file_as_string("res://tools/verify_ios_pack_fonts.py")
	check_has(
		pack_verifier,
		"FusionPixel12pxProportional.ttf-",
		"verify_ios_pack_fonts.py validates imported FusionPixel .fontdata",
	)
