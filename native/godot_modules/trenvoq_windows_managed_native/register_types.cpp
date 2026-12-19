#include "register_types.h"
#include "managed_inventory.h"
#include "release_trust.h"

#include "core/config/engine.h"
#include "core/object/class_db.h"
#include "core/os/memory.h"
#include "core/variant/dictionary.h"

class TrenvoqWindowsManagedNative : public Object {
	GDCLASS(TrenvoqWindowsManagedNative, Object);

protected:
	static void _bind_methods() {
		ClassDB::bind_method(D_METHOD("managed_update_ready"), &TrenvoqWindowsManagedNative::managed_update_ready);
		ClassDB::bind_method(D_METHOD("scan_managed_install"), &TrenvoqWindowsManagedNative::scan_managed_install);
		ClassDB::bind_method(D_METHOD("verify_release_signature", "raw", "signature"), &TrenvoqWindowsManagedNative::verify_release_signature);
	}

public:
	bool managed_update_ready() const { return false; }
	Dictionary scan_managed_install() const { return trenvoq_managed_inventory::scan_own_install(); }
	bool verify_release_signature(const PackedByteArray &p_raw, const PackedByteArray &p_signature) const {
		return trenvoq_release_trust::verify_detached_signature(p_raw, p_signature);
	}
};

static TrenvoqWindowsManagedNative *managed_native = nullptr;

void initialize_trenvoq_windows_managed_native_module(ModuleInitializationLevel p_level) {
	if (p_level != MODULE_INITIALIZATION_LEVEL_SCENE) {
		return;
	}
	Engine *engine = Engine::get_singleton();
	if (!engine || managed_native || engine->has_singleton("TrenvoqWindowsManagedNative") ||
			ClassDB::class_exists("TrenvoqWindowsManagedNative")) {
		return;
	}

	// Script may call the singleton but cannot construct this native class.
	GDREGISTER_ABSTRACT_CLASS(TrenvoqWindowsManagedNative);
	managed_native = memnew(TrenvoqWindowsManagedNative);
	engine->add_singleton(Engine::Singleton("TrenvoqWindowsManagedNative", managed_native, "TrenvoqWindowsManagedNative"));
}

void uninitialize_trenvoq_windows_managed_native_module(ModuleInitializationLevel p_level) {
	if (p_level == MODULE_INITIALIZATION_LEVEL_SCENE && managed_native) {
		Engine *engine = Engine::get_singleton();
		if (engine && engine->has_singleton("TrenvoqWindowsManagedNative") &&
				engine->get_singleton_object("TrenvoqWindowsManagedNative") == managed_native) {
			engine->remove_singleton("TrenvoqWindowsManagedNative");
		}
		memdelete(managed_native);
		managed_native = nullptr;
	}
}
