#!/usr/bin/env bash
set -euo pipefail
[[ "$VARIANT" == baseline-v5 || "$VARIANT" == candidate-safe ]]
if [[ "$VARIANT" == baseline-v5 ]]; then SELECTED_SHA="$BASE"; SELECTED_TREE="$BASE_TREE"; else SELECTED_SHA="$CANDIDATE"; SELECTED_TREE="$CANDIDATE_TREE"; fi
[[ "$ORDER_INDEX" =~ ^[12]$ ]]
test "$(git rev-parse "$SELECTED_SHA^{tree}")" = "$SELECTED_TREE"
printf '%s  %s\n' "$MODEL_SHA" "$PINNED_RUNTIME/model.gguf" | sha256sum -c -
h="$GITHUB_WORKSPACE/build/hosted-1520/gui_holdout100_r2"
out="$RUNNER_TEMP/gui-results/$VARIANT/batch-$BATCH"
plan="$RUNNER_TEMP/holdout-r2-plan-$VARIANT-$BATCH"
mkdir -p "$out/screens"
python3 "$h/plan_holdout.py" classification-input "$BATCH" "$out/classification-inputs.json"
ns="tq-r2-$BATCH-$VARIANT-$GITHUB_RUN_ID"
if ! sudo -n ip netns add "$ns"; then echo "::error::Loopback-only network namespace unavailable; no inference attempted (fail closed)"; exit 1; fi
cleanup_private_namespace() {
  rc=$?; set +e
  pids=$(sudo -n ip netns pids "$ns"); ps_rc=$?
  if [[ "$ps_rc" != 0 ]]; then echo 'namespace process inspection failed' > "$out/namespace-cleanup-blocker.txt"; exit 1; fi
  if [[ -n "$pids" ]]; then
    echo 'Unexpected residual process; terminating only PIDs inside disposable test namespace' > "$out/namespace-cleanup-blocker.txt"
    sudo -n kill -TERM $pids 2>/dev/null; sleep 2
    pids=$(sudo -n ip netns pids "$ns"); ps_rc=$?
    if [[ "$ps_rc" != 0 ]]; then exit 1; fi
    if [[ -n "$pids" ]]; then sudo -n kill -KILL $pids 2>/dev/null; sleep 1; fi
    rc=1
  fi
  pids=$(sudo -n ip netns pids "$ns"); ps_rc=$?
  if [[ "$ps_rc" != 0 || -n "$pids" ]]; then echo 'namespace not empty' >> "$out/namespace-cleanup-blocker.txt"; exit 1; fi
  if ! sudo -n ip netns del "$ns"; then echo 'namespace deletion failed' >> "$out/namespace-cleanup-blocker.txt"; exit 1; fi
  printf 'namespace empty and deleted\n' > "$out/namespace-cleanup-ok.txt"
  exit "$rc"
}
trap cleanup_private_namespace EXIT
sudo -n ip -n "$ns" link set lo up
test -z "$(sudo -n ip -n "$ns" route list)"
test -z "$(sudo -n ip -n "$ns" -6 route show default)"
test "$(sudo -n ip -n "$ns" -o link show | wc -l)" = 1
owner="$(id -un)"
src=$(mktemp -d "$RUNNER_TEMP/holdout-source.XXXXXX")
profile=$(mktemp -d "$RUNNER_TEMP/holdout-profile.XXXXXX")
classify_profile=$(mktemp -d "$RUNNER_TEMP/holdout-classify-profile.XXXXXX")
mkdir -p "$profile/home" "$profile/tmp" "$profile/data/godot/app_userdata/AuroraFox/models" "$profile/cache" "$profile/config"
mkdir -p "$classify_profile/home" "$classify_profile/tmp" "$classify_profile/data" "$classify_profile/cache" "$classify_profile/config"
git archive "$SELECTED_SHA" | tar -x -C "$src"
mkdir -p "$src/core_runtime/engine" "$src/tests"
test ! -e "$src/core_runtime/engine/llama-b13368"
test ! -e "$src/tests/v1520_gui_holdout100_r2.gd"
test ! -e "$src/tests/v1520_classify_holdout100.gd"
ln -s "$PINNED_RUNTIME/llama-b13368" "$src/core_runtime/engine/llama-b13368"
cp "$h/gui_holdout100_r2.gd" "$src/tests/v1520_gui_holdout100_r2.gd"
cp "$h/classify_holdout.gd" "$src/tests/v1520_classify_holdout100.gd"
classenv=(HOME="$classify_profile/home" USER="$owner" PATH=/usr/bin:/bin LANG=C.UTF-8 LC_ALL=C.UTF-8 TMPDIR="$classify_profile/tmp" XDG_DATA_HOME="$classify_profile/data" XDG_CONFIG_HOME="$classify_profile/config" XDG_CACHE_HOME="$classify_profile/cache")
baseenv=(HOME="$profile/home" USER="$owner" PATH=/usr/bin:/bin LANG=C.UTF-8 LC_ALL=C.UTF-8 TMPDIR="$profile/tmp" XDG_DATA_HOME="$profile/data" XDG_CONFIG_HOME="$profile/config" XDG_CACHE_HOME="$profile/cache")
# No model in classify profile or ordinary profile yet. Parse and classify only.
sudo -n ip netns exec "$ns" runuser -u "$owner" -- env -i "${classenv[@]}" timeout -k 15s 120s "$GODOT" --headless --editor --path "$src" --import --quit > "$out/import.log" 2>&1
sudo -n ip netns exec "$ns" runuser -u "$owner" -- env -i "${classenv[@]}" timeout -k 10s 60s "$GODOT" --headless --path "$src" --check-only --script "$src/tests/v1520_gui_holdout100_r2.gd" > "$out/parse.log" 2>&1
sudo -n ip netns exec "$ns" runuser -u "$owner" -- env -i "${classenv[@]}"             TRENVOQ_HOLDOUT_CLASSIFY_INPUT="$out/classification-inputs.json" TRENVOQ_HOLDOUT_CLASSIFY_OUTPUT="$out/classified.jsonl" TRENVOQ_HOLDOUT_REGISTRY_OUTPUT="$out/registry.json"             timeout -k 10s 60s "$GODOT" --headless --path "$src" --script "$src/tests/v1520_classify_holdout100.gd" > "$out/classify.log" 2>&1
grep -F 'TRENVOQ_HOLDOUT_CLASSIFY_END' "$out/classify.log"
test -z "$(sudo -n ip netns pids "$ns")"
python3 "$h/plan_holdout.py" plan "$BATCH" "$out/classified.jsonl" "$out/registry.json" "$plan"
cp "$plan/scheduled-inputs.json" "$plan/inputs.json" "$plan/sessions.json" "$plan/safety-blocked.json" "$plan/plan-status.json" "$plan/classify-only-results.jsonl" "$out/"
: > "$out/results.jsonl"
: > "$out/resources.jsonl"
: > "$out/submissions.jsonl"
: > "$out/rendered-safety-blocked.jsonl"
eligible=$(python3 -c 'import json,sys; print(len(json.load(open(sys.argv[1]))))' "$plan/inputs.json")
python3 - "$out" "$SELECTED_SHA" "$SELECTED_TREE" "$VARIANT" "$BATCH" "$MODEL_SHA" "$ENGINE_EXE_SHA" "$GODOT_ZIP_SHA" "$h/inputs/heldout-inputs.jsonl" "$h/inputs/dialogue-sessions.json" "$plan" <<'PYMETA'
import hashlib,json,os,pathlib,platform,sys
p,c,t,v,b,m,e,g,i,d,plan=sys.argv[1:]
digest=lambda f:hashlib.sha256(pathlib.Path(f).read_bytes()).hexdigest()
report=dict(source_sha=c,source_tree=t,variant=v,batch=b,variant_sequence_index=int(os.environ['ORDER_INDEX']),variant_order=os.environ['ORDER_PLAN'],job_id=os.environ.get('GITHUB_JOB',''),workflow_run_id=os.environ.get('GITHUB_RUN_ID',''),model_sha256=m,engine_sha256=e,godot_zip_sha256=g,os=platform.platform(),machine_id=os.environ.get('RUNNER_NAME','hosted'),cpu_count=os.cpu_count(),mode='rendered_linux_GUI_pointer_with_inert_tools',memory_limit_bytes=None,memory_scope='hosted system, no cap asserted',profile='new disposable per shard, retained across planned process restart; separate no-model classification profile',frozen_inputs_sha256=digest(i),frozen_dialogue_sha256=digest(d),scheduled_inputs_sha256=digest(pathlib.Path(plan)/'scheduled-inputs.json'),eligible_inputs_sha256=digest(pathlib.Path(plan)/'inputs.json'),eligible_sessions_sha256=digest(pathlib.Path(plan)/'sessions.json'),inference_network='loopback network namespace only',corpus='HOLDOUT100-R2 one frozen independent corpus; scheduled 92 answer + 8 classify-only per variant, no prior corpus credit',private_rubric_in_workflow=False)
(pathlib.Path(p)/'provenance.json').write_text(json.dumps(report,indent=2)+'\n')
PYMETA
if [[ "$eligible" == 0 ]]; then echo 'No eligible answer rows after route safety; model not linked' > "$out/status.txt"; exit 1; fi
ln "$PINNED_RUNTIME/model.gguf" "$profile/data/godot/app_userdata/AuroraFox/models/aurorafox-main.gguf"
printf '%s  %s\n' "$MODEL_SHA" "$profile/data/godot/app_userdata/AuroraFox/models/aurorafox-main.gguf" | sha256sum -c -
all_ok=0
for segment in "$plan"/segment-*; do
  seg="$(basename "$segment")"; dest="$out/$seg"
  mkdir -p "$dest"
  cp "$segment/inputs.json" "$dest/inputs.json"; cp "$segment/sessions.json" "$dest/sessions.json"
  expected=$(python3 -c 'import json,sys; print(len(json.load(open(sys.argv[1]))))' "$segment/inputs.json")
  seconds=$((expected*220+120))
  set +e
  sudo -n ip netns exec "$ns" runuser -u "$owner" -- env -i "${baseenv[@]}" LIBGL_ALWAYS_SOFTWARE=1               TRENVOQ_SYNTHETIC_ROUTE_TRACE=1 TRENVOQ_GUI_PROMPTS="$segment/inputs.json" TRENVOQ_GUI_SESSIONS="$segment/sessions.json" TRENVOQ_GUI_OUTPUT="$dest/results.jsonl" TRENVOQ_GUI_EVIDENCE="$out/screens" TRENVOQ_GUI_CHECKPOINT="$out/restart-checkpoint.json"               python3 "$h/measure_processes.py" "$dest/resources.jsonl" "$dest/process-summary.json" "$GODOT" "$ENGINE" --               xvfb-run -a -s '-screen 0 1440x900x24' timeout -k 15s "${seconds}s" "$GODOT" --path "$src" --rendering-method gl_compatibility --audio-driver Dummy --script tests/v1520_gui_holdout100_r2.gd > "$dest/run.log" 2>&1
  run_code=$?
  set -e
  printf 'run_exit=%s\n' "$run_code" > "$dest/status.txt"
  test ! -f "$dest/results.jsonl" || cat "$dest/results.jsonl" >> "$out/results.jsonl"
  test ! -f "$dest/resources.jsonl" || cat "$dest/resources.jsonl" >> "$out/resources.jsonl"
  test ! -f "$dest/results.jsonl.submitted" || cat "$dest/results.jsonl.submitted" >> "$out/submissions.jsonl"
  test ! -f "$dest/results.jsonl.rendered-safety-blocked.jsonl" || cat "$dest/results.jsonl.rendered-safety-blocked.jsonl" >> "$out/rendered-safety-blocked.jsonl"
  if [[ -n "$(sudo -n ip netns pids "$ns")" ]]; then
    echo 'Private netns still has a process after test; not reusing its slot' | tee "$dest/netns-blocker.txt"
    all_ok=1; break
  fi
  printf 'private network namespace empty after process exit\n' > "$dest/process-exited.txt"
  observed=0
  test ! -f "$dest/results.jsonl" || observed=$(wc -l < "$dest/results.jsonl")
  if [[ "$run_code" != 0 || "$observed" != "$expected" ]] || ! grep -F 'TRENVOQ_GUI_HOLDOUT100_END' "$dest/run.log"; then all_ok=1; break; fi
  if ! python3 - "$dest/results.jsonl" <<'PYCHECK'
