#pragma once
#ifndef WIN32_LEAN_AND_MEAN
#define WIN32_LEAN_AND_MEAN
#endif
#ifndef NOMINMAX
#define NOMINMAX
#endif
#include <windows.h>
#include <array>
#include <cstdint>
int64_t p3_host_open(HWND root,const std::array<int64_t,7>& bounds);
void p3_host_revoke() noexcept;
