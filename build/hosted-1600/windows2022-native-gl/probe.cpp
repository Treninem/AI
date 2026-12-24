// Standalone native WGL ordering diagnostic. No application, hooks or driver registration.
#define WIN32_LEAN_AND_MEAN
#include <windows.h>
#include <GL/gl.h>
#include <cstdio>
#include <cwchar>
#include <string>
#include <vector>

using ChooseFn=int(WINAPI*)(HDC,const PIXELFORMATDESCRIPTOR*);
using SetFn=BOOL(WINAPI*)(HDC,int,const PIXELFORMATDESCRIPTOR*);
using CreateFn=HGLRC(WINAPI*)(HDC);
using CurrentFn=BOOL(WINAPI*)(HDC,HGLRC);
using EraseFn=BOOL(WINAPI*)(HGLRC);
using ProcFn=PROC(WINAPI*)(LPCSTR);
using CoreFn=HGLRC(WINAPI*)(HDC,HGLRC,const int*);
using StringFn=const GLubyte*(APIENTRY*)(GLenum);
using IntFn=void(APIENTRY*)(GLenum,GLint*);
template<class T> T sym(HMODULE mod,const char* name){return reinterpret_cast<T>(GetProcAddress(mod,name));}
static const wchar_t* klass=L"TqWglOrderDiagnostic";
static const char* yes(bool b){return b?"true":"false";}
static bool valid(PROC p){return p&&p!=reinterpret_cast<PROC>(1)&&p!=reinterpret_cast<PROC>(2)&&p!=reinterpret_cast<PROC>(3)&&p!=reinterpret_cast<PROC>(-1);}
static std::string gl_string(StringFn fn,GLenum n){
    if(!fn)return "";
    const auto* p=fn(n);
    if(!p)return "";
    std::string s(reinterpret_cast<const char*>(p));
    if(s.size()>180)return "[unexpected length]";
    for(unsigned char c:s)if(c<32||c>126||c=='"'||c=='\\')return "[unexpected characters]";
    return s;
}
struct Snapshot{const char* stage;std::string opengl,gallium,icd;};
struct FormatResult{int format=0;DWORD choose_error=0;bool set_called=false;bool set_ok=false;DWORD set_error=0;};
struct Probe{
    std::string mode,dir_unused;
    std::wstring dir,sys;
    int bits=24,alpha=0;
    HWND wnd=nullptr;HDC dc=nullptr;HGLRC boot=nullptr,core=nullptr;
    HMODULE pre=nullptr,gl=nullptr;
    CreateFn create=nullptr;CurrentFn current=nullptr;EraseFn erase=nullptr;ProcFn getproc=nullptr;
    StringFn getstring=nullptr;IntFn getint=nullptr;
    const char* stage="not_started";DWORD error=0;
    std::vector<Snapshot> snapshots;std::vector<FormatResult> formats;
    bool boot_current=false,boot_deleted=false,boot_detach=false,core_current=false;
    DWORD boot_current_error=0,boot_detach_error=0,boot_delete_error=0;
    std::string boot_renderer,boot_version,renderer,version,vendor;
    GLint major=0,minor=0,profile=0,flags=0;
    std::string origin(HMODULE m,const wchar_t* name)const{
        if(!m)return "absent";
        wchar_t buf[32768]={};
        DWORD n=GetModuleFileNameW(m,buf,32768);
        if(!n||n>=32768)return "unresolved";
        const std::wstring actual(buf,n);
        if(_wcsicmp(actual.c_str(),(dir+name).c_str())==0)return "app_local";
        if(_wcsicmp(actual.c_str(),(sys+name).c_str())==0)return "system32";
        return "other";
    }
    void snap(const char* label){
        snapshots.push_back({label,origin(GetModuleHandleW(L"opengl32.dll"),L"opengl32.dll"),origin(GetModuleHandleW(L"libgallium_wgl.dll"),L"libgallium_wgl.dll"),origin(GetModuleHandleW(L"mesadrv.dll"),L"mesadrv.dll")});
    }
    bool stop(const char* s,DWORD e){stage=s;error=e;return false;}
    bool load_absolute(){
        SetLastError(0);
        pre=LoadLibraryExW((dir+L"opengl32.dll").c_str(),nullptr,LOAD_LIBRARY_SEARCH_DLL_LOAD_DIR|LOAD_LIBRARY_SEARCH_SYSTEM32);
        DWORD e=GetLastError();
        snap("after_absolute_load");
        if(!pre)return stop("absolute_load",e);
        if(origin(pre,L"opengl32.dll")!="app_local")return stop("absolute_load_wrong_origin",0);
        return true;
    }
    bool configure(bool use_mesa,const char* label){
        PIXELFORMATDESCRIPTOR pfd{};
        pfd.nSize=sizeof(PIXELFORMATDESCRIPTOR);pfd.nVersion=1;
        pfd.dwFlags=PFD_DRAW_TO_WINDOW|PFD_SUPPORT_OPENGL|PFD_DOUBLEBUFFER;
        pfd.iPixelType=PFD_TYPE_RGBA;pfd.cColorBits=static_cast<BYTE>(bits);pfd.cAlphaBits=static_cast<BYTE>(alpha);
        pfd.cDepthBits=24;pfd.iLayerType=PFD_MAIN_PLANE;
        ChooseFn choose=use_mesa?sym<ChooseFn>(pre,"wglChoosePixelFormat"):&ChoosePixelFormat;
        SetFn set=use_mesa?sym<SetFn>(pre,"wglSetPixelFormat"):&SetPixelFormat;
        if(!choose||!set)return stop("pixel_symbols",0);
        FormatResult r{};
        SetLastError(0);r.format=choose(dc,&pfd);r.choose_error=GetLastError();
        if(r.format){
            r.set_called=true;SetLastError(0);r.set_ok=set(dc,r.format,&pfd)!=FALSE;r.set_error=GetLastError();
        }
        formats.push_back(r);snap(label);
        if(!r.format)return stop(formats.size()==1?"choose_pixel_1":"choose_pixel_2",r.choose_error);
        if(!r.set_ok)return stop(formats.size()==1?"set_pixel_1":"set_pixel_2",r.set_error);
        return true;
    }
    bool run(){
        wchar_t exe[32768]={};DWORD n=GetModuleFileNameW(nullptr,exe,32768);
        if(!n||n>=32768)return stop("exe_path",GetLastError());
        dir.assign(exe,n);auto slash=dir.find_last_of(L"\\");
        if(slash==std::wstring::npos)return stop("exe_directory",0);
        dir.resize(slash+1);
        wchar_t sd[32768]={};UINT sn=GetSystemDirectoryW(sd,32768);
        if(!sn||sn>=32768)return stop("system_directory",GetLastError());
        sys.assign(sd,sn);sys+=L"\\";
        snap("entry");
        const bool mesa=false;
        const bool preload=false;
        const bool twice=mode=="gdi_twice";
        if(preload&&!load_absolute())return false;
        WNDCLASSEXW wc{};wc.cbSize=sizeof(wc);wc.style=CS_OWNDC|CS_DBLCLKS;wc.lpfnWndProc=DefWindowProcW;wc.hInstance=GetModuleHandleW(nullptr);wc.lpszClassName=klass;
        SetLastError(0);
        if(!RegisterClassExW(&wc))return stop("register_class",GetLastError());
        SetLastError(0);
        wnd=CreateWindowExW(WS_EX_WINDOWEDGE|WS_EX_APPWINDOW|WS_EX_ACCEPTFILES,klass,L"TRENVOQ hidden WGL-order probe",WS_OVERLAPPEDWINDOW|WS_CLIPCHILDREN|WS_CLIPSIBLINGS,0,0,400,300,nullptr,nullptr,wc.hInstance,nullptr);
        if(!wnd)return stop("window",GetLastError());
        SetLastError(0);dc=GetDC(wnd);if(!dc)return stop("get_dc",GetLastError());
        snap("before_pixel_1");
        if(!configure(mesa,"after_pixel_1"))return false;
        if(twice&&!configure(mesa,"after_pixel_2"))return false;
        if(mesa)gl=pre;
        else{
            SetLastError(0);gl=LoadLibraryW(L"opengl32.dll");DWORD e=GetLastError();
            snap("after_relative_load");
            if(!gl)return stop("relative_load",e);
        }
        snap("before_wgl_symbols");
        create=sym<CreateFn>(gl,"wglCreateContext");current=sym<CurrentFn>(gl,"wglMakeCurrent");erase=sym<EraseFn>(gl,"wglDeleteContext");getproc=sym<ProcFn>(gl,"wglGetProcAddress");
        if(!create||!current||!erase||!getproc)return stop("wgl_symbols",0);
        SetLastError(0);boot=create(dc);DWORD e=GetLastError();snap("after_boot_create");
        if(!boot)return stop("boot_create",e);
        SetLastError(0);boot_current=current(dc,boot)!=FALSE;boot_current_error=GetLastError();snap("after_boot_current");
        // Godot logs a failed legacy activation but still tries the extension.
        SetLastError(0);PROC raw=getproc("wglCreateContextAttribsARB");e=GetLastError();snap("after_core_symbol");
        getstring=sym<StringFn>(gl,"glGetString");getint=sym<IntFn>(gl,"glGetIntegerv");
        if(!valid(raw)){
            if(boot_current){boot_renderer=gl_string(getstring,GL_RENDERER);boot_version=gl_string(getstring,GL_VERSION);}
            return stop("core_symbol_unavailable",e);
        }
        // Godot's exact request: 3.3 core, forward-compatible.
        const int attrs[]={0x2091,3,0x2092,3,0x9126,1,0x2094,2,0};
        SetLastError(0);core=reinterpret_cast<CoreFn>(raw)(dc,nullptr,attrs);e=GetLastError();snap("after_core_create");
        if(!core){
            if(boot_current){boot_renderer=gl_string(getstring,GL_RENDERER);boot_version=gl_string(getstring,GL_VERSION);}
            return stop("core_create",e);
        }
        SetLastError(0);boot_detach=current(dc,nullptr)!=FALSE;boot_detach_error=GetLastError();
        SetLastError(0);boot_deleted=erase(boot)!=FALSE;boot_delete_error=GetLastError();
        if(boot_deleted)boot=nullptr;
        SetLastError(0);core_current=current(dc,core)!=FALSE;e=GetLastError();snap("after_core_current");
        if(!core_current)return stop("core_current",e);
        if(!getstring||!getint)return stop("gl_symbols",0);
        renderer=gl_string(getstring,GL_RENDERER);version=gl_string(getstring,GL_VERSION);vendor=gl_string(getstring,GL_VENDOR);
        getint(0x821b,&major);getint(0x821c,&minor);getint(0x9126,&profile);getint(0x821e,&flags);
        if(renderer.empty()||version.empty()||!(major>3||(major==3&&minor>=3))||!(profile&1)||!(flags&1))return stop("core_requirements",0);
        stage="none";error=0;return true;
    }
    void print(bool ok){
        snap("before_cleanup");
        const auto loaded=origin(gl,L"opengl32.dll");
        const auto preloaded=origin(pre,L"opengl32.dll");
        const auto gallium=origin(GetModuleHandleW(L"libgallium_wgl.dll"),L"libgallium_wgl.dll");
        std::printf("{\"schema\":\"trenvoq.wgl-icd-ab.probe.v1\",\"mode\":\"%s\",\"requested_color_bits\":%d,\"requested_alpha_bits\":%d,\"requested_depth_bits\":24,\"forward_compatible_requested\":true,\"status\":\"%s\",\"stage\":\"%s\",\"winerr\":%lu,\"loaded_opengl_origin\":\"%s\",\"preloaded_opengl_origin\":\"%s\",\"gallium_origin\":\"%s\",\"boot_current\":%s,\"boot_current_error\":%lu,\"boot_renderer\":\"%s\",\"boot_version\":\"%s\",\"boot_detach\":%s,\"boot_detach_error\":%lu,\"boot_deleted\":%s,\"boot_delete_error\":%lu,\"core_current\":%s,\"renderer\":\"%s\",\"version\":\"%s\",\"vendor\":\"%s\",\"major\":%d,\"minor\":%d,\"profile_mask\":%d,\"context_flags\":%d,\"pixel_results\":[",mode.c_str(),bits,alpha,ok?"core_ready":"blocked",stage,error,loaded.c_str(),preloaded.c_str(),gallium.c_str(),yes(boot_current),boot_current_error,boot_renderer.c_str(),boot_version.c_str(),yes(boot_detach),boot_detach_error,yes(boot_deleted),boot_delete_error,yes(core_current),renderer.c_str(),version.c_str(),vendor.c_str(),major,minor,profile,flags);
        for(size_t i=0;i<formats.size();++i){const auto& f=formats[i];std::printf("%s{\"format\":%d,\"choose_error\":%lu,\"set_called\":%s,\"set_ok\":%s,\"set_error\":%lu}",i?",":"",f.format,f.choose_error,yes(f.set_called),yes(f.set_ok),f.set_error);}
        std::printf("],\"module_snapshots\":[");
        for(size_t i=0;i<snapshots.size();++i){const auto& s=snapshots[i];std::printf("%s{\"stage\":\"%s\",\"opengl32\":\"%s\",\"libgallium_wgl\":\"%s\",\"mesadrv\":\"%s\"}",i?",":"",s.stage,s.opengl.c_str(),s.gallium.c_str(),s.icd.c_str());}
        std::printf("],\"mesadrv_origin\":\"%s\",\"dependency_origins\":{",origin(GetModuleHandleW(L"mesadrv.dll"),L"mesadrv.dll").c_str());
        const char* deps[]={"libwinpthread-1.dll","libsystre-0.dll","libLLVM-23.dll","libSPIRV-Tools.dll","libz-1.dll","libtre-5.dll","libffi-8.dll","libstdc++-6.dll","libxml2-16.dll","libzstd.dll","libintl-8.dll","libgcc_s_seh-1.dll","libiconv-2.dll","zlib1.dll"};
        for(size_t i=0;i<sizeof(deps)/sizeof(deps[0]);++i){
            const std::string n(deps[i]);const std::wstring w(n.begin(),n.end());
            std::printf("%s\"%s\":\"%s\"",i?",":"",n.c_str(),origin(GetModuleHandleW(w.c_str()),w.c_str()).c_str());
        }
        std::printf("}}\n");
    }
    ~Probe(){
        if(current&&dc){current(dc,nullptr);}
        if(erase&&core)erase(core);
        if(erase&&boot)erase(boot);
        if(dc&&wnd)ReleaseDC(wnd,dc);
        if(wnd)DestroyWindow(wnd);
        UnregisterClassW(klass,GetModuleHandleW(nullptr));
        // Process exit releases modules; no DLL unload order hypothesis needed.
    }
};
int wmain(int argc,wchar_t** argv){
    if(argc!=3)return 64;
    Probe p;
    const std::wstring m(argv[1]);
    if(m==L"gdi_once")p.mode="gdi_once";else if(m==L"gdi_twice")p.mode="gdi_twice";else return 64;
    const std::wstring b(argv[2]);if(b==L"24"){p.bits=24;p.alpha=0;}else if(b==L"32"){p.bits=32;p.alpha=8;}else return 64;
    const bool ok=p.run();p.print(ok);return 0;
}
