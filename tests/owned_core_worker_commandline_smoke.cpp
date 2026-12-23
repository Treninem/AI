#include "../native/godot_modules/trenvoq_windows_managed_native/owned_core_worker_commandline.h"
#include <iostream>
int main(){using namespace trenvoq_core_worker;std::wstring out;
 if(!commandline(L"C:\\Program Files\\engine.exe",{L"--host",L"127.0.0.1",L"",L"C:\\x\\",L"a\"b"},out))return 1;
 if(out!=L"\"C:\\Program Files\\engine.exe\" \"--host\" \"127.0.0.1\" \"\" \"C:\\x\\\\\" \"a\\\"b\"")return 2;
 if(commandline(L"exe",{L"bad\nline"},out)||commandline(L"exe",{std::wstring(L"a\0b",3)},out)||commandline(L"exe",{std::wstring(33000,L'x')},out))return 3;
 std::cout<<"OWNED_CORE_WORKER_COMMANDLINE_PASS\n";
}
