/*
 * Native service ABI registration, intentionally disabled.
 * Compile against the exact official host-generated GDExtension interface and
 * the verified numerical ABI constants from its extension_api.json.
 * No filesystem, network, updater helper execution, or test-ready switch.
 */
#include "gdextension_interface.h"
#include "trenvoq_provider_abi.h"
#include <stddef.h>

#if defined(_WIN32)
#define TQ_EXPORT __declspec(dllexport)
#else
#define TQ_EXPORT __attribute__((visibility("default")))
#endif

typedef union { void *p; uint64_t align; unsigned char data[TQ_STRINGNAME_SIZE]; } Name;
typedef union { void *p; uint64_t align; unsigned char data[TQ_STRING_SIZE]; } String;
typedef union { void *p; uint64_t align; unsigned char data[TQ_DICTIONARY_SIZE]; } Dict;

static GDExtensionClassLibraryPtr library;
static GDExtensionObjectPtr native_provider;
static GDExtensionObjectPtr engine;
static GDExtensionMethodBindPtr registry_add, registry_remove, registry_has, postinitialize;
static Name service_name, object_name;

static GDExtensionInterfaceStringNameNewWithUtf8Chars new_name;
static GDExtensionInterfaceStringNewWithUtf8Chars new_string;
static GDExtensionInterfaceVariantGetPtrDestructor get_destructor;
static GDExtensionInterfaceVariantGetPtrConstructor get_constructor;
static GDExtensionInterfaceGetVariantFromTypeConstructor get_variant_from;
static GDExtensionInterfaceVariantDestroy variant_destroy;
static GDExtensionInterfaceClassdbRegisterExtensionClass4 register_class;
static GDExtensionInterfaceClassdbRegisterExtensionClassMethod register_method;
static GDExtensionInterfaceClassdbUnregisterExtensionClass unregister_class;
static GDExtensionInterfaceClassdbConstructObject2 construct_base;
static GDExtensionInterfaceClassdbGetMethodBind get_method;
static GDExtensionInterfaceClassdbGetClassTag get_class_tag;
static GDExtensionInterfaceObjectSetInstance bind_instance;
static GDExtensionInterfaceObjectMethodBindPtrcall ptrcall;
static GDExtensionInterfaceGlobalGetSingleton get_singleton;
static GDExtensionInterfaceObjectDestroy destroy_object;
static GDExtensionInterfacePrintError print_error;
static GDExtensionPtrConstructor dict_create;
static GDExtensionPtrDestructor dict_destroy, name_destroy, string_destroy;
static GDExtensionVariantFromTypeConstructorFunc bool_to_variant, dict_to_variant;

static GDExtensionMethodBindPtr method(const char *class_name, const char *name, uint64_t hash) {
    Name type, meth;
    GDExtensionMethodBindPtr result;
    new_name(&type,class_name);
    new_name(&meth,name);
    result = get_method(&type,&meth,(GDExtensionInt)hash);
    name_destroy(&meth);
    name_destroy(&type);
    return result;
}

static GDExtensionObjectPtr create_instance(void *unused, GDExtensionBool notify) {
    GDExtensionObjectPtr provider = construct_base(&object_name);
    (void)unused;
    if (provider) {
        bind_instance(provider,&service_name,provider);
        if (notify) {
            int64_t code = 0; /* Object.NOTIFICATION_POSTINITIALIZE */
            GDExtensionBool reversed = 0;
            const GDExtensionConstTypePtr args[] = {&code,&reversed};
            ptrcall(postinitialize,provider,args,NULL);
        }
    }
    return provider;
}

static void free_instance(void *unused, GDExtensionClassInstancePtr object) {
    (void)unused; (void)object; /* no independent allocation */
}

