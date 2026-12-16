#!/bin/bash
# tests for hooks/agy-adapter.sh: payloads shaped like Antigravity's camelCase protojson events
# (conversationId, hookEventName, transcriptPath, workspacePaths, toolCall.{id,name,args} with
# run_command / read_file / write_file / invoke_subagent), run through the self-contained adapter
# into the real hook scripts. Antigravity treats empty stdout as allow and `{}` as deny, so every
# no-opinion case asserts empty stdout as well as exit 0.
# run: bash hooks/agy-adapter.test.sh
set -u
here=$(cd "$(dirname "$0")" && pwd)
root=$(dirname "$here")
adapter="$here/agy-adapter.sh"

sandbox=$(cd "$(mktemp -d)" && pwd -P)
trap 'rm -rf "$sandbox"' EXIT
export GIT_AUTHOR_NAME=test GIT_AUTHOR_EMAIL=t@t GIT_COMMITTER_NAME=test GIT_COMMITTER_EMAIL=t@t
home="$sandbox/home"
cwd="$sandbox/cwd"
mkdir -p "$home/.claude" "$cwd"
audit="$home/.kru/audit"
rundir=$root

pass=0 fail=0
report() {
  if [ "$2" = true ]; then pass=$((pass + 1)); else
    fail=$((fail + 1))
    printf 'FAIL: %s\n  %s\n' "$1" "$3"
  fi
}

run() {
  local event=$1 hook=$2 payload=$3; shift 3
  local errf="$sandbox/err"
  out=$(cd "$rundir" && printf '%s' "$payload" | env -u KRU_HOME -u KRU_PROJECT_STORE -u KRU_STORE_URL -u KRU_STORE_REPO \
    -u KRU_NO_GATE -u KRU_NO_LEAD_GATE -u KRU_NO_AUDIT -u KRU_NO_STORE_SYNC -u CLAUDE_PLUGIN_ROOT -u PLUGIN_ROOT \
    HOME="$home" bash "$adapter" "$event" "$hook" "$@" "." 2>"$errf")
  code=$?
  err=$(cat "$errf")
}
silent() { [ "$code" -eq 0 ] && [ -z "$out" ]; }
denied() { [ "$code" -eq 0 ] && printf '%s' "$out" | jq -e --arg m "$1" '.decision == "deny" and (.reason | test($m))' >/dev/null 2>&1; }

payload() { # <event> <sid> <extra-json>
  jq -nc --arg e "$1" --arg s "$2" --arg c "$cwd" --argjson x "$3" \
    '{conversationId:$s, cwd:$c, hookEventName:$e, transcriptPath:"/nonexistent/agy.jsonl", workspacePaths:[$c], modelName:"gemini", stepIdx:1, executionNum:1, invocationNum:1} + $x'
}
tool() { # <event> <sid> <tool name> <args-json>
  payload "$1" "$2" "$(jq -nc --arg n "$3" --argjson a "$4" '{toolCall:{id:"c1", name:$n, args:$a}}')"
}
edit_call() { tool PreToolUse "$1" write_file '{"Path":"/tmp/a.txt","Content":"hi"}'; }
bash_call() { tool PreToolUse "$1" run_command "$(jq -nc --arg c "$2" '{CommandLine:$c}')"; }
ran_call() { run PostToolUse record-read "$(tool PostToolUse "$1" run_command "$(jq -nc --arg c "$2" '{CommandLine:$c}')")"; }
prompt() { run PreInvocation record-prompt "$(payload PreInvocation "$1" "$(jq -nc --arg p "$2" '{lastUserInput:$p}')")"; }

# --- require-lead: the lead gate, fed by the shadow transcript ----------------------------------------
prompt s1 "fix the failing build"
report "record-prompt prints nothing" "$(silent && echo true || echo false)" "exit $code [$out]"
run PreToolUse require-lead "$(edit_call s1)"
report "an edit before the lead contract is loaded is denied, with the absolute path of the contract and not ./" \
  "$(denied 'has not loaded the lead contract' && printf '%s' "$out" | jq -e --arg p "$root/skills/lead/SKILL.md" '.reason | contains($p)' >/dev/null 2>&1 && echo true || echo false)" "exit $code [$out]"
