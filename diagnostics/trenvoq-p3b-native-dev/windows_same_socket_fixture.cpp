#if !defined(_WIN32)
#error Windows diagnostic fixture only
#endif
// Reuse exact tested P2b fixture Journal + helpers without altering any byte.
// Original entry point remains compiled but never called in this executable.
#define wmain p2b_original_fixture_entry
#include "windows_epoch_fixture.cpp"
#undef wmain
#include "connected_peer_windows.hpp"
#include <algorithm>
namespace {
std::string fixed_request(){
    const std::string body=R"({"model":"AuroraFox-Core","messages":[{"role":"user","content":"synthetic"}],"stream":true})";
    return "POST /v1/chat/completions HTTP/1.1\r\nHost: 127.0.0.1\r\nConnection: close\r\nContent-Type: application/json\r\nContent-Length: "+std::to_string(body.size())+"\r\n\r\n"+body;
}
std::string fixed_response(){
    const std::string body="data: {\"choices\":[{\"index\":0,\"delta\":{\"content\":\"fixture\"},\"finish_reason\":\"stop\"}]}\n\ndata: [DONE]\n\n";
    return "HTTP/1.1 200 OK\r\nContent-Type: text/event-stream\r\nContent-Length: "+std::to_string(body.size())+"\r\nConnection: close\r\n\r\n"+body;
}
bool fixed_send(SOCKET sock,const std::string& data){
    std::size_t done=0;const ULONGLONG deadline=GetTickCount64()+2000u;
    while(done<data.size()&&GetTickCount64()<deadline){
        const auto count=static_cast<int>(data.size()-done);
        const int n=send(sock,data.data()+done,count,0);
        if(n<=0)return false;
        done+=static_cast<std::size_t>(n);
    }
    return done==data.size();
}
bool fixed_recv(SOCKET sock,const std::string& expected){
    std::size_t done=0;const ULONGLONG deadline=GetTickCount64()+2000u;
    char buffer[256]{};
    while(done<expected.size()&&GetTickCount64()<deadline){
        const auto count=static_cast<int>(std::min<std::size_t>(sizeof(buffer),expected.size()-done));
        const int n=recv(sock,buffer,count,0);
        if(n<=0)return false;
        if(expected.compare(done,static_cast<std::size_t>(n),buffer,static_cast<std::size_t>(n))!=0)return false;
        done+=static_cast<std::size_t>(n);
    }
    return done==expected.size();
}
std::wstring p3marker(const std::wstring& role){return fixture_path(L"p3-"+role+L".effect");}
bool role_ok(const std::wstring&role){return role==L"a1"||role==L"b"||role==L"a2"||role==L"peer";}
int benign_server(const std::wstring&role,std::uint16_t port){
    auto listen_socket=p1::exclusive_loopback_bind(port);
    if(!listen_socket.valid()||listen(listen_socket.get(),2)!=0)return 21;
    const ULONGLONG deadline=GetTickCount64()+30000u;
    // Fixed benign loopback only, no generic HTTP routing/command/echo.
    do{
        fd_set read_set;FD_ZERO(&read_set);FD_SET(listen_socket.get(),&read_set);
        timeval timeout{};timeout.tv_usec=100000;
        const int ready=select(0,&read_set,nullptr,nullptr,&timeout);
        if(ready<0)return 22;
        if(ready==0)continue;
        p1::Socket client(accept(listen_socket.get(),nullptr,nullptr));if(!client.valid())return 23;
        const DWORD ms=2000;
        if(setsockopt(client.get(),SOL_SOCKET,SO_RCVTIMEO,reinterpret_cast<const char*>(&ms),static_cast<int>(sizeof(ms)))!=0||
           setsockopt(client.get(),SOL_SOCKET,SO_SNDTIMEO,reinterpret_cast<const char*>(&ms),static_cast<int>(sizeof(ms)))!=0)return 24;
        if(!fixed_recv(client.get(),fixed_request()))continue; // no effect on no bytes or mismatch
        mark_file(p3marker(role)); // exactly one matching fixture dispatch, duplicate marker creation fails
        if(!fixed_send(client.get(),fixed_response()))return 25;
        // Client closes first, so server is not active TCP closer.
        char byte=0;const int n=recv(client.get(),&byte,1,0);
        if(n!=0)return 26;
    }while(GetTickCount64()<deadline);
    return 0;
}
class BoundConnection final {
    p1::Socket sock_;
    const p2::U epoch_,generation_,ticket_;
    const DWORD root_pid_;
    const FILETIME birth_;
    const std::uint16_t port_;
    bool sent_=false;
public:
    BoundConnection(p1::Socket&&sock,p2::U epoch,p2::U generation,p2::U ticket,const OwnedCoreWorker&w,std::uint16_t port)
        :sock_(std::move(sock)),epoch_(epoch),generation_(generation),ticket_(ticket),root_pid_(w.pid()),birth_(w.root_birth()),port_(port){}
    BoundConnection(const BoundConnection&)=delete;BoundConnection& operator=(const BoundConnection&)=delete;
    bool same_peer(const OwnedCoreWorker&w,p2::U epoch,p2::U generation,p2::U ticket)const{
        return sock_.valid()&&!sent_&&epoch==epoch_&&generation==generation_&&ticket==ticket_&&
            p3::verified_peer(sock_.get(),w,port_,root_pid_,birth_);
    }
    bool send_once(const OwnedCoreWorker&w,const Journal&j){
        if(!j.valid()||!j.state().dirty||j.state().ops.empty())return false;
        const auto&e=j.state().ops.back();
        if(e.kind!=Kind::consumed||e.epoch!=epoch_||e.generation!=generation_||e.ticket!=ticket_||
           !same_peer(w,j.state().epoch,j.state().generation,e.ticket))return false;
        // Durably consumed and reverified on same socket. Never reconnect,
        // never repeat even if send partially succeeds or result is unknown.
        sent_=true;return fixed_send(sock_.get(),fixed_request());
    }
    bool receive_once(){
        if(!sent_||!sock_.valid())return false;
        const bool ok=fixed_recv(sock_.get(),fixed_response());
        sock_.reset();return ok;
    }
};
void retire_exact(Journal&j,OwnedCoreWorker&w,p2::U generation,std::uint16_t port){
    const DWORD pid=w.pid();const auto birth=w.root_birth();
    req(j.state().generation==generation&&w.matches_root_receipt(pid,birth),"generation root before retire");
    req(w.retire(wait_ms)==p1::Decision::confirmed_empty&&exact_retirement(w)&&p1::endpoint_clear_probe(port),"R3 exact retirement after HTTP");
    req(j.state().generation==generation&&j.record(p2::transition(j.state(),Kind::retired)),"persist exact generation retired");
}
void foreign_negative(OwnedCoreWorker&w,std::uint16_t own_port){
    const auto peer_port=fresh_port();req(peer_port!=own_port,"separate benign peer port");
    OwnedCoreWorker peer;
    req(peer.launch(self(),{L"--fixed-server",L"peer",std::to_wstring(peer_port)},peer_port)&&await_owned(peer,p1::Root::running),"foreign benign peer listener");
    {
        auto wrong=p3::connect_loopback_fixture(peer_port);req(wrong.valid(),"actual foreign connected socket");
        req(p3::verified_peer(wrong.get(),peer,peer_port,peer.pid(),peer.root_birth()),"peer tuple observed exactly");
        req(!p3::verified_peer(wrong.get(),w,peer_port,w.pid(),w.root_birth()),"wrong root rejected on actual same connected socket");
        req(!p3::verified_peer(wrong.get(),w,own_port,w.pid(),w.root_birth()),"wrong port rejected");
        // No send call at all to the independently owned peer.
    }
    req(peer.live_identity()&&!exists(p3marker(L"peer")),"foreign peer alive and no request received");
    req(peer.retire(wait_ms)==p1::Decision::confirmed_empty&&exact_retirement(peer),"separately authorized peer cleanup");
}
void socket_run(){
    const auto port=fresh_port();
    const auto path=fixture_path(L"p3-socket.bin");
    {Journal create(path,true);req(create.valid()&&create.state().can_open(),"fresh synthetic journal");}
    {
        Journal j(path);req(j.claim(),"durable dirty host");
        p2::U previous_generation=0;
        const std::vector<std::wstring> roles={L"a1",L"b",L"a2"};
        for(std::size_t i=0;i<roles.size();++i){
            auto intent=p2::transition(j.state(),Kind::spawn_intent);intent.generation=intent.seq;
            req(j.record(intent),"durable generation intent");
            const auto generation=j.state().generation;
            req(generation!=previous_generation,"unique durable generation");
            OwnedCoreWorker w;
            req(w.launch(self(),{L"--fixed-server",roles[i],std::to_wstring(port)},port)&&await_owned(w,p1::Root::running),"exact R3 benign HTTP root");
            if(i==0){foreign_negative(w,port);std::cout<<"PASS P3B1 independently connected foreign peer refused before bytes; peer untouched\n";}
            const p2::U root=100u+static_cast<p2::U>(i);
            const auto op=p2::operation(j.state(),Kind::prepared,7,8,root,0,11,j.state().seq+1);
            req(j.record(op),"durable scoped prepared");
            auto sock=p3::connect_loopback_fixture(port);req(sock.valid(),"actual owned connected socket");
            BoundConnection connection(std::move(sock),j.state().epoch,generation,op.ticket,w,port);
            req(connection.same_peer(w,j.state().epoch,generation,op.ticket),"verified exact TCP tuple and root before consume");
            req(!connection.same_peer(w,j.state().epoch,generation,op.ticket+1),"stale ticket denied");
            req(!connection.same_peer(w,j.state().epoch,previous_generation,op.ticket),"stale generation denied");
            req(!connection.send_once(w,j)&&!exists(p3marker(roles[i])),"no request before durable consume");
            req(j.next_op(Kind::consumed),"durable consume before send");
            req(connection.send_once(w,j),"actual HTTP fixture sends on same verified socket");
            req(!connection.send_once(w,j),"second send refused");
            req(connection.receive_once()&&exists(p3marker(roles[i])),"fixed response from same socket and actual effect");
            req(j.next_op(Kind::complete),"durable exact fixture completion");
            retire_exact(j,w,generation,port);
            previous_generation=generation;
            if(i==0)std::cout<<"PASS P3B2 exact socket tuple root generation and ticket; consume before one send and retirement\n";
        }
        req(j.state().generation==0&&j.record(p2::transition(j.state(),Kind::clean)),"durable clean after exact A/B/A retirements");
        std::cout<<"PASS P3B3 three distinct owned generations same port sequential HTTP A/B/A and exact retirement\n";
    }
    {
        Journal j(path);req(j.claim(),"clean restart");
        req(!j.record(p2::operation(j.state(),Kind::prepared,7,8,100,0,11,j.state().seq+1)),"duplicate from first generation refused");
        req(j.clean_no_launch_fixture(),"no-worker fixture restart clean");
    }
    std::cout<<"PASS P3B4 clean restart preserves consumed identity; no automatic replay\n";
    std::cout<<"WINDOWS_P3B_SAME_SOCKET_PASS benign_http=true native_tuple=true model=false product=false authenticated_ipc=false power_loss=false\n";
}
}
int wmain(int argc,wchar_t**argv){
    p1::Winsock winsock;if(!winsock.ok())return 3;
    try{
        if(argc==4&&std::wstring(argv[1])==L"--fixed-server"){
            const std::wstring role=argv[2];const auto port=port_value(argv[3]);
            if(!role_ok(role)||port==0)return 4;
            return benign_server(role,port);
        }
        if(argc!=1)return 4;
        socket_run();return 0;
    }catch(const std::exception&e){std::cerr<<"P3B_FAIL "<<e.what()<<'\n';return 1;}
}
