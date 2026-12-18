extends RefCounted
## A user-selected file preflight. Reads only a bounded header, never imports,
## executes, uploads, expands containers, or returns private file content.

const HEADER_BYTES := 4096
const ZIP_FORMATS := ["zip", "docx", "xlsx", "pptx", "odt", "ods", "epub"]

static func inspect(path: String, platform: String) -> Dictionary:
	var file := FileAccess.open(path, FileAccess.READ)
	if file == null:
		return {"state": "unreadable", "message": "Файл не удалось открыть. Проверьте путь и доступ."}
	var size := file.get_length()
	var header := file.get_buffer(mini(size, HEADER_BYTES))
	file.close()
	var result := {"state": "unverified", "bytes": size, "bytes_read": header.size()}
	var ext := path.get_extension().to_lower()
	var label := ext.to_upper() if not ext.is_empty() else "без расширения"
	if size == 0:
		result["state"] = "empty"
		result["message"] = "Файл пуст (0 байт)."
	elif ext in AttachmentManager.TEXT_EXTENSIONS:
		var whole_file := size == header.size()
		var valid := _text_prefix_valid(header, whole_file)
		result["state"] = "text_readable" if valid and whole_file else ("text_prefix" if valid else "not_utf8_text")
		if not valid:
			result["message"] = "Начало файла не похоже на обычный текст UTF‑8. Если это текст, попробуйте сохранить копию в UTF‑8."
		else:
			var budget := OwnerResourcePolicy.value("attachment_text_bytes")
			var size_note := " Файл превышает лимит загрузки текста целиком." if budget > 0 and size > budget else ""
			result["message"] = "%s (%s). %s%s" % [label, String.humanize_size(size), "Текст UTF‑8 читается." if whole_file else "Начало читается как UTF‑8; остальное не проверено.", size_note]
	elif ext == "pdf" or ext in ZIP_FORMATS:
		var signature := header.slice(0, 1024).get_string_from_ascii().contains("%PDF-") if ext == "pdf" else _zip_header(header)
		result["state"] = "header_match" if signature else "header_mismatch"
		result["message"] = "%s (%s). %s" % [label, String.humanize_size(size), "Заголовок совпадает; содержимое не проверено." if signature else "Ожидаемый заголовок не найден. Проверьте формат или выгрузите файл заново."]
	else:
		result["message"] = "%s (%s). Файл открывается, но формат не проверен." % [label, String.humanize_size(size)]
	if platform == "Linux" and result["state"] in ["header_match", "unverified"]:
		result["message"] += " Расширенный разбор вложений в этой сборке Linux недоступен."
	return result

static func _zip_header(data: PackedByteArray) -> bool:
	return data.size() >= 4 and data[0] == 80 and data[1] == 75 and (
		(data[2] == 3 and data[3] == 4) or (data[2] == 5 and data[3] == 6) or
		(data[2] == 7 and data[3] == 8))

static func _text_prefix_valid(data: PackedByteArray, whole: bool) -> bool:
	var i := 0
	while i < data.size():
		var first := data[i]
		if first < 0x80:
			if first < 0x20 and first not in [9, 10, 12, 13]:
				return false
			i += 1
			continue
		var extra := 1 if first >= 0xC2 and first <= 0xDF else (2 if first >= 0xE0 and first <= 0xEF else (3 if first >= 0xF0 and first <= 0xF4 else 0))
		if extra == 0:
			return false
		for j in range(1, extra + 1):
			if i + j >= data.size():
				return not whole
			var byte := data[i + j]
			if byte < 0x80 or byte > 0xBF:
				return false
			if j == 1 and ((first == 0xE0 and byte < 0xA0) or (first == 0xED and byte >= 0xA0)
				or (first == 0xF0 and byte < 0x90) or (first == 0xF4 and byte >= 0x90)):
				return false
		i += extra + 1
	return true
