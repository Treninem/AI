#ifndef TQ_ORDINARY_PRIOR_STARTUP_POLICY
#define TQ_ORDINARY_PRIOR_STARTUP_POLICY
#include "ordinary_root_identity.h"
namespace trenvoq_ordinary_prior {
enum class MissingState { exact_file_not_found, other };
constexpr bool proves_absence(trenvoq_ordinary_root_identity::Match image,MissingState missing,
		bool before_private_workspace,bool owns_workspace_lease) {
	return image==trenvoq_ordinary_root_identity::Match::same_installed_object&&
		missing==MissingState::exact_file_not_found&&(before_private_workspace||owns_workspace_lease);
}
}
#endif
