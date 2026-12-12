#import <Foundation/Foundation.h>
#import <PhotosUI/PhotosUI.h>
#import <UIKit/UIKit.h>
#import <UniformTypeIdentifiers/UniformTypeIdentifiers.h>
#import <objc/message.h>
#import <objc/runtime.h>

#include "drivers/apple_embedded/godot_app_delegate.h"
#include "phosprite_native_documents.h"

PhospriteNativeDocuments *PhospriteNativeDocuments::singleton = nullptr;

using SceneOpenURLContextsFn = void (*)(id, SEL, UIScene *, NSSet<UIOpenURLContext *> *);
using SceneWillConnectFn = void (*)(id, SEL, UIScene *, UISceneSession *, UISceneConnectionOptions *);
using AppOpenURLFn = BOOL (*)(id, SEL, UIApplication *, NSURL *, NSDictionary<UIApplicationOpenURLOptionsKey, id> *);

static const NSTimeInterval kOpenInDedupeWindowSeconds = 1.5;
static const NSTimeInterval kOpenInDedupePruneSeconds = 10.0;

static NSMutableArray<NSString *> *cold_open_paths = nil;
static NSMutableDictionary<NSString *, NSNumber *> *recent_open_in_urls = nil;
static NSMutableSet<NSString *> *hooked_open_url_classes = nil;
static NSMutableSet<NSString *> *hooked_will_connect_classes = nil;
static NSMutableSet<NSString *> *hooked_app_open_url_classes = nil;
static id document_picker_delegate = nil;
static id photo_picker_delegate = nil;
static id app_delegate_service = nil;
static id scene_will_connect_observer = nil;
static id scene_did_activate_observer = nil;
static id app_did_finish_launching_observer = nil;

static void install_open_url_contexts_hook_on_class(Class p_cls);
static void install_will_connect_hook_on_class(Class p_cls);

static NSString *to_ns_string(const String &p_value) {
	CharString utf8 = p_value.utf8();
	return [NSString stringWithUTF8String:utf8.get_data()];
}

static String to_godot_string(NSString *p_value) {
	if (!p_value) {
		return String();
	}
	return String::utf8([p_value UTF8String]);
}

static NSURL *import_root_url() {
	NSString *path = [NSTemporaryDirectory() stringByAppendingPathComponent:@"PhospriteImports"];
	[[NSFileManager defaultManager] createDirectoryAtPath:path
		withIntermediateDirectories:YES
		attributes:nil
		error:nil];
	return [NSURL fileURLWithPath:path isDirectory:YES];
}

static void purge_stale_import_temp_directories() {
	NSFileManager *fm = [NSFileManager defaultManager];
	NSArray<NSString *> *dir_names = @[@"PhospriteImports", @"phosprite-imports"];
	for (NSString *dir_name in dir_names) {
		NSString *dir_path = [NSTemporaryDirectory() stringByAppendingPathComponent:dir_name];
		if ([fm fileExistsAtPath:dir_path]) {
			[fm removeItemAtPath:dir_path error:nil];
		}
	}
	(void)import_root_url();
}

static NSString *safe_file_name(NSString *p_name, NSString *p_fallback) {
	NSString *name = p_name.length > 0 ? [p_name lastPathComponent] : p_fallback;
	if (name.length == 0) {
		name = @"imported-file";
	}
	return [name stringByReplacingOccurrencesOfString:@"/" withString:@"_"];
}

static NSURL *unique_destination_url(NSString *p_name) {
	NSURL *folder = [import_root_url() URLByAppendingPathComponent:[[NSUUID UUID] UUIDString]
		isDirectory:YES];
	NSError *folder_error = nil;
	if (![[NSFileManager defaultManager] createDirectoryAtURL:folder
		withIntermediateDirectories:YES
		attributes:nil
		error:&folder_error]) {
		return nil;
	}
	return [folder URLByAppendingPathComponent:safe_file_name(p_name, @"imported-file")];
}

static NSURL *copy_external_url_with_scope(NSURL *p_url, BOOL p_scoped) {
	if (!p_url || !p_url.isFileURL) {
		if (p_scoped) {
			[p_url stopAccessingSecurityScopedResource];
		}
		return nil;
	}

	NSURL *destination = unique_destination_url(p_url.lastPathComponent);
	if (!destination) {
		if (p_scoped) {
			[p_url stopAccessingSecurityScopedResource];
		}
		return nil;
	}

	__block NSError *copy_error = nil;
	__block BOOL accessor_ran = NO;
	NSFileCoordinator *coordinator = [[NSFileCoordinator alloc] initWithFilePresenter:nil];
	[coordinator coordinateReadingItemAtURL:p_url
		options:NSFileCoordinatorReadingWithoutChanges
		error:&copy_error
		byAccessor:^(NSURL *new_url) {
			accessor_ran = YES;
			NSError *error = nil;
			if (![[NSFileManager defaultManager] copyItemAtURL:new_url
				toURL:destination
				error:&error]) {
				copy_error = error;
			}
		}];

	if (p_scoped) {
		[p_url stopAccessingSecurityScopedResource];
	}
	if (copy_error || !accessor_ran) {
		[[NSFileManager defaultManager] removeItemAtURL:[destination URLByDeletingLastPathComponent]
			error:nil];
		return nil;
	}
	return destination;
}

static NSURL *copy_external_url(NSURL *p_url) {
	if (!p_url || !p_url.isFileURL) {
		return nil;
	}
	BOOL scoped = [p_url startAccessingSecurityScopedResource];
	return copy_external_url_with_scope(p_url, scoped);
}

