#!/bin/bash
# the Antigravity build runs every hook through this, never a script directly. it reshapes
# Antigravity's payload into the one the hook scripts read, runs the script as it is, and reshapes
# what comes back — so a rule lives in one script and the builds cannot drift apart.
#   agy-adapter.sh <Event> <hook> [script args...] <plugin root>      payload on stdin, like any hook
#
# what changes on the way in (Antigravity sends camelCase protojson):
#   rootConversationId -> session_id, so a session's lead and seats share one ledger, one gate mark and
#   one shadow · continuationActive -> stop_hook_active · transcriptPath, cwd and
#   hookEventName -> their snake_case names · toolCall.{name,args} -> tool_name, tool_input, with the
#   tool name as Claude Code spells it (run_command -> Bash, read_file -> Read, ...)
#   invoke_subagent   its args carry the subagent type (TypeName/SubagentName/...) and prompt under
#                     whatever case the key has, mapped to {subagent_type, prompt, description}
#   a shell read of a lead, designer, brainstorm or brief SKILL.md -> a Read of that file, for
#                     require-lead and record-read only; every other hook sees the Bash call
#   a seat            is a conversation whose rootConversationId is not its own id. its calls carry
#                     agent_id and agent_type, and only the hooks that judge a tool call or a return
#                     run for it; the session hooks are the lead's
#   the seat's name   is in no seat payload, so `record-seat` keeps it from the invoke_subagent result,
#                     under tmp/agy-seats/<session>.<conversation>
#   a seat's Stop     is what Claude Code calls SubagentStop. log-return reads the seat's transcript, so
#                     the adapter writes it one in Claude Code's format: the brief, then what the seat
#                     said, in text or through send_message
#   lastUserInput     -> a user line in the shadow, through `record-prompt` on PreInvocation, since
#                     Antigravity runs no UserPromptSubmit hook for this plugin format. PreInvocation
#                     fires before every model call, and again when a seat wakes the lead, so
#                     a line is written once per USER_INPUT step of Antigravity's own transcript
#   transcriptPath    Antigravity's transcript is its own format, so the two transcript gates read
#                     a shadow transcript this adapter keeps under tmp/agy-transcripts/<session>.jsonl
#   the plugin root   hooks.json names it "." (the hook runs in the directory that holds hooks.json),
#                     which a script would take as a relative path. the adapter swaps in the real root
# what changes on the way out:
#   a Stop hook's {"decision":"block"}  -> {"decision":"continue"}, Antigravity's word for it
#   nudge-audit       waits while a seat is out: the lead stops once when it goes idle and again when its
#                     seats are done, and the audit belongs to the second stop
#   a SessionStart additionalContext -> an injected system message; a systemMessage -> its
#                     user_markdown, which the person sees and the model does not
#   a PreToolUse permissionDecision deny or ask -> decision deny or ask; an updatedInput -> overwrite,
#                     with decision allow beside it, and the prompt put back under the key it came from
#   a PreToolUse hook that exits 2 with a message on stderr (the way a script blocks a call) -> a deny
#                     whose reason is that message, since the decision on stdout is what Antigravity reads
# silence stays silence: every path that means "no opinion" — a script that printed nothing, or
# something this cannot map — prints nothing at all and exits 0. an unknown key makes Antigravity drop
# the whole output, and releases before 1.5.25 read `{}` as a deny.
# fail open: no jq, an unknown hook or an unwritable store means the hook did nothing, and a script
# that crashes is a hook that did nothing too.
event=${1:-}; hook=${2:-}
[ -n "$event" ] && [ -n "$hook" ] || exit 0
shift 2
command -v jq >/dev/null 2>&1 || exit 0
here=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)
root=$(cd "$here/.." && pwd)
. "$root/scripts/kru-store.sh" 2>/dev/null || exit 0

