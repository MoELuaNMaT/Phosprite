#import <UIKit/UIKit.h>
#import <objc/message.h>
#import <objc/runtime.h>

#include "phosprite_pointer_identity.h"

PhospritePointerIdentity *PhospritePointerIdentity::singleton = nullptr;

namespace {
using TouchesHandlerFn = void (*)(id, SEL, NSSet *, UIEvent *);
using GetTouchIdFn = int (*)(id, SEL, UITouch *);

TouchesHandlerFn original_touches_began = nullptr;
TouchesHandlerFn original_touches_ended = nullptr;
TouchesHandlerFn original_touches_cancelled = nullptr;
Class hooked_view_class = Nil;

int pointer_kind_for_touch(UITouch *p_touch) {
	switch (p_touch.type) {
		case UITouchTypePencil:
			return PhospritePointerIdentity::POINTER_PENCIL;
		case UITouchTypeDirect:
			return PhospritePointerIdentity::POINTER_DIRECT;
		default:
			return PhospritePointerIdentity::POINTER_INDIRECT;
	}
}

void phosprite_touches_began(id p_self, SEL p_cmd, NSSet *p_touches, UIEvent *p_event) {
	PhospritePointerIdentity *bridge = PhospritePointerIdentity::get_singleton();
	SEL get_touch_id_selector = NSSelectorFromString(@"getTouchIDForTouch:");
	if (bridge && [p_self respondsToSelector:get_touch_id_selector]) {
		GetTouchIdFn get_touch_id = reinterpret_cast<GetTouchIdFn>(objc_msgSend);
		for (UITouch *touch in p_touches) {
			// Allocate/reuse the exact touch id Godot will use, then publish identity
			// before the original handler can deliver InputEventScreenTouch to GDScript.
			int touch_id = get_touch_id(p_self, get_touch_id_selector, touch);
			if (touch_id < 0) {
				continue;
			}
			bridge->enqueue_begin_info(touch_id, pointer_kind_for_touch(touch), touch.majorRadius);
		}
	}

	if (original_touches_began) {
		original_touches_began(p_self, p_cmd, p_touches, p_event);
	}
}

void phosprite_touches_ended(id p_self, SEL p_cmd, NSSet *p_touches, UIEvent *p_event) {
	PhospritePointerIdentity *bridge = PhospritePointerIdentity::get_singleton();
	SEL get_touch_id_selector = NSSelectorFromString(@"getTouchIDForTouch:");
	if (bridge && [p_self respondsToSelector:get_touch_id_selector]) {
		GetTouchIdFn get_touch_id = reinterpret_cast<GetTouchIdFn>(objc_msgSend);
		for (UITouch *touch in p_touches) {
			int touch_id = get_touch_id(p_self, get_touch_id_selector, touch);
			if (touch_id < 0) {
				continue;
			}
			bridge->mark_touch_ended(touch_id);
		}
	}

	if (original_touches_ended) {
		original_touches_ended(p_self, p_cmd, p_touches, p_event);
	}
}

void phosprite_touches_cancelled(id p_self, SEL p_cmd, NSSet *p_touches, UIEvent *p_event) {
	PhospritePointerIdentity *bridge = PhospritePointerIdentity::get_singleton();
	SEL get_touch_id_selector = NSSelectorFromString(@"getTouchIDForTouch:");
	if (bridge) {
		if ([p_self respondsToSelector:get_touch_id_selector]) {
			GetTouchIdFn get_touch_id = reinterpret_cast<GetTouchIdFn>(objc_msgSend);
			for (UITouch *touch in p_touches) {
				int touch_id = get_touch_id(p_self, get_touch_id_selector, touch);
				if (touch_id < 0) {
					continue;
				}
				bridge->mark_touch_canceled(touch_id);
			}
		}
		// GDTView invokes [self clearTouches] at the end of touchesCancelled:withEvent:,
		// resetting all active touch slots without emitting release events for remaining contacts.
		bridge->mark_all_touches_cleared();
	}

	if (original_touches_cancelled) {
		original_touches_cancelled(p_self, p_cmd, p_touches, p_event);
	}
}
} // namespace