static NSURL *write_photo_png(UIImage *p_image, NSString *p_name) {
	if (!p_image) {
		return nil;
	}
	NSString *base = p_name.length > 0 ? [[p_name lastPathComponent] stringByDeletingPathExtension] : @"Photo";
	NSString *name = [base stringByAppendingPathExtension:@"png"];
	NSURL *destination = unique_destination_url(name);
	if (!destination) {
		return nil;
	}

	// UIImage.size is expressed in points. Using a default UIGraphicsImageRenderer
	// multiplies that logical size by the device screen scale, so a 64×64 pixel
	// sprite can silently become 128×128 on a 2x iPad. Normalize orientation at
	// scale 1.0 using the source image's real pixel dimensions instead.
	// Note: UIImage.size already accounts for imageOrientation when CGImage is nil,
	// so only swap axes when dimensions were read from raw CGImage sensor pixels.
	CGFloat pixel_width = p_image.CGImage ? (CGFloat)CGImageGetWidth(p_image.CGImage) : p_image.size.width * p_image.scale;
	CGFloat pixel_height = p_image.CGImage ? (CGFloat)CGImageGetHeight(p_image.CGImage) : p_image.size.height * p_image.scale;
	BOOL swaps_axes =
		p_image.CGImage != nil && (
			p_image.imageOrientation == UIImageOrientationLeft ||
			p_image.imageOrientation == UIImageOrientationLeftMirrored ||
			p_image.imageOrientation == UIImageOrientationRight ||
			p_image.imageOrientation == UIImageOrientationRightMirrored
		);
	CGSize output_size = swaps_axes ? CGSizeMake(pixel_height, pixel_width) : CGSizeMake(pixel_width, pixel_height);

	BOOL wrote_ok = NO;
	@autoreleasepool {
		UIGraphicsImageRendererFormat *format = [UIGraphicsImageRendererFormat defaultFormat];
		format.scale = 1.0;
		format.opaque = NO;
		UIGraphicsImageRenderer *renderer = [[UIGraphicsImageRenderer alloc] initWithSize:output_size format:format];
		UIImage *normalized = [renderer imageWithActions:^(UIGraphicsImageRendererContext *context) {
			(void)context;
			[p_image drawInRect:CGRectMake(0, 0, output_size.width, output_size.height)];
		}];
		NSData *data = UIImagePNGRepresentation(normalized);
		wrote_ok = (data != nil && [data writeToURL:destination atomically:YES]);
	}
	if (!wrote_ok) {
		[[NSFileManager defaultManager] removeItemAtURL:[destination URLByDeletingLastPathComponent]
			error:nil];
		return nil;
	}
	return destination;
}

static UIViewController *top_view_controller() {
	UIApplication *application = [UIApplication sharedApplication];
	UIWindow *window = nil;
	for (UIScene *scene in application.connectedScenes) {
		if (![scene isKindOfClass:[UIWindowScene class]]) {
			continue;
		}
		UIWindowScene *window_scene = (UIWindowScene *)scene;
		if (window_scene.activationState != UISceneActivationStateForegroundActive &&
			window_scene.activationState != UISceneActivationStateForegroundInactive) {
			continue;
		}
		for (UIWindow *candidate in window_scene.windows) {
			if (candidate.isKeyWindow) {
				window = candidate;
				break;
			}
		}
		if (!window && window_scene.windows.count > 0) {
			window = window_scene.windows.firstObject;
		}
		if (window) {
			break;
		}
	}
	if (!window) {
		window = application.windows.firstObject;
	}

	UIViewController *controller = window.rootViewController;
	while (controller.presentedViewController) {
		controller = controller.presentedViewController;
	}
	if ([controller isKindOfClass:[UINavigationController class]]) {
		controller = ((UINavigationController *)controller).visibleViewController;
	}
	if ([controller isKindOfClass:[UITabBarController class]]) {
		controller = ((UITabBarController *)controller).selectedViewController;
	}
	return controller;
}

static void enqueue_paths_on_main(NSArray<NSString *> *p_paths, NSString *p_source) {
	dispatch_async(dispatch_get_main_queue(), ^{
		PhospriteNativeDocuments *bridge = PhospriteNativeDocuments::get_singleton();
		if (!bridge) {
			if ([p_source isEqualToString:@"open_in"]) {
				if (!cold_open_paths) {
					cold_open_paths = [NSMutableArray new];
				}
				@synchronized(cold_open_paths) {
					[cold_open_paths addObjectsFromArray:p_paths];
				}
			}
			return;
		}
		PackedStringArray paths;
		for (NSString *path in p_paths) {
			paths.push_back(to_godot_string(path));
		}
		if (!paths.is_empty()) {
			bridge->enqueue_paths(paths, to_godot_string(p_source));
		}
	});
}

static void enqueue_error_on_main(NSString *p_message, NSString *p_code = @"") {
	dispatch_async(dispatch_get_main_queue(), ^{
		PhospriteNativeDocuments *bridge = PhospriteNativeDocuments::get_singleton();
		if (bridge) {
			bridge->enqueue_error(to_godot_string(p_message), to_godot_string(p_code));
		}
	});
}

static void enqueue_picker_finished_on_main(NSString *p_source) {
	dispatch_async(dispatch_get_main_queue(), ^{
		PhospriteNativeDocuments *bridge = PhospriteNativeDocuments::get_singleton();
		if (bridge) {
			bridge->enqueue_picker_finished(to_godot_string(p_source));
		}
	});
}

