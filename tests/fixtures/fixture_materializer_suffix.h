#ifndef TRENVOQ_FIXTURE_MATERIALIZER_SUFFIX_H
#define TRENVOQ_FIXTURE_MATERIALIZER_SUFFIX_H

#include <array>
#include <cstddef>
#include <cstdint>

namespace trenvoq_fixture_materializer_io {
// Standalone smoke only. The product fixture uses its existing CSPRNG.
// This fixed-width encoder avoids locale/ABI-sensitive printf formatting.
constexpr std::array<wchar_t,33> encode_fixture_suffix(const std::array<uint32_t,4> &values) {
	constexpr wchar_t hex[] = L"0123456789abcdef";
	std::array<wchar_t,33> out{};
	for (std::size_t part=0;part<values.size();++part) {
		for (unsigned nibble=0;nibble<8;++nibble) {
			out[part*8+nibble]=hex[(values[part]>>(28-4*nibble))&0x0fu];
		}
	}
	return out;
}

} // namespace trenvoq_fixture_materializer_io
#endif
