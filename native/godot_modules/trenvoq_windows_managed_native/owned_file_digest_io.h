#ifndef TRENVOQ_WINDOWS_OWNED_FILE_DIGEST_IO_H
#define TRENVOQ_WINDOWS_OWNED_FILE_DIGEST_IO_H

#include <array>
#include <cstdint>

// Included after platform Win32 headers. Never reopen/choose another object.
inline bool trenvoq_rewind_owned_digest_file(HANDLE file) {
	LARGE_INTEGER zero{};
	return file && file!=INVALID_HANDLE_VALUE && GetFileType(file)==FILE_TYPE_DISK &&
			SetFilePointerEx(file,zero,nullptr,FILE_BEGIN)!=0;
}
template <typename Consume>
bool trenvoq_read_owned_digest_exact(HANDLE file,uint64_t count,Consume consume) {
	if (!trenvoq_rewind_owned_digest_file(file)) return false;
	std::array<uint8_t,65536> buffer;
	while (count) {
		const DWORD need=count<buffer.size()?DWORD(count):DWORD(buffer.size());
		DWORD got=0;
		if (!ReadFile(file,buffer.data(),need,&got,nullptr) || got!=need || !consume(buffer.data(),got)) return false;
		count-=got;
	}
	uint8_t end=0;
	DWORD got=0;
	return ReadFile(file,&end,1,&got,nullptr) && got==0;
}
#endif