static BOOL should_accept_open_in_url(NSURL *p_url) {
	if (!p_url || !p_url.isFileURL) {
		return NO;
	}
	NSURL *standardized = p_url.standardizedURL ?: p_url;
	NSString *normalized_path = [standardized.path stringByStandardizingPath];
	NSString *key = normalized_path.length > 0 ? normalized_path : standardized.absoluteString;
	if (key.length == 0) {
		return NO;
	}

	NSTimeInterval now = [[NSProcessInfo processInfo] systemUptime];
	if (!recent_open_in_urls) {
		recent_open_in_urls = [NSMutableDictionary new];
	}
	@synchronized(recent_open_in_urls) {
		NSMutableArray<NSString *> *expired_keys = nil;
		for (NSString *existing_key in recent_open_in_urls) {
			NSTimeInterval previous = [recent_open_in_urls[existing_key] doubleValue];
			if ((now - previous) > kOpenInDedupePruneSeconds) {
				if (!expired_keys) {
					expired_keys = [NSMutableArray new];
				}
				[expired_keys addObject:existing_key];
			}
		}
		if (expired_keys) {
			[recent_open_in_urls removeObjectsForKeys:expired_keys];
		}

		NSNumber *last_seen = recent_open_in_urls[key];
		if (last_seen != nil && (now - [last_seen doubleValue]) < kOpenInDedupeWindowSeconds) {
			return NO;
		}
		recent_open_in_urls[key] = @(now);
	}
	return YES;
}

static void capture_open_url(NSURL *p_url) {
	if (!should_accept_open_in_url(p_url)) {
		return;
	}
	// Start accessing security-scoped resource immediately on the UIKit callback
	// thread before FileProvider / iCloud invalidates transient Open-In permissions.
	BOOL scoped = [p_url startAccessingSecurityScopedResource];
	dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0), ^{
		@autoreleasepool {
			NSURL *copied = copy_external_url_with_scope(p_url, scoped);
			if (copied) {
				enqueue_paths_on_main(@[copied.path], @"open_in");
			} else {
				enqueue_error_on_main(
					@"Could not copy the document opened by Files.",
					@"open_document_copy_failed"
				);
			}
		}
	});
}

static void capture_open_url_contexts(NSSet<UIOpenURLContext *> *p_contexts) {
	if (!p_contexts) {
		return;
	}
	for (UIOpenURLContext *context in p_contexts) {
		if ([context isKindOfClass:[UIOpenURLContext class]]) {
			capture_open_url(context.URL);
		}
	}
}

static void hook_scene_delegate_if_needed(UIScene *p_scene) {
	if (!p_scene || !p_scene.delegate) {
		return;
	}
	Class delegate_cls = object_getClass(p_scene.delegate);
	if (!delegate_cls) {
		return;
	}
	install_open_url_contexts_hook_on_class(delegate_cls);
	install_will_connect_hook_on_class(delegate_cls);
}

static void install_open_url_contexts_hook_on_class(Class p_cls) {
	if (!p_cls || class_isMetaClass(p_cls)) {
		return;
	}
	NSString *class_name = NSStringFromClass(p_cls);
	if (class_name.length == 0) {
		return;
	}
	if (!hooked_open_url_classes) {
		hooked_open_url_classes = [NSMutableSet new];
	}
	@synchronized(hooked_open_url_classes) {
		if ([hooked_open_url_classes containsObject:class_name]) {
			return;
		}
		[hooked_open_url_classes addObject:class_name];

		SEL orig_sel = @selector(scene:openURLContexts:);
		Method orig_method = class_getInstanceMethod(p_cls, orig_sel);
		if (!orig_method) {
			IMP added_imp = imp_implementationWithBlock(^(id _self, UIScene *scene, NSSet<UIOpenURLContext *> *contexts) {
				(void)_self;
				(void)scene;
				capture_open_url_contexts(contexts);
			});
			class_addMethod(p_cls, orig_sel, added_imp, "v@:@@");
			return;
		}

		const char *type_encoding = method_getTypeEncoding(orig_method);
		if (!type_encoding) {
			type_encoding = "v@:@@";
		}
		SEL swizzled_sel = NSSelectorFromString(
			[NSString stringWithFormat:@"phosprite_orig_%@_scene:openURLContexts:", class_name]
		);
		IMP swizzled_imp = imp_implementationWithBlock(^(id _self, UIScene *scene, NSSet<UIOpenURLContext *> *contexts) {
			capture_open_url_contexts(contexts);
			Method target_method = class_getInstanceMethod(p_cls, swizzled_sel);
			IMP previous_imp = target_method ? method_getImplementation(target_method) : nullptr;
			if (previous_imp) {
				((SceneOpenURLContextsFn)previous_imp)(_self, orig_sel, scene, contexts);
			}
		});

		class_addMethod(p_cls, swizzled_sel, swizzled_imp, type_encoding);
		Method swizzled_method = class_getInstanceMethod(p_cls, swizzled_sel);
		if (!swizzled_method) {
			return;
		}

		if (class_addMethod(p_cls, orig_sel, method_getImplementation(swizzled_method), type_encoding)) {
			class_replaceMethod(p_cls, swizzled_sel, method_getImplementation(orig_method), type_encoding);
		} else {
			Method own_orig_method = class_getInstanceMethod(p_cls, orig_sel);
			if (own_orig_method) {
				method_exchangeImplementations(own_orig_method, swizzled_method);
			}
		}
	}
}

