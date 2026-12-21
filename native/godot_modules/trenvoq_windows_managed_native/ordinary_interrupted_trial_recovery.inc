// Definition only: no ClassDB, Boot, script, provider readiness or default
// activation. When an approved launcher eventually calls it, all action is
// scoped to the exact first Trial under its verified old-root custody.
bool OrdinaryRootRecovery::restore_interrupted_first_trial(const ExistingDispatcherOwnerLease *source) {
	auto verified=read_bound(source,ReadIntent::interrupted_first_trial);
	return verified&&verified->restore_exact_held_trial();
}
std::unique_ptr<OrdinaryRootRecovery> OrdinaryRootRecovery::read_first_prior_startup_under_custody(
		const ExistingDispatcherOwnerLease *source) {
	auto verified=read_bound(source,ReadIntent::prior_startup_only);
	if(!verified||!verified->held||!verified->held->pinned_origin)return {};
	if(verified->route()==RootRecoveryDecision::verified_no_selector)return verified;
	if(!verified->restore_exact_held_trial())return {};
	verified->decision=RootRecoveryDecision::verified_prior_restored;
	return verified;
}
bool OrdinaryRootRecovery::restore_exact_held_trial() {
	if(route()!=RootRecoveryDecision::verified_previous_only||!held||!held->first_trial_only||!held->authority)
		return false;
	auto &view=*held;
	const auto old_still_exact=[&]() {
		BY_HANDLE_FILE_INFORMATION observed{};
		return identify(view.verified_old_image,view.old_image_path,false,observed)&&same_file(view.old_image_id,observed)&&
				length(view.old_image_id)==length(observed)&&only_default_stream(view.verified_old_image)&&
				CompareFileTime(&view.old_image_id.ftCreationTime,&observed.ftCreationTime)==0&&
				CompareFileTime(&view.old_image_id.ftLastWriteTime,&observed.ftLastWriteTime)==0;
	};
	const auto active_path=view.workspace_path+LR"(\active)";
	BY_HANDLE_FILE_INFORMATION lookup{};
	if(!old_still_exact()||!identify(view.active,active_path,false,lookup)||
			!trenvoq_ordinary_selector::exact_recovery_file(FirstOrdinarySelectorWriter::recovery_stamp(view.trial_id),
					FirstOrdinarySelectorWriter::recovery_stamp(lookup)))return false;
	const FirstOrdinarySelectorWriter writer(view.workspace,view.lease,view.workspace_path,view.workspace_id,view.lease_id);
	// The observation holds a no-delete read handle. Release only this pin,
	// keeping old image, workspace, catalog and exact exclusive lease held.
	// The writer reopens relative to the anchored directory and refuses even
	// an identical copy with different file ID/creation/mtime.
	if(!CloseHandle(view.active.h))return false;
	view.active.h=INVALID_HANDLE_VALUE;
	return old_still_exact()&&writer.restore_first_root(view.recovered_trial,&view.trial_id)&&old_still_exact();
}
