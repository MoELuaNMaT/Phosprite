#ifndef PHOSPRITE_POINTER_IDENTITY_H
#define PHOSPRITE_POINTER_IDENTITY_H

#include "core/object/class_db.h"
#include "core/variant/dictionary.h"

class PhospritePointerIdentity : public Object {
	GDCLASS(PhospritePointerIdentity, Object);

public:
	enum PointerKind {
		POINTER_UNKNOWN = 0,
		POINTER_PENCIL = 1,
		POINTER_DIRECT = 2,
		POINTER_INDIRECT = 3,
	};

private:
	struct BeginInfo {
		int kind = POINTER_UNKNOWN;
		float major_radius = 0.0f;
	};

	static constexpr int MAX_TOUCHES = 32;
	static constexpr int QUEUE_CAPACITY = 8;
	static PhospritePointerIdentity *singleton;
	BeginInfo queue[MAX_TOUCHES][QUEUE_CAPACITY] = {};
	int head[MAX_TOUCHES] = {};
	int tail[MAX_TOUCHES] = {};
	int count[MAX_TOUCHES] = {};
	bool canceled_touches[MAX_TOUCHES] = {};
	bool all_touches_cleared = false;

	static void _bind_methods();

public:
	static PhospritePointerIdentity *get_singleton();

	Dictionary consume_begin_info(int p_touch_id);
	Dictionary peek_begin_info(int p_touch_id) const;
	bool consume_canceled_touch(int p_touch_id);
	bool is_touch_canceled(int p_touch_id) const;
	bool consume_all_touches_cleared();
	bool has_all_touches_cleared() const;
	void clear_pending();
	void enqueue_begin_info(int p_touch_id, int p_kind, float p_major_radius);
	void mark_touch_ended(int p_touch_id);
	void mark_touch_canceled(int p_touch_id);
	void mark_all_touches_cleared();

	PhospritePointerIdentity();
	~PhospritePointerIdentity();
};

VARIANT_ENUM_CAST(PhospritePointerIdentity::PointerKind);

void phosprite_pointer_identity_install_touch_hook();
void phosprite_pointer_identity_uninstall_touch_hook();

#endif // PHOSPRITE_POINTER_IDENTITY_H