args=("$@")
last=$((${#args[@]} - 1))
[ "$last" -ge 0 ] && [ "${args[$last]}" = . ] && args[$last]=$root
input=$(cat) || exit 0

cid=$(printf '%s' "$input" | jq -r '.conversationId // empty' 2>/dev/null)
cid=${cid//[^A-Za-z0-9_-]/_}
sid=$(printf '%s' "$input" | jq -r '.rootConversationId // empty' 2>/dev/null)
sid=${sid//[^A-Za-z0-9_-]/_}
[ -n "$sid" ] || sid=$cid
shadow_dir="$(kru_path tmp)/agy-transcripts"
shadow=""
[ -n "$sid" ] && shadow="$shadow_dir/$sid.jsonl"
seats="$(kru_path tmp)/agy-seats"
seat="$seats/$sid.$cid"
agent_id="" agent_type=""
if [ -n "$cid" ] && [ "$cid" != "$sid" ]; then
  agent_id=$cid
  agent_type=$(cat "$seat" 2>/dev/null)
  # a finished seat the lead messages again is out again
  [ "$event" = PreInvocation ] && rm -f "$seat.done" 2>/dev/null
  case "$hook" in setup-nudge|lead-first|store-sync|nudge-audit|record-prompt|record-read|record-seat) exit 0 ;; esac
fi
busy() { printf '%s' "$input" | jq -e '.fullyIdle == false' >/dev/null 2>&1; }
case "$hook" in
  # a seat with a command still running stops again when that ends
  log-return) { [ -n "$agent_id" ] && ! busy; } || exit 0 ;;
  nudge-audit)
    if busy; then
      for f in "$seats/$sid".*; do
        case "$f" in *.done) continue ;; esac
        [ -f "$f" ] && [ ! -e "$f.done" ] && exit 0
      done
    fi ;;
esac

# a key may come in any case (Antigravity's transcript uses PascalCase), and a value may be a JSON
# string inside a string
case "$event" in PreInvocation) cevent=UserPromptSubmit ;; *) cevent=$event ;; esac
tool_args='(.toolCall.args // {}) | if type == "string" then (try fromjson catch {}) else . end | if type == "object" then . else {} end'