void PhospritePointerIdentity::_bind_methods() {
	ClassDB::bind_method(D_METHOD("consume_begin_info", "touch_id"), &PhospritePointerIdentity::consume_begin_info);
	ClassDB::bind_method(D_METHOD("peek_begin_info", "touch_id"), &PhospritePointerIdentity::peek_begin_info);
	ClassDB::bind_method(D_METHOD("consume_canceled_touch", "touch_id"), &PhospritePointerIdentity::consume_canceled_touch);
	ClassDB::bind_method(D_METHOD("is_touch_canceled", "touch_id"), &PhospritePointerIdentity::is_touch_canceled);
	ClassDB::bind_method(D_METHOD("consume_all_touches_cleared"), &PhospritePointerIdentity::consume_all_touches_cleared);
	ClassDB::bind_method(D_METHOD("has_all_touches_cleared"), &PhospritePointerIdentity::has_all_touches_cleared);
	ClassDB::bind_method(D_METHOD("clear_pending"), &PhospritePointerIdentity::clear_pending);

	BIND_ENUM_CONSTANT(POINTER_UNKNOWN);
	BIND_ENUM_CONSTANT(POINTER_PENCIL);
	BIND_ENUM_CONSTANT(POINTER_DIRECT);
	BIND_ENUM_CONSTANT(POINTER_INDIRECT);
}

PhospritePointerIdentity *PhospritePointerIdentity::get_singleton() {
	return singleton;
}

Dictionary PhospritePointerIdentity::consume_begin_info(int p_touch_id) {
	Dictionary result;
	if (p_touch_id < 0 || p_touch_id >= MAX_TOUCHES || count[p_touch_id] <= 0) {
		return result;
	}
	int read_idx = head[p_touch_id];
	BeginInfo info = queue[p_touch_id][read_idx];
	head[p_touch_id] = (read_idx + 1) % QUEUE_CAPACITY;
	count[p_touch_id]--;
	if (count[p_touch_id] == 0) {
		head[p_touch_id] = 0;
		tail[p_touch_id] = 0;
	}
	result["kind"] = info.kind;
	result["major_radius"] = info.major_radius;
	return result;
}

Dictionary PhospritePointerIdentity::peek_begin_info(int p_touch_id) const {
	Dictionary result;
	if (p_touch_id < 0 || p_touch_id >= MAX_TOUCHES || count[p_touch_id] <= 0) {
		return result;
	}
	BeginInfo info = queue[p_touch_id][head[p_touch_id]];
	result["kind"] = info.kind;
	result["major_radius"] = info.major_radius;
	return result;
}

bool PhospritePointerIdentity::consume_canceled_touch(int p_touch_id) {
	if (p_touch_id < 0 || p_touch_id >= MAX_TOUCHES || !canceled_touches[p_touch_id]) {
		return false;
	}
	canceled_touches[p_touch_id] = false;
	return true;
}

bool PhospritePointerIdentity::is_touch_canceled(int p_touch_id) const {
	if (p_touch_id < 0 || p_touch_id >= MAX_TOUCHES) {
		return false;
	}
	return canceled_touches[p_touch_id];
}

bool PhospritePointerIdentity::consume_all_touches_cleared() {
	bool was_cleared = all_touches_cleared;
	all_touches_cleared = false;
	return was_cleared;
}

bool PhospritePointerIdentity::has_all_touches_cleared() const {
	return all_touches_cleared;
}

void PhospritePointerIdentity::clear_pending() {
	for (int i = 0; i < MAX_TOUCHES; i++) {
		head[i] = 0;
		tail[i] = 0;
		count[i] = 0;
		canceled_touches[i] = false;
	}
	all_touches_cleared = false;
}

void PhospritePointerIdentity::enqueue_begin_info(int p_touch_id, int p_kind, float p_major_radius) {
	if (p_touch_id < 0 || p_touch_id >= MAX_TOUCHES) {
		return;
	}
	if (count[p_touch_id] >= QUEUE_CAPACITY) {
		head[p_touch_id] = (head[p_touch_id] + 1) % QUEUE_CAPACITY;
		count[p_touch_id] = QUEUE_CAPACITY - 1;
	}
	int write_idx = tail[p_touch_id];
	queue[p_touch_id][write_idx].kind = p_kind;
	queue[p_touch_id][write_idx].major_radius = p_major_radius;
	tail[p_touch_id] = (write_idx + 1) % QUEUE_CAPACITY;
	count[p_touch_id]++;
	canceled_touches[p_touch_id] = false;
}

