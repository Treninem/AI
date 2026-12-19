extends Node
## Disposable packaging proof. No service is loaded, extracted, or started.
const Payload := "res://fixture_dispatcher/managed_dispatcher.bin"
const MaxBytes := 4 * 1024 * 1024

func _ready() -> void:
	var packed := FileAccess.open(Payload, FileAccess.READ)
	if packed == null or packed.get_length() <= 2 or packed.get_length() > MaxBytes:
		push_error("Embedded diagnostic PE payload not present")
		return
	var bytes := packed.get_buffer(packed.get_length())
	packed.close()
	if bytes[0] != 77 or bytes[1] != 90:
		push_error("Embedded diagnostic payload is not a PE")
		return
	var hashing := HashingContext.new()
	if hashing.start(HashingContext.HASH_SHA256) != OK or hashing.update(bytes) != OK:
		push_error("Unable to hash embedded diagnostic payload")
		return
	print("TRENVOQ_EMBEDDED_DISPATCH_PAYLOAD_OK pid=%d bytes=%d sha=%s" %
		[OS.get_process_id(), bytes.size(), hashing.finish().hex_encode()])
