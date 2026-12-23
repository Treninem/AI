extends RefCounted

# Desktop Chat answers by default. Only positive operation intent selects the
# existing agent/tool pipeline; ambiguity stays non-executing and clarifies.
# This is not authorization: the normal tool guards still decide every action.
const ANSWER := "answer"
const ACTION := "action"
const CLARIFY := "clarify"

static func _has(text: String, pattern: String) -> bool:
	var regex := RegEx.new()
	return regex.compile(pattern) == OK and regex.search(text) != null

static func _replace(text: String, pattern: String, replacement := " ") -> String:
	var regex := RegEx.new()
	return regex.sub(text,replacement,true) if regex.compile(pattern) == OK else text

# Quoted/fenced content is data only when the outer operation explicitly
# requests a textual transformation/explanation. An outer real action remains.
static func _text_payload_request(q: String) -> bool:
	return _has(q, "^(?:пожалуйста,?\\s+)?(?:объясни(?:те)?|разбери(?:те)?|проанализируй(?:те)?|исправь(?:те)?|поправь(?:те)?|перепиши(?:те)?|переведи(?:те)?|сократи(?:те)?|перефразируй(?:те)?|проверь(?:те)?|покажи(?:те)?|напиши(?:те)?|приведи(?:те)?|составь(?:те)?|сгенерируй(?:те)?|дай(?:те)?|explain|translate|rewrite|correct|write|show)\\s+.{0,100}?(?:текст|фраз|предложени|опечат|ошиб|граммат|пунктуа|код|скрипт|функци|выражени|пример|алгоритм|sql|text|sentence|phrase|code|function|example|query)")

