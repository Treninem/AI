// Win32-only internal predicate. A receipt does not outlive the exact
// kernel process, Job and connected pipe. This predicate issues no grant.
static bool ordinary_owned_main_peer_live(HANDLE process,HANDLE job,HANDLE reply,
		DWORD pid,const FILETIME &expected_birth) {
	ULONG peer=0;
	BOOL same_job=FALSE;
	FILETIME birth{},ended{},kern{},usr{};
	return pid&&process!=INVALID_HANDLE_VALUE&&job!=INVALID_HANDLE_VALUE&&reply!=INVALID_HANDLE_VALUE&&
		GetProcessId(process)==pid&&WaitForSingleObject(process,0)==WAIT_TIMEOUT&&
		GetNamedPipeClientProcessId(reply,&peer)&&peer==pid&&
		IsProcessInJob(process,job,&same_job)&&same_job&&
		GetProcessTimes(process,&birth,&ended,&kern,&usr)&&
		CompareFileTime(&birth,&expected_birth)==0&&WaitForSingleObject(process,0)==WAIT_TIMEOUT;
}
