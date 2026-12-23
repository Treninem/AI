extends SceneTree
func _initialize() -> void:
    call_deferred("_run")
func _check(condition: bool, label: String) -> bool:
    if not condition:
        printerr("LOCAL_NUMERIC_COMPOSER_FAIL ",label)
        quit(1)
    return condition
func _run() -> void:
    var updater := root.get_node_or_null("AuroraUpdate") as AuroraUpdateManager
    if updater != null:
        updater.set_auto_check(false);updater.set_auto_download(false);updater.set_auto_apply(false)
    var main := (load("res://main.tscn") as PackedScene).instantiate()
    root.add_child(main)
    current_scene = main
    for i in range(4):
        await process_frame
    var chats := main.get("chats") as ChatStore
    var editor := main.get("input") as TextEdit
    var ai := main.get("ai") as AIClient
    if not _check(chats != null and editor != null and ai != null,"main controls missing"): return
    var runtime := ai.core_runtime.desktop_runtime
    var expected := {"47×16":"752","Сколько секунд в трёх минутах?":"180 с","Сколько минут в двух часах? Ответь только числом.":"120","Вычисли (3,5+2,25)*2":"11,5","Вычисли 7/3":"7/3","Переведи 5 кг в граммы":"5000 г"}
    for query in expected:
        var chat := chats.create_chat()
        main.call("_render_active_chat")
        editor.text = query
        var start := Time.get_ticks_msec()
        main.call_deferred("_submit_current")
        while Time.get_ticks_msec() - start < 2000 and chats.get_chat(chat).get("messages",[]).size() < 2:
            await process_frame
        var messages: Array = chats.get_chat(chat).get("messages",[])
        if not _check(messages.size()==2,"reply missing for "+query): return
        var msg: Dictionary = messages[-1]
        var meta: Dictionary = msg.get("metadata",{})
        if not _check(msg.get("content","")==expected[query] and meta.get("response_origin","")=="local_numeric_calculator" and meta.get("runtime","")=="local_numeric_calculator" and meta.get("active_model","x")=="" and runtime.server_pid==0,"wrong value/origin or model boot "+JSON.stringify(msg)): return
        for i in range(2): await process_frame
        var origin := main.find_child("MessageOrigin",true,false) as Label
        if not _check(origin!=null and origin.is_visible_in_tree() and origin.text.contains("Локальный калькулятор"),"visible calculator origin missing"):return
        print("LOCAL_NUMERIC_COMPOSER_CASE ",JSON.stringify({"query":query,"answer":msg.content,"elapsed_ms":Time.get_ticks_msec()-start,"origin":meta.response_origin,"engine_pid":runtime.server_pid}))
    print("LOCAL_NUMERIC_COMPOSER_SMOKE PASS cases=",expected.size())
    main.queue_free()
    await process_frame
    quit(0)
