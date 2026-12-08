extends "res://tests/test_base.gd"

## P0-C product identity tests.
##
## Guard the identity boundary established by PHOSPRITE_P0_CONTRACT_V3:
## Phosprite must present its own product name and user-data namespace while
## keeping upstream attribution and never reading the old Pixelorama user tree.

const PROJECT_GODOT := "res://project.godot"
const GLOBAL_SOURCE := "res://src/Autoload/Global.gd"
const MAIN_SCENE := "res://src/Main.tscn"
const EXPORT_PRESETS := "res://export_presets.cfg"
const IOS_ICON := "res://assets/graphics/icons/ios/phosprite_ios_1024.png"
const IOS_ICON_OPTIONS := [
	"icons/settings_58x58",
	"icons/settings_87x87",
	"icons/notification_40x40",
	"icons/notification_60x60",
	"icons/notification_76x76",
	"icons/notification_114x114",
	"icons/spotlight_80x80",
	"icons/spotlight_120x120",
	"icons/iphone_120x120",
	"icons/iphone_180x180",
	"icons/ipad_167x167",
	"icons/ipad_152x152",
	"icons/ios_128x128",
	"icons/ios_192x192",
	"icons/ios_136x136",
	"icons/app_store_1024x1024",
]


func test_project_metadata_is_phosprite() -> void:
	check_eq(
		ProjectSettings.get_setting("application/config/name"),
		"Phosprite",
		"application/config/name must be Phosprite"
	)


func test_user_data_namespace_is_phosprite() -> void:
	check_eq(
		ProjectSettings.get_setting("application/config/custom_user_dir_name"),
		"phosprite",
		"custom_user_dir_name must isolate Phosprite user data"
	)
	check_true(
		ProjectSettings.get_setting("application/config/use_custom_user_dir"),
		"use_custom_user_dir must stay enabled so data lands under its own folder"
	)


func test_user_data_root_is_not_pixelorama() -> void:
	var user_dir := ProjectSettings.globalize_path("user://")
	check_true(
		not user_dir.contains("/pixelorama") and not user_dir.contains("\\pixelorama"),
		"resolved user:// path must not contain the old pixelorama namespace (got %s)" % user_dir
	)
	check_has(
		user_dir,
		"phosprite",
		"resolved user:// path must contain the phosprite namespace (got %s)" % user_dir
	)


func test_home_subdir_constant_is_phosprite() -> void:
	var src := FileAccess.get_file_as_string(GLOBAL_SOURCE)
	check_has(
		src,
		'const HOME_SUBDIR_NAME := "phosprite"',
		"HOME_SUBDIR_NAME must resolve the writable user data folder to phosprite"
	)
	# The v1.2 layout model is kept: OS.get_data_dir() is the generic parent
	# and the product folder is appended. Removing this join would point the
	# writable folder at the whole OS data root.
	check_has(
		src,
		"OS.get_data_dir().path_join(HOME_SUBDIR_NAME)",
		"home_data_directory must keep appending HOME_SUBDIR_NAME to the OS data dir"
	)


func test_bundled_data_directory_is_preserved() -> void:
	var src := FileAccess.get_file_as_string(GLOBAL_SOURCE)
	check_has(
		src,
		'const CONFIG_SUBDIR_NAME := "pixelorama_data"',
		"bundled default assets must keep living in pixelorama_data"
	)


func test_product_name_constant_exists() -> void:
	var src := FileAccess.get_file_as_string(GLOBAL_SOURCE)
	check_has(
		src,
		'const PRODUCT_NAME := "Phosprite"',
		"runtime product name must be centralized in Global.PRODUCT_NAME"
	)


func test_steam_project_configuration_removed() -> void:
	var src := FileAccess.get_file_as_string(PROJECT_GODOT)
	check_true(
		not src.contains("[steam]"),
		"project.godot must not carry an active Steam product configuration"
	)
	check_true(
		not src.contains("2779170"), "project.godot must not reference the upstream Steam app id"
	)


func test_steam_manager_node_removed_from_main_scene() -> void:
	var src := FileAccess.get_file_as_string(MAIN_SCENE)
	check_true(
		not src.contains("SteamManager"),
		"Main.tscn must not instantiate SteamManager in the normal runtime"
	)


func test_ios_icon_export_uses_dedicated_pixel_source() -> void:
	var preset_source := FileAccess.get_file_as_string(EXPORT_PRESETS)
	check_has(
		preset_source,
		"application/icon_interpolation=0",
		"iOS icon resizing must use nearest-neighbor interpolation for the pixel-art app icon"
	)
	for option in IOS_ICON_OPTIONS:
		check_has(
			preset_source,
			'%s="%s"' % [option, IOS_ICON],
			"iOS icon slot %s must use the dedicated high-resolution icon source" % option
		)
	check_true(FileAccess.file_exists(IOS_ICON), "dedicated iOS icon source must exist")
	var image := Image.load_from_file(IOS_ICON)
	check_true(not image.is_empty(), "dedicated iOS icon source must load as an image")
	check_eq(image.get_width(), 1024, "dedicated iOS icon source must be 1024 px wide")
	check_eq(image.get_height(), 1024, "dedicated iOS icon source must be 1024 px tall")