static void install_will_connect_hook_on_class(Class p_cls) {
	if (!p_cls || class_isMetaClass(p_cls)) {
		return;
	}
	NSString *class_name = NSStringFromClass(p_cls);
	if (class_name.length == 0) {
		return;
	}
	if (!hooked_will_connect_classes) {
		hooked_will_connect_classes = [NSMutableSet new];
	}
	@synchronized(hooked_will_connect_classes) {
		if ([hooked_will_connect_classes containsObject:class_name]) {
			return;
		}
		[hooked_will_connect_classes addObject:class_name];

		SEL orig_sel = @selector(scene:willConnectToSession:options:);
		Method orig_method = class_getInstanceMethod(p_cls, orig_sel);
		if (!orig_method) {
			IMP added_imp = imp_implementationWithBlock(
				^(id _self, UIScene *scene, UISceneSession *session, UISceneConnectionOptions *options) {
					(void)_self;
					(void)session;
					hook_scene_delegate_if_needed(scene);
					if (options) {
						capture_open_url_contexts(options.URLContexts);
					}
				}
			);
			class_addMethod(p_cls, orig_sel, added_imp, "v@:@@@");
			return;
		}

		const char *type_encoding = method_getTypeEncoding(orig_method);
		if (!type_encoding) {
			type_encoding = "v@:@@@";
		}
		SEL swizzled_sel = NSSelectorFromString(
			[NSString stringWithFormat:@"phosprite_orig_%@_scene:willConnectToSession:options:", class_name]
		);
		IMP swizzled_imp = imp_implementationWithBlock(
			^(id _self, UIScene *scene, UISceneSession *session, UISceneConnectionOptions *options) {
				hook_scene_delegate_if_needed(scene);
				if (options) {
					capture_open_url_contexts(options.URLContexts);
				}
				Method target_method = class_getInstanceMethod(p_cls, swizzled_sel);
				IMP previous_imp = target_method ? method_getImplementation(target_method) : nullptr;
				if (previous_imp) {
					((SceneWillConnectFn)previous_imp)(_self, orig_sel, scene, session, options);
				}
			}
		);

		class_addMethod(p_cls, swizzled_sel, swizzled_imp, type_encoding);
		Method swizzled_method = class_getInstanceMethod(p_cls, swizzled_sel);
		if (!swizzled_method) {
			return;
		}

		if (class_addMethod(p_cls, orig_sel, method_getImplementation(swizzled_method), type_encoding)) {
			class_replaceMethod(p_cls, swizzled_sel, method_getImplementation(orig_method), type_encoding);
		} else {
			Method own_orig_method = class_getInstanceMethod(p_cls, orig_sel);
			if (own_orig_method) {
				method_exchangeImplementations(own_orig_method, swizzled_method);
			}
		}
	}
}

static void install_app_open_url_hook_on_class(Class p_cls) {
	if (!p_cls || class_isMetaClass(p_cls)) {
		return;
	}
	NSString *class_name = NSStringFromClass(p_cls);
	if (class_name.length == 0) {
		return;
	}
	if (!hooked_app_open_url_classes) {
		hooked_app_open_url_classes = [NSMutableSet new];
	}
	@synchronized(hooked_app_open_url_classes) {
		if ([hooked_app_open_url_classes containsObject:class_name]) {
			return;
		}
		[hooked_app_open_url_classes addObject:class_name];

		SEL orig_sel = @selector(application:openURL:options:);
		Method orig_method = class_getInstanceMethod(p_cls, orig_sel);
		if (!orig_method) {
			IMP added_imp = imp_implementationWithBlock(
				^BOOL(id _self, UIApplication *app, NSURL *url, NSDictionary<UIApplicationOpenURLOptionsKey, id> *options) {
					(void)_self;
					(void)app;
					(void)options;
					if (!url || !url.isFileURL) {
						return NO;
					}
					capture_open_url(url);
					return YES;
				}
			);
			class_addMethod(p_cls, orig_sel, added_imp, "B@:@@@");
			return;
		}

		const char *type_encoding = method_getTypeEncoding(orig_method);
		if (!type_encoding) {
			type_encoding = "B@:@@@";
		}
		SEL swizzled_sel = NSSelectorFromString(
			[NSString stringWithFormat:@"phosprite_orig_%@_application:openURL:options:", class_name]
		);
		IMP swizzled_imp = imp_implementationWithBlock(
			^BOOL(id _self, UIApplication *app, NSURL *url, NSDictionary<UIApplicationOpenURLOptionsKey, id> *options) {
				BOOL handled_file = NO;
				if (url && url.isFileURL) {
					capture_open_url(url);
					handled_file = YES;
				}
				BOOL previous_handled = NO;
				Method target_method = class_getInstanceMethod(p_cls, swizzled_sel);
				IMP previous_imp = target_method ? method_getImplementation(target_method) : nullptr;
				if (previous_imp) {
					previous_handled = ((AppOpenURLFn)previous_imp)(_self, orig_sel, app, url, options);
				}
				return previous_handled || handled_file;
			}
		);

		class_addMethod(p_cls, swizzled_sel, swizzled_imp, type_encoding);
		Method swizzled_method = class_getInstanceMethod(p_cls, swizzled_sel);
		if (!swizzled_method) {
			return;
		}

		if (class_addMethod(p_cls, orig_sel, method_getImplementation(swizzled_method), type_encoding)) {
			class_replaceMethod(p_cls, swizzled_sel, method_getImplementation(orig_method), type_encoding);
		} else {
			Method own_orig_method = class_getInstanceMethod(p_cls, orig_sel);
			if (own_orig_method) {
				method_exchangeImplementations(own_orig_method, swizzled_method);
			}
		}
	}
}

static void inspect_scene_notification(NSNotification *p_notification) {
	if (!p_notification) {
		return;
	}
	if ([p_notification.object isKindOfClass:[UIScene class]]) {
		UIScene *scene = (UIScene *)p_notification.object;
		hook_scene_delegate_if_needed(scene);
	}
	for (id value in [p_notification.userInfo allValues]) {
		if ([value isKindOfClass:[UISceneConnectionOptions class]]) {
			capture_open_url_contexts(((UISceneConnectionOptions *)value).URLContexts);
		} else if ([value isKindOfClass:[UIOpenURLContext class]]) {
			capture_open_url(((UIOpenURLContext *)value).URL);
		} else if ([value isKindOfClass:[NSURL class]]) {
			capture_open_url((NSURL *)value);
		} else if ([value isKindOfClass:[NSSet class]] || [value isKindOfClass:[NSArray class]]) {
			for (id nested in value) {
				if ([nested isKindOfClass:[UIOpenURLContext class]]) {
					capture_open_url(((UIOpenURLContext *)nested).URL);
				} else if ([nested isKindOfClass:[NSURL class]]) {
					capture_open_url((NSURL *)nested);
				}
			}
		}
	}
}

