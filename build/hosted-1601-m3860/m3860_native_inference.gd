extends SceneTree
# Diagnostic only. Do not execute a generated action; do not use external APIs.
const QUESTIONS := {
 "P26-T002-001": "Сократи дробь 66/90 до несократимого вида.",
 "P26-T005-001": "В треугольнике два внутренних угла равны 34° и 71°. Найди третий.",
 "P26-T009-001": "В коробке ровно 64 детали. Вероятность случайно достать исправную равна 7/8. Сколько деталей дефектны?"
}
const ENGINE_SHA := "489ac235aecb3e3778bc2d42dec27d9eb06079cffbd9471a3d20dc97dd68fae2"
const MODEL_SHA := "d2387ca2dbfee2ffabce7120d3770dadca0b293052bc2f0e138fdc940d9bc7b5"
const DIRECT_STAGES := ["before_task", "before_direct_chat", "after_direct_chat"]
var stages: Array[String] = []
var tool_calls := 0
var preflight := false
var finished := false
var ai: AIClient
var mem: MemoryStore
var registry: ToolRegistry
var agent: AgentCore

func _initialize() -> void:
 call_deferred("_run")

func _gate(stage: String, _detail: Dictionary) -> Dictionary:
 stages.append(stage)
 if stage in DIRECT_STAGES and (not preflight or stage == "before_task"):
  return {"allowed":true}
 return {"allowed":false,"reason":"m3860_no_action_authority"}

func _tool_called(_name: String, _args: Dictionary) -> void:
 tool_calls += 1

func _init_nodes() -> void:
 ai = AIClient.new()
 mem = MemoryStore.new()
 registry = ToolRegistry.new()
 agent = AgentCore.new()
 root.add_child(ai)
 root.add_child(mem)
 root.add_child(registry)
 registry.tool_called.connect(_tool_called)
 agent.setup(ai, mem, registry)
 root.add_child(agent)

func _done(code: int) -> void:
 if finished: return
 finished = true
 if is_instance_valid(agent): agent.free()
 if is_instance_valid(registry): registry.free()
 if is_instance_valid(mem): mem.free()
 if is_instance_valid(ai): ai.free()
 quit(code)

func _fail(reason: String, code: int) -> void:
 print("M3860_REFUSAL ", reason)
 _done(code)

func _safe_outcome(value: String) -> String:
 return value if value in ["not_run", "answered", "empty_response", "failed"] else "unknown"

func _error_class(text: String) -> String:
 var s := text.to_lower()
 if s.is_empty(): return "none"
 if s.contains("no_progress") or s.contains("прогресс"): return "progress_timeout"
 if s.contains("deadline") or s.contains("timeout") or s.contains("секунд") or s.contains("время ожидания"): return "deadline_or_timeout"
 if s.contains("cancel") or s.contains("отмен"): return "cancelled"
 if s.contains("http"): return "http"
 if s.contains("json") or s.contains("protocol"): return "protocol"
 if s.contains("empty") or s.contains("пуст"): return "empty"
 if s.contains("не установлена") or s.contains("отсутствует") or s.contains("gguf"): return "model_unavailable"
 return "other"

