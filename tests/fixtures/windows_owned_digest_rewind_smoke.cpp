#ifndef NOMINMAX
#define NOMINMAX
#endif
#include <windows.h>
#include <bcrypt.h>
#include "owned_file_digest_io.h"
#include <iostream>

using Digest=std::array<uint8_t,32>;
static bool exact_sha(HANDLE file,uint64_t size,Digest &out) {
	BCRYPT_ALG_HANDLE alg=nullptr;
	BCRYPT_HASH_HANDLE hash=nullptr;
	if (BCryptOpenAlgorithmProvider(&alg,BCRYPT_SHA256_ALGORITHM,nullptr,0)!=0) return false;
	bool ok=BCryptCreateHash(alg,&hash,nullptr,0,nullptr,0,0)==0 &&
			trenvoq_read_owned_digest_exact(file,size,[&](const uint8_t *bytes,DWORD n) {
				return BCryptHashData(hash,const_cast<PUCHAR>(bytes),n,0)==0;
			}) && BCryptFinishHash(hash,out.data(),ULONG(out.size()),0)==0;
	if (hash) BCryptDestroyHash(hash);
	BCryptCloseAlgorithmProvider(alg,0);
	return ok;
}
int main() {
	wchar_t temp[MAX_PATH]{}, path[MAX_PATH]{};
	const DWORD n=GetTempPathW(MAX_PATH,temp);
	if (!n || n>=MAX_PATH || !GetTempFileNameW(temp,L"tqr",0,path)) return 1;
	HANDLE file=CreateFileW(path,GENERIC_READ|GENERIC_WRITE|DELETE,0,nullptr,OPEN_EXISTING,
			FILE_ATTRIBUTE_TEMPORARY|FILE_FLAG_DELETE_ON_CLOSE,nullptr);
	if (file==INVALID_HANDLE_VALUE) { DeleteFileW(path); return 2; }
	const std::array<uint8_t,3> exact{'a','b','c'};
	const Digest expected{0xba,0x78,0x16,0xbf,0x8f,0x01,0xcf,0xea,0x41,0x41,0x40,0xde,0x5d,0xae,0x22,0x23,
			0xb0,0x03,0x61,0xa3,0x96,0x17,0x7a,0x9c,0xb4,0x10,0xff,0x61,0xf2,0x00,0x15,0xad};
	Digest wrong=expected, got{};
	wrong[13]^=1;
	DWORD bytes=0;
	bool ok=WriteFile(file,exact.data(),DWORD(exact.size()),&bytes,nullptr) && bytes==exact.size();
	// SAME actual handle starts at EOF after the write; no reopen.
	for (int i=0;i<3 && ok;++i) ok=exact_sha(file,exact.size(),got) && got==expected && got!=wrong;
	ok=ok && !exact_sha(file,exact.size()+1,got) && !exact_sha(file,exact.size()-1,got) &&
			exact_sha(file,exact.size(),got) && got==expected;
	HANDLE input=nullptr,output=nullptr;
	ok=ok && CreatePipe(&input,&output,nullptr,0) && !exact_sha(input,0,got) &&
			!trenvoq_rewind_owned_digest_file(INVALID_HANDLE_VALUE) && !trenvoq_rewind_owned_digest_file(nullptr);
	if (input) CloseHandle(input);
	if (output) CloseHandle(output);
	ok=CloseHandle(file)!=0 && ok;
	if (!ok || GetFileAttributesW(path)!=INVALID_FILE_ATTRIBUTES || GetLastError()!=ERROR_FILE_NOT_FOUND) return 3;
	std::cout << "TRENVOQ_WINDOWS_HELD_DIGEST_REWIND_OK repeated_hash=true wrong_hash_differs=true partial_or_trailing_denied=true cleanup=true\n";
}
