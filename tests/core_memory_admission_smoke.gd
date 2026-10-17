extends SceneTree

const Admission = preload("res://scripts/core_memory_admission.gd")

func _initialize() -> void:
	var model_bytes := 1282439264
	var required := maxi(Admission.MIN_FREE_BYTES, model_bytes * 2 + 536870912)
	assert(not Admission.assess(371264 * 1024, model_bytes).ok)
	assert(Admission.assess(371264 * 1024, model_bytes).reason == "insufficient_physical_memory")
	assert(not Admission.assess(required - 1, model_bytes).ok)
	assert(Admission.assess(required, model_bytes).ok)
	assert(not Admission.assess(-1, model_bytes).ok)
	assert(Admission.assess(-1, model_bytes).reason == "physical_memory_unknown")
	assert(not Admission.assess(required, 0).ok)
	assert(Admission.assess(required, 0).reason == "model_size_unknown")
	assert(not Admission.assess(required, 4 * 1024 * 1024 * 1024).ok)
	assert(Admission.is_resource_failure("Ошибка модели: Недостаточно свободной физической памяти для запуска AuroraFox Core."))
	assert(not Admission.is_resource_failure("Ошибка модели: Core request deadline: no_progress"))
	assert(not Admission.is_resource_failure("Недостаточно свободной физической памяти"))
	print("CORE_MEMORY_ADMISSION_SMOKE_PASS")
	quit(0)
