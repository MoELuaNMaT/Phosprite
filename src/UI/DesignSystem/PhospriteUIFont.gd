class_name PhospriteUIFont
extends RefCounted

## UI font cascade for exported iPad builds.
##
## Ships SIL OFL 1.1 Fusion Pixel 12px Proportional as the primary pixel-art UI
## font (covering Latin, Simplified/Traditional Chinese, Japanese, and Korean)
## with bundled Noto Sans CJK as the guaranteed first fallback so all 40+
## translations render with zero tofu glyphs on every iPad.

const BUNDLED_PIXEL_PATH := "res://assets/fonts/FusionPixel12pxProportional.ttf"
const BUNDLED_CJK_PATH := "res://assets/fonts/NotoSansCJKsc-Regular.otf"
const DEFAULT_ROBOTO_PATH := "res://assets/fonts/Roboto-Regular.ttf"

static var _cached_pixel: Font
static var _cached_cjk: Font
static var _cached_system: SystemFont


static func load_bundled_pixel() -> Font:
	if _cached_pixel == null and ResourceLoader.exists(BUNDLED_PIXEL_PATH):
		_cached_pixel = ResourceLoader.load(BUNDLED_PIXEL_PATH, "Font") as Font
	return _cached_pixel


static func load_bundled_cjk() -> Font:
	if _cached_cjk == null and ResourceLoader.exists(BUNDLED_CJK_PATH):
		_cached_cjk = ResourceLoader.load(BUNDLED_CJK_PATH, "Font") as Font
	return _cached_cjk


static func _shared_system_font() -> SystemFont:
	if _cached_system == null:
		var system := SystemFont.new()
		system.font_names = PackedStringArray(
			["PingFang SC", "PingFang TC", "Hiragino Sans GB", "Heiti SC", "Helvetica Neue"]
		)
		_cached_system = system
	return _cached_system


static func is_default_ui_font(base: Font) -> bool:
	if base == null or base == ThemeDB.fallback_font:
		return true
	return base.resource_path in [BUNDLED_PIXEL_PATH, DEFAULT_ROBOTO_PATH]


static func prepare_ios_font(base: Font, use_pixel_default := true) -> Font:
	var pixel := load_bundled_pixel()
	var bundled := load_bundled_cjk()
	if bundled == null:
		# The iOS CI rejects such a package; this also helps identify broken
		# local builds without altering the user's font selection.
		push_error("Missing bundled iOS CJK UI font: %s" % BUNDLED_CJK_PATH)
	var system := _shared_system_font()
	var prefer_pixel := (
		pixel != null
		and (
			base == null
			or base == ThemeDB.fallback_font
			or base.resource_path == BUNDLED_PIXEL_PATH
			or (use_pixel_default and is_default_ui_font(base))
		)
	)
	var primary := pixel if prefer_pixel else base
	var extra_fallbacks: Array[Font] = []
	if not prefer_pixel and pixel != null:
		extra_fallbacks.append(pixel)
	return compose_font(primary, bundled, system, extra_fallbacks)


## Keep the selected font and its user-defined fallbacks. Put the guaranteed
## bundled CJK font first, then custom fallbacks, then optional system fonts.
## This avoids storing a SystemFont-only setup in the global Theme resource.
static func compose_font(
	base: Font, bundled: Font, system: Font, extra_fallbacks: Array[Font] = []
) -> Font:
	if base == null:
		return null
	var font := base.duplicate() as Font
	if font == null:
		return base
	var order: Array[Font] = []
	if bundled != null and bundled != base:
		order.append(bundled)
	for extra in extra_fallbacks:
		if extra != null and extra != base and not order.has(extra):
			order.append(extra)
	for fallback in font.fallbacks:
		if fallback != null and not order.has(fallback) and fallback != font:
			order.append(fallback)
	if system != null and not order.has(system):
		order.append(system)
	var default_fallback := ThemeDB.fallback_font
	if default_fallback != null and default_fallback != font and not order.has(default_fallback):
		order.append(default_fallback)
	font.fallbacks = order
	return font


static func bundled_supports_basic_ui_text() -> bool:
	var font := load_bundled_cjk()
	if font == null:
		return false
	for glyph in ["中", "文", "繁", "體", "日", "あ", "한", "A", "1"]:
		if not font.has_char(glyph.unicode_at(0)):
			return false
	return true
