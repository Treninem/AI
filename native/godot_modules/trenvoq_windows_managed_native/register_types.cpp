#include "register_types.h"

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
	}

public:
	bool managed_update_ready() const { return false; }
	Dictionary scan_managed_install() const { return Dictionary(); }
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