func test_cold_launch_boot_splash_and_gallery_brand_icon_are_clean() -> void:
	check_eq(
		ProjectSettings.get_setting("application/boot_splash/show_image"),
		false,
		"cold launch native splash hides static giraffe so runtime pixels assemble cleanly"
	)
	check_eq(
		str(ProjectSettings.get_setting("application/boot_splash/image")),
		"res://assets/graphics/boot_giraffe.png",
		"boot_splash/image reference retains the nearest-neighbor Phosprite giraffe source"
	)
	var boot_bg: Color = ProjectSettings.get_setting("application/boot_splash/bg_color")
	var charcoal_bg := Color(0.109804, 0.105882, 0.101961, 1.0)
	check_true(
		boot_bg.is_equal_approx(charcoal_bg),
		"boot_splash/bg_color must match the #1C1B1A warm charcoal launch backdrop"
	)
	var giraffe_img := Image.load_from_file("res://assets/graphics/boot_giraffe.png")
	check_eq(giraffe_img.get_size(), Vector2i(256, 256), "boot_giraffe.png is 8x crisp 256x256")
	var gallery_scene := FileAccess.get_file_as_string(
		"res://src/UI/ProjectGallery/ProjectGallery.tscn"
	)
	check_has(
		gallery_scene,
		'path="res://assets/graphics/icons/icon.png"',
		"ProjectGallery top-left brand icon must use the 32x32 Phosprite pixel icon"
	)
	check_true(
		not gallery_scene.contains("Color(0.0431373, 0.0470588, 0.054902, 1)"),
		"ProjectGallery scene default ground must not flash legacy dark black on Frame 0"
	)
	var icon32 := Image.load_from_file("res://assets/graphics/icons/icon.png")
	var icon16 := Image.load_from_file("res://assets/graphics/icons/icon_16x16.png")
	check_eq(icon32.get_size(), Vector2i(32, 32), "icon.png is 32x32 pixel art")
	check_eq(icon16.get_size(), Vector2i(16, 16), "icon_16x16.png is 16x16 pixel art")
	check_eq(
		icon16.get_pixel(0, 0),
		icon32.get_pixel(0, 0),
		"icon_16x16.png must match the Phosprite night-sky giraffe icon, not the old RGB square"
	)
	var shell_src := FileAccess.get_file_as_string("res://src/AppShell/AppShellController.gd")
	check_has(
		shell_src,
		"show_gallery(true, false)",
		"cold launch must enter ProjectGallery directly without a fade-in stall"
	)
	check_has(
		shell_src,
		"gallery_root.warm_initial_thumbnails()",
		"cold launch must warm initial gallery thumbnails synchronously on Frame 0"
	)
	check_has(
		shell_src,
		"_maybe_play_launch_intro()",
		"cold launch triggers the procedural pixel-assembly launch overlay once gallery is ready"
	)
	var main_src := FileAccess.get_file_as_string("res://src/Main.gd")
	check_true(
		not main_src.contains("splash_dialog.popup_centered_clamped"),
		"Main.gd must never pop up legacy SplashDialog on startup"
	)
	var ios_wf := FileAccess.get_file_as_string("res://.github/workflows/ios-build.yml")
	check_has(
		ios_wf,
		"PhospriteCharcoalLaunch",
		"iOS export must use PhospriteCharcoalLaunch in Info.plist to bust SplashBoard cache"
	)
	check_has(
		ios_wf,
		'cp -R "${APP_PATH}/PhospriteCharcoalLaunch.storyboardc" "${APP_PATH}/Launch Screen.storyboardc"',
		"Godot's loading overlay must use the bundled charcoal launch storyboard"
	)


func test_about_dialog_is_self_contained_with_motivation_and_mit_credits() -> void:
	var about_gd := FileAccess.get_file_as_string("res://src/UI/Dialogs/AboutDialog.gd")
	var about_tscn := FileAccess.get_file_as_string("res://src/UI/Dialogs/AboutDialog.tscn")
	check_true(
		not about_gd.contains("OS.shell_open"),
		"AboutDialog must be a self-contained popup without external URL jumps"
	)
	check_true(
		not about_tscn.contains("orama_64x64.png"),
		"AboutDialog must not display the old Orama Interactive studio logo"
	)
	check_has(about_gd, 'tr("Why Phosprite Was Built")', "AboutDialog states project motivation")
	check_has(
		about_gd,
		'tr("Upstream Origin & MIT Credits")',
		"AboutDialog states Pixelorama/Orama fork origin and MIT thanks"
	)
	check_has(about_tscn, "PixeloramaLicense", "MIT License tab is preserved")
	check_has(about_tscn, "GodotLicenses", "Godot Licenses tab is preserved")
	check_has(about_tscn, "ThirdPartyLicenses", "Third-party Licenses tab is preserved")


func test_legacy_brushes_palette_and_export_comment_residues_cleaned() -> void:
	check_true(
		not FileAccess.file_exists("res://pixelorama_data/Brushes/pixelorama_icon.png"),
		"legacy Pixelorama logo stamp brush must be removed"
	)
	check_true(
		not FileAccess.file_exists("res://pixelorama_data/Brushes/godot_icon.png"),
		"legacy Godot logo stamp brush must be removed"
	)
	check_true(
		FileAccess.file_exists("res://pixelorama_data/Palettes/Phosprite.json"),
		"bundled palette should be named Phosprite.json"
	)
	var export_src := FileAccess.get_file_as_string("res://src/Autoload/Export.gd")
	check_has(
		export_src,
		"<!--Exported from Phosprite.-->",
		"SVG exports should carry Phosprite comment instead of Pixelorama"
	)