static void install_scene_url_hooks() {
	Class delegate_class = [GDTApplicationDelegate class];
	install_open_url_contexts_hook_on_class(delegate_class);
	install_will_connect_hook_on_class(delegate_class);
	install_app_open_url_hook_on_class(delegate_class);

	for (NSString *candidate_name in @[@"GDTSceneDelegate", @"SwiftUI.AppSceneDelegate"]) {
		Class candidate_cls = NSClassFromString(candidate_name);
		if (candidate_cls) {
			install_open_url_contexts_hook_on_class(candidate_cls);
			install_will_connect_hook_on_class(candidate_cls);
		}
	}
}

@interface PhospriteNativeDocumentsAppDelegateService : NSObject <UIApplicationDelegate, UIWindowSceneDelegate>
@end

@implementation PhospriteNativeDocumentsAppDelegateService

- (BOOL)application:(UIApplication *)application
	openURL:(NSURL *)url
	options:(NSDictionary<UIApplicationOpenURLOptionsKey, id> *)options {
	(void)application;
	(void)options;
	if (!url || !url.isFileURL) {
		return NO;
	}
	capture_open_url(url);
	return YES;
}

- (void)scene:(UIScene *)scene
	willConnectToSession:(UISceneSession *)session
	options:(UISceneConnectionOptions *)connectionOptions {
	(void)session;
	hook_scene_delegate_if_needed(scene);
	if (connectionOptions) {
		capture_open_url_contexts(connectionOptions.URLContexts);
	}
}

- (void)scene:(UIScene *)scene openURLContexts:(NSSet<UIOpenURLContext *> *)URLContexts {
	(void)scene;
	capture_open_url_contexts(URLContexts);
}

@end

static void ensure_app_delegate_service_registered() {
	if (!app_delegate_service) {
		app_delegate_service = [PhospriteNativeDocumentsAppDelegateService new];
		[GDTApplicationDelegate addService:app_delegate_service];
	}
}

@interface PhospriteNativeDocumentsBootstrap : NSObject
@end

@implementation PhospriteNativeDocumentsBootstrap
+ (void)load {
	cold_open_paths = [NSMutableArray new];
	recent_open_in_urls = [NSMutableDictionary new];
	hooked_open_url_classes = [NSMutableSet new];
	hooked_will_connect_classes = [NSMutableSet new];
	hooked_app_open_url_classes = [NSMutableSet new];

	install_scene_url_hooks();
	ensure_app_delegate_service_registered();

	NSNotificationCenter *center = [NSNotificationCenter defaultCenter];
	scene_will_connect_observer = [center addObserverForName:UISceneWillConnectNotification
		object:nil
		queue:nil
		usingBlock:^(NSNotification *notification) {
			inspect_scene_notification(notification);
		}];
	scene_did_activate_observer = [center addObserverForName:UISceneDidActivateNotification
		object:nil
		queue:nil
		usingBlock:^(NSNotification *notification) {
			inspect_scene_notification(notification);
		}];
	app_did_finish_launching_observer = [center addObserverForName:UIApplicationDidFinishLaunchingNotification
		object:nil
		queue:nil
		usingBlock:^(NSNotification *notification) {
			id launch_url = notification.userInfo[UIApplicationLaunchOptionsURLKey];
			if ([launch_url isKindOfClass:[NSURL class]]) {
				capture_open_url((NSURL *)launch_url);
			}
			id app_delegate = [UIApplication sharedApplication].delegate;
			if (app_delegate) {
				Class app_delegate_cls = object_getClass(app_delegate);
				install_open_url_contexts_hook_on_class(app_delegate_cls);
				install_will_connect_hook_on_class(app_delegate_cls);
				install_app_open_url_hook_on_class(app_delegate_cls);
			}
			for (UIScene *scene in [UIApplication sharedApplication].connectedScenes) {
				hook_scene_delegate_if_needed(scene);
			}
		}];
}
@end

@interface PhospriteDocumentPickerDelegate : NSObject <UIDocumentPickerDelegate, UIAdaptivePresentationControllerDelegate> {
	BOOL _pickerFinishedHandled;
}
- (BOOL)tryClaimPickerSession;
@end

@implementation PhospriteDocumentPickerDelegate

- (BOOL)tryClaimPickerSession {
	@synchronized(self) {
		if (_pickerFinishedHandled) {
			return NO;
		}
		_pickerFinishedHandled = YES;
		return YES;
	}
}

- (void)documentPicker:(UIDocumentPickerViewController *)controller didPickDocumentsAtURLs:(NSArray<NSURL *> *)urls {
	(void)controller;
	if (![self tryClaimPickerSession]) {
		return;
	}
	if (urls.count == 0) {
		enqueue_picker_finished_on_main(@"files");
		return;
	}
	dispatch_group_t group = dispatch_group_create();
	NSMutableArray *results = [NSMutableArray arrayWithCapacity:urls.count];
	for (NSUInteger index = 0; index < urls.count; index++) {
		[results addObject:[NSNull null]];
		dispatch_group_enter(group);
		NSURL *url = urls[index];
		BOOL scoped = [url startAccessingSecurityScopedResource];
		dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0), ^{
			@autoreleasepool {
				NSURL *copied = copy_external_url_with_scope(url, scoped);
				@synchronized(results) {
					if (copied) {
						results[index] = copied.path;
					}
				}
			}
			dispatch_group_leave(group);
		});
	}
	dispatch_group_notify(group, dispatch_get_main_queue(), ^{
		NSMutableArray<NSString *> *paths = [NSMutableArray new];
		for (id result in results) {
			if ([result isKindOfClass:[NSString class]]) {
				[paths addObject:(NSString *)result];
			}
		}
		if (paths.count > 0) {
			enqueue_paths_on_main(paths, @"files");
		}
		if (paths.count != urls.count) {
			enqueue_error_on_main(
				@"One or more selected files could not be copied.",
				@"files_copy_failed"
			);
		}
		enqueue_picker_finished_on_main(@"files");
	});
}

