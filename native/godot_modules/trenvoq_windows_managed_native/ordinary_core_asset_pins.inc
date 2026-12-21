// Include only in the normal Windows native TU after probation_path()
// and the installed-root/path-pin helpers. No ClassDB constructor/export.
namespace {
class OrdinaryCoreAssetPins final {
	struct Retained {Pin file;BY_HANDLE_FILE_INFORMATION id{};std::wstring full;bool checked=false;};
	Pin root,core,engine;
	std::array<Retained,2> assets;
	ordinary_core_assets::FixedRows signed_rows;
	std::mutex guard;
	OrdinaryCoreAssetPins()=default;
public:
	~OrdinaryCoreAssetPins()=default;
	// Native-only: caller already has an authenticated committed root process.
	// This additionally re-verifies exact bridge bytes and its unchanged rows.
	static std::unique_ptr<OrdinaryCoreAssetPins> open_from_signed_bridge(HANDLE root_process,
			const PackedByteArray &bridge,const PackedByteArray &signature) {
		if(!root_process||root_process==INVALID_HANDLE_VALUE||WaitForSingleObject(root_process,0)!=WAIT_TIMEOUT||
			bridge.size()<2||bridge.size()>8*1024*1024||signature.size()!=512||
			!trenvoq_release_trust::verify_detached_signature(bridge,signature))return {};
		auto out=std::unique_ptr<OrdinaryCoreAssetPins>(new(std::nothrow) OrdinaryCoreAssetPins);
		if(!out||!ordinary_core_assets::unchanged_rows(
			std::string_view(reinterpret_cast<const char*>(bridge.ptr()),bridge.size()),out->signed_rows))return {};
		std::wstring full;
		if(!probation_path(root_process,full))return {};
		PWSTR local_name=nullptr;
		const HRESULT known=SHGetKnownFolderPath(trenvoq_ordinary_known_folder::local_app_data<GUID>(),KF_FLAG_DONT_VERIFY,nullptr,&local_name);
		const auto release=std::unique_ptr<wchar_t,decltype(&CoTaskMemFree)>(local_name,CoTaskMemFree);
		if(FAILED(known)||!local_name)return {};
		const std::wstring local(local_name);
		if(local.size()<4||local.size()>1024||local[0]<L'A'||local[0]>L'Z'||local[1]!=L':'||
			local[2]!=L'\\'||local.back()==L'\\'||local.find_first_of(L"/:",2)!=std::wstring::npos)return {};
		const std::wstring install=LR"(\\?\)"+local+LR"(\Programs\AuroraFox)";
		if(full!=install+LR"(\AuroraFox.exe)")return {};
		const auto &exe=out->signed_rows[0];
		Pin owner;
		BY_HANDLE_FILE_INFORMATION rooted{},old{};
		if(pin(out->root,install,true)!=ERROR_SUCCESS||!identify(out->root,install,true,rooted)||
			pin(owner,full,false)!=ERROR_SUCCESS||!identify(owner,full,false,old)||
			old.dwVolumeSerialNumber!=rooted.dwVolumeSerialNumber||length(old)!=exe.size||
			!only_default_stream(owner)||!matches_hex(digest(owner,exe.size),exe.hash))return {};
		const auto core=install+LR"(\core_runtime)", engine=core+LR"(\engine)";
		if(!hold_directory(out->core,core,rooted.dwVolumeSerialNumber)||
			!hold_directory(out->engine,engine,rooted.dwVolumeSerialNumber))return {};
		for(unsigned i=0;i<out->assets.size();++i) {
			auto &a=out->assets[i];
			a.full=engine+(i==0?LR"(\aurorafox-core.gguf)":LR"(\llama-server.exe)");
			if(pin(a.file,a.full,false)!=ERROR_SUCCESS||!identify(a.file,a.full,false,a.id)||
				a.id.dwVolumeSerialNumber!=rooted.dwVolumeSerialNumber||!only_default_stream(a.file)||
				length(a.id)!=out->signed_rows[i+1].size)return {};
		}
		if(WaitForSingleObject(root_process,0)!=WAIT_TIMEOUT)return {};
		return out;
	}
	// Finite resource identity only; no supplied path. Read each signed
	// digest once, lazily and in bounded chunks. Keep read-only pins held
	// until the owning committed session closes, never mix caches.
	String resolve(int kind) {
		if(kind!=1&&kind!=2)return {};
		const std::lock_guard<std::mutex> only(guard);
		auto &asset=assets[unsigned(kind-1)];
		const auto &want=signed_rows[unsigned(kind)];
		auto still=[&]() {
			BY_HANDLE_FILE_INFORMATION now{};
			return identify(asset.file,asset.full,false,now)&&same_file(asset.id,now)&&length(now)==want.size&&
				CompareFileTime(&asset.id.ftLastWriteTime,&now.ftLastWriteTime)==0&&only_default_stream(asset.file);
		};
		if(!still())return {};
		if(!asset.checked) {
			if(!matches_hex(digest(asset.file,want.size),want.hash)||!still())return {};
			asset.checked=true;
		}
		const auto dos=asset.full.substr(4);
		std::u16string godot_path;
		godot_path.reserve(dos.size());
		for(const auto unit:dos)godot_path+=char16_t(unit);
		return String::utf16(godot_path.data(),int64_t(godot_path.size()));
	}
};
}
