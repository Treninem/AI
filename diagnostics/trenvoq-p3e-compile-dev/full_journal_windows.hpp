#pragma once
#if !defined(_WIN32)
#error Windows diagnostic source only
#endif
#include "full_ticket_journal.hpp"
#include <windows.h>
namespace p3e {
class WindowsFullStorage final {
    HANDLE h_=INVALID_HANDLE_VALUE;
public:
    // path must come from native trusted fixture custody, not app wire.
    explicit WindowsFullStorage(const std::wstring& path,bool create=false){
        h_=CreateFileW(path.c_str(),GENERIC_READ|GENERIC_WRITE,0,nullptr,create?CREATE_NEW:OPEN_EXISTING,
            FILE_ATTRIBUTE_NORMAL|FILE_FLAG_OPEN_REPARSE_POINT|FILE_FLAG_WRITE_THROUGH,nullptr);
        BY_HANDLE_FILE_INFORMATION b{};
        if(h_==INVALID_HANDLE_VALUE)return;
        if(GetFileType(h_)!=FILE_TYPE_DISK||!GetFileInformationByHandle(h_,&b)||b.nNumberOfLinks!=1||
           (b.dwFileAttributes&(FILE_ATTRIBUTE_DIRECTORY|FILE_ATTRIBUTE_REPARSE_POINT))){
            CloseHandle(h_);h_=INVALID_HANDLE_VALUE;
        }
    }
    ~WindowsFullStorage(){if(h_!=INVALID_HANDLE_VALUE)CloseHandle(h_);}
    WindowsFullStorage(const WindowsFullStorage&)=delete;WindowsFullStorage&operator=(const WindowsFullStorage&)=delete;
    bool read(std::vector<FullBytes>& rows){
        LARGE_INTEGER size{},zero{};
        if(h_==INVALID_HANDLE_VALUE||!GetFileSizeEx(h_,&size)||size.QuadPart<0||
           size.QuadPart%static_cast<LONGLONG>(full_width)||size.QuadPart>static_cast<LONGLONG>((full_records+1)*full_width)||
           !SetFilePointerEx(h_,zero,nullptr,FILE_BEGIN))return false;
        for(LONGLONG pos=0;pos<size.QuadPart;pos+=static_cast<LONGLONG>(full_width)){
            FullBytes b{};DWORD n=0;if(!ReadFile(h_,b.data(),static_cast<DWORD>(b.size()),&n,nullptr)||n!=static_cast<DWORD>(b.size()))return false;rows.push_back(b);
        }return true;
    }
    bool append_flush(const FullBytes& bytes){
        LARGE_INTEGER zero{};DWORD n=0;
        return h_!=INVALID_HANDLE_VALUE&&SetFilePointerEx(h_,zero,nullptr,FILE_END)&&
            WriteFile(h_,bytes.data(),static_cast<DWORD>(bytes.size()),&n,nullptr)&&n==static_cast<DWORD>(bytes.size())&&FlushFileBuffers(h_);
    }
};
}