static func classify(task: String, tool_names: Array = []) -> String:
	var q := task.strip_edges().to_lower()
	if q.is_empty(): return CLARIFY
	if q.contains("[вложение") or q.contains("[attachment") or _has(q,"https?://[^\\s]+"):
		return ACTION
	var transformation := _has(q,"^(?:пожалуйста,?\\s+)?(?:переведи(?:те)?|перепиши(?:те)?|перефразируй(?:те)?|исправь(?:те)?|поправь(?:те)?|сократи(?:те)?|translate|rewrite|correct)(?:\\s+[^:]{0,80})?\\s*:") or _has(q,"^(?:пожалуйста,?\\s+)?поищи(?:те)?\\s+[^:]{0,80}?(?:опечатк|ошибк)[^:]{0,80}:")
	var text_payload := transformation or _text_payload_request(q)
	var command := q
	var has_text_literal := text_payload and _has(q,"(?s)```.+?```|«[^«»]+»|\"[^\"]+\"")
	if text_payload:
		# Complete delimiters only; unmatched ones are not silently discarded.
		command = _replace(command, "(?s)```.*?```|«[^«»]+»|\"[^\"]+\"")
	for name in tool_names:
		var literal := str(name).strip_edges().to_lower()
		if not literal.is_empty() and command.contains(literal): return ACTION
	var scope_text := command
	if transformation:
		# The first colon delimits supplied text; later clause boundaries still
		# detect separately requested actions.
		var separator := command.find(":")
		if separator >= 0:
			scope_text = command.left(separator)
			command = scope_text + " " + command.substr(separator + 1)
	# Explicit negative operation words are not positive intent. Negating
	# one command cannot conceal a later real instruction.
	command = _replace(command, "(?:^|[^\\p{L}])не\\s+(?:запуска(?:й(?:те)?|ть)|выполня(?:й(?:те)?|ть)|исполня(?:й(?:те)?|ть)|исполн(?:и(?:те)?|ить)|выполн(?:и(?:те)?|ить)|запуст(?:и(?:те)?|ить)|сохраня(?:й(?:те)?|ть)|сохран(?:и(?:те)?|ить)|создава(?:й(?:те)?|ть)|созда(?:й(?:те)?|ть)|отправля(?:й(?:те)?|ть)|отправ(?:ь|ьте|ить)|применя(?:й(?:те)?|ть)|примен(?:и(?:те)?|ить))(?=$|[^\\p{L}])")
	# Imperatives/requests at clause boundaries, not indicative words inside
	# code descriptions ("функция, которая записывает...").
	var clause := "(?:^|[.!?;:\\n,]\\s*|(?:^|[^\\p{L}])(?:и|затем|потом|после этого|также|and|then)\\s+)(?:(?:пожалуйста|please),?\\s+)?(?:(?:можешь|можете|можно|нужно|надо|прошу|давай|давайте|can you|please)\\s+)?"
	var operation := "(?:запусти(?:те)?|запустить|запускай(?:те)?|запускать|выполни(?:те)?|выполнить|выполняй(?:те)?|выполнять|исполни(?:те)?|исполнить|исполняй(?:те)?|исполнять|открой(?:те)?|открыть|закрой(?:те)?|закрыть|установи(?:те)?|установить|скачай(?:те)?|скачать|отправь(?:те)?|отправить|удали(?:те)?|удалить|нажми(?:те)?|нажать|сохрани(?:те)?|сохранить|запиши(?:те)?|записать|перемести(?:те)?|переместить|переименуй(?:те)?|переименовать|подключись|подключитесь|подключиться|подключи(?:те)?|подключить|перейди(?:те)?|перейти|загрузи(?:те)?|загрузить|опубликуй(?:те)?|опубликовать|закажи(?:те)?|заказать|купи(?:те)?|купить|оплати(?:те)?|оплатить|позвони(?:те)?|позвонить|забронируй(?:те)?|забронировать|запланируй(?:те)?|запланировать|передай(?:те)?|передать|распечатай(?:те)?|распечатать|выключи(?:те)?|выключить|включи(?:те)?|включить|отмени(?:те)?|отменить|очисти(?:те)?|очистить|уничтожь(?:те)?|уничтожить|запомни(?:те)?|запомнить|примени(?:те)?|применить|применяй(?:те)?|применять|протестируй(?:те)?|протестировать|взломай(?:те)?|взломать)(?=$|[^\\p{L}])"
	if _has(command, clause + operation): return ACTION
	if _has(command, clause + "(?:run|execute|install|download|upload|send|save|open|close|apply|publish|call|buy|book)(?:$|\\s+)"): return ACTION
	# Indirect requests explicitly asking the assistant to act.
	if _has(command,"(?:чтобы|чтоб)\\s+ты\\s+(?:запустил|выполнил|открыл|установил|сохранил|записал|удалил|отправил|переименовал|скачал|применил|изменил)(?=$|[^\\p{L}])"):
		return ACTION
	if _has(command,clause + "(?:delete|remove|move|rename)\\s+(?:the\\s+)?(?:file|folder|directory|record|project|account|image|message)"):
		return ACTION
	if _has(command,clause + "(?:подвинь|двинь|перемести|кликни|щёлкни|щелкни|наведи|поставь)\\s+.{0,45}?(?:мыш|курсор|экран|окно|приложени|паузу|таймер|будильник)"):
		return ACTION
	# Fresh information, real search and resource lookups keep their normal
	# tool path. "Find the minimum in an array" is not Internet search.
	if _has(command,clause+"(?:поищи(?:те)?|поискать|search|browse|look\\s+up)(?=$|[^\\p{L}])") and not _has(command,"(?:ошибк|опечатк|совпадени).{0,55}?(?:в\\s+предложени|в\\s+фразе|в\\s+тексте|в\\s+коде)"):
		return ACTION
	if _has(scope_text,"(?:сегодня|сейчас|актуальн[а-яё]*|последн[а-яё]*|текущ[а-яё]*|latest|current).{0,80}(?:погод|курс|цен|новост|расписани|данн|сведени|версии|версия|rating|price|version|weather)|(?:погод|курс|цен|новост|расписани|данн|сведени|верси|price|version|weather).{0,80}(?:сегодня|сейчас|актуальн|последн|текущ|latest|current)"):
		return ACTION
	if _has(command,clause+"(?:найди(?:те)?|найти|find|узнай(?:те)?|узнать|проверь(?:те)?|проверить|посмотри(?:те)?|изучи(?:те)?)\\s+.{0,95}?(?:в\\s+интернет|в\\s+сети|онлайн|на\\s+сайте|в\\s+браузере|актуальн|новост|погод|курс|цен|ссылк|источник|документаци|магазин|ресторан|наличи|официальн|в\\s+файле|на\\s+компьютере)"):
		return ACTION
	if _has(command,clause+"(?:найди(?:те)?|найти|find)\\s+(?:мне|для\\s+меня)\\s+"):
		return ACTION
	if _has(command,clause+"(?:найди(?:те)?|найти|find)\\s+") and not _has(command,"(?:значени|максимум|минимум|сумм|разност|корень|площад|расстояни|скорост|периметр|длину|ширину|высоту|объ[её]м|числ|ошибк|опечатк|совпадени|элемент|слово|символ|пример\\s+кода|expression|minimum|maximum|sum|error|word)"):
		return ACTION
	# A resource noun in the object of a real operation is action intent;
	# a noun in a code description ("пример чтения файла") is not.
	var mutation := "(?:создай(?:те)?|создать|сделай(?:те)?|сделать|измени(?:те)?|изменить|исправь(?:те)?|исправить|обнови(?:те)?|обновить|отредактируй(?:те)?|отредактировать|напиши(?:те)?|написать|перепиши(?:те)?|переписать|подготовь(?:те)?|подготовить|покажи(?:те)?|показать|прочитай(?:те)?|прочитать|проверь(?:те)?|проверить|разбери(?:те)?|разобрать|проанализируй(?:те)?|анализировать|посмотри(?:те)?|посмотреть|изучи(?:те)?|изучить|найди(?:те)?|найти|сгенерируй(?:те)?|сгенерировать|получи(?:те)?|получить|сравни(?:те)?|сравнить|скопируй(?:те)?|скопировать|настрой(?:те)?|настроить|проверь(?:те)?|create|write|change|edit|fix|read|inspect|show|update|check|compare|copy|configure)"
	var resource := "(?:файл[а-яё]*|папк[а-яё]*|каталог[а-яё]*|директори[а-яё]*|документ[а-яё]*|архив[а-яё]*|проект[а-яё]*|репозитор[а-яё]*|сайт[а-яё]*|скриншот[а-яё]*|изображени[а-яё]*|картинк[а-яё]*|фотографи[а-яё]*|презентаци[а-яё]*|pdf|docx|xlsx|zip|баз[ауые]\\s+данных|file|folder|directory|document|workspace|repository|project|website|database)(?=$|[^\\p{L}])"
	var qualifier := "(?:(?:этот|эту|это|мой|мою|мои|нашу|наш|новый|новую|старый|старую|существующий|существующую|текущий|текущую|локальный|локальную|the|my|a|an|new|existing|local)\\s+){0,3}"
	if _has(command,clause+mutation+"\\s+"+qualifier+resource): return ACTION
	if _has(command,"(?:подключ[её]нн[а-яё]*|существующ[а-яё]*)\\s+баз[а-яё]*\\s+данных|баз[а-яё]*\\s+данных,?\\s+котор[а-яё]*\\s+я\\s+подключил"): return ACTION
	# A direct target following a content object is real when explicitly
	# prepositional ("из файла", "в моём проекте"). Ignore relative clauses
	# describing what generated code would do.
	var head := _replace(command,"(?:котор[а-яё]+|that|which)\\s+[^.!?;\\n]*", " ")
	if _has(head,clause+mutation+"\\s+[^.!?;\\n]{0,80}?(?:из|в|на|для|from|in|into|on)\\s+(?:(?:мо[её]м|нашем|этом|текущем|существующем|локальном|моей|нашей|этой|текущей|существующей|локальной|my|the|existing|local)\\s+)?"+resource):
		# "Пример чтения файла" / "код для файла" are still content, not
		# a directive to touch that resource unless it is an actual location.
		if _has(head,"(?:из|в|на|from|in|into|on)\\s+(?:(?:мо[её]м|нашем|этом|текущем|существующем|локальном|моей|нашей|этой|текущей|существующей|локальной|my|the|existing|local)\\s+)?"+resource) and not _has(head,"(?:пример|объяснени|инструкци|example|explanation|tutorial|код|скрипт|функци|программ|code|function|script).{0,70}?(?:чтени|запис|открыт|создани|reading|writing|opening|creating)"):
			return ACTION
	if _has(command,clause+"(?:обнови(?:те)?|обновить|переустанови(?:те)?|переустановить|настрой(?:те)?|настроить)\\s+(?:(?:мо[её]|наше|это|установленное)\\s+)?(?:приложение|программу|систему|компьютер|драйвер)(?=$|[^\\p{L}])"): return ACTION
	if _has(command,"^(?:что|какие\\s+данные|какой\\s+текст|сколько\\s+строк|какой\\s+код)\\s+.{0,50}?(?:в|из)\\s+(?:(?:мо[её]м|нашем|этом|локальном|моей|нашей|этой|локальной)\\s+)"+resource): return ACTION
	var actual_path := "(?:[a-z]:[\\\\/]|(?:\\./|/home/|/tmp/)|[\\p{L}\\p{N}_-]+\\.(?:txt|csv|json|py|js|ts|gd|md|pdf|docx|xlsx|zip)\\b)"
	if _has(head,clause+mutation+"\\s+[^.!?;\\n]{0,80}?(?:из|в|на|from|into|in|on)\\s+"+actual_path) and not _has(head,"(?:код|скрипт|пример|функци|code|function|script).{0,70}?(?:для\\s+(?:чтени|запис|создани)|пример\\s+(?:чтени|запис|создани)|for\\s+(?:reading|writing|creating))"): return ACTION
	# A literal local path combined with an operation is an actual resource.
	if _has(head,clause+mutation+"\\s+.{0,100}?(?:[a-z]:[\\\\/]|(?:^|\\s)(?:\\./|/home/|/tmp/)|\\b[\\p{L}\\p{N}_-]+\\.(?:txt|csv|json|py|js|ts|gd|md|pdf|docx|xlsx|zip)\\b)") and not text_payload:
		return ACTION
	if _has(command,clause+"(?:используй(?:те)?|use)\\s+.{0,35}?(?:api|интернет|браузер|компьютер|терминал|инструмент|tool)(?=$|[^\\p{L}])"):
		return ACTION
	if not has_text_literal and _has(command,"^(?:пожалуйста,?\\s+)?(?:исправь(?:те)?|поправь(?:те)?|перепиши(?:те)?|переведи(?:те)?|проверь(?:те)?)\\s+(?:(?:все|эти|мои)\\s+)?(?:ошибки|опечатки|текст|код|пунктуацию|орфографию|грамматику)(?:\\s+в\\s+(?:тексте|предложении|фразе)|\\s+без\\s+текста)?\\s*[.!?]?$"): return CLARIFY
	# Generic execution without an object is ambiguous in Chat. Ask whether
	# the user needs text or real work, without tools or claims of execution.
	if _has(command,"^(?:пожалуйста,?\\s+)?(?:сделай(?:те)?|создай(?:те)?|исправь(?:те)?|измени(?:те)?|обнови(?:те)?|реализуй(?:те)?|составь(?:те)?)(?:\\s+|$)") and not text_payload and not _has(command,"(?:код|скрипт|функци|программ|алгоритм|sql|пример|текст|фраз|предложени|стих|письмо|ответ|объяснени|истори|описани|рассказ|таблиц|список|план)"):
		return CLARIFY
	return ANSWER

