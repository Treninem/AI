extends RefCounted

# Loaded after the verified extension registered its compiled class.
func run_native_provider(provider: TrenvoqWindowsManagedNative) -> bool:
	var available: bool = provider.managed_update_ready()
	var inventory: Dictionary = provider.scan_managed_install()
	return not available and inventory.is_empty()