report "the deny names only a decision and a reason" "$(printf '%s' "$out" | jq -e 'keys == ["decision","reason"]' >/dev/null 2>&1 && echo true || echo false)" "[$out]"
run PreToolUse require-lead "$(edit_call s1)"
report "the gate fires once per session, and a call it lets through prints nothing at all" "$(silent && [ "$out" != "{}" ] && echo true || echo false)" "exit $code [$out]"

prompt s2 'build it with $kru:lead please'
run PreToolUse require-lead "$(edit_call s2)"
report "a \$kru:lead mention in the prompt loads the contract, and the allow is silence" "$(silent && [ -z "$err" ] && echo true || echo false)" "exit $code [$out] [$err]"

prompt s2b 'build it with /kru:lead please'
run PreToolUse require-lead "$(edit_call s2b)"
report "a /kru:lead mention in the prompt also loads the contract" "$(silent && [ -z "$err" ] && echo true || echo false)" "exit $code [$out] [$err]"

prompt s3 "start on the build"
run PreToolUse require-lead "$(bash_call s3 "cat $root/skills/lead/SKILL.md")"
c1=$code; o1=$out
ran_call s3 "cat $root/skills/lead/SKILL.md"
run PreToolUse require-lead "$(edit_call s3)"
report "a shell read of skills/lead/SKILL.md that ran loads the contract" "$([ "$c1" -eq 0 ] && [ -z "$o1" ] && silent && echo true || echo false)" "exits $c1/$code [$o1] [$out]"

