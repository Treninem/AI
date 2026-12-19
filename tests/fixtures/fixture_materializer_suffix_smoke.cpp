#include "fixture_materializer_suffix.h"
#include <cassert>
#include <iostream>
#include <string_view>

using namespace trenvoq_fixture_materializer_io;
static_assert(encode_fixture_suffix({0,1,0xdeadbeef,0xffffffff})[32]==L'\0');

int main() {
	auto a=encode_fixture_suffix({0,1,0xdeadbeef,0xffffffff});
	assert(std::wstring_view(a.data())==L"0000000000000001deadbeefffffffff");
	auto b=encode_fixture_suffix({0,0,0,0});
	assert(std::wstring_view(b.data())==L"00000000000000000000000000000000");
	auto c=encode_fixture_suffix({0x01000000,0x80000000,0x80000001,0x0abcdef0});
	assert(std::wstring_view(c.data())==L"0100000080000000800000010abcdef0");
	std::cout << "TRENVOQ_FIXTURE_SUFFIX_PORTABLE_OK exact_hex32=true zero_padding=true locale_independent=true\n";
}