- (void)documentPickerWasCancelled:(UIDocumentPickerViewController *)controller {
	(void)controller;
	if ([self tryClaimPickerSession]) {
		enqueue_picker_finished_on_main(@"files");
	}
}

- (void)presentationControllerDidDismiss:(UIPresentationController *)presentationController {
	(void)presentationController;
	if ([self tryClaimPickerSession]) {
		enqueue_picker_finished_on_main(@"files");
	}
}

@end

static void process_photo_results_serially(
	NSArray<PHPickerResult *> *p_results,
	NSUInteger p_index,
	NSMutableArray<NSString *> *p_paths,
	NSUInteger p_failed_count,
	dispatch_queue_t p_serial_queue
) {
	if (p_index >= p_results.count) {
		if (p_paths.count > 0) {
			enqueue_paths_on_main([p_paths copy], @"photos");
		}
		if (p_failed_count > 0) {
			enqueue_error_on_main(
				@"One or more selected photos could not be prepared for import.",
				@"photos_prepare_failed"
			);
		}
		enqueue_picker_finished_on_main(@"photos");
		return;
	}

	PHPickerResult *result = p_results[p_index];
	NSItemProvider *provider = result.itemProvider;
	if (![provider canLoadObjectOfClass:[UIImage class]]) {
		dispatch_async(p_serial_queue, ^{
			process_photo_results_serially(
				p_results,
				p_index + 1,
				p_paths,
				p_failed_count + 1,
				p_serial_queue
			);
		});
		return;
	}

	NSString *suggested_name = [provider.suggestedName copy];
	[provider loadObjectOfClass:[UIImage class]
		completionHandler:^(id<NSItemProviderReading> object, NSError *error) {
			dispatch_async(p_serial_queue, ^{
				NSString *saved_path = nil;
				@autoreleasepool {
					UIImage *image = [object isKindOfClass:[UIImage class]] ? (UIImage *)object : nil;
					if (image && !error) {
						NSURL *destination = write_photo_png(image, suggested_name);
						if (destination) {
							saved_path = [destination.path copy];
						}
					}
				}
				NSUInteger next_failed = p_failed_count;
				if (saved_path.length > 0) {
					[p_paths addObject:saved_path];
				} else {
					next_failed += 1;
				}
				process_photo_results_serially(
					p_results,
					p_index + 1,
					p_paths,
					next_failed,
					p_serial_queue
				);
			});
		}];
}

@interface PhospritePhotoPickerDelegate : NSObject <PHPickerViewControllerDelegate, UIAdaptivePresentationControllerDelegate> {
	BOOL _pickerFinishedHandled;
}
- (BOOL)tryClaimPickerSession;
@end

@implementation PhospritePhotoPickerDelegate

- (BOOL)tryClaimPickerSession {
	@synchronized(self) {
		if (_pickerFinishedHandled) {
			return NO;
		}
		_pickerFinishedHandled = YES;
		return YES;
	}
}

- (void)picker:(PHPickerViewController *)picker didFinishPicking:(NSArray<PHPickerResult *> *)results {
	[picker dismissViewControllerAnimated:YES completion:nil];
	if (![self tryClaimPickerSession]) {
		return;
	}
	if (results.count == 0) {
		enqueue_picker_finished_on_main(@"photos");
		return;
	}

	dispatch_queue_attr_t attr = dispatch_queue_attr_make_with_qos_class(
		DISPATCH_QUEUE_SERIAL,
		QOS_CLASS_USER_INITIATED,
		0
	);
	dispatch_queue_t serial_queue = dispatch_queue_create("com.phosprite.photo_import.serial", attr);
	NSMutableArray<NSString *> *paths = [NSMutableArray arrayWithCapacity:results.count];
	dispatch_async(serial_queue, ^{
		process_photo_results_serially(results, 0, paths, 0, serial_queue);
	});
}

- (void)presentationControllerDidDismiss:(UIPresentationController *)presentationController {
	(void)presentationController;
	if ([self tryClaimPickerSession]) {
		enqueue_picker_finished_on_main(@"photos");
	}
}

@end

static bool present_document_picker() {
	UIViewController *controller = top_view_controller();
	if (!controller) {
		return false;
	}

	NSMutableArray<UTType *> *types = [NSMutableArray new];
	for (NSString *extension in @[
		@"pxo", @"ase", @"aseprite", @"gif", @"apng", @"psd", @"kra", @"ora",
		@"png", @"bmp", @"hdr", @"jpg", @"jpeg", @"svg", @"tga", @"webp", @"exr"
	]) {
		UTType *type = [UTType typeWithFilenameExtension:extension];
		if (type && ![types containsObject:type]) {
			[types addObject:type];
		}
	}
	if (types.count == 0) {
		[types addObject:UTTypeData];
	}

	UIDocumentPickerViewController *picker =
		[[UIDocumentPickerViewController alloc] initForOpeningContentTypes:types asCopy:NO];
	picker.allowsMultipleSelection = YES;
	PhospriteDocumentPickerDelegate *delegate = [PhospriteDocumentPickerDelegate new];
	document_picker_delegate = delegate;
	picker.delegate = delegate;
	picker.presentationController.delegate = delegate;
	[controller presentViewController:picker animated:YES completion:nil];
	if (picker.presentationController) {
		picker.presentationController.delegate = delegate;
	}
	return true;
}