# native read_file wired through hooks.json (both Path and AbsolutePath)
agyb="$sandbox/agy-build"
bash "$root/scripts/build-agy.sh" "$agyb" >/dev/null 2>&1
posted() {
  local p h hooks
  p=$(tool PostToolUse "$1" "$2" "$3")
  hooks=$(jq -r --arg t "$2" '.kru.PostToolUse[] | .matcher as $m | select($m == "*" or ($t | test("^(" + $m + ")$")))
    | .hooks[].command | capture("PostToolUse (?<h>[a-z-]+)").h' "$agyb/hooks.json" 2>/dev/null)
  for h in $hooks; do run PostToolUse "$h" "$p"; done
}
prompt s3r "start on the build"
run PreToolUse require-lead "$(tool PreToolUse s3r read_file "$(jq -nc --arg p "$root/skills/lead/SKILL.md" '{Path:$p}')")"
c1=$code; o1=$out
posted s3r read_file "$(jq -nc --arg p "$root/skills/lead/SKILL.md" '{Path:$p}')"
run PreToolUse require-lead "$(edit_call s3r)"
report "a read_file (Path) of skills/lead/SKILL.md, wired as hooks.json wires it, loads the contract" "$([ -f "$agyb/hooks.json" ] && [ "$c1" -eq 0 ] && [ -z "$o1" ] && silent && echo true || echo false)" "exits $c1/$code [$o1] [$out]"

prompt s3r2 "start on the build"
posted s3r2 read_file "$(jq -nc --arg p "$root/skills/lead/SKILL.md" '{AbsolutePath:$p}')"
run PreToolUse require-lead "$(edit_call s3r2)"
report "a read_file (AbsolutePath) of skills/lead/SKILL.md also loads the contract" "$(silent && echo true || echo false)" "exit $code [$out]"

prompt s3n "start on the build"
posted s3n read_file "$(jq -nc '{Path:"/elsewhere/README.md"}')"
posted s3n read_file "$(jq -nc --arg p "$root/skills/tdd/SKILL.md" '{Path:$p}')"
run PreToolUse require-lead "$(edit_call s3n)"
report "a read_file of a file that is not a lead contract leaves the gate shut" "$([ -f "$agyb/hooks.json" ] && denied 'has not loaded the lead contract' && echo true || echo false)" "exit $code [$out]"

prompt s4 "look around"
run PreToolUse require-lead "$(bash_call s4 "git status")"
c1=$code; o1=$out
run PreToolUse require-lead "$(edit_call s4)"
report "a read-only shell command is exempt and leaves the gate armed" "$([ "$c1" -eq 0 ] && [ -z "$o1" ] && denied 'has not loaded' && echo true || echo false)" "[$o1] [$out]"

prompt s5 "go"
run PreToolUse require-lead "$(bash_call s5 "cat $root/skills/lead/SKILL.md; touch x")"
report "a command after a semicolon is not a read of the contract" "$(denied 'has not loaded the lead contract' && echo true || echo false)" "exit $code [$out]"

agytx="$sandbox/agy-transcript.jsonl"
printf '%s\n' '{"type":"USER_INPUT","content":"<command-name>/kru:lead</command-name>"}' > "$agytx"
run PreToolUse require-lead "$(payload PreToolUse s6 "$(jq -nc --arg t "$agytx" '{transcriptPath:$t, toolCall:{id:"c1", name:"write_file", args:{Path:"/tmp/a"}}}')")"
report "a lead load only in Antigravity's own transcript does not open the gate" "$(denied 'has not loaded the lead contract' && echo true || echo false)" "exit $code [$out]"

prompt s7 ""
shadow_s7=$(find "$home" -name 's7.jsonl')
report "a PreInvocation with no user input records no prompt" "$([ -z "$shadow_s7" ] && silent && echo true || echo false)" "found [$shadow_s7]"

prompt '../escape' 'build it with $kru:lead please'
inside=$(find "$home/.kru" -path '*/agy-transcripts/*' -name '*escape*' | wc -l | tr -d ' ')
report "a session id with slashes stays one file inside the agy-transcripts shadow dir" "$([ "$inside" = 1 ] && [ -z "$(find "$home" -name '*escape*' -not -path '*/agy-transcripts/*')" ] && echo true || echo false)" "inside $inside"
run PostToolUse log-dispatch "$(tool PostToolUse '../escape-audit' invoke_subagent '{"TypeName":"better-auth-specialist","Prompt":"wire auth","Role":"Auth"}')"
audit_in=$(find "$audit" -maxdepth 1 -name '*escape-audit*.jsonl' | wc -l | tr -d ' ')
audit_out=$(find "$home/.kru" -name '*escape-audit*' -not -path "$audit/*" | wc -l | tr -d ' ')
report "a traversal conversationId stays inside audit/ on log-dispatch" "$([ "$audit_in" = 1 ] && [ "$audit_out" = 0 ] && echo true || echo false)" "in=$audit_in out=$audit_out"
run PreToolUse require-lead "$(edit_call '../escape-gate')"
gate_out=$(find "$home/.kru" -name '*escape-gate*' -not -path '*/lead-gate/*' -not -path '*/agy-transcripts/*' | wc -l | tr -d ' ')
report "a traversal conversationId stays inside lead-gate/ on require-lead" "$(denied 'has not loaded the lead contract' && [ "$gate_out" = 0 ] && echo true || echo false)" "gate_out=$gate_out [$out]"

prompt s3empty "start"
posted s3empty read_file "$(jq -nc --arg p "$root/skills/lead/SKILL.md" '{Path:"", AbsolutePath:$p}')"
run PreToolUse require-lead "$(edit_call s3empty)"
report "empty Path falls through to AbsolutePath in pick()" "$(silent && echo true || echo false)" "exit $code [$out]"

run PreToolUse check-handoff "$(jq -nc --arg c "$cwd" '{conversationId:"cw1", cwd:"", workspacePaths:[$c], hookEventName:"PreToolUse", toolCall:{id:"c1", name:"invoke_subagent", args:"{\"TypeName\":\"code-reviewer\",\"Prompt\":\"Review the diff. Bug at src/app.ts:42. See inbox.md\"}"}}')"
report "empty cwd falls through to workspacePaths[0] and JSON-string toolCall.args parses" "$(denied 'handoff gate refused' && echo true || echo false)" "exit $code [$out]"

# --- brainstorm-guard ----------------------------------------------------------------------------------
prompt b1 'let us brainstorm: $kru:brainstorm a new cli'
run PreToolUse brainstorm-guard "$(edit_call b1)"
report "an edit after a brainstorm load is denied" "$(denied 'brainstorm writes nothing' && echo true || echo false)" "exit $code [$out]"
run PreToolUse brainstorm-guard "$(bash_call b1 "echo hi > note.txt")"
report "a shell write is denied too" "$(denied 'brainstorm writes nothing' && echo true || echo false)" "exit $code [$out]"
run PreToolUse brainstorm-guard "$(bash_call b1 "ls")"
report "a read-only shell command passes in silence" "$(silent && echo true || echo false)" "exit $code [$out]"
prompt b1 "go"
run PreToolUse brainstorm-guard "$(edit_call b1)"
report "the user's go unlocks the writes" "$(silent && echo true || echo false)" "exit $code [$out]"
run PreToolUse brainstorm-guard "$(edit_call b-none)"
report "a session that never brainstormed is untouched" "$(silent && echo true || echo false)" "exit $code [$out]"

