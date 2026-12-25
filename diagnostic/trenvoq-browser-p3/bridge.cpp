#include "gdextension_interface.h"
#include <cstdint>
#include <array>
#include <cstring>
#include <thread>
#ifdef _WIN32
#include "embedded_host.hpp"
#define P3_EXPORT __declspec(dllexport)
#else
#define P3_EXPORT __attribute__((visibility("default")))
#endif
namespace {
GDExtensionInterfaceGetProcAddress lookup=nullptr;
GDExtensionClassLibraryPtr library=nullptr;
GDExtensionInterfaceStringNameNewWithLatin1Chars new_name=nullptr;
GDExtensionInterfaceStringNewWithLatin1Chars new_string=nullptr;
GDExtensionInterfaceStringToUtf8Chars utf8=nullptr;
GDExtensionPtrDestructor destroy_name=nullptr, destroy_string=nullptr;
GDExtensionInterfaceVariantGetType variant_type=nullptr;
GDExtensionInterfaceVariantDestroy variant_destroy=nullptr;
GDExtensionVariantFromTypeConstructorFunc int_to_variant=nullptr;
GDExtensionTypeFromVariantConstructorFunc variant_to_int=nullptr;
GDExtensionInterfaceClassdbRegisterExtensionClass6 register_class=nullptr;
GDExtensionInterfaceClassdbRegisterExtensionClassMethod register_method=nullptr;
GDExtensionInterfaceClassdbUnregisterExtensionClass unregister_class=nullptr;
GDExtensionInterfaceGlobalGetSingleton singleton=nullptr;
GDExtensionInterfaceClassdbGetMethodBind get_bind=nullptr;
GDExtensionInterfaceObjectMethodBindPtrcall ptrcall=nullptr;
GDExtensionInterfaceClassdbGetClassTag class_tag=nullptr;
GDExtensionInterfaceObjectCastTo cast_to=nullptr;
std::thread::id main_thread;
bool registered=false;
template<typename T> T proc(const char* name){const auto f=lookup(name);T out=nullptr;static_assert(sizeof out==sizeof f,"function pointer ABI");std::memcpy(&out,&f,sizeof out);return out;}
static_assert(sizeof(void*)==8,"x64 only");
struct Name {
    alignas(8) unsigned char storage[8]{};
    explicit Name(const char* s){new_name(storage,s,0);}
    ~Name(){destroy_name(storage);}
    Name(const Name&)=delete; Name& operator=(const Name&)=delete;
};
struct Str {
    alignas(8) unsigned char storage[8]{};
    explicit Str(const char* s){new_string(storage,s);}
    ~Str(){destroy_string(storage);}
};
constexpr char classname[]="TrenvoqP3FixtureNative";
GDExtensionObjectPtr get_singleton(const char* n){Name name(n);return singleton(name.storage);}
GDExtensionMethodBindPtr bind(const char* c,const char* m,std::int64_t h){Name cl(c),me(m);return get_bind(cl.storage,me.storage,h);}
GDExtensionObjectPtr scene_tree(){
    auto engine=get_singleton("Engine");auto main=bind("Engine","get_main_loop",1016888095);
    if(!engine||!main)return nullptr;
    GDExtensionObjectPtr tree=nullptr;ptrcall(main,engine,nullptr,&tree);
    Name cl("SceneTree");auto tag=class_tag(cl.storage);
    if(!tree||!tag||!cast_to(tree,tag))return nullptr;
    return tree;
}
GDExtensionObjectPtr root_object(){
    auto tree=scene_tree();if(!tree)return nullptr;
    auto method=bind("SceneTree","get_root",1757182445);if(!method)return nullptr;
    GDExtensionObjectPtr root=nullptr;ptrcall(method,tree,nullptr,&root);
    Name wc("Window");auto tag=class_tag(wc.storage);
    if(!root||!tag||!cast_to(root,tag))return nullptr;
    auto win=bind("Window","get_window_id",3905245786);if(!win)return nullptr;
    int64_t id=-1;ptrcall(win,root,nullptr,&id);
    return id==0?root:nullptr;
}
bool dedicated_scene(){
    if(!root_object())return false;
    auto tree=scene_tree();auto current=bind("SceneTree","get_current_scene",3160264692);
    auto path=bind("Node","get_scene_file_path",201670096);
    if(!tree||!current||!path)return false;
    GDExtensionObjectPtr scene=nullptr;ptrcall(current,tree,nullptr,&scene);
    if(!scene)return false;
    Str file("");ptrcall(path,scene,nullptr,file.storage);
    std::array<char,64> bytes{};
    const auto length=utf8(file.storage,bytes.data(),static_cast<GDExtensionInt>(bytes.size()-1));
    return length==16&&std::memcmp(bytes.data(),"res://panel.tscn",16)==0;
}
#ifdef _WIN32
HWND resolve_native_root(){
    if(!dedicated_scene())return nullptr;
    auto ds=get_singleton("DisplayServer");auto method=bind("DisplayServer","window_get_native_handle",1096425680);
    if(!ds||!method)return nullptr;
    int64_t kind=1,id=0,h=0;const GDExtensionConstTypePtr args[]={&kind,&id};
    ptrcall(method,ds,args,&h);
    return reinterpret_cast<HWND>(static_cast<std::uintptr_t>(h));
}
#endif
// Single, typed fixture command. No URL, credentials, file path, arbitrary handle or host object.
int64_t dispatch(const std::array<int64_t,7>& a){
    if(std::this_thread::get_id()!=main_thread)return -10;
    if(a[0]==0){return root_object()?1:0;}
    if(a[0]==3){return dedicated_scene()?1:0;}
    if(a[0]==2){
#ifdef _WIN32
        p3_host_revoke();
#endif
        return 0;
    }
    if(a[0]!=1)return -11;
    for(std::size_t i=1;i<a.size();++i) if(a[i]<0||a[i]>32768)return -12;
    if(a[3]<=0||a[4]<=0||a[5]<=0||a[6]<=0||a[1]+a[3]>a[5]||a[2]+a[4]>a[6])return -12;
#ifdef _WIN32
    return p3_host_open(resolve_native_root(),a);
#else
    return -20; // Linux real raw GDExtension ABI proof only, never a fake browser.
#endif
}
void call(void*,GDExtensionClassInstancePtr,const GDExtensionConstVariantPtr* args,GDExtensionInt count,GDExtensionVariantPtr ret,GDExtensionCallError* error){
    int64_t result=-13;
    error->error=GDEXTENSION_CALL_OK;error->argument=0;error->expected=0;
    if(count==7){
        std::array<int64_t,7> vals{};bool ok=true;
        for(std::size_t i=0;i<vals.size();++i){
            if(variant_type(args[i])!=GDEXTENSION_VARIANT_TYPE_INT){ok=false;break;}
            variant_to_int(&vals[i],const_cast<GDExtensionVariantPtr>(args[i]));
        }
        if(ok)result=dispatch(vals);
    }
    variant_destroy(ret);int_to_variant(ret,&result);
}
void ptr_call(void*,GDExtensionClassInstancePtr,const GDExtensionConstTypePtr* args,GDExtensionTypePtr ret){
    std::array<int64_t,7> vals{};for(std::size_t i=0;i<vals.size();++i)std::memcpy(&vals[i],args[i],sizeof(int64_t));
    const auto result=dispatch(vals);std::memcpy(ret,&result,sizeof result);
}
void free_instance(void*,GDExtensionClassInstancePtr){}
void init(void*,GDExtensionInitializationLevel level){
    if(level!=GDEXTENSION_INITIALIZATION_SCENE)return;
    main_thread=std::this_thread::get_id();
    Name cl(classname),parent("Object"),mn("command"),empty("");
    Str hint("");
    GDExtensionClassCreationInfo6 ci{};ci.is_virtual=1;ci.is_abstract=1;ci.is_exposed=1;ci.free_instance_func=free_instance;
    register_class(library,cl.storage,parent.storage,&ci);
    Name n0("op"),n1("x"),n2("y"),n3("width"),n4("height"),n5("client_width"),n6("client_height");
    std::array<GDExtensionPropertyInfo,7> props{};
    const std::array<void*,7> names{{n0.storage,n1.storage,n2.storage,n3.storage,n4.storage,n5.storage,n6.storage}};
    std::array<GDExtensionClassMethodArgumentMetadata,7> meta{};
    for(std::size_t i=0;i<props.size();++i){props[i]={GDEXTENSION_VARIANT_TYPE_INT,names[i],empty.storage,0,hint.storage,6};meta[i]=GDEXTENSION_METHOD_ARGUMENT_METADATA_INT_IS_INT64;}
    GDExtensionPropertyInfo out{GDEXTENSION_VARIANT_TYPE_INT,empty.storage,empty.storage,0,hint.storage,6};
    GDExtensionClassMethodInfo mi{};mi.name=mn.storage;mi.call_func=call;mi.ptrcall_func=ptr_call;mi.method_flags=GDEXTENSION_METHOD_FLAG_NORMAL|GDEXTENSION_METHOD_FLAG_STATIC;mi.has_return_value=1;mi.return_value_info=&out;mi.return_value_metadata=GDEXTENSION_METHOD_ARGUMENT_METADATA_INT_IS_INT64;mi.argument_count=7;mi.arguments_info=props.data();mi.arguments_metadata=meta.data();
    register_method(library,cl.storage,&mi);registered=true;
}
void deinit(void*,GDExtensionInitializationLevel level){
    if(level!=GDEXTENSION_INITIALIZATION_SCENE||!registered)return;
#ifdef _WIN32
    p3_host_revoke();
#endif
    Name cl(classname);unregister_class(library,cl.storage);registered=false;
}
}
extern "C" P3_EXPORT GDExtensionBool trenvoq_p3_init(GDExtensionInterfaceGetProcAddress l,GDExtensionClassLibraryPtr lib,GDExtensionInitialization* r){
    lookup=l;library=lib;
    auto version=proc<GDExtensionInterfaceGetGodotVersion2>("get_godot_version2");
    if(!version)return 0;
    GDExtensionGodotVersion2 v{};version(&v);if(v.major!=4||v.minor!=7||v.patch!=1||!v.hash||std::strcmp(v.hash,"a13da4feb8d8aefc283c3763d33a2f170a18d541")!=0||!v.status||std::strcmp(v.status,"stable")!=0||!v.build||std::strcmp(v.build,"official")!=0)return 0;
    new_name=proc<GDExtensionInterfaceStringNameNewWithLatin1Chars>("string_name_new_with_latin1_chars");
    new_string=proc<GDExtensionInterfaceStringNewWithLatin1Chars>("string_new_with_latin1_chars");utf8=proc<GDExtensionInterfaceStringToUtf8Chars>("string_to_utf8_chars");
    auto d=proc<GDExtensionInterfaceVariantGetPtrDestructor>("variant_get_ptr_destructor");
    auto f=proc<GDExtensionInterfaceGetVariantFromTypeConstructor>("get_variant_from_type_constructor");
    auto t=proc<GDExtensionInterfaceGetVariantToTypeConstructor>("get_variant_to_type_constructor");
    if(!new_name||!new_string||!utf8||!d||!f||!t)return 0;
    destroy_name=d(GDEXTENSION_VARIANT_TYPE_STRING_NAME);destroy_string=d(GDEXTENSION_VARIANT_TYPE_STRING);
    int_to_variant=f(GDEXTENSION_VARIANT_TYPE_INT);variant_to_int=t(GDEXTENSION_VARIANT_TYPE_INT);
    variant_type=proc<GDExtensionInterfaceVariantGetType>("variant_get_type");variant_destroy=proc<GDExtensionInterfaceVariantDestroy>("variant_destroy");
    register_class=proc<GDExtensionInterfaceClassdbRegisterExtensionClass6>("classdb_register_extension_class6");register_method=proc<GDExtensionInterfaceClassdbRegisterExtensionClassMethod>("classdb_register_extension_class_method");unregister_class=proc<GDExtensionInterfaceClassdbUnregisterExtensionClass>("classdb_unregister_extension_class");
    singleton=proc<GDExtensionInterfaceGlobalGetSingleton>("global_get_singleton");get_bind=proc<GDExtensionInterfaceClassdbGetMethodBind>("classdb_get_method_bind");ptrcall=proc<GDExtensionInterfaceObjectMethodBindPtrcall>("object_method_bind_ptrcall");class_tag=proc<GDExtensionInterfaceClassdbGetClassTag>("classdb_get_class_tag");cast_to=proc<GDExtensionInterfaceObjectCastTo>("object_cast_to");
    if(!destroy_name||!destroy_string||!int_to_variant||!variant_to_int||!variant_type||!variant_destroy||!register_class||!register_method||!unregister_class||!singleton||!get_bind||!ptrcall||!class_tag||!cast_to)return 0;
    r->minimum_initialization_level=GDEXTENSION_INITIALIZATION_SCENE;r->userdata=nullptr;r->initialize=init;r->deinitialize=deinit;return 1;
}
