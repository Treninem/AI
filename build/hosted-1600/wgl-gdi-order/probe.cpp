#define WIN32_LEAN_AND_MEAN
#include <windows.h>
#include <GL/gl.h>
#include <cstdio>
#include <cwchar>
#include <cstring>
#include <cctype>
#include <string>

static const wchar_t* klass=L"TqStandaloneWglProbe";
static int fail(const char* stage) { std::fprintf(stderr,"WGL_PROBE_BLOCKED %s winerr=%lu\n",stage,GetLastError()); return 78; }
template<class T> T proc(HMODULE dll, const char* name) { return reinterpret_cast<T>(GetProcAddress(dll,name)); }
int wmain() {
    wchar_t exe[32768]={};
    DWORD len=GetModuleFileNameW(nullptr,exe,32768);
    if(!len || len>=32768) return fail("probe-path");
    std::wstring path(exe,len); auto slash=path.find_last_of(L"\\");
    if(slash==std::wstring::npos)return fail("probe-directory");
    path.resize(slash+1); path+=L"opengl32.dll";
    HMODULE gl=LoadLibraryExW(path.c_str(),nullptr,LOAD_LIBRARY_SEARCH_DLL_LOAD_DIR|LOAD_LIBRARY_SEARCH_SYSTEM32);
    if(!gl)return fail("load-app-local-opengl");
    wchar_t loaded[32768]={};
    if(!GetModuleFileNameW(gl,loaded,32768) || _wcsicmp(loaded,path.c_str())!=0)return fail("wrong-module");
    auto choose=proc<int(WINAPI*)(HDC,const PIXELFORMATDESCRIPTOR*)>(gl,"wglChoosePixelFormat");
    auto set=proc<BOOL(WINAPI*)(HDC,int,const PIXELFORMATDESCRIPTOR*)>(gl,"wglSetPixelFormat");
    auto create=proc<HGLRC(WINAPI*)(HDC)>(gl,"wglCreateContext");
    auto current=proc<BOOL(WINAPI*)(HDC,HGLRC)>(gl,"wglMakeCurrent");
    auto erase=proc<BOOL(WINAPI*)(HGLRC)>(gl,"wglDeleteContext");
    auto getproc=proc<PROC(WINAPI*)(LPCSTR)>(gl,"wglGetProcAddress");
    auto getstring=proc<const GLubyte*(APIENTRY*)(GLenum)>(gl,"glGetString");
    auto getint=proc<void(APIENTRY*)(GLenum,GLint*)>(gl,"glGetIntegerv");
    if(!choose||!set||!create||!current||!erase||!getproc||!getstring||!getint)return fail("wgl-symbols");
    WNDCLASSW wc{};wc.style=CS_OWNDC;wc.lpfnWndProc=DefWindowProcW;wc.hInstance=GetModuleHandleW(nullptr);wc.lpszClassName=klass;
    if(!RegisterClassW(&wc))return fail("window-class");
    HWND wnd=CreateWindowExW(0,klass,L"TRENVOQ standalone GL probe",WS_OVERLAPPEDWINDOW,0,0,400,300,nullptr,nullptr,wc.hInstance,nullptr);
    if(!wnd)return fail("window");
    HDC dc=GetDC(wnd);if(!dc)return fail("dc");
    PIXELFORMATDESCRIPTOR pfd{};pfd.nSize=sizeof pfd;pfd.nVersion=1;pfd.dwFlags=PFD_DRAW_TO_WINDOW|PFD_SUPPORT_OPENGL|PFD_DOUBLEBUFFER;pfd.iPixelType=PFD_TYPE_RGBA;pfd.cColorBits=24;pfd.cDepthBits=24;pfd.iLayerType=PFD_MAIN_PLANE;
    int pix=choose(dc,&pfd);if(!pix||!set(dc,pix,&pfd))return fail("pixel-format");
    HGLRC boot=create(dc);if(!boot||!current(dc,boot))return fail("boot-context");
    PROC raw=getproc("wglCreateContextAttribsARB");
    if(!raw||raw==reinterpret_cast<PROC>(1)||raw==reinterpret_cast<PROC>(2)||raw==reinterpret_cast<PROC>(3)||raw==reinterpret_cast<PROC>(-1))return fail("core-context-symbol");
    auto corefn=reinterpret_cast<HGLRC(WINAPI*)(HDC,HGLRC,const int*)>(raw);
    const int attr[]={0x2091,3,0x2092,3,0x9126,1,0};
    HGLRC core=corefn(dc,nullptr,attr);if(!core||!current(dc,core))return fail("core-context");
    const char* r=reinterpret_cast<const char*>(getstring(GL_RENDERER));
    const char* v=reinterpret_cast<const char*>(getstring(GL_VERSION));
    const char* vendor=reinterpret_cast<const char*>(getstring(GL_VENDOR));
    if(!r||!v||!vendor)return fail("strings");
    std::string renderer(r),version(v),vend(vendor);
    if(renderer.size()>160||version.size()>160||vend.size()>160)return fail("unexpected-string");
    auto safe=[](const std::string& s){for(unsigned char c:s)if(c<32||c>126||c=='"'||c=='\\')return false;return true;};
    if(!safe(renderer)||!safe(version)||!safe(vend))return fail("unexpected-string-characters");
    GLint major=0,minor=0,profile=0;getint(0x821b,&major);getint(0x821c,&minor);getint(0x9126,&profile);
    if(!(major>3||(major==3&&minor>=3))||!(profile&1)||renderer.find("llvmpipe")==std::string::npos)return fail("required-core-and-renderer");
    HMODULE wgl=GetModuleHandleW(L"libgallium_wgl.dll"); wchar_t wpath[32768]={};
    if(!wgl||!GetModuleFileNameW(wgl,wpath,32768))return fail("wgl-module");
    std::wstring expected=path.substr(0,path.find_last_of(L"\\")+1)+L"libgallium_wgl.dll";
    if(_wcsicmp(expected.c_str(),wpath)!=0)return fail("wgl-module-outside-probe");
    std::printf("{\"schema\":\"trenvoq.mesa.wgl.probe.v1\",\"renderer\":\"%s\",\"version\":\"%s\",\"vendor\":\"%s\",\"major\":%d,\"minor\":%d,\"core_profile\":true,\"local_mesa_modules\":true}\n",renderer.c_str(),version.c_str(),vend.c_str(),major,minor);
    current(nullptr,nullptr);erase(core);erase(boot);ReleaseDC(wnd,dc);DestroyWindow(wnd);UnregisterClassW(klass,wc.hInstance);return 0;
}
