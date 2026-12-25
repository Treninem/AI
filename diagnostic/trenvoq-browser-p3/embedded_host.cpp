// P3 isolated GDExtension child-host adaptation of exact P0. No product integration.
// This source has NOT been compiled on Linux. Native qualification requires an offline VM.
#define WIN32_LEAN_AND_MEAN
#define NOMINMAX
#include <winsock2.h>
#include <windows.h>
#include <iphlpapi.h>
#include <ipifcons.h>
#include <shellapi.h>
#include <shlwapi.h>
#include <wrl.h>
#include <WebView2.h>
#include <WebView2EnvironmentOptions.h>
#include <array>
#include <algorithm>
#include <functional>
#include <memory>
#include <string>
#include <string_view>
#include <vector>
#include <cwchar>
#include <cstddef>
#include <cstdint>
#include "fixture_data.hpp"
#include "embedded_host.hpp"

using Microsoft::WRL::Callback;
using Microsoft::WRL::ComPtr;
using Microsoft::WRL::Make;
namespace {
constexpr wchar_t kA[]=L"https://trenvoq-fixture.invalid/page-a";
constexpr wchar_t kB[]=L"https://trenvoq-fixture.invalid/page-b";
constexpr wchar_t kC[]=L"https://trenvoq-fixture.invalid/page-c";
constexpr wchar_t kAnchor[]=L"https://trenvoq-fixture.invalid/page-a#footer";
constexpr wchar_t kDownload[]=L"https://trenvoq-fixture.invalid/fixture.txt";
constexpr wchar_t kClass[]=L"TrenvoqBrowserP3ChildDiagnostic";
constexpr UINT kFailure=WM_APP+1U;
constexpr UINT_PTR kOfflineTimer=1U;
constexpr UINT_PTR kInitTimer=2U;
constexpr int kTabA=100, kTabB=101,kBack=102,kForward=103,kReload=104,kStop=105,kAddress=106,kGo=107;
constexpr wchar_t kCsp[]=L"Content-Security-Policy: default-src 'none'; script-src 'none'; style-src 'unsafe-inline'; frame-src 'none'; form-action 'none'; connect-src 'none'; base-uri 'none'; object-src 'none'\r\nX-Content-Type-Options: nosniff\r\nReferrer-Policy: no-referrer\r\nCache-Control: no-store\r\n";
#define HR_TRY(expression) do { const HRESULT checked_result=(expression); if(FAILED(checked_result)) return checked_result; } while(false)

struct CoString {
    PWSTR p=nullptr;
    CoString()=default;
    CoString(const CoString&)=delete;
    CoString& operator=(const CoString&)=delete;
    ~CoString(){CoTaskMemFree(p);}
    std::wstring_view view() const noexcept {return p?std::wstring_view(p):std::wstring_view();}
};
// A last-resort local refusal, not evidence of network isolation. The test VM must
// already be disconnected/egress-denied externally. No network-setting mutation.
bool no_up_nonloopback_adapter() {
    ULONG len=0;
    const ULONG flags=GAA_FLAG_SKIP_ANYCAST|GAA_FLAG_SKIP_MULTICAST|GAA_FLAG_SKIP_DNS_SERVER|GAA_FLAG_INCLUDE_ALL_INTERFACES;
    const ULONG first=GetAdaptersAddresses(AF_UNSPEC,flags,nullptr,nullptr,&len);
    if(first==ERROR_NO_DATA) return true;
    if(first!=ERROR_BUFFER_OVERFLOW || len==0 || len>4U*1024U*1024U) return false;
    // new[] storage has suitable fundamental alignment for IP_ADAPTER_ADDRESSES.
    std::vector<unsigned char> data(len);
    auto* head=reinterpret_cast<IP_ADAPTER_ADDRESSES*>(data.data());
    const ULONG second=GetAdaptersAddresses(AF_UNSPEC,flags,nullptr,head,&len);
    if(second==ERROR_NO_DATA) return true;
    if(second!=NO_ERROR) return false;
    for(auto* a=head;a!=nullptr;a=a->Next)
        if(a->IfType!=IF_TYPE_SOFTWARE_LOOPBACK && a->OperStatus==IfOperStatusUp) return false;
    return true;
}
bool no_webview_overrides() {
    LPWCH env=GetEnvironmentStringsW();
    if(!env)return false;
    bool ok=true;
    for(const wchar_t* item=env;*item;item+=std::wcslen(item)+1U)
        if(_wcsnicmp(item,L"WEBVIEW2_",9U)==0){ok=false;break;}
    FreeEnvironmentStringsW(env);
    if(!ok)return false;
    // Clean isolated lab only. Reject any policy key rather than inspecting or changing values.
    for(HKEY root:std::array<HKEY,2>{{HKEY_CURRENT_USER,HKEY_LOCAL_MACHINE}}){
        for(REGSAM view:std::array<REGSAM,2>{{KEY_WOW64_32KEY,KEY_WOW64_64KEY}}){
            HKEY key=nullptr;
            const LSTATUS status=RegOpenKeyExW(root,L"SOFTWARE\\Policies\\Microsoft\\Edge\\WebView2",0,KEY_READ|view,&key);
            if(status==ERROR_SUCCESS){RegCloseKey(key);return false;}
            if(status!=ERROR_FILE_NOT_FOUND && status!=ERROR_PATH_NOT_FOUND)return false;
        }
    }
    return true;
}
bool non_elevated() {
    HANDLE token=nullptr;
    if(!OpenProcessToken(GetCurrentProcess(),TOKEN_QUERY,&token))return false;
    TOKEN_ELEVATION elevation{};DWORD returned=0;
    const BOOL success=GetTokenInformation(token,TokenElevation,&elevation,static_cast<DWORD>(sizeof(elevation)),&returned);
    CloseHandle(token);
    return success && returned==static_cast<DWORD>(sizeof(elevation)) && elevation.TokenIsElevated==0;
}
bool valid_stable_version(std::wstring_view value) {
    // Exact four numeric fields and no preview channel suffix. Runtime must be 159+.
    // Actual supported patched build is also an external native qualification gate.
    unsigned int major=0; unsigned int dots=0; unsigned int digits=0;
    for(wchar_t c:value){
        if(c==L'.'){if(digits==0 || dots>=3U)return false;++dots;digits=0;continue;}
        if(c<L'0' || c>L'9' || ++digits>9U)return false;
        if(dots==0U)major=major*10U+static_cast<unsigned int>(c-L'0');
    }
    return dots==3U && digits>0U && major>=159U && major<1000U;
}
bool make_unique_udf(std::wstring& udf) {
    std::array<wchar_t,MAX_PATH+1> temp{};
    const DWORD n=GetTempPathW(static_cast<DWORD>(temp.size()),temp.data());
    if(n==0U || static_cast<size_t>(n)>=temp.size())return false;
    const std::wstring dir(temp.data());
    if(dir.size()<3U || dir[1]!=L':' || dir[2]!=L'\\' || dir.back()!=L'\\')return false;
    if(GetDriveTypeW(dir.substr(0,3).c_str())!=DRIVE_FIXED)return false;
    // Reject reparse points along the actual path (and fail on unreadable ancestors).
    for(size_t i=3;i<dir.size();++i){
        if(dir[i]!=L'\\')continue;
        const DWORD attrs=GetFileAttributesW(dir.substr(0,i).c_str());
        if(attrs==INVALID_FILE_ATTRIBUTES || (attrs&FILE_ATTRIBUTE_REPARSE_POINT)!=0U)return false;
    }
    GUID guid{};if(FAILED(CoCreateGuid(&guid)))return false;
    std::array<wchar_t,40> id{};if(StringFromGUID2(guid,id.data(),static_cast<int>(id.size()))==0)return false;
    udf=dir+L"TRENVOQ-Browser-P3-"+id.data();
    if(udf.size()>=MAX_PATH)return false;
    return CreateDirectoryW(udf.c_str(),nullptr)!=FALSE;
    // No recursive deletion, even on failure. The path is disposable lab-only evidence.
}
bool navigation_allowed(std::wstring_view s) noexcept {return s==kA || s==kB || s==kC || s==kAnchor;}
struct Fixture { std::wstring_view uri; const unsigned char* bytes; UINT size; bool download; };
const std::array<Fixture,4> kFixtures{{
 {kA,fixture_data::kPageA,static_cast<UINT>(sizeof fixture_data::kPageA),false},
 {kB,fixture_data::kPageB,static_cast<UINT>(sizeof fixture_data::kPageB),false},
 {kC,fixture_data::kPageC,static_cast<UINT>(sizeof fixture_data::kPageC),false},
 {kDownload,fixture_data::kDownload,static_cast<UINT>(sizeof fixture_data::kDownload),true}
}};
struct Tab {ComPtr<ICoreWebView2Controller> controller;ComPtr<ICoreWebView2> core;std::vector<std::function<void()>> removers; bool ready=false;};
class Host: public std::enable_shared_from_this<Host> {
public:
    HWND window=nullptr;
    HWND owned_root=nullptr;
    RECT original_client{};
    RECT original_screen{};
    bool granted=false;
    ComPtr<ICoreWebView2Environment> environment;
    std::array<Tab,2> tabs{};
    std::wstring udf;
    std::wstring runtime_version;
    std::array<HWND,8> controls{};
    HWND status_window=nullptr;
    size_t active=0U;
    bool closing=false,failed=false,tab_pending=false;
    int exit_code=0;
    void status(const wchar_t* message) const { if(status_window!=nullptr)SetWindowTextW(status_window,message);OutputDebugStringW(message);OutputDebugStringW(L"\n"); }
    void fail(HRESULT hr) {
        if(closing || failed)return;
        failed=true;exit_code=5;granted=false;
        if(window!=nullptr)ShowWindow(window,SW_HIDE);
        wchar_t msg[100]{};
        swprintf_s(msg,_countof(msg),L"P0 unavailable (HRESULT 0x%08lX). No external browser.",static_cast<unsigned long>(hr));
        status(msg);if(window!=nullptr)PostMessageW(window,kFailure,0,0);
    }
    HRESULT check(HRESULT hr) {if(FAILED(hr))fail(hr);return hr;}
    void close() {
        if(closing)return;
        closing=true;granted=false;
        if(window!=nullptr)ShowWindow(window,SW_HIDE);
        if(window!=nullptr){KillTimer(window,kOfflineTimer);KillTimer(window,kInitTimer);}
        for(auto& tab:tabs){
            for(auto it=tab.removers.rbegin();it!=tab.removers.rend();++it)(*it)();
            tab.removers.clear();
            if(tab.controller){(void)tab.controller->put_IsVisible(FALSE);(void)tab.controller->Close();}
            tab.core.Reset();tab.controller.Reset();tab.ready=false;
        }
        environment.Reset();
    }
    bool create_controls() {
        const std::array<int,8> ids{{kTabA,kTabB,kBack,kForward,kReload,kStop,kAddress,kGo}};
        const std::array<const wchar_t*,8> names{{L"Tab A",L"Tab B",L"Back",L"Forward",L"Reload",L"Stop",L"",L"Go"}};
        for(size_t i=0;i<ids.size();++i){
            const bool edit=ids[i]==kAddress;
            const DWORD style=WS_CHILD|WS_VISIBLE|WS_TABSTOP|(edit?(WS_BORDER|ES_AUTOHSCROLL):BS_PUSHBUTTON);
            controls[i]=CreateWindowExW(0,edit?L"EDIT":L"BUTTON",names[i],style,0,0,0,0,window,reinterpret_cast<HMENU>(static_cast<INT_PTR>(ids[i])),GetModuleHandleW(nullptr),nullptr);
            if(!controls[i])return false;
            SendMessageW(controls[i],WM_SETFONT,reinterpret_cast<WPARAM>(GetStockObject(DEFAULT_GUI_FONT)),TRUE);
            EnableWindow(controls[i],FALSE);
        }
        SendMessageW(controls[6],EM_SETLIMITTEXT,512,0);
        status_window=CreateWindowExW(0,L"STATIC",L"Starting offline fixture...",WS_CHILD|WS_VISIBLE|SS_LEFT,0,0,0,0,window,nullptr,GetModuleHandleW(nullptr),nullptr);
        if(!status_window)return false;
        SendMessageW(status_window,WM_SETFONT,reinterpret_cast<WPARAM>(GetStockObject(DEFAULT_GUI_FONT)),TRUE);
        layout();return true;
    }
    void layout() {
        if(window==nullptr)return;
        RECT r{};if(!GetClientRect(window,&r))return;
        const UINT dpi=GetDpiForWindow(window);const int scale=static_cast<int>(dpi?dpi:96U);
        auto px=[scale](int units){return MulDiv(units,scale,96);};
        const int row=px(33), margin=px(5), h=px(27), w=px(78), go=px(60);
        for(size_t i=0;i<6U;++i)if(controls[i])MoveWindow(controls[i],margin+static_cast<int>(i)*(w+margin),margin,w,h,TRUE);
        const int width=static_cast<int>(r.right-r.left); const int height=static_cast<int>(r.bottom-r.top);
        if(controls[6])MoveWindow(controls[6],margin,row+margin,std::max(1,width-go-3*margin),h,TRUE);
        if(controls[7])MoveWindow(controls[7],std::max(margin,width-go-margin),row+margin,go,h,TRUE);
        if(status_window)MoveWindow(status_window,margin,2*row+margin,std::max(1,width-2*margin),h,TRUE);
        RECT bounds{0,3*row,static_cast<LONG>(std::max(1,width)),static_cast<LONG>(std::max(3*row+1,height))};
        for(auto& tab:tabs)if(tab.controller){(void)check(tab.controller->put_Bounds(bounds));}
    }
    HRESULT response(ICoreWebView2WebResourceRequestedEventArgs* args) {
        // Every matching request gets an explicit response. Unknown/bad method is local 403.
        ComPtr<ICoreWebView2WebResourceRequest> req;
        CoString uri,method;
        const Fixture* selected=nullptr;
        if(SUCCEEDED(args->get_Request(&req)) && req && SUCCEEDED(req->get_Uri(&uri.p)) && SUCCEEDED(req->get_Method(&method.p)) && method.view()==L"GET")
            for(const auto& f:kFixtures)if(uri.view()==f.uri){selected=&f;break;}
        if(closing || failed)selected=nullptr;
        ComPtr<IStream> stream;int code=403;const wchar_t* reason=L"Blocked";
        std::wstring headers=kCsp;headers+=L"Content-Type: text/plain; charset=utf-8\r\n";
        if(selected){
            stream.Attach(SHCreateMemStream(selected->bytes,selected->size));
            if(!stream)return check(E_OUTOFMEMORY);
            code=200;reason=L"OK";headers=kCsp;
            headers+=selected->download?L"Content-Type: text/plain; charset=utf-8\r\nContent-Disposition: attachment; filename=fixture.txt\r\n":L"Content-Type: text/html; charset=utf-8\r\n";
        }
        ComPtr<ICoreWebView2WebResourceResponse> res;
        HRESULT hr=environment->CreateWebResourceResponse(stream.Get(),code,reason,headers.c_str(),&res);
        if(FAILED(hr) || !res)return check(FAILED(hr)?hr:E_FAIL);
        hr=args->put_Response(res.Get());
        return check(hr); // if even local response fails, window closes; outer offline VM remains mandatory.
    }
    HRESULT install(size_t index) {
        auto& tab=tabs[index];auto core=tab.core;const auto weak=weak_from_this();
        ComPtr<ICoreWebView2Settings> settings;HR_TRY(core->get_Settings(&settings));if(!settings)return E_FAIL;
        HR_TRY(settings->put_IsScriptEnabled(FALSE)); HR_TRY(settings->put_IsWebMessageEnabled(FALSE));
        HR_TRY(settings->put_AreHostObjectsAllowed(FALSE));HR_TRY(settings->put_AreDevToolsEnabled(FALSE));
        HR_TRY(settings->put_AreDefaultContextMenusEnabled(FALSE)); HR_TRY(settings->put_AreDefaultScriptDialogsEnabled(FALSE));
        ComPtr<ICoreWebView2Settings3> s3;HR_TRY(settings.As(&s3));HR_TRY(s3->put_AreBrowserAcceleratorKeysEnabled(FALSE));
        ComPtr<ICoreWebView2Settings4> s4;HR_TRY(settings.As(&s4));HR_TRY(s4->put_IsPasswordAutosaveEnabled(FALSE));HR_TRY(s4->put_IsGeneralAutofillEnabled(FALSE));
        ComPtr<ICoreWebView2_13> v13;HR_TRY(core.As(&v13));ComPtr<ICoreWebView2Profile> profile;HR_TRY(v13->get_Profile(&profile));BOOL private_mode=FALSE;HR_TRY(profile->get_IsInPrivateModeEnabled(&private_mode));if(!private_mode)return E_ACCESSDENIED;
        // If a download cancellation ever fails, never point to a real Downloads folder.
        const std::wstring sentinel=udf+L"\\DeniedDownloadSentinel";HR_TRY(profile->put_DefaultDownloadFolderPath(sentinel.c_str()));
        ComPtr<ICoreWebView2_22> v22;HR_TRY(core.As(&v22));
        HR_TRY(v22->AddWebResourceRequestedFilterWithRequestSourceKinds(L"*",COREWEBVIEW2_WEB_RESOURCE_CONTEXT_ALL,COREWEBVIEW2_WEB_RESOURCE_REQUEST_SOURCE_KINDS_ALL));
        tab.removers.emplace_back([v22](){(void)v22->RemoveWebResourceRequestedFilterWithRequestSourceKinds(L"*",COREWEBVIEW2_WEB_RESOURCE_CONTEXT_ALL,COREWEBVIEW2_WEB_RESOURCE_REQUEST_SOURCE_KINDS_ALL);});
        // Save tokens only on successful registration; weak captures avoid circular Host references.
#define ADD_EVENT(obj,name,handler) do { EventRegistrationToken evt{};HR_TRY((obj)->add_##name((handler).Get(),&evt));tab.removers.emplace_back([obj,evt](){(void)(obj)->remove_##name(evt);}); }while(false)
        auto resource=Callback<ICoreWebView2WebResourceRequestedEventHandler>([weak](ICoreWebView2*,ICoreWebView2WebResourceRequestedEventArgs* a)->HRESULT{auto h=weak.lock();return h?h->response(a):E_ABORT;});ADD_EVENT(core,WebResourceRequested,resource);
        auto nav=Callback<ICoreWebView2NavigationStartingEventHandler>([weak](ICoreWebView2*,ICoreWebView2NavigationStartingEventArgs* a)->HRESULT{
            auto h=weak.lock();HRESULT hr=a->put_Cancel(TRUE);if(FAILED(hr))return h?h->check(hr):hr;
            CoString uri;if(h && !h->closing && !h->failed && SUCCEEDED(a->get_Uri(&uri.p)) && navigation_allowed(uri.view()))return h->check(a->put_Cancel(FALSE));
            if(h)h->status(L"Navigation blocked: synthetic fixture only.");return S_OK;});ADD_EVENT(core,NavigationStarting,nav);
        auto frame=Callback<ICoreWebView2NavigationStartingEventHandler>([weak](ICoreWebView2*,ICoreWebView2NavigationStartingEventArgs* a)->HRESULT{HRESULT hr=a->put_Cancel(TRUE);auto h=weak.lock();return h?h->check(hr):hr;});ADD_EVENT(core,FrameNavigationStarting,frame);
        auto popup=Callback<ICoreWebView2NewWindowRequestedEventHandler>([weak](ICoreWebView2*,ICoreWebView2NewWindowRequestedEventArgs* a)->HRESULT{HRESULT hr=a->put_Handled(TRUE);auto h=weak.lock();if(h)h->status(L"Popup blocked.");return h?h->check(hr):hr;});ADD_EVENT(core,NewWindowRequested,popup);
        auto permission=Callback<ICoreWebView2PermissionRequestedEventHandler>([weak](ICoreWebView2*,ICoreWebView2PermissionRequestedEventArgs* a)->HRESULT{HRESULT hr=a->put_State(COREWEBVIEW2_PERMISSION_STATE_DENY);auto h=weak.lock();return h?h->check(hr):hr;});ADD_EVENT(core,PermissionRequested,permission);
        ComPtr<ICoreWebView2_4> v4;HR_TRY(core.As(&v4));auto download=Callback<ICoreWebView2DownloadStartingEventHandler>([weak](ICoreWebView2*,ICoreWebView2DownloadStartingEventArgs* a)->HRESULT{HRESULT hr=a->put_Cancel(TRUE);auto h=weak.lock();if(FAILED(hr))return h?h->check(hr):hr;hr=a->put_Handled(TRUE);if(h)h->status(L"Download blocked; no target path provided.");return h?h->check(hr):hr;});ADD_EVENT(v4,DownloadStarting,download);
        ComPtr<ICoreWebView2_5> v5;HR_TRY(core.As(&v5));auto clientcert=Callback<ICoreWebView2ClientCertificateRequestedEventHandler>([weak](ICoreWebView2*,ICoreWebView2ClientCertificateRequestedEventArgs* a)->HRESULT{HRESULT hr=a->put_Cancel(TRUE);auto h=weak.lock();return h?h->check(hr):hr;});ADD_EVENT(v5,ClientCertificateRequested,clientcert);
        ComPtr<ICoreWebView2_10> v10;HR_TRY(core.As(&v10));auto auth=Callback<ICoreWebView2BasicAuthenticationRequestedEventHandler>([weak](ICoreWebView2*,ICoreWebView2BasicAuthenticationRequestedEventArgs* a)->HRESULT{HRESULT hr=a->put_Cancel(TRUE);auto h=weak.lock();return h?h->check(hr):hr;});ADD_EVENT(v10,BasicAuthenticationRequested,auth);
        ComPtr<ICoreWebView2_14> v14;HR_TRY(core.As(&v14));auto cert=Callback<ICoreWebView2ServerCertificateErrorDetectedEventHandler>([weak](ICoreWebView2*,ICoreWebView2ServerCertificateErrorDetectedEventArgs* a)->HRESULT{HRESULT hr=a->put_Action(COREWEBVIEW2_SERVER_CERTIFICATE_ERROR_ACTION_CANCEL);auto h=weak.lock();return h?h->check(hr):hr;});ADD_EVENT(v14,ServerCertificateErrorDetected,cert);
        ComPtr<ICoreWebView2_18> v18;HR_TRY(core.As(&v18));auto scheme=Callback<ICoreWebView2LaunchingExternalUriSchemeEventHandler>([weak](ICoreWebView2*,ICoreWebView2LaunchingExternalUriSchemeEventArgs* a)->HRESULT{HRESULT hr=a->put_Cancel(TRUE);auto h=weak.lock();return h?h->check(hr):hr;});ADD_EVENT(v18,LaunchingExternalUriScheme,scheme);
        auto history=Callback<ICoreWebView2HistoryChangedEventHandler>([weak,index](ICoreWebView2*,IUnknown*)->HRESULT{if(auto h=weak.lock();h && h->active==index)h->refresh();return S_OK;});ADD_EVENT(core,HistoryChanged,history);
        auto source=Callback<ICoreWebView2SourceChangedEventHandler>([weak,index](ICoreWebView2*,ICoreWebView2SourceChangedEventArgs*)->HRESULT{if(auto h=weak.lock();h && h->active==index)h->refresh();return S_OK;});ADD_EVENT(core,SourceChanged,source);
        auto title=Callback<ICoreWebView2DocumentTitleChangedEventHandler>([weak,index](ICoreWebView2*,IUnknown*)->HRESULT{if(auto h=weak.lock();h && h->active==index)h->refresh();return S_OK;});ADD_EVENT(core,DocumentTitleChanged,title);
        auto done=Callback<ICoreWebView2NavigationCompletedEventHandler>([weak,index](ICoreWebView2*,ICoreWebView2NavigationCompletedEventArgs* args)->HRESULT{if(auto h=weak.lock();h && h->active==index){BOOL success=FALSE;HRESULT hr=args->get_IsSuccess(&success);if(FAILED(hr))return h->check(hr);h->status(success?L"Fixture loaded.":L"Navigation canceled/failed.");h->refresh();}return S_OK;});ADD_EVENT(core,NavigationCompleted,done);
        auto process=Callback<ICoreWebView2ProcessFailedEventHandler>([weak](ICoreWebView2*,ICoreWebView2ProcessFailedEventArgs*)->HRESULT{if(auto h=weak.lock())h->fail(E_FAIL);return S_OK;});ADD_EVENT(core,ProcessFailed,process);
#undef ADD_EVENT
        return S_OK;
    }
    void create_tab(size_t index) {
        if(closing||failed||!granted||tab_pending||index>=tabs.size()||tabs[index].ready)return;
        tab_pending=true;
        ComPtr<ICoreWebView2Environment10> env10;
        if(FAILED(check(environment.As(&env10))))return;
        ComPtr<ICoreWebView2ControllerOptions> options;
        if(FAILED(check(env10->CreateCoreWebView2ControllerOptions(&options)))||!options){fail(E_FAIL);return;}
        if(FAILED(check(options->put_ProfileName(L"P3SyntheticOnly"))) || FAILED(check(options->put_IsInPrivateModeEnabled(TRUE))))return;
        const auto weak=weak_from_this();
        const HRESULT hr=env10->CreateCoreWebView2ControllerWithOptions(window,options.Get(),Callback<ICoreWebView2CreateCoreWebView2ControllerCompletedHandler>([weak,index](HRESULT result,ICoreWebView2Controller* controller)->HRESULT{
            auto h=weak.lock();if(!h||h->closing||h->failed||!h->granted){if(controller)(void)controller->Close();return S_OK;}
            h->tab_pending=false;
            if(FAILED(result)||!controller){h->fail(FAILED(result)?result:E_FAIL);return S_OK;}
            auto& tab=h->tabs[index];tab.controller=controller;
            ComPtr<ICoreWebView2Controller3> c3;
            if(FAILED(h->check(tab.controller.As(&c3)))||FAILED(h->check(c3->put_BoundsMode(COREWEBVIEW2_BOUNDS_MODE_USE_RAW_PIXELS)))||
                FAILED(h->check(tab.controller->put_IsVisible(FALSE))) || FAILED(h->check(tab.controller->get_CoreWebView2(&tab.core)))||!tab.core){h->fail(E_FAIL);return S_OK;}
            if(FAILED(h->check(h->install(index))))return S_OK;
            tab.ready=true;h->layout();if(h->failed)return S_OK;
            if(FAILED(h->check(tab.core->Navigate(index==0U?kA:kB))))return S_OK;
            KillTimer(h->window,kInitTimer);
            for(HWND control:h->controls)EnableWindow(control,TRUE);
            h->select(index);h->status(L"Native tab ready. Synthetic fixture only.");
            return S_OK;} ).Get());
        (void)check(hr);
    }
    void start() {
        auto opts=Make<CoreWebView2EnvironmentOptions>();if(!opts){fail(E_OUTOFMEMORY);return;}
        if(FAILED(check(opts->put_AllowSingleSignOnUsingOSPrimaryAccount(FALSE))))return;
        ComPtr<ICoreWebView2EnvironmentOptions3> opt3;if(FAILED(check(opts.As(&opt3)))||FAILED(check(opt3->put_IsCustomCrashReportingEnabled(TRUE))))return;
        ComPtr<ICoreWebView2EnvironmentOptions6> opt6;if(FAILED(check(opts.As(&opt6)))||FAILED(check(opt6->put_AreBrowserExtensionsEnabled(FALSE))))return;
        ComPtr<ICoreWebView2EnvironmentOptions7> opt7;if(FAILED(check(opts.As(&opt7)))||FAILED(check(opt7->put_ReleaseChannels(COREWEBVIEW2_RELEASE_CHANNELS_STABLE)))||FAILED(check(opt7->put_ChannelSearchKind(COREWEBVIEW2_CHANNEL_SEARCH_KIND_MOST_STABLE))))return;
        CoString version;HRESULT hr=GetAvailableCoreWebView2BrowserVersionStringWithOptions(nullptr,opts.Get(),&version.p);
        if(FAILED(hr)||!valid_stable_version(version.view())){fail(FAILED(hr)?hr:E_ACCESSDENIED);return;}
        runtime_version=std::wstring(version.view());
        if(!make_unique_udf(udf)){fail(E_ACCESSDENIED);return;}
        if(!no_up_nonloopback_adapter()||!no_webview_overrides()){fail(E_ACCESSDENIED);return;}
        const auto weak=weak_from_this();
        hr=CreateCoreWebView2EnvironmentWithOptions(nullptr,udf.c_str(),opts.Get(),Callback<ICoreWebView2CreateCoreWebView2EnvironmentCompletedHandler>([weak](HRESULT result,ICoreWebView2Environment* env)->HRESULT{
            auto h=weak.lock();if(!h||h->closing||h->failed)return S_OK;
            if(FAILED(result)||!env){h->fail(FAILED(result)?result:E_FAIL);return S_OK;}
            h->environment=env;CoString actual_version,actual_udf;ComPtr<ICoreWebView2Environment7> env7;
            if(FAILED(h->check(env->get_BrowserVersionString(&actual_version.p)))||!valid_stable_version(actual_version.view())||actual_version.view()!=std::wstring_view(h->runtime_version)||FAILED(h->check(h->environment.As(&env7)))||FAILED(h->check(env7->get_UserDataFolder(&actual_udf.p)))||!actual_udf.p||_wcsicmp(actual_udf.p,h->udf.c_str())!=0){h->fail(E_ACCESSDENIED);return S_OK;}
            h->create_tab(0U);return S_OK;}).Get());
        (void)check(hr);
    }
    void refresh() {
        if(closing||failed||!tabs[active].ready)return;
        auto& core=tabs[active].core;CoString src,title;BOOL back=FALSE,forward=FALSE;
        if(FAILED(check(core->get_Source(&src.p)))||FAILED(check(core->get_DocumentTitle(&title.p)))||FAILED(check(core->get_CanGoBack(&back)))||FAILED(check(core->get_CanGoForward(&forward))))return;
        // Never expose non-fixture page content/title even if unexpected navigation occurs.
        if(!src.view().empty()&&!navigation_allowed(src.view())&&src.view()!=L"about:blank"){fail(E_ACCESSDENIED);return;}
        SetWindowTextW(controls[6],src.p?src.p:L"");EnableWindow(controls[2],back);EnableWindow(controls[3],forward);
        std::wstring label=L"TRENVOQ P0 offline | Runtime "+runtime_version+L" | ";if(title.p)label+=title.p;SetWindowTextW(window,label.c_str());
    }
    void select(size_t index) {
        if(index>=tabs.size()||closing||failed||!granted||!tabs[index].ready)return;
        for(auto& t:tabs)if(t.controller&&FAILED(check(t.controller->put_IsVisible(FALSE))))return;
        active=index;layout();if(failed)return;
        if(FAILED(check(tabs[active].controller->put_IsVisible(TRUE))))return;
        refresh();
    }
    void command(int id) {
        if(closing||failed||!granted||!tabs[0].ready||tab_pending)return;
        if(id==kTabA){select(0U);return;}
        if(id==kTabB){
            if(tabs[1].ready){select(1U);return;}
            if(SetTimer(window,kInitTimer,30000,nullptr)==0U){fail(E_FAIL);return;}
            create_tab(1U);return;
        }
        auto core=tabs[active].core;BOOL can=FALSE;
        switch(id){
        case kBack:if(SUCCEEDED(check(core->get_CanGoBack(&can)))&&can)(void)check(core->GoBack());break;
        case kForward:if(SUCCEEDED(check(core->get_CanGoForward(&can)))&&can)(void)check(core->GoForward());break;
        case kReload:(void)check(core->Reload());break;
        case kStop:(void)check(core->Stop());break;
        case kGo:{std::array<wchar_t,513> uri{};const int n=GetWindowTextLengthW(controls[6]);if(n<=0||n>512||GetWindowTextW(controls[6],uri.data(),static_cast<int>(uri.size()))!=n||!navigation_allowed(uri.data())){status(L"Address denied: fixture only.");refresh();break;}(void)check(core->Navigate(uri.data()));break;}
        default:break;
        }
    }
};
LRESULT CALLBACK WindowProc(HWND hwnd,UINT message,WPARAM wp,LPARAM lp) {
    if(message==WM_NCCREATE){auto* cs=reinterpret_cast<CREATESTRUCTW*>(lp);SetWindowLongPtrW(hwnd,GWLP_USERDATA,reinterpret_cast<LONG_PTR>(cs->lpCreateParams));auto* h=static_cast<Host*>(cs->lpCreateParams);h->window=hwnd;}
    auto* h=reinterpret_cast<Host*>(GetWindowLongPtrW(hwnd,GWLP_USERDATA));
    if(!h)return DefWindowProcW(hwnd,message,wp,lp);
    switch(message){
    case WM_CREATE:if(!h->create_controls())return -1;return 0;
    case WM_SIZE:if(!h->closing)h->layout();return 0;
    case WM_MOVE:for(auto& t:h->tabs)if(t.controller)(void)h->check(t.controller->NotifyParentWindowPositionChanged());return 0;
    case WM_DPICHANGED: h->fail(E_ACCESSDENIED);return 0;

    case WM_COMMAND:if(HIWORD(wp)==BN_CLICKED)h->command(static_cast<int>(LOWORD(wp)));return 0;
    case WM_TIMER:
        if(wp==kOfflineTimer){
            RECT now{},screen{}; HWND fg=GetForegroundWindow();
            if(!h->granted||!IsWindow(h->owned_root)||IsIconic(h->owned_root)||
                !GetClientRect(h->owned_root,&now)||!EqualRect(&now,&h->original_client)||
                !GetWindowRect(h->owned_root,&screen)||!EqualRect(&screen,&h->original_screen)||
                !fg||GetAncestor(fg,GA_ROOT)!=h->owned_root||!no_up_nonloopback_adapter())h->fail(E_ACCESSDENIED);
        }
        if(wp==kInitTimer)h->fail(HRESULT_FROM_WIN32(ERROR_TIMEOUT));return 0;
    case kFailure:h->close();DestroyWindow(hwnd);return 0;
    case WM_CLOSE:h->close();DestroyWindow(hwnd);return 0;
    case WM_DESTROY:h->close();h->window=nullptr;SetWindowLongPtrW(hwnd,GWLP_USERDATA,0);return 0;
    default:return DefWindowProcW(hwnd,message,wp,lp);
    }
}
} // namespace