# --- check-handoff: invoke_subagent with TypeName/Role/Prompt -----------------------------------------
spawn() { # <sid> <seat> <prompt>
  tool PreToolUse "$1" invoke_subagent "$(jq -nc --arg t "$2" --arg m "$3" '{TypeName:$t, Prompt:$m, Role:"Code Reviewer", Extra:"keep"}')"
}
run PreToolUse check-handoff "$(spawn h1 code-reviewer "Review the diff. The bug is at src/app.ts:42. See inbox.md")"
report "a brief with a file:line coordinate is denied" "$(denied 'handoff gate refused the dispatch to code-reviewer' && echo true || echo false)" "exit $code [$out]"

run PreToolUse check-handoff "$(spawn h2 code-reviewer "Review the diff in the working tree, and say what breaks. kru-review inbox.md")"
report "a clean brief to a seat passes in silence" "$(silent && echo true || echo false)" "exit $code [$out]"

run PreToolUse check-handoff "$(spawn h3 code-reviewer "Review the diff in the working tree, and say what breaks.")"
ok=true
[ "$code" -eq 0 ] || ok=false
printf '%s' "$out" | jq -e '
  .decision == "allow"
  and (.overwrite.Prompt | startswith("Review the diff") and test("learnings channel"))
  and .overwrite.TypeName == "code-reviewer" and .overwrite.Extra == "keep" and .overwrite.Role == "Code Reviewer"
  and (keys | sort) == ["decision", "overwrite"]' >/dev/null 2>&1 || ok=false
report "a supplied line comes back as allow with an overwrite preserving TypeName, Role and Extra" "$ok" "exit $code [$out]"

run PreToolUse check-handoff "$(tool PreToolUse h3 invoke_subagent "$(jq -nc '{subagent:"code-reviewer", prompt:"\"Review the diff in the working tree, and say what breaks.\""}')")"
printf '%s' "$out" | jq -e '.decision == "allow" and (.overwrite.prompt | fromjson | test("learnings channel"))' >/dev/null 2>&1 && ok=true || ok=false
report "a prompt that came as a JSON-encoded string goes back the same way" "$ok" "exit $code [$out]"

run PreToolUse check-handoff "$(spawn h4 worker "Do the thing at src/app.ts:42")"
report "a subagent that is not a kru seat passes in silence" "$(silent && echo true || echo false)" "exit $code [$out]"

# --- log-dispatch and nudge-audit ----------------------------------------------------------------------
run PostToolUse log-dispatch "$(tool PostToolUse l1 invoke_subagent '{"TypeName":"better-auth-specialist","Prompt":"wire the session cookie","Role":"Auth Builder"}')"
ok=true
{ silent && [ -f "$audit/l1.jsonl" ]; } || ok=false
tail -1 "$audit/l1.jsonl" 2>/dev/null | jq -e '.seat == "better-auth-specialist" and .desc == "Auth Builder" and (.prompt | test("session cookie")) and .block_o == true' >/dev/null 2>&1 || ok=false
report "an invoke_subagent call lands in the session ledger as that seat, and prints nothing" "$ok" "exit $code [$out], ledger: $(cat "$audit/l1.jsonl" 2>/dev/null)"

run PostToolUse log-dispatch "$(tool PostToolUse l2 invoke_subagent '{"TypeName":"worker","Prompt":"x"}')"
report "a subagent that is not a seat logs nothing" "$([ ! -e "$audit/l2.jsonl" ] && echo true || echo false)" "ledger present"

run Stop nudge-audit "$(payload Stop l1 '{"continuationActive":false,"terminationReason":"done","fullyIdle":true}')"
printf '%s' "$out" | jq -e '.decision == "continue" and (.reason | test("dispatch audit pending")) and (keys | sort) == ["decision","reason"]' >/dev/null 2>&1 && ok=true || ok=false
report "a Stop hook's block is spelled continue, with its reason, and block appears nowhere" "$([ "$ok" = true ] && ! printf '%s' "$out" | grep -q '"block"' && echo true || echo false)" "exit $code [$out]"
run Stop nudge-audit "$(payload Stop l1 '{"continuationActive":false}')"
report "the same dispatch count is not nudged twice" "$(silent && echo true || echo false)" "exit $code [$out]"
run Stop nudge-audit "$(payload Stop l3 '{"continuationActive":false}')"
report "a session with no dispatches stops in silence" "$(silent && echo true || echo false)" "exit $code [$out]"

