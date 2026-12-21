// Deliberately standalone private source: not included in any startup or
// production flow until native compilation and exact parent review.
// Include in managed_inventory.cpp's Windows namespace after Pin,
// only_default_stream and filesystem helpers; no caller paths/argv/env.
namespace {
class KnownInstalledRootIdentity {
	using Match=trenvoq_ordinary_root_identity::Match;
	using Observation=trenvoq_ordinary_root_identity::Observation;
	struct Chain {
		std::array<Pin,64> handles;
		std::wstring final_guid;
		BY_HANDLE_FILE_INFORMATION id{};
	};
	Chain expected,mapped;
	Match result=Match::unresolved;
	KnownInstalledRootIdentity()=default;

	static bool final_name(HANDLE h,DWORD volume,std::wstring &out) {
		std::array<wchar_t,4096> buf{};
		const DWORD n=GetFinalPathNameByHandleW(h,buf.data(),DWORD(buf.size()),FILE_NAME_NORMALIZED|volume);
		if(!n||n>=buf.size())return false;
		out.assign(buf.data(),n);return true;
	}
	static bool file_leaf(std::wstring_view leaf) {
		if(leaf.empty()||leaf==L"."||leaf==L".."||leaf.back()==L'.'||leaf.back()==L' ')return false;
		for(wchar_t c:leaf)if(c<0x20||c==L':'||c==L'/'||c==L'\\'||c==L'?'||c==L'*'||c==L'<'||c==L'>'||c==L'|'||c==L'"')return false;
		return true;
	}
	static bool walk(std::wstring path,Chain &chain,bool final_is_directory=false) {
		constexpr std::wstring_view extended=LR"(\\?\)";
		if(path.rfind(extended,0)==0)path.erase(0,extended.size());
		if(path.size()<5||path.size()>3000||path[1]!=L':'||path[2]!=L'\\')return false;
		if(path[0]>=L'a'&&path[0]<=L'z')path[0]=wchar_t(path[0]-L'a'+L'A');
		if(path[0]<L'A'||path[0]>L'Z'||GetDriveTypeW(path.substr(0,3).c_str())!=DRIVE_FIXED)return false;
		std::wstring canonical_parent=std::wstring(extended)+path.substr(0,3),parent_guid;
		DWORD serial=0;
		const auto check=[&](Pin &p,const std::wstring &name,bool directory,
				BY_HANDLE_FILE_INFORMATION &id,std::wstring &dos,std::wstring &guid) {
			p.h=CreateFileW(name.c_str(),FILE_READ_ATTRIBUTES,FILE_SHARE_READ,nullptr,OPEN_EXISTING,
				FILE_FLAG_OPEN_REPARSE_POINT|FILE_FLAG_BACKUP_SEMANTICS,nullptr);
			if(p.h==INVALID_HANDLE_VALUE||GetFileType(p.h)!=FILE_TYPE_DISK||!GetFileInformationByHandle(p.h,&id)||
				(id.dwFileAttributes&FILE_ATTRIBUTE_REPARSE_POINT)||
				((id.dwFileAttributes&FILE_ATTRIBUTE_DIRECTORY)!=0)!=directory||
				(!directory&&(id.nNumberOfLinks!=1||!only_default_stream(p))))return false;
			return final_name(p.h,VOLUME_NAME_DOS,dos)&&final_name(p.h,VOLUME_NAME_GUID,guid);
		};
		BY_HANDLE_FILE_INFORMATION volume{};std::wstring volume_dos;
		if(!check(chain.handles[0],canonical_parent,true,volume,volume_dos,parent_guid)||
			volume_dos!=canonical_parent)return false;
		wchar_t fs[16]{};
		if(!GetVolumeInformationByHandleW(chain.handles[0].h,nullptr,0,&serial,nullptr,nullptr,fs,16)||
			std::wstring_view(fs)!=L"NTFS"||serial!=volume.dwVolumeSerialNumber)return false;
		auto remain=std::wstring_view(path).substr(3);
		for(size_t i=1;i<chain.handles.size()&&!remain.empty();++i) {
			const auto end=remain.find(L'\\');
			const bool final=end==std::wstring_view::npos;
			const bool directory=!final||final_is_directory;
			const auto leaf=remain.substr(0,end);
			if(!file_leaf(leaf))return false;
			if(canonical_parent.back()!=L'\\')canonical_parent+=L'\\';
			if(parent_guid.back()!=L'\\')parent_guid+=L'\\';
			const auto requested=canonical_parent+std::wstring(leaf);
			std::wstring actual_dos,actual_guid;
			BY_HANDLE_FILE_INFORMATION info{};
			if(!check(chain.handles[i],requested,directory,info,actual_dos,actual_guid)||
				info.dwVolumeSerialNumber!=serial||actual_guid.rfind(parent_guid,0)!=0||
				!file_leaf(std::wstring_view(actual_guid).substr(parent_guid.size()))||
				actual_dos.rfind(canonical_parent,0)!=0||
				!file_leaf(std::wstring_view(actual_dos).substr(canonical_parent.size())))return false;
			if(final) {
				chain.final_guid=std::move(actual_guid);
				chain.id=info;
				return true;
			}
			canonical_parent=std::move(actual_dos);
			parent_guid=std::move(actual_guid);
			remain.remove_prefix(end+1);
		}
		return false;
	}
	static Observation observation(const Chain &c) {
		return {c.final_guid,{c.id.dwVolumeSerialNumber,c.id.nFileIndexHigh,c.id.nFileIndexLow}};
	}
public:
	~KnownInstalledRootIdentity()=default;
	static std::unique_ptr<KnownInstalledRootIdentity> inspect_current() {
		PWSTR local=nullptr;
		const HRESULT code=SHGetKnownFolderPath(trenvoq_ordinary_known_folder::local_app_data<GUID>(),KF_FLAG_DONT_VERIFY,nullptr,&local);
		const auto holder=std::unique_ptr<wchar_t,decltype(&CoTaskMemFree)>(local,CoTaskMemFree);
		std::array<wchar_t,4096> image{};DWORD len=DWORD(image.size());
		if(FAILED(code)||!local||!QueryFullProcessImageNameW(GetCurrentProcess(),0,image.data(),&len)||
				!len||len>=image.size())return {};
		auto out=std::unique_ptr<KnownInstalledRootIdentity>(new(std::nothrow) KnownInstalledRootIdentity);
		if(!out||!walk(std::wstring(local)+LR"(\Programs\AuroraFox\AuroraFox.exe)",out->expected)||
				!walk(std::wstring(image.data(),len),out->mapped))return {};
		out->result=trenvoq_ordinary_root_identity::compare(observation(out->expected),observation(out->mapped));
		if(out->result==Match::unresolved)return {};
		return out;
	}
	// Candidate root only; this read never grants startup or resolves a
	// selector. Registry is consulted under the Inno AppId already used by
	// shortcut repair, then independently intersected with mapped file identity.
	static std::unique_ptr<KnownInstalledRootIdentity> inspect_registered_current() {
		constexpr wchar_t uninstall_key[]=LR"(Software\Microsoft\Windows\CurrentVersion\Uninstall\{8C21F024-53DE-4FA3-A150-78C80829B6BF}_is1)";
		std::array<wchar_t,1025> root{};
		DWORD bytes=DWORD(sizeof(root));
		DWORD type=0;
		const LSTATUS rc=RegGetValueW(HKEY_CURRENT_USER,uninstall_key,L"InstallLocation",
				RRF_RT_REG_SZ|RRF_SUBKEY_WOW6464KEY|RRF_ZEROONFAILURE,&type,root.data(),&bytes);
		if(rc!=ERROR_SUCCESS||type!=REG_SZ||bytes<sizeof(wchar_t)*2||
				bytes>sizeof(root)||bytes%sizeof(wchar_t)!=0)return {};
		const auto chars=bytes/sizeof(wchar_t);
		if(root[chars-1]!=L'\0')return {};
		auto chosen=std::wstring_view(root.data(),chars-1);
		// Inno can record one trailing separator; normalize that exact form only.
		if(chosen.size()>3&&chosen.back()==L'\\')chosen.remove_suffix(1);
		std::array<wchar_t,4096> image{};
		DWORD len=DWORD(image.size());
		if(!QueryFullProcessImageNameW(GetCurrentProcess(),0,image.data(),&len)||!len||len>=image.size())return {};
		const auto mapped_name=std::wstring_view(image.data(),len);
		if(!trenvoq_ordinary_registered_root::matches_selected_executable(chosen,mapped_name))return {};
		std::wstring expected_name(chosen);
		expected_name+=LR"(\AuroraFox.exe)";
		auto out=std::unique_ptr<KnownInstalledRootIdentity>(new(std::nothrow) KnownInstalledRootIdentity);
		if(!out||!walk(expected_name,out->expected)||!walk(std::wstring(mapped_name),out->mapped))return {};
		out->result=trenvoq_ordinary_root_identity::compare(observation(out->expected),observation(out->mapped));
		if(out->result!=Match::same_installed_object)return {};
		return out;
	}
	// Only the exact OS-known parent and the entire managed workspace
	// being absent can prove the narrow custom-install legacy case.
	// An unrelated, malformed, inaccessible, or busy workspace HOLDs too.
	static bool local_managed_workspace_is_absent(const std::wstring &local) {
		Chain parent;
		if(!walk(local,parent,true))return false;
		const std::wstring child=LR"(\\?\)"+local+LR"(\TRENVOQ.ManagedUpdate)";
		if(GetFileAttributesW(child.c_str())!=INVALID_FILE_ATTRIBUTES)return false;
		return GetLastError()==ERROR_FILE_NOT_FOUND;
	}
	Match identity_result() const { return result; } // Never call a startup or grant function.
};
} // namespace
