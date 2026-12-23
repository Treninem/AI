// Test-only adapter over the Windows native staged-import proof.
// No Godot binding, default descriptor, production catalogue, path-based
// API, or launch authorization. Reviewed fixture descriptors are immutable.
// Host proof is limited to disposable, private, benign NTFS root.
#ifndef TRENVOQ_NATIVE_IMPORT_CONTRACT_EXPERIMENTAL_H
#define TRENVOQ_NATIVE_IMPORT_CONTRACT_EXPERIMENTAL_H
class FixtureRegistryImport {
public:
 enum class State { disabled, unknown_id, root_invalid, destination_conflict,
  source_or_stage_rejected, cancelled, uncertain, verified, already_verified };
 enum class FixtureCancellation { none, after_two_chunks };
 struct Admission {
  State state=State::disabled;
 private:
  Checked lease;
  std::wstring stage_leaf;
  const Root* root=nullptr;
  std::wstring_view id;
  uint64_t bytes=0;
  std::string_view sha;
  friend class FixtureRegistryImport;
 public:
  // Receipt is not a launch token. Recheck the still-held object; no raw
  // path or HANDLE is exposed, and the fixture Root must outlive receipt.
  bool held_exact() const {
   if((state!=State::verified&&state!=State::already_verified)||!root||
      !lease.exact||!root->still_valid())return false;
   BY_HANDLE_FILE_INFORMATION now{};std::string hash;
   return regular(lease.file.h,root->id.dwVolumeSerialNumber,now)&&
    same_file(lease.info,now)&&size_of(now)==bytes&&root->sec.check(lease.file.h)&&
    default_stream_only(lease.file.h)&&exact_digest(lease.file.h,bytes,hash)&&hash==sha;
  }
  std::wstring_view reviewed_id() const { return id; }
 };
private:
 struct Descriptor {std::wstring_view id,inbox,final;uint64_t size;std::string_view sha;};
 // Synthetic test-only whitelist; aliases/default are intentionally absent.
 static constexpr std::array<Descriptor,7> reviewed{{
  {L"fixture-alpha",L"inbox-fixture-alpha.gguf",L"model-fixture-alpha.gguf",fixture_bytes,digest_a},
  {L"fixture-beta",L"inbox-fixture-beta.gguf",L"model-fixture-beta.gguf",fixture_bytes,digest_b},
  {L"fixture-conflict",L"inbox-fixture-conflict.gguf",L"model-fixture-conflict.gguf",fixture_bytes,digest_a},
  {L"fixture-cancel",L"inbox-fixture-cancel.gguf",L"model-fixture-cancel.gguf",fixture_bytes,digest_a},
  {L"fixture-bad",L"inbox-fixture-bad.gguf",L"model-fixture-bad.gguf",fixture_bytes,digest_a},
  {L"fixture-missing",L"inbox-fixture-missing.gguf",L"model-fixture-missing.gguf",fixture_bytes,digest_a},
  {L"fixture-reparse",L"inbox-fixture-reparse.gguf",L"model-fixture-reparse.gguf",fixture_bytes,digest_a}
 }};
 const Root& root;
 // Default OFF. Only the existing environment-gated standalone fixture
 // can set this; no production enable or load API exists in this header.
 const bool fixture_enabled;
 static std::wstring unique_stage(){
  std::array<unsigned char,16> b{};
  if(BCryptGenRandom(nullptr,b.data(),ULONG(b.size()),BCRYPT_USE_SYSTEM_PREFERRED_RNG)!=0)return {};
  std::wstring name=L"registry-stage-";constexpr wchar_t hex[]=L"0123456789abcdef";
  for(auto x:b){name.push_back(hex[x>>4]);name.push_back(hex[x&15]);}
  name+=L".part";return name;
 }
 static const Descriptor* descriptor(std::wstring_view id){
  for(const auto& item:reviewed)if(item.id==id)return &item;
  return nullptr;
 }
 // Only acceptance path. Keep published object open with no write/delete
 // sharing; a later load will require a separate native process lease.
 Admission admit(Admission out,const Descriptor& d,State state,const BY_HANDLE_FILE_INFORMATION* expected=nullptr)const {
  out.lease=inspect(root,d.final,d.size,d.sha);out.state=State::uncertain;
  if(!out.lease.exact||!root.still_valid()||(expected&&!same_file(*expected,out.lease.info)))return out;
  out.state=state;
  if(!out.held_exact()){out.state=State::uncertain;out.lease=Checked{};}
  return out;
 }
public:
 explicit FixtureRegistryImport(const Root& r,bool enable=false):root(r),fixture_enabled(enable&&
  env_eq(L"GITHUB_ACTIONS",L"true")&&env_eq(L"TRENVOQ_NATIVE_IMPORT_FIXTURE",L"synthetic-private-temp-only")){}
 Admission import_reviewed_id(std::wstring_view id,FixtureCancellation cancel=FixtureCancellation::none)const {
  Admission out;
  if(!fixture_enabled)return out;
  const auto* d=descriptor(id);
  if(!d){out.state=State::unknown_id;return out;}
  if(!root.still_valid()){out.state=State::root_invalid;return out;}
  out.root=&root;out.id=d->id;out.bytes=d->size;out.sha=d->sha;
  // Do not touch source or create stage if exact destination already exists,
  // or if it exists with another identity/content/malformed/reparse object.
  {auto existing=inspect(root,d->final,d->size,d->sha);
   if(existing.exact){out.lease=std::move(existing);out.state=State::already_verified;
    if(!out.held_exact()){out.state=State::uncertain;out.lease=Checked{};}return out;}
   if(!existing.absent){out.state=State::destination_conflict;return out;}}
  out.stage_leaf=unique_stage();if(out.stage_leaf.empty()){out.state=State::source_or_stage_rejected;return out;}
  auto stage=stage_copy(root,d->inbox,out.stage_leaf,d->size,d->sha,cancel==FixtureCancellation::after_two_chunks);
  if(stage.cancelled){out.state=State::cancelled;return out;}
  if(!stage.exact){out.state=State::source_or_stage_rejected;return out;}
  const auto p=publish(root,stage,d->final,d->size,d->sha);
  if(p==Publication::verified)return admit(std::move(out),*d,State::verified,&stage.info);
  if(p==Publication::already_exact)return admit(std::move(out),*d,State::already_verified);
  out.state=p==Publication::conflict?State::destination_conflict:State::uncertain;
  return out;
 }
 // Test inspection only, no supplied path and no stage promotion or cleanup.
 bool fixture_cancel_orphan_retained(const Admission& a)const {
  if(!fixture_enabled||a.root!=&root||a.state!=State::cancelled||!leaf_ok(a.stage_leaf))return false;
  const auto* d=descriptor(a.id);if(!d)return false;
  Handle h;BY_HANDLE_FILE_INFORMATION info{};
  return root.open(h,a.stage_leaf,false)==0&&regular(h.h,root.id.dwVolumeSerialNumber,info)&&
    root.sec.check(h.h)&&default_stream_only(h.h)&&size_of(info)==2u*uint64_t(chunk_size)&&
    inspect(root,d->final,d->size,d->sha).absent&&root.still_valid();
 }
};
#endif