static void ready_call(void *unused,GDExtensionClassInstancePtr instance,const GDExtensionConstVariantPtr *args,
                       GDExtensionInt argc,GDExtensionVariantPtr result,GDExtensionCallError *error) {
    GDExtensionBool off = 0;
    (void)unused; (void)instance; (void)args;
    error->error = argc ? GDEXTENSION_CALL_ERROR_TOO_MANY_ARGUMENTS : GDEXTENSION_CALL_OK;
    error->argument = 0; error->expected = 0;
    variant_destroy(result);
    bool_to_variant(result,&off);
}
static void ready_ptrcall(void *unused,GDExtensionClassInstancePtr instance,const GDExtensionConstTypePtr *args,GDExtensionTypePtr result) {
    (void)unused; (void)instance; (void)args;
    *(GDExtensionBool *)result = 0;
}
static void scan_call(void *unused,GDExtensionClassInstancePtr instance,const GDExtensionConstVariantPtr *args,
                      GDExtensionInt argc,GDExtensionVariantPtr result,GDExtensionCallError *error) {
    Dict empty;
    (void)unused; (void)instance; (void)args;
    error->error = argc ? GDEXTENSION_CALL_ERROR_TOO_MANY_ARGUMENTS : GDEXTENSION_CALL_OK;
    error->argument = 0; error->expected = 0;
    dict_create(&empty,NULL);
    variant_destroy(result);
    dict_to_variant(result,&empty);
    dict_destroy(&empty);
}
static void scan_ptrcall(void *unused,GDExtensionClassInstancePtr instance,const GDExtensionConstTypePtr *args,GDExtensionTypePtr result) {
    (void)unused; (void)instance; (void)args;
    dict_destroy(result);
    dict_create(result,NULL);
}
static void add_method(const char *name, GDExtensionVariantType result_type,
                       GDExtensionClassMethodCall call, GDExtensionClassMethodPtrCall typed) {
    Name id, empty;
    String hint;
    GDExtensionPropertyInfo result = {0};
    GDExtensionClassMethodInfo info = {0};
    new_name(&id,name);
    new_name(&empty,"");
    new_string(&hint,"");
    result.type = result_type;
    result.name = &empty; result.class_name = &empty; result.hint_string = &hint;
    result.usage = 6; /* PROPERTY_USAGE_DEFAULT = STORAGE | EDITOR */
    info.name = &id; info.method_flags = GDEXTENSION_METHOD_FLAG_NORMAL;
    info.call_func = call; info.ptrcall_func = typed;
    info.has_return_value = 1; info.return_value_info = &result;
    register_method(library,&service_name,&info);
    string_destroy(&hint);
    name_destroy(&empty);
    name_destroy(&id);
}

static void initialize(void *unused,GDExtensionInitializationLevel level) {
    Name engine_name;
    GDExtensionClassCreationInfo4 type = {0};
    (void)unused;
    if (level != GDEXTENSION_INITIALIZATION_SCENE) return;
    new_name(&engine_name,"Engine");
    engine = get_singleton(&engine_name);
    name_destroy(&engine_name);
    registry_add = method("Engine","register_singleton",TQ_REGISTER_HASH);
    registry_remove = method("Engine","unregister_singleton",TQ_UNREGISTER_HASH);
    registry_has = method("Engine","has_singleton",TQ_HAS_HASH);
    postinitialize = method("Object","notification",TQ_NOTIFICATION_HASH);
    if (!engine || !registry_add || !registry_remove || !registry_has || !postinitialize) {
        print_error("Native managed ABI does not match the host","initialize",__FILE__,__LINE__,0);
        return;
    }
    new_name(&object_name,"Object");
    new_name(&service_name,"TrenvoqWindowsManagedNative");
    {
        GDExtensionBool existing = 0;
        const GDExtensionConstTypePtr args[] = {&service_name};
        ptrcall(registry_has,engine,args,&existing);
        if (existing || get_class_tag(&service_name)) {
            name_destroy(&service_name);
            name_destroy(&object_name);
            print_error("Refused to replace an existing native service","initialize",__FILE__,__LINE__,0);
            return;
        }
    }
    type.is_exposed = 1;
    type.is_runtime = 1;
    type.create_instance_func = create_instance;
    type.free_instance_func = free_instance;
    register_class(library,&service_name,&object_name,&type);
    add_method("managed_update_ready",GDEXTENSION_VARIANT_TYPE_BOOL,ready_call,ready_ptrcall);
    add_method("scan_managed_install",GDEXTENSION_VARIANT_TYPE_DICTIONARY,scan_call,scan_ptrcall);
    native_provider = create_instance(NULL,1);
    if (native_provider) {
        const GDExtensionConstTypePtr args[] = {&service_name,&native_provider};
        ptrcall(registry_add,engine,args,NULL);
    } else {
        unregister_class(library,&service_name);
        name_destroy(&service_name);
        name_destroy(&object_name);
        print_error("Native provider allocation failed","initialize",__FILE__,__LINE__,0);
    }
}

