#include "../native/godot_modules/trenvoq_windows_managed_native/owned_core_worker_windows.h"
#include <iostream>
using namespace trenvoq_core_worker;
int wmain(int argc,wchar_t **argv){
    if(argc==2&&std::wstring(argv[1])==L"--fixture-child"){Sleep(20000);return 0;}
    wchar_t exe[32768]{};DWORD n=GetModuleFileNameW(nullptr,exe,32768);if(n==0||n>=32768)return 1;
    // Benign separate child created by this *test*, never adopted by gate.
    std::wstring cmd;if(!commandline(std::wstring(exe,n),{L"--fixture-child"},cmd))return 2;
    STARTUPINFOW si{};si.cb=sizeof(si);PROCESS_INFORMATION pi{};
    if(!CreateProcessW(exe,cmd.data(),nullptr,nullptr,FALSE,CREATE_NO_WINDOW,nullptr,nullptr,&si,&pi))return 3;
    Handle unrelated(pi.hProcess),unrelated_thread(pi.hThread);
    struct Cleanup { HANDLE h;~Cleanup(){TerminateProcess(h,0);WaitForSingleObject(h,2000);} } cleanup{unrelated.get()};
    OwnedCoreWorker owned;
    if(owned.launch(L"Z:\\invalid-no-such-fixture.exe",{}))return 4;
    if(!owned.launch(exe,{L"--fixture-child"})||!owned.live_identity()||owned.pid()==pi.dwProcessId)return 5;
    const DWORD first=owned.pid();
    if(owned.launch(exe,{L"--fixture-child"})||owned.pid()!=first||!owned.live_identity())return 6;
    auto result=owned.retire(0);
    if(result==OwnedCoreWorker::Retire::identity_failed)return 7;
    // A zero-deadline retirement can complete immediately or become pending.
    // Do not infer liveness across a scheduling race; explicitly wait on
    // the same retained handle before asserting successful relaunch.
    if(owned.retire(4000)!=OwnedCoreWorker::Retire::retired||owned.live_or_retiring())return 9;
    if(WaitForSingleObject(unrelated.get(),0)!=WAIT_TIMEOUT)return 10;
    if(!owned.launch(exe,{L"--fixture-child"})||!owned.live_identity())return 11;
    if(owned.retire(4000)!=OwnedCoreWorker::Retire::retired||WaitForSingleObject(unrelated.get(),0)!=WAIT_TIMEOUT)return 12;
    std::cout<<"OWNED_CORE_WORKER_WINDOWS_PASS exact_handle=true no_adopt=true no_double_launch=true unrelated_survives=true\n";
}
