#ifndef TQ_ORDINARY_PRIOR_STARTUP_POLICY
#define TQ_ORDINARY_PRIOR_STARTUP_POLICY
#include "ordinary_root_identity.h"
namespace trenvoq_ordinary_prior {
// Listed maintenance versions (including 1.6.0.0, 1.6.0.1, 1.6.0.2, 1.6.0.3 and 1.6.1.0) can prove a clean legacy root only. None is an
// eligible predecessor for the pinned 1.5.0.5 managed selector protocol.
enum class VersionScope { denied, original_1505, clean_legacy_1510, clean_legacy_1511, clean_legacy_1512, clean_legacy_1513, clean_legacy_1514, clean_legacy_1515, clean_legacy_1600, clean_legacy_1601, clean_legacy_1602, clean_legacy_1603, clean_legacy_1610 };
constexpr VersionScope version_scope(std::string_view version,bool presence_only,bool supplied_owner) {
	if(version=="1.5.0.5")return VersionScope::original_1505;
	if(version=="1.5.1.0"&&presence_only&&!supplied_owner)return VersionScope::clean_legacy_1510;
	if(version=="1.5.1.1"&&presence_only&&!supplied_owner)return VersionScope::clean_legacy_1511;
	if(version=="1.5.1.2"&&presence_only&&!supplied_owner)return VersionScope::clean_legacy_1512;
	if(version=="1.5.1.3"&&presence_only&&!supplied_owner)return VersionScope::clean_legacy_1513;
	if(version=="1.5.1.4"&&presence_only&&!supplied_owner)return VersionScope::clean_legacy_1514;
	if(version=="1.5.1.5"&&presence_only&&!supplied_owner)return VersionScope::clean_legacy_1515;
	if(version=="1.6.0.0"&&presence_only&&!supplied_owner)return VersionScope::clean_legacy_1600;
	if(version=="1.6.0.1"&&presence_only&&!supplied_owner)return VersionScope::clean_legacy_1601;
	if(version=="1.6.0.2"&&presence_only&&!supplied_owner)return VersionScope::clean_legacy_1602;
	if(version=="1.6.0.3"&&presence_only&&!supplied_owner)return VersionScope::clean_legacy_1603;
	if(version=="1.6.1.0"&&presence_only&&!supplied_owner)return VersionScope::clean_legacy_1610;
	return VersionScope::denied;
}
constexpr bool permits_private_workspace(VersionScope scope) {
	return scope==VersionScope::original_1505;
}
enum class MissingState { exact_file_not_found, other };
constexpr bool proves_absence(trenvoq_ordinary_root_identity::Match image,MissingState missing,
		bool before_private_workspace,bool owns_workspace_lease) {
	return image==trenvoq_ordinary_root_identity::Match::same_installed_object&&
		missing==MissingState::exact_file_not_found&&(before_private_workspace||owns_workspace_lease);
}
}
#endif