namespace {
std::shared_ptr<Host> g_host;
bool used=false;
int module_anchor=0;
bool cli_admit(){
    int argc=0;LPWSTR* argv=CommandLineToArgvW(GetCommandLineW(),&argc);
    bool yes=false;
    if(argv&&argc>=3){
       for(int i=1;i<argc-1;++i){
          if(std::wstring_view(argv[i])==L"--"){yes=(i==argc-2&&std::wstring_view(argv[i+1])==L"--p3-offline-fixture");break;}
       }
    }
    if(argv)LocalFree(argv);return yes;
}
bool root_ok(HWND root,const std::array<int64_t,7>& a,RECT& client){
    DWORD pid=0;
    if(!root||!IsWindow(root)||!IsWindowVisible(root)||IsIconic(root)||
        GetWindowThreadProcessId(root,&pid)!=GetCurrentThreadId()||pid!=GetCurrentProcessId()||
        GetAncestor(root,GA_ROOT)!=root||(GetWindowLongPtrW(root,GWL_STYLE)&WS_CHILD)!=0||
        !GetClientRect(root,&client)||client.left!=0||client.top!=0||
        client.right!=a[5]||client.bottom!=a[6])return false;
    if(!AreDpiAwarenessContextsEqual(GetThreadDpiAwarenessContext(),DPI_AWARENESS_CONTEXT_PER_MONITOR_AWARE_V2)||
       !AreDpiAwarenessContextsEqual(GetWindowDpiAwarenessContext(root),DPI_AWARENESS_CONTEXT_PER_MONITOR_AWARE_V2))return false;
    const UINT dpi=GetDpiForWindow(root);
    return dpi!=0U&&a[3]>=MulDiv(720,static_cast<int>(dpi),96)&&a[4]>=MulDiv(480,static_cast<int>(dpi),96);
}
}
int64_t p3_host_open(HWND root,const std::array<int64_t,7>& a){
    RECT original{};
    if(used||!cli_admit()||!root_ok(root,a,original)||!non_elevated()||!no_up_nonloopback_adapter()||!no_webview_overrides())return -30;
    APTTYPE type=APTTYPE_CURRENT;APTTYPEQUALIFIER qualifier=APTTYPEQUALIFIER_NONE;
    if(FAILED(CoGetApartmentType(&type,&qualifier))||(type!=APTTYPE_STA&&type!=APTTYPE_MAINSTA))return -31;
    // Process-lifetime diagnostic. No COM reinitialization, no DLL unload while async callbacks may remain.
    HMODULE module=nullptr;
    if(!GetModuleHandleExW(GET_MODULE_HANDLE_EX_FLAG_FROM_ADDRESS|GET_MODULE_HANDLE_EX_FLAG_PIN,reinterpret_cast<LPCWSTR>(&module_anchor),&module))return -32;
    used=true;g_host=std::make_shared<Host>();auto& h=g_host;
    h->owned_root=root;h->original_client=original;
    if(!GetWindowRect(root,&h->original_screen)){h->close();return -33;}
    h->granted=true;
    WNDCLASSEXW wc{};wc.cbSize=sizeof(wc);wc.lpfnWndProc=WindowProc;wc.hInstance=module;wc.lpszClassName=kClass;wc.hCursor=LoadCursorW(nullptr,IDC_ARROW);wc.hbrBackground=reinterpret_cast<HBRUSH>(static_cast<INT_PTR>(COLOR_WINDOW+1));
    if(!RegisterClassExW(&wc)){h->close();return -33;}
    HWND child=CreateWindowExW(0,kClass,L"TRENVOQ P3 synthetic only",WS_CHILD|WS_CLIPCHILDREN|WS_CLIPSIBLINGS,
         static_cast<int>(a[1]),static_cast<int>(a[2]),static_cast<int>(a[3]),static_cast<int>(a[4]),root,nullptr,module,h.get());
    if(!child||GetParent(child)!=root||GetAncestor(child,GA_ROOT)!=root){h->close();if(child)DestroyWindow(child);return -34;}
    ShowWindow(child,SW_SHOWNA);
    if(SetTimer(child,kOfflineTimer,250,nullptr)==0U||SetTimer(child,kInitTimer,30000,nullptr)==0U){p3_host_revoke();return -35;}
    h->start();return h->failed?-36:1;
}
void p3_host_revoke() noexcept{
    if(!g_host)return;
    auto h=g_host;HWND child=h->window;
    if(child)ShowWindow(child,SW_HIDE);
    h->close();
    if(child)DestroyWindow(child);
    // No reopening this process: browser process exit/callback drain not yet independently proven.
}