static void teardown(void *unused,GDExtensionInitializationLevel level) {
    (void)unused;
    if (level == GDEXTENSION_INITIALIZATION_SCENE && native_provider) {
        const GDExtensionConstTypePtr args[] = {&service_name};
        ptrcall(registry_remove,engine,args,NULL);
        destroy_object(native_provider);
        native_provider = NULL;
        unregister_class(library,&service_name);
        name_destroy(&service_name);
        name_destroy(&object_name);
    }
}

#define TQ_RESOLVE(target,type,api) do { target = (type)get_proc(api); if (!target) return 0; } while (0)
TQ_EXPORT GDExtensionBool trenvoq_managed_provider_init(GDExtensionInterfaceGetProcAddress get_proc,
          GDExtensionClassLibraryPtr lib,GDExtensionInitialization *init) {
    library = lib;
    TQ_RESOLVE(new_name,GDExtensionInterfaceStringNameNewWithUtf8Chars,"string_name_new_with_utf8_chars");
    TQ_RESOLVE(new_string,GDExtensionInterfaceStringNewWithUtf8Chars,"string_new_with_utf8_chars");
    TQ_RESOLVE(get_destructor,GDExtensionInterfaceVariantGetPtrDestructor,"variant_get_ptr_destructor");
    TQ_RESOLVE(get_constructor,GDExtensionInterfaceVariantGetPtrConstructor,"variant_get_ptr_constructor");
    TQ_RESOLVE(get_variant_from,GDExtensionInterfaceGetVariantFromTypeConstructor,"get_variant_from_type_constructor");
    TQ_RESOLVE(variant_destroy,GDExtensionInterfaceVariantDestroy,"variant_destroy");
    TQ_RESOLVE(register_class,GDExtensionInterfaceClassdbRegisterExtensionClass4,"classdb_register_extension_class4");
    TQ_RESOLVE(register_method,GDExtensionInterfaceClassdbRegisterExtensionClassMethod,"classdb_register_extension_class_method");
    TQ_RESOLVE(unregister_class,GDExtensionInterfaceClassdbUnregisterExtensionClass,"classdb_unregister_extension_class");
    TQ_RESOLVE(construct_base,GDExtensionInterfaceClassdbConstructObject2,"classdb_construct_object2");
    TQ_RESOLVE(get_method,GDExtensionInterfaceClassdbGetMethodBind,"classdb_get_method_bind");
    TQ_RESOLVE(get_class_tag,GDExtensionInterfaceClassdbGetClassTag,"classdb_get_class_tag");
    TQ_RESOLVE(bind_instance,GDExtensionInterfaceObjectSetInstance,"object_set_instance");
    TQ_RESOLVE(ptrcall,GDExtensionInterfaceObjectMethodBindPtrcall,"object_method_bind_ptrcall");
    TQ_RESOLVE(get_singleton,GDExtensionInterfaceGlobalGetSingleton,"global_get_singleton");
    TQ_RESOLVE(destroy_object,GDExtensionInterfaceObjectDestroy,"object_destroy");
    TQ_RESOLVE(print_error,GDExtensionInterfacePrintError,"print_error");
    name_destroy = get_destructor(GDEXTENSION_VARIANT_TYPE_STRING_NAME);
    string_destroy = get_destructor(GDEXTENSION_VARIANT_TYPE_STRING);
    dict_destroy = get_destructor(GDEXTENSION_VARIANT_TYPE_DICTIONARY);
    dict_create = get_constructor(GDEXTENSION_VARIANT_TYPE_DICTIONARY,0);
    bool_to_variant = get_variant_from(GDEXTENSION_VARIANT_TYPE_BOOL);
    dict_to_variant = get_variant_from(GDEXTENSION_VARIANT_TYPE_DICTIONARY);
    if (!name_destroy || !string_destroy || !dict_destroy || !dict_create || !bool_to_variant || !dict_to_variant) return 0;
    init->userdata = NULL; init->minimum_initialization_level = GDEXTENSION_INITIALIZATION_SCENE;
    init->initialize = initialize; init->deinitialize = teardown;
    return 1;
}