if [ "$hook" = record-prompt ]; then
  [ -n "$shadow" ] || exit 0
  prompt_text=$(printf '%s' "$input" | jq -r '.lastUserInput // empty' 2>/dev/null)
  [ -n "$prompt_text" ] || exit 0
  mkdir -p "$shadow_dir" 2>/dev/null || exit 0
  # a session that never ends leaves its shadow behind; keep the dir bounded
  find "$shadow_dir" -type f -mtime +7 -delete 2>/dev/null
  tpath=$(printf '%s' "$input" | jq -r '.transcriptPath // empty' 2>/dev/null)
  turn=$(grep '"type":"USER_INPUT"' "$tpath" 2>/dev/null | tail -n 1 | jq '.step_index' 2>/dev/null)
  last=$(jq -Rnc 'reduce (inputs | fromjson? | select(.type? == "user")) as $l (null; $l)' "$shadow" 2>/dev/null)
  printf '%s' "$input" | jq -e --argjson turn "${turn:-null}" --argjson last "${last:-null}" '
    $last.prompt == .lastUserInput and (if $turn != null then $last.turn == $turn else .invocationNum != 0 end)' >/dev/null 2>&1 && exit 0
  skills=$(cd "$root/skills" 2>/dev/null && for d in */; do [ -f "$d/SKILL.md" ] && printf '%s\n' "${d%/}"; done)
  printf '%s' "$input" | jq -c --arg skills "$skills" --argjson turn "${turn:-null}" '
    (.lastUserInput // "") as $p
    | ($skills | split("\n")) as $known
    | ([$p | scan("(?<![A-Za-z0-9_$/])[$/]kru:([a-z][a-z0-9-]*)(?![A-Za-z0-9_-])") | .[0]
          | select(. as $n | $known | index([$n]))]
        | unique | map("<command-name>/kru:" + . + "</command-name>") | join("")) as $cmd
    | {type: "user", message: {content: ($cmd + $p)}, prompt: $p, turn: $turn}' >> "$shadow" 2>/dev/null
  exit 0
fi

# a shell read counts as a Read only as one command with one path, bare or in balanced quotes: no
# separator, redirect, expansion or escape anywhere, since a false match lets a command past the gates.
# require-lead still decides whether the path is the plugin's own contract. only require-lead and
# record-read see the rename: brainstorm-guard exempts a read-only Bash call but gates a Read
norm=$(printf '%s' "$input" | jq -c --arg ev "$cevent" --arg shadow "$shadow" --arg hook "$hook" --arg sid "$sid" \
  --arg aid "$agent_id" --arg atype "$agent_type" '
  def unq: if type == "string" and test("^\".*\"$"; "s") then (try fromjson catch .) else . end;
  def norm: ascii_downcase | gsub("[_-]"; "");
  def pick($names): . as $a | first($names[] as $n | $a | to_entries[] | select((.key | norm) == $n) | (.value | unq) | select(. != null and . != "")) // null;
  def claude: ({run_command: "Bash", read_file: "Read", write_file: "Write", write_to_file: "Write",
                edit_file: "Edit", replace_file_content: "Edit", notebook_edit: "NotebookEdit",
                invoke_subagent: "Agent"})[.] // .;
  ('"$tool_args"') as $a
  | (.toolCall.name // "") as $name
  | ($name | claude) as $tool
  | "skills/(lead|designer|brainstorm|brief)/SKILL\\.md" as $file
  | "[^\\s\\x27\"`$\\\\|;&<>()]*" as $bare
  | "[^\\n\\x27\"`$\\\\|;&<>()]*" as $quoted
  | ("^\\s*(cat|head|tail|nl|bat|sed -n ([0-9,]+p|\\x27[0-9,]+p\\x27|\"[0-9,]+p\"))[ \\t]+"
      + "(\\x27(?<sq>" + $quoted + $file + ")\\x27|\"(?<dq>" + $quoted + $file + ")\"|(?<bare>" + $bare + $file + "))\\s*$") as $read_re
  | (if $tool == "Agent" then
       {subagent_type: ($a | pick(["typename", "subagenttype", "subagentname", "subagent", "agentname", "agent", "name"]) // ""),
        prompt: ($a | pick(["prompt", "message", "task", "instructions", "query"]) // ""),
        description: ($a | pick(["role", "description", "taskname", "title"]) // "")}
     elif $tool == "Bash" then
       $a + (($a | pick(["commandline", "command", "cmd"])) as $c | if $c == null then {} else {command: $c} end)
     elif $tool == "Read" or $tool == "Write" or $tool == "Edit" or $tool == "NotebookEdit" then
       $a + (($a | pick(["path", "absolutepath", "filepath", "targetfile", "file"])) as $p | if $p == null then {} else {file_path: $p} end)
     else $a end) as $tinput
  | ($tinput.command? // "" | if type == "string" then . else "" end) as $cmd
  | ([$cmd | capture($read_re)][0]) as $read
  | (if $tool == "Bash" and $read != null and ($hook == "require-lead" or $hook == "record-read") then
       {tool_name: "Read", tool_input: {file_path: ($read.sq // $read.dq // $read.bare)}}
     elif $name != "" then
       {tool_name: $tool, tool_input: $tinput}
     else {} end) as $tpart
  | {session_id: $sid, stop_hook_active: (.continuationActive // false),
     cwd: ([.cwd, .workspacePaths[0]?] | map(select(type == "string" and length > 0)) | first // ""),
     hook_event_name: $ev,
     transcript_path: (if $shadow != "" and $ev == "PreToolUse" then $shadow else (.transcriptPath // null) end)}
    + (if $aid != "" then {agent_id: $aid, agent_type: $atype} else {} end)
    + $tpart' 2>/dev/null) || exit 0
[ -n "$norm" ] || exit 0

# PostToolUse fires only for a call that ran, so a read some PreToolUse hook refused is never recorded
if [ "$hook" = record-read ]; then
  [ -n "$shadow" ] || exit 0
  mkdir -p "$shadow_dir" 2>/dev/null || exit 0
  printf '%s' "$norm" | jq -c 'select(.tool_name == "Read" and .tool_input.file_path != null)
    | {type: "assistant", message: {content: [{type: "tool_use", name: "Read", input: {file_path: .tool_input.file_path}}]}}' >> "$shadow" 2>/dev/null
  exit 0
fi

# the result names the new conversation, and only this call knows which seat it is
if [ "$hook" = record-seat ]; then
  child=$(printf '%s' "$input" | jq -r '(.result // "") | if type == "string" then . else tojson end | [scan("\"conversationId\"\\s*:\\s*\"([A-Za-z0-9_-]+)\"") | .[0]] | first // empty' 2>/dev/null)
  name=$(printf '%s' "$norm" | jq -r 'select(.tool_name == "Agent") | .tool_input.subagent_type // empty' 2>/dev/null)
  { [ -n "$sid" ] && [ -n "$child" ] && [ -n "$name" ]; } || exit 0
  mkdir -p "$seats" 2>/dev/null || exit 0
  find "$seats" -type f -mtime +7 -delete 2>/dev/null
  printf '%s\n' "$name" > "$seats/$sid.$child" 2>/dev/null
  exit 0
fi

script="$here/$hook.sh"
[ -f "$script" ] || exit 0

if [ -n "$shadow" ] && [ "$event" = PreToolUse ]; then
  case "$hook" in require-lead|brainstorm-guard)
    mkdir -p "$shadow_dir" 2>/dev/null && { [ -e "$shadow" ] || : > "$shadow"; } 2>/dev/null ;;
  esac
fi

err=$(mktemp 2>/dev/null) || exit 0
said=""
trap 'rm -f "$err" ${said:+"$said"}' EXIT
if [ "$hook" = log-return ]; then
  said=$(mktemp 2>/dev/null) || exit 0
  tpath=$(printf '%s' "$input" | jq -r '.transcriptPath // empty' 2>/dev/null)
  # the brief is every message ahead of the seat's first response, since another plugin may inject one
  [ -f "$tpath" ] && jq -Rnc '
    [inputs | fromjson? | select(type == "object")] as $all
    | ([range($all | length) | select($all[.].type == "PLANNER_RESPONSE")][0] // ($all | length)) as $first
    | {type: "user", message: {content: ($all[:$first] | map(.content | strings) | join("\n"))}},
      ($all[$first:][] | select(.type == "PLANNER_RESPONSE")
        | [.content, (.tool_calls[]? | select(.name == "send_message") | .args.Message)] | map(strings | select(. != "")) | select(. != [])
        | {type: "assistant", message: {content: map({type: "text", text: .})}})' "$tpath" > "$said" 2>/dev/null
  norm=$(jq -Rn --argjson p "$norm" --arg t "$said" '
    $p + {agent_transcript_path: $t,
      last_assistant_message: (reduce (inputs | fromjson? | select(.type == "assistant") | .message.content | map(.text) | join("\n")) as $m (""; $m))}' "$said" 2>/dev/null) || exit 0
fi
out=$(printf '%s' "$norm" | bash "$script" "${args[@]}" 2>"$err")
rc=$?

if [ "$event" = PreToolUse ] && [ "$rc" -eq 2 ]; then
  jq -nc --arg r "$(cat "$err")" --arg h "$hook" '{decision: "deny", reason: (if $r == "" then "blocked by the kru hook " + $h else $r end)}' 2>/dev/null
  exit 0
fi

# a seat kept running is still out; any other stop is its return
if [ "$hook" = log-return ] && [ -f "$seat" ] && ! printf '%s' "$out" | jq -e '.decision == "block"' >/dev/null 2>&1; then
  : > "$seat.done"
fi 2>/dev/null

if [ -n "$out" ]; then
  orig=$(printf '%s' "$input" | jq -c "$tool_args" 2>/dev/null)
  [ -n "$orig" ] || orig='{}'
  printf '%s' "$out" | jq -c --arg ev "$event" --argjson orig "$orig" '
    def norm: ascii_downcase | gsub("[_-]"; "");
    def prompt_key: first(["prompt", "message", "task", "instructions", "query"][] as $n | $orig | keys[] | select(norm == $n)) // "Prompt";
    if $ev == "PreToolUse" then
      (.hookSpecificOutput // {}) as $h
      | ($h.permissionDecision // "") as $d
      | ($h.updatedInput.prompt // null) as $m
      | prompt_key as $k
      | ($orig[$k] | type == "string" and test("^\".*\"$"; "s")) as $quoted
      | if $d == "deny" or $d == "ask" or $m != null then
          {decision: (if $d == "deny" or $d == "ask" then $d else "allow" end)}
          + (if ($h.permissionDecisionReason // "") != "" then {reason: $h.permissionDecisionReason} else {} end)
          + (if $m != null then {overwrite: ($orig + {($k): (if $quoted then ($m | tojson) else $m end)})} else {} end)
        else empty end
    elif $ev == "Stop" then
      if .decision == "block" then {decision: "continue"} + (if (.reason // "") != "" then {reason: .reason} else {} end) else empty end
    elif $ev == "SessionStart" then
      (.hookSpecificOutput.additionalContext // "") as $c | (.systemMessage // "") as $u
      | if $c == "" and $u == "" then empty
        else {injectSteps: [{systemMessage: ({systemMessage: $c} + (if $u != "" then {metadata: {user_markdown: $u}} else {} end))}]} end
    else empty end' 2>/dev/null
fi
[ -s "$err" ] && cat "$err" >&2
exit 0