static bool present_photo_picker() {
	UIViewController *controller = top_view_controller();
	if (!controller) {
		return false;
	}

	PHPickerConfiguration *configuration = [[PHPickerConfiguration alloc] init];
	configuration.filter = [PHPickerFilter imagesFilter];
	configuration.selectionLimit = 16;
	PHPickerViewController *picker =
		[[PHPickerViewController alloc] initWithConfiguration:configuration];
	PhospritePhotoPickerDelegate *delegate = [PhospritePhotoPickerDelegate new];
	photo_picker_delegate = delegate;
	picker.delegate = delegate;
	picker.presentationController.delegate = delegate;
	[controller presentViewController:picker animated:YES completion:nil];
	if (picker.presentationController) {
		picker.presentationController.delegate = delegate;
	}
	return true;
}

static bool present_share_file_on_main(NSURL *p_file_url, NSString *p_title) {
	UIViewController *controller = top_view_controller();
	if (!controller || !controller.view) {
		return false;
	}

	UIActivityViewController *activity_controller =
		[[UIActivityViewController alloc] initWithActivityItems:@[p_file_url]
			applicationActivities:nil];
	if (p_title.length > 0) {
		activity_controller.title = p_title;
	}

	UIPopoverPresentationController *popover = activity_controller.popoverPresentationController;
	if (popover) {
		UIView *source_view = controller.view;
		popover.sourceView = source_view;
		CGRect bounds = source_view.bounds;
		popover.sourceRect = CGRectMake(CGRectGetMidX(bounds), CGRectGetMidY(bounds), 1.0, 1.0);
		popover.permittedArrowDirections = 0;
	}

	activity_controller.completionWithItemsHandler = ^(
		UIActivityType _Nullable activity_type,
		BOOL completed,
		NSArray *_Nullable returned_items,
		NSError *_Nullable activity_error
	) {
		(void)returned_items;
		PhospriteNativeDocuments *bridge = PhospriteNativeDocuments::get_singleton();
		if (!bridge) {
			return;
		}
		if (activity_error != nil) {
			NSString *message = activity_error.localizedDescription ?: @"Share failed.";
			bridge->notify_share_failed(to_godot_string(message));
		} else if (completed) {
			NSString *type_name = activity_type ?: @"";
			bridge->notify_share_completed(to_godot_string(type_name));
		} else {
			bridge->notify_share_canceled();
		}
	};

	[controller presentViewController:activity_controller animated:YES completion:nil];
	return true;
}

static bool share_native_file(NSString *p_path, NSString *p_title) {
	if (p_path.length == 0 || ![[NSFileManager defaultManager] fileExistsAtPath:p_path]) {
		return false;
	}
	NSURL *file_url = [NSURL fileURLWithPath:p_path];
	if (!file_url) {
		return false;
	}
	if ([NSThread isMainThread]) {
		return present_share_file_on_main(file_url, p_title);
	}
	NSString *copied_title = [p_title copy];
	dispatch_async(dispatch_get_main_queue(), ^{
		if (!present_share_file_on_main(file_url, copied_title)) {
			PhospriteNativeDocuments *bridge = PhospriteNativeDocuments::get_singleton();
			if (bridge) {
				bridge->notify_share_failed(String("Unable to present the iOS share sheet."));
			}
		}
	});
	return true;
}

static bool reveal_in_files_on_main(NSURL *p_file_url) {
	NSString *absolute = p_file_url.absoluteString;
	if ([absolute hasPrefix:@"file://"]) {
		NSString *shared = [absolute stringByReplacingCharactersInRange:NSMakeRange(0, 7)
			withString:@"shareddocuments://"];
		NSURL *files_url = [NSURL URLWithString:shared];
		if (files_url && [[UIApplication sharedApplication] canOpenURL:files_url]) {
			[[UIApplication sharedApplication] openURL:files_url
				options:@{}
				completionHandler:^(BOOL success) {
					if (!success && !present_share_file_on_main(p_file_url, p_file_url.lastPathComponent)) {
						enqueue_error_on_main(
							@"Files could not reveal the requested project.",
							@"reveal_in_files_failed"
						);
					}
				}];
			return true;
		}
	}
	return present_share_file_on_main(p_file_url, p_file_url.lastPathComponent);
}

static bool reveal_in_files(NSString *p_path) {
	if (p_path.length == 0 || ![[NSFileManager defaultManager] fileExistsAtPath:p_path]) {
		return false;
	}
	NSURL *file_url = [NSURL fileURLWithPath:p_path];
	if (!file_url) {
		return false;
	}
	if ([NSThread isMainThread]) {
		return reveal_in_files_on_main(file_url);
	}
	dispatch_async(dispatch_get_main_queue(), ^{
		if (!reveal_in_files_on_main(file_url)) {
			enqueue_error_on_main(
				@"Files could not reveal the requested project.",
				@"reveal_in_files_failed"
			);
		}
	});
	return true;
}

static bool cleanup_temp_path(NSString *p_path) {
	if (p_path.length == 0 || [p_path containsString:@".."]) {
		return false;
	}
	NSString *root = import_root_url().path.stringByResolvingSymlinksInPath.stringByStandardizingPath;
	NSString *path = p_path.stringByResolvingSymlinksInPath.stringByStandardizingPath;
	NSString *root_prefix = [root stringByAppendingString:@"/"];
	if (![path hasPrefix:root_prefix]) {
		return false;
	}
	NSURL *file_url = [NSURL fileURLWithPath:path];
	NSURL *folder = [file_url URLByDeletingLastPathComponent];
	NSString *folder_path = folder.path.stringByResolvingSymlinksInPath.stringByStandardizingPath;
	if ([folder_path isEqualToString:root] || ![folder_path hasPrefix:root_prefix]) {
		return false;
	}
	return [[NSFileManager defaultManager] removeItemAtURL:folder error:nil];
}