func _run() -> void:
 var args := OS.get_cmdline_user_args()
 preflight = args == PackedStringArray(["--preflight"])
 if preflight:
  # Offline route-only compilation and admission check. No real inference.
  _init_nodes()
  var count := 0
  for key in QUESTIONS:
   stages.clear()
   var answer := await agent.run_task_scoped(QUESTIONS[key], [], _gate, Callable())
   if stages == ["before_task", "before_direct_chat"] and answer == AgentCore.EXECUTION_CONTROL_PREFIX + "m3860_no_action_authority":
    count += 1
  var ok := count == QUESTIONS.size() and registry.tools.size() == 20 and tool_calls == 0 and ai.core_runtime._last_local_request_sequence == 0
  print("M3860_PREFLIGHT routes=",count,"/",QUESTIONS.size()," model_calls=0 tool_calls=",tool_calls," ok=",ok)
  _done(0 if ok else 1)
  return
 # Native mode additionally requires an externally verified, exact disposable
 # runner and owned executable/firewall setup. This is not a GUI startup gate.
 if OS.get_name() != "Windows" or not OS.has_feature("editor") or OS.get_environment("RUNNER_ENVIRONMENT") != "github-hosted" or OS.get_environment("GITHUB_REPOSITORY") != "Treninem/AI" or OS.get_environment("TQ_M3860_NATIVE_ADMITTED") != "1":
  _fail("native_runner_not_admitted", 20); return
 if args.size() != 1 or not QUESTIONS.has(args[0]):
  _fail("unknown_frozen_case", 21); return
 if not OS.get_environment("UPDATE_KEY_B64").is_empty() or not OS.get_environment("AURORAFOX_PROMOTION_API_TOKEN").is_empty():
  _fail("unexpected_secret_environment", 22); return
 var expected_profile := OS.get_environment("TQ_M3860_EXPECTED_PROFILE").replace("\\", "/").trim_suffix("/").to_lower()
 if expected_profile.is_empty() or OS.get_user_data_dir().replace("\\", "/").trim_suffix("/").to_lower() != expected_profile:
  _fail("unexpected_profile", 23); return
 for p in ["user://memory.json", "user://knowledge.json", "user://aurora_core_settings.json", "user://models/aurorafox-main.gguf", "user://aurorafox_chats.json", "user://aurorafox_skills.json", "user://aurorafox_failures.json", "user://aurorafox_checkpoints.json", "user://owner_resources.cfg", "user://memory_vectors.json"]:
  if FileAccess.file_exists(p):
   _fail("nonfresh_profile", 24); return
 var model := AuroraBundledCoreModel.windows_packaged_path()
 var engine := OS.get_executable_path().get_base_dir().path_join("core_runtime/engine/llama-server.exe")
 if FileAccess.get_sha256(model) != MODEL_SHA or FileAccess.get_sha256(engine) != ENGINE_SHA:
  _fail("asset_hash_mismatch", 25); return
 _init_nodes()
 if registry.tools.size() != 20 or ai.core_runtime.desktop_runtime.engine_path() != engine or ai.core_runtime.model_path != model or ai.core_runtime._last_local_request_sequence != 0:
  _fail("asset_or_registry_admission", 26); return
 # Do not free a live coroutine's Nodes mid-await. Stop the owned engine;
 # tree teardown handles the rest and the outer job independently bounds exit.
 create_timer(185.0).timeout.connect(func():
  if not finished:
   finished = true
   print("M3860_REFUSAL diagnostic_process_timeout")
   ai.core_runtime.desktop_runtime.stop(true)
   quit(124)
 )
 var started := Time.get_ticks_msec()
 var answer := await agent.run_task_scoped(QUESTIONS[args[0]], [], _gate, Callable())
 var runtime := ai.core_runtime
 var origin := "unknown"
 if runtime._last_runtime == "aurora_core_desktop": origin = "aurora_core_desktop"
 elif runtime._last_runtime == "aurora_core_native": origin = "aurora_core_native"
 elif runtime._last_runtime.is_empty(): origin = "none"
 var answered := runtime._last_local_request_outcome == "answered" and origin == "aurora_core_desktop" and runtime._last_model_path == model and runtime._last_local_request_sequence == 1 and stages == DIRECT_STAGES and tool_calls == 0 and not answer.strip_edges().is_empty() and not answer.begins_with("Ошибка модели:") and not answer.begins_with(AgentCore.EXECUTION_CONTROL_PREFIX)
 # All prompts and local state are synthetic. Print bounded answer only when
 # the genuine pinned local generation was observed, never raw error text.
 var receipt := {"case":args[0], "elapsed_ms":Time.get_ticks_msec()-started,"origin":origin,"outcome":_safe_outcome(runtime._last_local_request_outcome),"error_class":_error_class(runtime._last_local_error),"sequence":runtime._last_local_request_sequence,"tool_calls":tool_calls,"route_direct":stages == DIRECT_STAGES,"model_exact":runtime._last_model_path == model,"nonempty":not answer.strip_edges().is_empty(),"generated":answered,"answer_truncated":answered and answer.length() > 1500,"answer":answer.left(1500) if answered else ""}
 print("M3860_RECEIPT ",JSON.stringify(receipt))
 _done(0 if answered else 1)
