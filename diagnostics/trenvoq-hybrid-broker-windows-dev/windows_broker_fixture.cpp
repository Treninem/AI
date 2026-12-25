// Standalone disposable Windows x64 qualification only. No product binding, network, actual worker/model.
#if !defined(_WIN32)
#error This fixture requires Windows SDK and native Windows runner.
#endif
#ifndef NOMINMAX
#define NOMINMAX
#endif
#include "owned_core_worker_windows.h"
#include "mock.hpp"
#include "wire.hpp"
#include <array>
#include <cerrno>
#include <cwchar>
#include <cstdint>
#include <iostream>
#include <new>
#include <stdexcept>
#include <vector>
using namespace win_fixture;
using namespace dev;
using trenvoq_core_worker::Handle;
using trenvoq_core_worker::ImageIdentity;
using trenvoq_core_worker::pin_image;
using trenvoq_core_worker::image_identity;
using trenvoq_core_worker::same_image;
using trenvoq_core_worker::get_birth;
using trenvoq_core_worker::commandline;
constexpr DWORD wait_ms=5000,child_wait_ms=20000;
static void req(bool ok,const char*what){if(!ok)throw std::runtime_error(std::string(what)+" winerr="+std::to_string(GetLastError()));}
static void eq(const Result&r,const char*s){req(r.status==s&&!r.retry&&!r.fallback,s);}
static U ticks(){return static_cast<U>(GetTickCount64());}
static void marker(const char*s){std::cout<<"PASS "<<s<<'\n';}
static std::wstring self_path(){wchar_t exe[32768]{};DWORD n=GetModuleFileNameW(nullptr,exe,32768);req(n!=0&&n<32768,"self path");return std::wstring(exe,n);}
struct View { Shared* p=nullptr;explicit View(HANDLE h):p(static_cast<Shared*>(MapViewOfFile(h,FILE_MAP_READ|FILE_MAP_WRITE,0,0,sizeof(Shared)))){req(p!=nullptr,"map view");}~View(){if(p)UnmapViewOfFile(p);}View(const View&)=delete;View&operator=(const View&)=delete;};
struct Attr {
 LPPROC_THREAD_ATTRIBUTE_LIST ptr=nullptr;bool initialized=false;
 Attr(){SIZE_T bytes=0;const BOOL first=InitializeProcThreadAttributeList(nullptr,1,0,&bytes);req(!first&&GetLastError()==ERROR_INSUFFICIENT_BUFFER&&bytes>0,"attribute size");ptr=static_cast<LPPROC_THREAD_ATTRIBUTE_LIST>(HeapAlloc(GetProcessHeap(),0,bytes));req(ptr!=nullptr,"attribute alloc");if(!InitializeProcThreadAttributeList(ptr,1,0,&bytes)){HeapFree(GetProcessHeap(),0,ptr);ptr=nullptr;req(false,"attribute init");}initialized=true;}
 ~Attr(){if(initialized)DeleteProcThreadAttributeList(ptr);if(ptr)HeapFree(GetProcessHeap(),0,ptr);}Attr(const Attr&)=delete;Attr&operator=(const Attr&)=delete;
};
static std::wstring handle_arg(HANDLE h){return std::to_wstring(reinterpret_cast<std::uintptr_t>(h));}
static_assert(sizeof(std::uintptr_t)==sizeof(unsigned long long),"x64 only");
static HANDLE parse_handle(const wchar_t*text){req(text&&*text,"handle arg");for(const wchar_t*p=text;*p;++p)req(*p>=L'0'&&*p<=L'9',"handle digit");errno=0;wchar_t*end=nullptr;const auto value=std::wcstoull(text,&end,10);req(errno==0&&end&&*end==0&&value>0,"handle value");return reinterpret_cast<HANDLE>(static_cast<std::uintptr_t>(value));}
static bool event_wait(HANDLE e,DWORD limit){return WaitForSingleObject(e,limit)==WAIT_OBJECT_0;}
static void clear_inherit(HANDLE h){req(SetHandleInformation(h,HANDLE_FLAG_INHERIT,0)!=0,"clear inherit");DWORD flags=0;req(GetHandleInformation(h,&flags)!=0&&(flags&HANDLE_FLAG_INHERIT)==0,"verify noninherit");}
static int child_main(int argc,wchar_t**argv){
 req(argc==7,"child argv count");
 // Only handles inherited from root fixture; no object name, file, PID or external endpoint.
 std::array<HANDLE,5> raw{};for(std::size_t i=0;i<raw.size();++i){raw[i]=parse_handle(argv[i+2]);for(std::size_t j=0;j<i;++j)req(raw[i]!=raw[j],"unique inherited handles");clear_inherit(raw[i]);}
 Handle mapping(raw[0]),command(raw[1]),request(raw[2]),response(raw[3]),done(raw[4]);View view(mapping.get());auto*s=view.p;
 req(s->marker==magic,"wire marker");s->child_pid=GetCurrentProcessId();MemoryBarrier();req(SetEvent(done.get())!=0,"child hello");
 U last=0;
 while(true){
  req(event_wait(command.get(),child_wait_ms),"child command deadline");MemoryBarrier();const Request incoming=s->control;
  req(incoming.v==version&&incoming.seq==last+1,"child sequence");last=incoming.seq;
  if(incoming.verb==static_cast<std::uint32_t>(Verb::exit)){req(incoming.key==0&&incoming.value==1&&incoming.reserved==0,"child exact exit");return 0;}
  s->request=incoming;MemoryBarrier();req(SetEvent(request.get())!=0,"child request");
  req(event_wait(response.get(),child_wait_ms),"child response deadline");MemoryBarrier();const Reply answer=s->response;
  req(answer.seq==last&&answer.v==version&&answer.retry==0&&answer.fallback==0&&answer.reserved==0&&answer.status.back()==0,"child reply contract");s->observed=answer;MemoryBarrier();req(SetEvent(done.get())!=0,"child reply ack");
 }
}
class Child {
 Handle map_,cmd_,req_,resp_,done_,proc_,job_,image_;
 ImageIdentity identity_{};FILETIME birth_{};DWORD pid_=0;Shared* s_=nullptr;U seq_=0;bool pending_=false,exited_=false;Request issued_{};
 static Handle make_event(SECURITY_ATTRIBUTES&sa){Handle h(CreateEventW(&sa,FALSE,FALSE,nullptr));req(h.valid(),"create event");return h;}
 void wait_signal(HANDLE signal,const char* what){HANDLE a[2]={signal,proc_.get()};const DWORD rc=WaitForMultipleObjects(2,a,FALSE,wait_ms);req(rc==WAIT_OBJECT_0&&live(),what);MemoryBarrier();}
public:
 const U peer;
 explicit Child(U owner):peer(owner){}
 Child(const Child&)=delete;Child&operator=(const Child&)=delete;
 ~Child(){
  // Failure cleanup only: exact owned CreateProcess handle and own job. No PID reopen/name kill.
  if(proc_.valid()&&WaitForSingleObject(proc_.get(),0)==WAIT_TIMEOUT){TerminateProcess(proc_.get(),99);job_.reset();WaitForSingleObject(proc_.get(),wait_ms);}
  if(s_)UnmapViewOfFile(s_);
 }
 DWORD pid()const{return pid_;} HANDLE process()const{return proc_.get();}HANDLE request_event()const{return req_.get();}
 bool live()const{
  if(!proc_.valid()||WaitForSingleObject(proc_.get(),0)!=WAIT_TIMEOUT||GetProcessId(proc_.get())!=pid_)return false;
  FILETIME b{};BOOL in_job=FALSE;if(!get_birth(proc_.get(),b)||CompareFileTime(&birth_,&b)!=0||!IsProcessInJob(proc_.get(),job_.get(),&in_job)||!in_job)return false;
  wchar_t path[32768]{};DWORD n=32768;if(!QueryFullProcessImageNameW(proc_.get(),0,path,&n)||n==0||n>=32768)return false;
  auto file=pin_image(std::wstring(path,n));ImageIdentity actual{};return file.valid()&&image_identity(file.get(),actual)&&same_image(identity_,actual);
 }
 void launch(const std::wstring&exe){
  req(!proc_.valid(),"single child creation");image_=pin_image(exe);req(image_.valid()&&image_identity(image_.get(),identity_),"pin own executable");
  SECURITY_ATTRIBUTES sa{};sa.nLength=static_cast<DWORD>(sizeof(sa));sa.bInheritHandle=TRUE;
  map_=Handle(CreateFileMappingW(INVALID_HANDLE_VALUE,&sa,PAGE_READWRITE,0,static_cast<DWORD>(sizeof(Shared)),nullptr));req(map_.valid(),"create unnamed mapping");
  s_=static_cast<Shared*>(MapViewOfFile(map_.get(),FILE_MAP_READ|FILE_MAP_WRITE,0,0,sizeof(Shared)));req(s_!=nullptr,"parent mapped view");new(s_) Shared{};s_->marker=magic;
  cmd_=make_event(sa);req_=make_event(sa);resp_=make_event(sa);done_=make_event(sa);
  std::array<HANDLE,5> inherited{map_.get(),cmd_.get(),req_.get(),resp_.get(),done_.get()};
  for(HANDLE h:inherited){DWORD f=0;req(GetHandleInformation(h,&f)!=0&&(f&HANDLE_FLAG_INHERIT)!=0,"explicit inherited handle");}
  Attr attrs;req(UpdateProcThreadAttribute(attrs.ptr,0,PROC_THREAD_ATTRIBUTE_HANDLE_LIST,inherited.data(),sizeof(HANDLE)*inherited.size(),nullptr,nullptr)!=0,"explicit handle list");
  std::vector<std::wstring> args{L"--fixture-client"};for(HANDLE h:inherited)args.push_back(handle_arg(h));
  std::wstring line;req(commandline(identity_.canonical,args,line),"trusted child commandline");
  job_=Handle(CreateJobObjectW(nullptr,nullptr));req(job_.valid(),"private job");JOBOBJECT_EXTENDED_LIMIT_INFORMATION limit{};limit.BasicLimitInformation.LimitFlags=JOB_OBJECT_LIMIT_KILL_ON_JOB_CLOSE;
  req(SetInformationJobObject(job_.get(),JobObjectExtendedLimitInformation,&limit,static_cast<DWORD>(sizeof(limit)))!=0,"job kill on close");
  STARTUPINFOEXW si{};si.StartupInfo.cb=static_cast<DWORD>(sizeof(si));si.lpAttributeList=attrs.ptr;PROCESS_INFORMATION pi{};
  const auto separator=identity_.canonical.find_last_of(L'\\');req(separator!=std::wstring::npos,"canonical parent");const auto working=identity_.canonical.substr(0,separator);
  req(CreateProcessW(identity_.canonical.c_str(),line.data(),nullptr,nullptr,TRUE,EXTENDED_STARTUPINFO_PRESENT|CREATE_SUSPENDED|CREATE_NO_WINDOW,nullptr,working.c_str(),&si.StartupInfo,&pi)!=0,"create exact suspended child");
  proc_=Handle(pi.hProcess);Handle thread(pi.hThread);pid_=pi.dwProcessId;
  // From here cleanup owns exact process handle even if any check fails.
  for(HANDLE h:inherited)clear_inherit(h);
  req(pid_!=0&&pid_!=GetCurrentProcessId()&&GetProcessId(proc_.get())==pid_&&get_birth(proc_.get(),birth_),"child exact process identity");
  req(AssignProcessToJobObject(job_.get(),proc_.get())!=0&&live(),"private job membership and pinned live image");
  req(ResumeThread(thread.get())==1,"resume exact suspended thread");wait_signal(done_.get(),"child hello timeout");req(s_->marker==magic&&s_->child_pid==pid_,"child hello matches held OS process");
 }
 void queue(Verb verb,U value,std::uint32_t key=0){
  req(!pending_&&!exited_&&live()&&seq_!=std::numeric_limits<U>::max(),"queue exact live peer");
  issued_={++seq_,value,version,static_cast<std::uint32_t>(verb),key,0};s_->control=issued_;pending_=true;MemoryBarrier();req(SetEvent(cmd_.get())!=0,"signal child control");
 }
 Result service_ready(Broker& broker){
  req(pending_&&live()&&issued_.verb!=static_cast<std::uint32_t>(Verb::exit),"service exact live peer");MemoryBarrier();const Request from_child=s_->request;
  req(s_->marker==magic&&s_->child_pid==pid_&&same(from_child,issued_),"child request exact sequence/control");
  Result result=execute(broker,peer,from_child,ticks());const Reply reply=form_reply(issued_.seq,result);
  s_->response=reply;MemoryBarrier();req(SetEvent(resp_.get())!=0,"signal response");wait_signal(done_.get(),"child acknowledgement deadline");req(same(s_->observed,reply),"exact child ack");pending_=false;return result;
 }
 Result service(Broker& broker){wait_signal(req_.get(),"child request deadline");return service_ready(broker);}
 Result ask(Broker& broker,Verb verb,U val,std::uint32_t key=0){queue(verb,val,key);return service(broker);}
 Result exit_normal(Broker& broker){
  queue(Verb::exit,1);req(WaitForSingleObject(proc_.get(),wait_ms)==WAIT_OBJECT_0,"wait exact process exit");DWORD code=1;FILETIME b{};
  req(GetExitCodeProcess(proc_.get(),&code)!=0&&code==0&&GetProcessId(proc_.get())==pid_&&get_birth(proc_.get(),b)&&CompareFileTime(&birth_,&b)==0,"confirmed normal exact handle exit");
  const U deadline=ticks()+2000;bool job_empty=false;
  do{JOBOBJECT_BASIC_ACCOUNTING_INFORMATION accounting{};req(QueryInformationJobObject(job_.get(),JobObjectBasicAccountingInformation,&accounting,static_cast<DWORD>(sizeof(accounting)),nullptr)!=0,"query private job accounting");if(accounting.ActiveProcesses==0){job_empty=true;break;}Sleep(10);}while(ticks()<deadline);
  req(job_empty,"private job zero active processes");
  exited_=true;pending_=false;return broker.disconnected(peer);
 }
};
static void busy(Child& c,Broker& b){eq(c.ask(b,Verb::idle,901),"busy");eq(c.ask(b,Verb::recovery,902),"busy");}
static void race_scenario(const std::wstring&exe){
 Mock m;m.warm(Key::general,10);Broker b(m,true,128,120000);Child gui(1),api(2);gui.launch(exe);api.launch(exe);
 req(gui.pid()!=api.pid()&&gui.live()&&api.live(),"two independent exact child processes");marker("W1 independent pinned child process handles / private jobs / inherited channels");
 gui.queue(Verb::begin,101,3);api.queue(Verb::begin,201,3);
 HANDLE waits[4]={gui.request_event(),api.request_event(),gui.process(),api.process()};const DWORD first=WaitForMultipleObjects(4,waits,FALSE,wait_ms);req(first==WAIT_OBJECT_0||first==WAIT_OBJECT_0+1,"race request event");
 Child& winner=(first==WAIT_OBJECT_0)?gui:api;Child& loser=(first==WAIT_OBJECT_0)?api:gui;
 auto a=winner.service_ready(b);eq(a,"acquired");eq(loser.service(b),"busy");const U t=a.ticket;req(t>0,"race ticket");marker("W2 simultaneous requests exactly one lease");
 eq(winner.ask(b,Verb::advance,t),"retiring");busy(loser,b);eq(loser.ask(b,Verb::cancel,t),"stale_or_foreign");
 eq(winner.ask(b,Verb::advance,t),"starting");busy(loser,b);eq(loser.ask(b,Verb::dispatch,t),"stale_or_foreign");
 eq(winner.ask(b,Verb::advance,t),"ready");busy(loser,b);eq(loser.ask(b,Verb::dispatch,t),"stale_or_foreign");
 eq(winner.ask(b,Verb::dispatch,t),"dispatched");busy(loser,b);eq(loser.ask(b,Verb::poll,t),"stale_or_foreign");eq(winner.ask(b,Verb::dispatch,t),"invalid_phase");eq(winner.ask(b,Verb::poll,t),"completed");marker("W3 foreign ticket / idle / recovery / duplicate dispatch denied");
 eq(loser.ask(b,Verb::begin,501,999),"invalid_request");eq(loser.ask(b,static_cast<Verb>(999),700),"malformed");marker("W8 nonadmitted key / malformed command denied");
 auto next=loser.ask(b,Verb::begin,301,1);eq(next,"acquired");req(next.ticket!=t,"fresh ticket");eq(winner.ask(b,Verb::cancel,t),"stale_or_foreign");
 const U n=next.ticket;eq(loser.ask(b,Verb::advance,n),"retiring");busy(winner,b);eq(loser.ask(b,Verb::advance,n),"starting");eq(loser.ask(b,Verb::advance,n),"ready");eq(loser.ask(b,Verb::dispatch,n),"dispatched");eq(loser.ask(b,Verb::cancel,n),"cancelled");marker("W4 W5 cross-client switch and confirmed cancellation callback");
 auto last=loser.ask(b,Verb::begin,302,1);eq(last,"acquired");eq(loser.ask(b,Verb::advance,last.ticket),"ready");eq(loser.ask(b,Verb::dispatch,last.ticket),"dispatched");eq(loser.exit_normal(b),"quarantined");req(winner.live(),"nonowner child survives other exact exit");eq(winner.ask(b,Verb::begin,601,1),"blocked");eq(winner.exit_normal(b),"unchanged");marker("W6 W9 exact owner process exit / private job empty / no replay");
 req(m.starts==2&&m.retires==2&&m.dispatches==3&&m.polls==1&&m.cancels==1&&b.current()==Phase::quarantined,"race counters");req(m.events==std::vector<std::string>{"retire","start","dispatch","poll","retire","start","dispatch","cancel","dispatch"},"race events");
 marker("race_counts starts=2 retires=2 dispatches=3 polls=1 cancels=1 quarantined=true");
}
static void api_first_scenario(const std::wstring&exe){
 Mock m;m.warm(Key::general,20);Broker b(m,true,128,120000);Child gui(1),api(2);gui.launch(exe);api.launch(exe);
 auto a=api.ask(b,Verb::begin,101,1);eq(a,"acquired");eq(gui.ask(b,Verb::begin,201,1),"busy");eq(gui.exit_normal(b),"unchanged");req(api.live(),"owner survives nonowner exit");
 eq(api.ask(b,Verb::advance,a.ticket),"ready");eq(api.ask(b,Verb::cancel,a.ticket),"cancelled");
 auto n=api.ask(b,Verb::begin,102,1);eq(n,"acquired");eq(api.ask(b,Verb::cancel,a.ticket),"stale_or_foreign");eq(api.ask(b,Verb::advance,n.ticket),"ready");eq(api.ask(b,Verb::dispatch,n.ticket),"dispatched");eq(api.ask(b,Verb::poll,n.ticket),"completed");eq(api.exit_normal(b),"unchanged");
 req(m.starts==0&&m.retires==0&&m.dispatches==1&&m.polls==1&&m.cancels==0&&b.current()==Phase::free,"API role reversal counters");marker("W7 API-first, confirmed nonowner exit does not disturb owner; cancel before dispatch and complete");
}
int wmain(int argc,wchar_t**argv){
 try{
  if(argc>1&&std::wstring(argv[1])==L"--fixture-client")return child_main(argc,argv);
  req(argc==1,"root no arbitrary args");const auto exe=self_path();race_scenario(exe);api_first_scenario(exe);
  std::cout<<"WINDOWS_HYBRID_BROKER_IPC_FIXTURE_PASS native_client_processes=true fake_worker=true no_model=true no_network=true no_product=true no_replay=true\n";return 0;
 }catch(const std::exception&e){std::cerr<<"FIXTURE_FAIL "<<e.what()<<'\n';return 1;}catch(...){std::cerr<<"FIXTURE_FAIL unknown\n";return 1;}
}