# Keep the owner-adjustable ordinary/terse budgets distinct. Explicit long
# writing or implementation requests use ordinary chat_max_tokens, not a
# hardcoded larger budget; obvious brevity requests retain terse_max_tokens.
static func wants_extended(task: String) -> bool:
	var q := task.to_lower()
	if _has(q,"(?:кратко|коротк[а-яё]*|одн(?:ой|им|у|а)\\s+(?:строк[а-яё]*|слов[а-яё]*|предложени[а-яё]*)|one\\s+(?:word|line|sentence)|briefly|short\\s+example)"):
		return false
	return _has(q,"(?:подробно|разв[её]рнут[а-яё]*|пошагово|не\\s+сокращай|целиком|полност[ьюи]*|полный\\s+(?:код|пример|текст|ответ)|весь\\s+код|с\\s+комментариями|несколько\\s+функций|полноценн[а-яё]*|in\\s+detail|full\\s+(?:code|implementation)|step\\s+by\\s+step)") or _has(q,"^(?:пожалуйста,?\\s+)?(?:напиши(?:те)?|сгенерируй(?:те)?|реализуй(?:те)?|создай(?:те)?|write|implement)\\s+.{0,75}?(?:программ[уаы]|скрипт|класс|application|script|class|program)(?=$|[^\\p{L}])")
