#pragma once
#include <array>
#include <cstdint>
namespace p3c_assets {
struct AssetSpec {const wchar_t* name;std::uint64_t size;const char* sha256;};
inline constexpr bool enabled=false;
inline constexpr std::array<AssetSpec,0> engine{};
}