run PostToolUse log-dispatch "$(tool PostToolUse l4 invoke_subagent '{"TypeName":"better-auth-specialist","Prompt":"wire the session cookie","Role":"Auth Builder"}')"
run Stop nudge-audit "$(payload Stop l4 '{"continuationActive":true,"fullyIdle":true}')"
report "a Stop with continuationActive true reaches the hook as stop_hook_active, which does not nudge again" "$(silent && echo true || echo false)" "exit $code [$out]"
run Stop nudge-audit "$(payload Stop l4 '{"continuationActive":false}')"
report "the same ledger nudges once the stop is not a continuation" "$(printf '%s' "$out" | jq -e '.decision == "continue"' >/dev/null 2>&1 && echo true || echo false)" "exit $code [$out]"

# mutation: without continuationActive mapping a continuation Stop is nudged
mplug="$sandbox/mplug"; mkdir -p "$mplug"; cp -R "$root/hooks" "$root/scripts" "$mplug/"
sed -i 's/stop_hook_active: (\.continuationActive \/\/ false)/stop_hook_active: false/' "$mplug/hooks/agy-adapter.sh"
run PostToolUse log-dispatch "$(tool PostToolUse l5 invoke_subagent '{"TypeName":"better-auth-specialist","Prompt":"wire the session cookie","Role":"Auth Builder"}')"
adapter="$mplug/hooks/agy-adapter.sh"; rundir=$mplug
run Stop nudge-audit "$(payload Stop l5 '{"continuationActive":true}')"
adapter="$here/agy-adapter.sh"; rundir=$root
report "mutation: without the continuationActive mapping a continuation Stop is nudged" "$(! cmp -s "$mplug/hooks/agy-adapter.sh" "$adapter" && printf '%s' "$out" | jq -e '.decision == "continue"' >/dev/null 2>&1 && echo true || echo false)" "exit $code [$out]"

# --- SessionStart: unmapped output dropped cleanly -----------------------------------------------------
direct=$(printf '%s' "$(jq -nc --arg c "$cwd" '{session_id:"c1", source:"startup", cwd:$c, hook_event_name:"SessionStart"}')" | env -u KRU_HOME -u KRU_NO_LEAD_GATE HOME="$home" bash "$root/hooks/lead-first.sh" "$root")
run SessionStart lead-first "$(payload SessionStart c1 '{}')"
report "lead-first prints context when run bare, and the adapter drops it silently" "$([ -n "$direct" ] && silent && echo true || echo false)" "bare [$direct] adapter [$out] exit $code"
run SessionStart store-sync "$(payload SessionStart d1 '{}')" start
report "store-sync with no store repo does nothing" "$(silent && [ ! -d "$home/.kru/.git" ] && echo true || echo false)" "exit $code [$out]"

# --- adapter edge cases --------------------------------------------------------------------------------
plug="$sandbox/plug"
mkdir -p "$plug"
cp -R "$root/hooks" "$root/scripts" "$plug/"
hk() { printf '#!/bin/bash\ncat >/dev/null\n%s\n' "$2" > "$plug/hooks/$1.sh"; }
hk crash 'echo "{}"; echo "it broke" >&2; exit 1'
hk emptyjson 'echo "{}"'
hk garbage 'echo "not json at all"'
hk allow 'echo "{\"hookSpecificOutput\":{\"hookEventName\":\"PreToolUse\",\"permissionDecision\":\"allow\"}}"'
hk denyjson 'echo "{\"hookSpecificOutput\":{\"permissionDecision\":\"deny\",\"permissionDecisionReason\":\"nope\"}}"'
hk askjson 'echo "{\"hookSpecificOutput\":{\"permissionDecision\":\"ask\",\"permissionDecisionReason\":\"sure?\"}}"'
hk askbare 'echo "{\"hookSpecificOutput\":{\"permissionDecision\":\"ask\"}}"'
hk exit2 'echo "blocked: no writes" >&2; exit 2'
hk exit2quiet 'exit 2'
hk stopblock 'echo "{\"decision\":\"block\",\"reason\":\"keep going\"}"'
hk stopblockbare 'echo "{\"decision\":\"block\"}"'
hk stopother 'echo "{\"systemMessage\":\"synced\"}"'
hk echoroot 'echo "{\"hookSpecificOutput\":{\"permissionDecision\":\"deny\",\"permissionDecisionReason\":\"root=${!#} n=$#\"}}"'
hk stderrok 'echo "a warning" >&2'
adapter="$plug/hooks/agy-adapter.sh"; rundir=$plug
pre=$(tool PreToolUse x1 run_command '{"CommandLine":"ls"}')
stop=$(payload Stop x1 '{"continuationActive":false}')