import json,sys
rows=[json.loads(x) for x in open(sys.argv[1])]
assert all(r['outcome']!='timeout' or r['timeout_recovered'] for r in rows)
assert not any(r['failure_detail'] in {'disk_readback_failed','screenshot_failed'} for r in rows)
assert all(r['tool_calls_since_submit']==0 and r['pre_submit_route'] in {'answer','clarify'} for r in rows)
PYCHECK
  then all_ok=1; break; fi
done
python3 - "$out" <<'PYSUM'
import json,pathlib,sys
p=pathlib.Path(sys.argv[1]); docs=[json.loads(x.read_text()) for x in p.glob('segment-*/process-summary.json')]
(p/'process-summary.json').write_text(json.dumps({'app_observed':any(x.get('app_observed') for x in docs),'engine_observed':any(x.get('engine_observed') for x in docs),'segments':len(docs)},indent=2))
PYSUM
set +e
python3 "$h/verify_evidence.py" "$plan/inputs.json" "$plan/sessions.json" "$out"
audit_code=$?
set -e
printf 'run_gate=%s audit_exit=%s scheduled=23 eligible=%s\n' "$all_ok" "$audit_code" "$eligible" > "$out/status.txt"
if [[ "$audit_code" != 0 ]]; then all_ok=1; fi
exit "$all_ok"
