#include "windows_app_bridge_source_only.cpp"
namespace {
struct NoDisk {
    std::vector<p3e::FullBytes> rows;
    bool read(std::vector<p3e::FullBytes>& out){out=rows;return true;}
    bool append_flush(const p3e::FullBytes& b){rows.push_back(b);return true;}
};
}
int wmain(int argc,wchar_t**argv){
    // No invocation of R2 real fixture entry, Winsock, actual_once_app, job
    // launch, or native disk journal; exact model manifest remains disabled.
    if(argc!=2||std::wstring(argv[1])!=L"--compile-disabled"||p3c_assets::enabled)return 1;
    const std::string principal(32,'a');
    p3e::Identity i{principal,std::string(32,'b'),"fixture-chat-full-id","fixture-message-full-id","fixture_a",std::string(64,'c'),std::string(64,'d'),0,2,3,4};
    NoDisk storage;p3e::FullJournal<NoDisk> full(storage,principal,true);
    if(!full.valid()||!full.record(p3e::Phase::bind,i)||full.state().clean())return 2;
    p3e::FullJournal<NoDisk> dirty(storage,principal);
    if(!dirty.valid()||dirty.state().clean()||dirty.record(p3e::Phase::bind,i))return 3;
    if(!dirty.record(p3e::Phase::consumed,i)||!dirty.record(p3e::Phase::complete,i)||!dirty.record(p3e::Phase::retired,i)||!dirty.record(p3e::Phase::clean,i))return 4;
    p3e::FullJournal<NoDisk> reopened(storage,principal);
    auto next=i;next.epoch=9;next.generation=10;next.ticket=11;
    if(!reopened.valid()||!reopened.state().clean()||reopened.record(p3e::Phase::bind,next))return 5;
    std::cout<<"P3E_WINDOWS_COMPILE_DISABLED_PASS model=false sockets=false native_disk=false full_identity_policy=true\n";
    return 0;
}
