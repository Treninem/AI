class_name CoreMemoryAdmission
extends RefCounted

# A new Windows llama-server mapped to the bundled 1.28 GiB GGUF has reached
# more than 3 GiB peak RSS in real Core CI. Keep a physical-memory margin so
# opening Fox does not push an already busy owner PC into hard paging.
const MIN_FREE_BYTES := 3758096384 # 3.5 GiB, provisional until owner-PC acceptance.

static func assess(free_bytes: int, model_bytes: int) -> Dictionary:
	if model_bytes <= 0:
		return {"ok": false, "reason": "model_size_unknown", "required_free_bytes": MIN_FREE_BYTES, "free_bytes": free_bytes}
	if free_bytes < 0:
		return {"ok": false, "reason": "physical_memory_unknown", "required_free_bytes": MIN_FREE_BYTES, "free_bytes": free_bytes}
	# A future larger user-selected model must not inherit the small-model floor.
	var required := maxi(MIN_FREE_BYTES, model_bytes * 2 + 536870912)
	return {"ok": free_bytes >= required, "reason": "" if free_bytes >= required else "insufficient_physical_memory", "required_free_bytes": required, "free_bytes": free_bytes}

static func is_resource_failure(answer: String) -> bool:
	if not answer.begins_with("Ошибка модели:"):
		return false
	return answer.contains("Недостаточно свободной физической памяти") or answer.contains("Не удалось проверить свободную физическую память") or answer.contains("Не удалось проверить размер локальной модели")