void PhospriteNativeDocuments::_emit_share_completed(const String &p_activity_type) {
	emit_signal(StringName("share_completed"), p_activity_type);
}

void PhospriteNativeDocuments::_emit_share_canceled() {
	emit_signal(StringName("share_canceled"));
}

void PhospriteNativeDocuments::_emit_share_failed(const String &p_message) {
	emit_signal(StringName("share_failed"), p_message);
}

void PhospriteNativeDocuments::_bind_methods() {
	ClassDB::bind_method(D_METHOD("present_document_picker"), &PhospriteNativeDocuments::present_document_picker);
	ClassDB::bind_method(D_METHOD("present_photo_picker"), &PhospriteNativeDocuments::present_photo_picker);
	ClassDB::bind_method(D_METHOD("share_file", "path", "title"), &PhospriteNativeDocuments::share_file, DEFVAL(String()));
	ClassDB::bind_method(D_METHOD("reveal_in_files", "path"), &PhospriteNativeDocuments::reveal_in_files);
	ClassDB::bind_method(D_METHOD("cleanup_temp_file", "path"), &PhospriteNativeDocuments::cleanup_temp_file);
	ClassDB::bind_method(D_METHOD("get_pending_event_count"), &PhospriteNativeDocuments::get_pending_event_count);
	ClassDB::bind_method(D_METHOD("pop_event"), &PhospriteNativeDocuments::pop_event);
	ClassDB::bind_method(D_METHOD("_emit_share_completed", "activity_type"), &PhospriteNativeDocuments::_emit_share_completed);
	ClassDB::bind_method(D_METHOD("_emit_share_canceled"), &PhospriteNativeDocuments::_emit_share_canceled);
	ClassDB::bind_method(D_METHOD("_emit_share_failed", "message"), &PhospriteNativeDocuments::_emit_share_failed);

	ADD_SIGNAL(MethodInfo("share_completed", PropertyInfo(Variant::STRING, "activity_type")));
	ADD_SIGNAL(MethodInfo("share_canceled"));
	ADD_SIGNAL(MethodInfo("share_failed", PropertyInfo(Variant::STRING, "message")));
}

PhospriteNativeDocuments *PhospriteNativeDocuments::get_singleton() {
	return singleton;
}

bool PhospriteNativeDocuments::present_document_picker() {
	return ::present_document_picker();
}

bool PhospriteNativeDocuments::present_photo_picker() {
	return ::present_photo_picker();
}

bool PhospriteNativeDocuments::share_file(const String &p_path, const String &p_title) {
	return ::share_native_file(to_ns_string(p_path), to_ns_string(p_title));
}

bool PhospriteNativeDocuments::reveal_in_files(const String &p_path) {
	return ::reveal_in_files(to_ns_string(p_path));
}

bool PhospriteNativeDocuments::cleanup_temp_file(const String &p_path) {
	return ::cleanup_temp_path(to_ns_string(p_path));
}

int PhospriteNativeDocuments::get_pending_event_count() const {
	return pending_events.size();
}

Dictionary PhospriteNativeDocuments::pop_event() {
	if (pending_events.is_empty()) {
		return Dictionary();
	}
	Dictionary event = pending_events[0];
	pending_events.remove_at(0);
	return event;
}

void PhospriteNativeDocuments::enqueue_paths(const PackedStringArray &p_paths, const String &p_source) {
	Dictionary event;
	event["type"] = "paths";
	event["source"] = p_source;
	event["paths"] = p_paths;
	pending_events.push_back(event);
}

void PhospriteNativeDocuments::enqueue_error(const String &p_message, const String &p_code) {
	Dictionary event;
	event["type"] = "error";
	event["message"] = p_message;
	if (!p_code.is_empty()) {
		event["code"] = p_code;
	}
	pending_events.push_back(event);
}

void PhospriteNativeDocuments::enqueue_picker_finished(const String &p_source) {
	Dictionary event;
	event["type"] = "picker_finished";
	event["source"] = p_source;
	pending_events.push_back(event);
}

void PhospriteNativeDocuments::notify_share_completed(const String &p_activity_type) {
	call_deferred(StringName("_emit_share_completed"), p_activity_type);
}

void PhospriteNativeDocuments::notify_share_canceled() {
	call_deferred(StringName("_emit_share_canceled"));
}

void PhospriteNativeDocuments::notify_share_failed(const String &p_message) {
	call_deferred(StringName("_emit_share_failed"), p_message);
}

PhospriteNativeDocuments::PhospriteNativeDocuments() {
	singleton = this;
	phosprite_native_documents_initialize();
}

PhospriteNativeDocuments::~PhospriteNativeDocuments() {
	phosprite_native_documents_shutdown();
	if (singleton == this) {
		singleton = nullptr;
	}
}

void phosprite_native_documents_initialize() {
	purge_stale_import_temp_directories();
	if (!document_picker_delegate) {
		document_picker_delegate = [PhospriteDocumentPickerDelegate new];
	}
	if (!photo_picker_delegate) {
		photo_picker_delegate = [PhospritePhotoPickerDelegate new];
	}
	ensure_app_delegate_service_registered();

	dispatch_async(dispatch_get_main_queue(), ^{
		for (UIScene *scene in [UIApplication sharedApplication].connectedScenes) {
			hook_scene_delegate_if_needed(scene);
		}
	});

	NSArray<NSString *> *paths = nil;
	if (cold_open_paths) {
		@synchronized(cold_open_paths) {
			if (cold_open_paths.count > 0) {
				paths = [cold_open_paths copy];
				[cold_open_paths removeAllObjects];
			}
		}
	}
	if (paths.count > 0) {
		enqueue_paths_on_main(paths, @"open_in");
	}
}

void phosprite_native_documents_shutdown() {
	document_picker_delegate = nil;
	photo_picker_delegate = nil;
}
