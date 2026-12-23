#ifndef TRENVOQ_OWNED_CORE_WORKER_EXPERIMENTAL_GATE_H
#define TRENVOQ_OWNED_CORE_WORKER_EXPERIMENTAL_GATE_H
// Experimental internal wrapper. Include before Godot/Windows headers in
// its translation unit. No prompt, network transport, raw endpoint, path,
// arbitrary executable or PID is exported to scripts.
#ifdef _WIN32
#ifndef NOMINMAX
#define NOMINMAX
#endif
#include "owned_core_worker_listener_windows.h"
#include "owned_core_worker_launch_contract.h"
#include <bcrypt.h>
#ifdef _MSC_VER
#pragma comment(lib,"bcrypt.lib")
#endif
namespace trenvoq_core_worker {
class ExperimentalCoreWorkerGate final {
    struct WinsockLease {
        bool ok=false;
        WinsockLease(){WSADATA data{};ok=WSAStartup(MAKEWORD(2,2),&data)==0;}
        ~WinsockLease(){if(ok)WSACleanup();}
        WinsockLease(const WinsockLease&)=delete;
        WinsockLease& operator=(const WinsockLease&)=delete;
    } winsock_;
    struct SocketPin {
        SOCKET value=INVALID_SOCKET;
        ~SocketPin(){if(value!=INVALID_SOCKET)closesocket(value);}
        SocketPin()=default;SocketPin(const SocketPin&)=delete;SocketPin& operator=(const SocketPin&)=delete;
    };
    Handle model_pin_; // worker destroyed before model pin
    OwnedCoreWorker worker_;
    unsigned private_port_=0;
    ULONGLONG deadline_=0;
    bool retire_requested_=false;
    bool listener_observed_=false;
    bool reserve_port(SocketPin &reservation,unsigned &value) const {
        if(!winsock_.ok)return false;
        reservation.value=socket(AF_INET,SOCK_STREAM,IPPROTO_TCP);
        if(reservation.value==INVALID_SOCKET)return false;
        BOOL exclusive=TRUE;
        if(setsockopt(reservation.value,SOL_SOCKET,SO_EXCLUSIVEADDRUSE,reinterpret_cast<const char*>(&exclusive),sizeof(exclusive))!=0)return false;
        sockaddr_in local{};local.sin_family=AF_INET;local.sin_addr.s_addr=htonl(INADDR_LOOPBACK);local.sin_port=0;
        if(bind(reservation.value,reinterpret_cast<sockaddr*>(&local),sizeof(local))!=0)return false;
        int bytes=sizeof(local);
        if(getsockname(reservation.value,reinterpret_cast<sockaddr*>(&local),&bytes)!=0)return false;
        value=ntohs(local.sin_port);return value>0&&value!=8766;
    }
    bool legacy_listener_absent() const {
        std::vector<MIB_TCPROW_OWNER_PID> rows;
        if(!read_tcp_owner_table(TCP_TABLE_OWNER_PID_LISTENER,rows))return false;
        for(const auto &row:rows)if(port_number(row.dwLocalPort)==8766)return false;
        return true;
    }
    // Ephemeral API key blocks accidental local clients. Never export/log
    // it; same-user process inspection is not an authentication boundary,
    // so generation still requires future same-connection ownership proof.
    static bool private_api_key(std::wstring &key) {
        unsigned char random[32]{};
        if(BCryptGenRandom(nullptr,random,sizeof(random),BCRYPT_USE_SYSTEM_PREFERRED_RNG)!=0)return false;
        constexpr wchar_t hex[]=L"0123456789abcdef";
        key.clear();key.reserve(64);
        for(unsigned char b:random){key.push_back(hex[b>>4]);key.push_back(hex[b&15]);}
        SecureZeroMemory(random,sizeof(random));return true;
    }
    void forget_exited() {
        model_pin_.reset();private_port_=0;deadline_=0;retire_requested_=false;listener_observed_=false;
    }
public:
    enum class State { inactive, starting, listener_owned_no_generation, retiring, identity_failed };
    bool available()const{return winsock_.ok;}
    bool active()const{return worker_.live_or_retiring();}
    // Internal trusted caller must derive both paths from existing signed
    // committed-generation provider. No generic launch binding.
    bool start_signed_default(const std::wstring &engine,const std::wstring &model) {
        if(!winsock_.ok||worker_.live_or_retiring()||!legacy_listener_absent())return false;
        if(worker_.retire(0)!=OwnedCoreWorker::Retire::retired)return false;
        forget_exited();
        auto model_pin=pin_image(model);ImageIdentity model_identity{};
        if(!model_pin.valid()||!image_identity(model_pin.get(),model_identity))return false;
        SocketPin reservation;unsigned port=0;
        if(!reserve_port(reservation,port))return false;
        std::vector<std::wstring> args;
        // Always light profile in this disabled-generation experiment.
        if(!fixed_llama_argv(model_identity.canonical,port,true,args))return false;
        std::wstring key;
        if(!private_api_key(key))return false;
        args.push_back(L"--api-key");args.push_back(std::move(key));
        // Cannot bind llama while reservation is held. Listener owner check
        // must pass after spawn; no prompt transport exposed even if it does.
        if(closesocket(reservation.value)!=0)return false;
        reservation.value=INVALID_SOCKET;
        model_pin_=std::move(model_pin);private_port_=port;
        deadline_=GetTickCount64()+120000;
        if(!worker_.launch(engine,args)){
            if(!worker_.live_or_retiring())forget_exited();
            else retire_requested_=true;
            return false;
        }
        return true;
    }
    State poll() {
        if(!worker_.live_or_retiring()){
            if(worker_.retire(0)==OwnedCoreWorker::Retire::retired)forget_exited();
            return State::inactive;
        }
        if(retire_requested_||(!listener_observed_&&GetTickCount64()>=deadline_)){
            retire_requested_=true;
            const auto outcome=worker_.retire(0);
            if(outcome==OwnedCoreWorker::Retire::retired){forget_exited();return State::inactive;}
            if(outcome==OwnedCoreWorker::Retire::identity_failed)return State::identity_failed;
            return State::retiring;
        }
        if(!worker_.live_identity())return State::identity_failed;
        if(owns_loopback_listener(worker_,private_port_)){
            listener_observed_=true;return State::listener_owned_no_generation;
        }
        if(listener_observed_){
            // Lost an already-proven listener; no restart, no prompt.
            retire_requested_=true;return poll();
        }
        return State::starting;
    }
    State retire() {retire_requested_=true;return poll();}
};
}
#endif
#endif