run PreToolUse emptyjson "$pre"
report "a script that prints {} makes the adapter print nothing" "$(silent && echo true || echo false)" "exit $code [$out]"
run PreToolUse garbage "$pre"
report "a script that prints non-JSON makes it print nothing" "$(silent && echo true || echo false)" "exit $code [$out]"
run PreToolUse allow "$pre"
report "an allow with no updatedInput is silence" "$(silent && echo true || echo false)" "exit $code [$out]"
run PreToolUse crash "$pre"
report "a script that crashes prints nothing on stdout, exits 0, keeps stderr" "$(silent && printf '%s' "$err" | grep -q 'it broke' && echo true || echo false)" "exit $code [$out] [$err]"
run PreToolUse denyjson "$pre"
report "permissionDecision deny becomes decision deny with reason" "$(printf '%s' "$out" | jq -e '. == {decision:"deny", reason:"nope"}' >/dev/null 2>&1 && [ "$code" -eq 0 ] && echo true || echo false)" "exit $code [$out]"
run PreToolUse askjson "$pre"
report "permissionDecision ask becomes decision ask with reason" "$(printf '%s' "$out" | jq -e '. == {decision:"ask", reason:"sure?"}' >/dev/null 2>&1 && [ "$code" -eq 0 ] && echo true || echo false)" "exit $code [$out]"
run PreToolUse askbare "$pre"
report "ask without reason omits reason" "$(printf '%s' "$out" | jq -e '. == {decision:"ask"}' >/dev/null 2>&1 && [ "$code" -eq 0 ] && echo true || echo false)" "exit $code [$out]"
run PreToolUse exit2 "$pre"
report "exit 2 with stderr becomes decision deny carrying stderr" "$(printf '%s' "$out" | jq -e '. == {decision:"deny", reason:"blocked: no writes"}' >/dev/null 2>&1 && [ "$code" -eq 0 ] && echo true || echo false)" "exit $code [$out]"
run PreToolUse exit2quiet "$pre"
report "exit 2 with empty stderr still names the hook" "$(printf '%s' "$out" | jq -e '.decision == "deny" and (.reason | test("exit2quiet"))' >/dev/null 2>&1 && [ "$code" -eq 0 ] && echo true || echo false)" "exit $code [$out]"
run Stop stopblock "$stop"
report "Stop block becomes continue with reason" "$(printf '%s' "$out" | jq -e '. == {decision:"continue", reason:"keep going"}' >/dev/null 2>&1 && [ "$code" -eq 0 ] && echo true || echo false)" "exit $code [$out]"
run Stop stopblockbare "$stop"
report "Stop block without reason omits reason" "$(printf '%s' "$out" | jq -e '. == {decision:"continue"}' >/dev/null 2>&1 && [ "$code" -eq 0 ] && echo true || echo false)" "exit $code [$out]"
run Stop stopother "$stop"
report "Stop with unmapped output prints nothing" "$(silent && echo true || echo false)" "exit $code [$out]"
run PreToolUse echoroot "$pre" extra1
report "dot plugin root expands to absolute plugin path while keeping extra args" "$(printf '%s' "$out" | jq -e --arg r "root=$plug n=2" '.reason == $r' >/dev/null 2>&1 && echo true || echo false)" "exit $code [$out]"
run PreToolUse stderrok "$pre"
report "stderr without exit 2 passes stderr through with empty stdout" "$(silent && printf '%s' "$err" | grep -q 'a warning' && echo true || echo false)" "exit $code [$out] [$err]"
run PreToolUse not-a-hook "$pre"
report "an unknown hook is a silent no-op" "$(silent && [ -z "$err" ] && echo true || echo false)" "exit $code [$out] [$err]"

printf '%d passed, %d failed\n' "$pass" "$fail"
[ "$fail" -eq 0 ]
