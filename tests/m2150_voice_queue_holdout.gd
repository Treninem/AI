extends "res://tests/m2150_voice_queue.gd"

func _run() -> void:
	var wav := AudioStreamWAV.new()
	wav.format = AudioStreamWAV.FORMAT_16_BITS
	wav.mix_rate = 8000
	var silence := PackedByteArray()
	silence.resize(1600) # 100 ms of silence; no external audio or device.
	wav.data = silence
	wav_path = ProjectSettings.globalize_path("user://fixture.wav")
	if wav.save_to_wav(wav_path) != OK:
		quit(99)
		return

	# The real dummy audio player's finish signal must drain the successful sequence.
	fixture()
	var finished_amplitudes: Array = []
	q.speech_finished.connect(func(item): finished_amplitudes.append(item.meta.amplitude.duplicate()))
	q.pause()
	q.enqueue("Один")
	q.enqueue("Два")
	q.play()
	await complete(0,ok())
	await frames()
	check("natural_first", starts == ["Один"] and b.calls == ["Один","Два"])
	await create_timer(0.45).timeout
	check("real_player_finished", finishes == ["Один"])
	check("pending_prefetch_no_duplicate", b.calls.size() == 2 and b.active==1)
	await complete(1,ok())
	await create_timer(0.45).timeout
	check("natural_order", starts==["Один","Два"] and finishes==["Один","Два"])
	check("natural_single_inflight", b.max_active==1)
	check("natural_no_retained_stream", q.player.stream==null and not q.running)
	check("metadata_unchanged", finished_amplitudes == [[0.0],[0.0]])
	await cleanup()

	# Stop while next chunk is being prefetched, then two queued generations.
	fixture()
	q.pause()
	q.enqueue("Первый")
	q.enqueue("Предзагрузка")
	q.play()
	await complete(0,ok())
	q.stop()
	q.enqueue("Отменённый")
	await frames()
	q.stop()
	q.enqueue("Итоговый")
	await frames()
	check("cancel_prefetch_waits", b.calls==["Первый","Предзагрузка"] and b.active==1)
	await complete(1,fail())
	check("superseded_waiter_not_sent", b.calls==["Первый","Предзагрузка","Итоговый"])
	check("stale_error_not_shown", errors.is_empty())
	if b.calls.size()>2:
		await complete(2,ok())
	# Settle any unexpected old-baseline outstanding calls to make failure diagnostic.
	for i in range(b.calls.size()):
		if not b.outcomes.has(i):
			await complete(i,ok())
	await create_timer(0.45).timeout
	check("only_latest_generation_plays", starts==["Первый","Итоговый"])
	check("prefetch_cancel_one_inflight", b.max_active==1)
	await cleanup()

	# Explicit retry by the user after failure remains possible, without hidden replay.
	fixture()
	q.enqueue("Неудача")
	await complete(0,fail())
	check("direct_failure_visible", errors.size()==1 and not q.running and q.items.is_empty())
	q.enqueue("Неудача")
	await complete(1,ok())
	await create_timer(0.45).timeout
	check("explicit_retry_allowed", b.calls==["Неудача","Неудача"] and starts==["Неудача"] and finishes==["Неудача"])
	await cleanup()

	# A finish subscriber may enqueue more speech; it must not start a parallel pump.
	fixture()
	q.speech_finished.connect(func(item):
		if item.text=="A":
			q.enqueue("B"))
	q.enqueue("A")
	await complete(0,ok())
	await create_timer(0.45).timeout
	check("reentrant_finish_queued", b.calls==["A","B"] and q.running)
	await complete(1,ok())
	await create_timer(0.45).timeout
	check("reentrant_finish_order", starts==["A","B"] and finishes==["A","B"] and b.max_active==1)
	await cleanup()

	print("M2150_HOLDOUT=",passed,"/",n)
	quit(0 if passed==n else 1)
