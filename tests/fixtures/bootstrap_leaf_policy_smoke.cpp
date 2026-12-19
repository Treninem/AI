#include "bootstrap_leaf_policy.h"
#include <cassert>
#include <iostream>

using namespace trenvoq_owned_bootstrap;
int main() {
	const auto valid=L"tq-bootstrap-fixture-0123456789abcdef0123456789abcdef";
	assert(allowed_materialization_leaf(valid,true,true));
	assert(!allowed_materialization_leaf(valid,true,false));
	assert(!allowed_materialization_leaf(valid,false,true));
	assert(allowed_materialization_leaf(L".incoming",false,true));
	assert(!allowed_materialization_leaf(L".incoming",false,false));
	assert(allowed_materialization_leaf(L"TrenvoqManagedDispatcher.exe",false,false));
	assert(!allowed_materialization_leaf(L"TrenvoqManagedDispatcher.exe",false,true));
	assert(!allowed_materialization_leaf(L"trenvoqmanageddispatcher.exe",false,false));
	assert(!allowed_materialization_leaf(L"../TrenvoqManagedDispatcher.exe",false,false));
	assert(!allowed_materialization_leaf(L"TrenvoqManagedDispatcher.exe:evil",false,false));
	assert(!allowed_materialization_leaf(L"tq-bootstrap-fixture-0123456789ABCDEF0123456789abcdef",true,true));
	assert(!allowed_materialization_leaf(L"tq-bootstrap-fixture-0123456789abcdef0123456789abcde/",true,true));
	assert(!allowed_materialization_leaf(L"tq-bootstrap-fixture-0123456789abcdef0123456789abcde",true,true));
	assert(!allowed_materialization_leaf(L"tq-bootstrap-fixture-0123456789abcdef0123456789abcdeff",true,true));
	std::cout << "TRENVOQ_FIXTURE_MATERIALIZER_LEAF_POLICY_OK exact_relative_names=true create_only=true ntfs_not_exercised=true\n";
}
