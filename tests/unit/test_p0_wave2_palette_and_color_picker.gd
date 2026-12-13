extends "res://tests/test_base.gd"

const REORDER_FEEDBACK_SCRIPT := preload("res://src/Palette/PaletteReorderTouchFeedback.gd")
const PALETTE_GRID_PATH := "res://src/Palette/PaletteGrid.gd"
const PALETTE_PANEL_PATH := "res://src/Palette/PalettePanel.gd"
const COLOR_PICKER_PATH := "res://src/UI/ColorPickers/ColorPicker.gd"


func test_inner_edge_scroll_velocity_only_scrolls_inside_edge_zones() -> void:
	var visible_rect := Rect2(Vector2(0.0, 100.0), Vector2(240.0, 300.0))

	var top_edge: float = REORDER_FEEDBACK_SCRIPT.compute_inner_edge_scroll_velocity(
		105.0, visible_rect
	)
	check_true(top_edge < 0.0, "top inner edge zone should scroll upward (negative velocity)")

	var bottom_edge: float = REORDER_FEEDBACK_SCRIPT.compute_inner_edge_scroll_velocity(
		395.0, visible_rect
	)
	check_true(
		bottom_edge > 0.0, "bottom inner edge zone should scroll downward (positive velocity)"
	)

	var middle: float = REORDER_FEEDBACK_SCRIPT.compute_inner_edge_scroll_velocity(
		250.0, visible_rect
	)
	check_true(is_zero_approx(middle), "center of ScrollContainer must not auto-scroll")

	var above_outside: float = REORDER_FEEDBACK_SCRIPT.compute_inner_edge_scroll_velocity(
		60.0, visible_rect
	)
	var below_outside: float = REORDER_FEEDBACK_SCRIPT.compute_inner_edge_scroll_velocity(
		440.0, visible_rect
	)
	check_true(
		is_zero_approx(above_outside),
		"dragging above ScrollContainer bounds must stop auto-scroll immediately"
	)
	check_true(
		is_zero_approx(below_outside),
		"dragging below ScrollContainer bounds (onto delete zone) must stop auto-scroll"
	)


func test_delete_zone_rect_places_below_and_flips_when_bottom_clipped() -> void:
	var viewport_size := Vector2(1024.0, 768.0)

	var normal_palette := Rect2(Vector2(24.0, 120.0), Vector2(260.0, 240.0))
	var below_rect: Rect2 = REORDER_FEEDBACK_SCRIPT.compute_delete_zone_rect(
		normal_palette, viewport_size
	)
	check_true(
		below_rect.position.y >= normal_palette.end.y,
		"delete drop zone should prefer placement directly below the palette"
	)

	var low_palette := Rect2(Vector2(24.0, 520.0), Vector2(260.0, 230.0))
	var flipped_rect: Rect2 = REORDER_FEEDBACK_SCRIPT.compute_delete_zone_rect(
		low_palette, viewport_size
	)
	check_true(
		flipped_rect.end.y <= low_palette.position.y,
		"delete drop zone should flip above the palette when bottom viewport room is exhausted"
	)
	check_true(
		flipped_rect.position.x >= 8.0 and flipped_rect.end.x <= viewport_size.x - 8.0,
		"delete drop zone must stay clamped horizontally inside viewport"
	)
	check_true(
		flipped_rect.position.y >= 8.0 and flipped_rect.end.y <= viewport_size.y - 8.0,
		"delete drop zone must stay clamped vertically inside viewport"
	)


func test_full_palette_add_color_at_overflow_index_expands_height() -> void:
	var pal := Palette.new("FullTest", 2, 2)
	pal.add_color(Color.RED, 0)
	pal.add_color(Color.GREEN, 1)
	pal.add_color(Color.BLUE, 2)
	pal.add_color(Color.YELLOW, 3)
	check_true(pal.is_full(), "2x2 palette with 4 colors must report is_full()")

	pal.add_color(Color.CYAN, 4)
	check_eq(pal.height, 3, "adding at overflow index 4 must expand palette height to 3")
	check_eq(pal.colors_max, 6, "expanded palette colors_max should become 6")
	check_eq(pal.get_color(4), Color.CYAN, "expanded slot 4 should contain the added color")


func test_wave2_palette_and_color_picker_source_contracts() -> void:
	var grid_src := FileAccess.get_file_as_string(PALETTE_GRID_PATH).replace("\r\n", "\n")
	check_has(
		grid_src, "_is_ios_delete_zone_hit", "PaletteGrid should verify explicit delete drop zone"
	)
	check_has(
		grid_src,
		"compute_display_slot_count",
		"PaletteGrid should generate ample trailing invisible empty slots beyond existing colors",
	)

	var panel_src := FileAccess.get_file_as_string(PALETTE_PANEL_PATH).replace("\r\n", "\n")
	check_has(panel_src, "AutoAddColors", "PalettePanel should expose visible AutoAddColors toggle")
	check_has(
		panel_src,
		"func _set_auto_add_colors(",
		"PalettePanel should sync AutoAddColors button with Palettes.auto_add_colors"
	)
	check_has(
		panel_src,
		"palette_grid.set_pending_empty_swatch(index, new_color)",
		"first tap on empty swatch should preview active color with dashed outline"
	)
	check_has(
		panel_src,
		"_current_palette_add_color(new_color, index, mouse_button)",
		"second tap on pending empty swatch should commit adding active color"
	)

	var picker_src := FileAccess.get_file_as_string(COLOR_PICKER_PATH).replace("\r\n", "\n")
	check_true(
		not picker_src.contains("color_switch.reparent(sampler_cont)"),
		"ColorPicker should not place swap button between foreground and background colors",
	)
	check_true(
		not picker_src.contains("color_defaults.reparent(sampler_cont)"),
		"ColorPicker should not place black/white reset button in visible sampler row",
	)
	check_true(
		not picker_src.contains("copy_average.reparent(sampler_cont)"),
		"ColorPicker should not place average color button in visible sampler row",
	)
	check_has(picker_src, "hex_visible = true", "ColorPicker numeric popup should expose Hex input")