void PhospritePointerIdentity::mark_touch_ended(int p_touch_id) {
	if (p_touch_id < 0 || p_touch_id >= MAX_TOUCHES) {
		return;
	}
	// Preserve unconsumed begin entries in FIFO order so a fast tap+release followed
	// by an Apple Pencil reuse on the same touch_id within the same frame keeps both
	// identities ordered for GDScript consumption.
	canceled_touches[p_touch_id] = false;
}

void PhospritePointerIdentity::mark_touch_canceled(int p_touch_id) {
	if (p_touch_id < 0 || p_touch_id >= MAX_TOUCHES) {
		return;
	}
	head[p_touch_id] = 0;
	tail[p_touch_id] = 0;
	count[p_touch_id] = 0;
	canceled_touches[p_touch_id] = true;
}

void PhospritePointerIdentity::mark_all_touches_cleared() {
	for (int i = 0; i < MAX_TOUCHES; i++) {
		head[i] = 0;
		tail[i] = 0;
		count[i] = 0;
	}
	all_touches_cleared = true;
}

PhospritePointerIdentity::PhospritePointerIdentity() {
	singleton = this;
	phosprite_pointer_identity_install_touch_hook();
}

PhospritePointerIdentity::~PhospritePointerIdentity() {
	phosprite_pointer_identity_uninstall_touch_hook();
	if (singleton == this) {
		singleton = nullptr;
	}
}

void phosprite_pointer_identity_install_touch_hook() {
	if (hooked_view_class != Nil) {
		return;
	}
	Class view_class = NSClassFromString(@"GDTView");
	if (view_class == Nil) {
		return;
	}
	Method began_method = class_getInstanceMethod(view_class, @selector(touchesBegan:withEvent:));
	if (!began_method) {
		return;
	}
	original_touches_began = reinterpret_cast<TouchesHandlerFn>(
		method_getImplementation(began_method)
	);
	method_setImplementation(began_method, reinterpret_cast<IMP>(phosprite_touches_began));

	Method ended_method = class_getInstanceMethod(view_class, @selector(touchesEnded:withEvent:));
	if (ended_method) {
		original_touches_ended = reinterpret_cast<TouchesHandlerFn>(
			method_getImplementation(ended_method)
		);
		method_setImplementation(ended_method, reinterpret_cast<IMP>(phosprite_touches_ended));
	}

	Method cancelled_method = class_getInstanceMethod(
		view_class, @selector(touchesCancelled:withEvent:)
	);
	if (cancelled_method) {
		original_touches_cancelled = reinterpret_cast<TouchesHandlerFn>(
			method_getImplementation(cancelled_method)
		);
		method_setImplementation(
			cancelled_method, reinterpret_cast<IMP>(phosprite_touches_cancelled)
		);
	}

	hooked_view_class = view_class;
}

void phosprite_pointer_identity_uninstall_touch_hook() {
	if (hooked_view_class == Nil) {
		return;
	}
	if (original_touches_began) {
		Method began_method = class_getInstanceMethod(
			hooked_view_class, @selector(touchesBegan:withEvent:)
		);
		if (
			began_method &&
			method_getImplementation(began_method) == reinterpret_cast<IMP>(phosprite_touches_began)
		) {
			method_setImplementation(
				began_method, reinterpret_cast<IMP>(original_touches_began)
			);
		}
	}
	if (original_touches_ended) {
		Method ended_method = class_getInstanceMethod(
			hooked_view_class, @selector(touchesEnded:withEvent:)
		);
		if (
			ended_method &&
			method_getImplementation(ended_method) == reinterpret_cast<IMP>(phosprite_touches_ended)
		) {
			method_setImplementation(
				ended_method, reinterpret_cast<IMP>(original_touches_ended)
			);
		}
	}
	if (original_touches_cancelled) {
		Method cancelled_method = class_getInstanceMethod(
			hooked_view_class, @selector(touchesCancelled:withEvent:)
		);
		if (
			cancelled_method &&
			method_getImplementation(cancelled_method) ==
				reinterpret_cast<IMP>(phosprite_touches_cancelled)
		) {
			method_setImplementation(
				cancelled_method, reinterpret_cast<IMP>(original_touches_cancelled)
			);
		}
	}
	hooked_view_class = Nil;
	original_touches_began = nullptr;
	original_touches_ended = nullptr;
	original_touches_cancelled = nullptr;
}
