#!/bin/bash
# pretooluse on every tool: the mechanized half of the lead contract's own
# precondition — skills/lead/SKILL.md loaded before building, reviewing or
# dispatching a seat, which `skills/setup/SKILL.md` writes into a repo's
# .agents/rules/kru.md (or legacy .claude/CLAUDE.md) as a line the model may or may not act on. an instruction is
# discretionary and a hook is not.
#
# it gates the first tool call it sees, with one carve-out: a session edits
# through bash as readily as through Edit or Write — sed -i, a heredoc, git
# apply — so bash is gated too, but a bash command that only *reads* is not a
# build, and a config or triage turn that will never dispatch a seat should not
# pay the contract's price to run `cat`. every verb has to read, or the gate
# stands; anything unparsed keeps it, because a miss here is a silent ungated
# build and a false gate costs one message.
#
# it fires once per session: a gated call that blocks, fails open on an
# unreadable transcript, or passes because the contract is loaded marks the
# session, and no later call is judged or re-reads the transcript. a
# /kru:<skill> command in flight exempts its calls without marking, so the first
# gated call of a plain turn after it still decides. a session that declines is
# nagged no further, and a subagent's own tool call never trips a gate meant for
# the lead.
#
# fail open on anything that isn't a clear miss. kill switch: touch the file
# the resolver's `lead-gate/off`. a marker file rather than a flag alone, because
# a bypass flag typed into a command string is what the harness's auto-mode
# classifier denies — the env var is honoured too, where auto mode is off.
command -v jq >/dev/null 2>&1 || exit 0
plugin_root="${1:-$CLAUDE_PLUGIN_ROOT}"
# unreadable only on a broken install, and every guard here fails open on those
. "$plugin_root/scripts/kru-store.sh" 2>/dev/null || exit 0
[ -n "$KRU_NO_LEAD_GATE" ] && exit 0
[ -e "$(kru_path lead-gate/off)" ] && exit 0
[ -f "$plugin_root/skills/lead/SKILL.md" ] || exit 0
input=$(cat) || exit 0
# the gate is for the lead session, and a seat exists only after a gated or
# exempted lead call, so a call made by a subagent (which alone carries agent_id)
# has no verdict to give. without this a seat's call is judged against the
# parent's transcript, where a plain user line mid-run refuses it
[ -n "$(printf '%s' "$input" | jq -r '.agent_id // empty' 2>/dev/null)" ] && exit 0

# the load itself is a Skill call, or the Read of the contract file the block
# message and the SessionStart line offer instead — gating either would close
# the only door out. read_lead_path below is the one test of "that file",
# shared with the transcript scan
tool=$(printf '%s' "$input" | jq -r '.tool_name // empty' 2>/dev/null)
[ "$tool" = "Skill" ] && exit 0
case "${plugin_root##*/}" in
  [0-9]*.[0-9]*.[0-9]*) read_base=$(dirname "$plugin_root") ;;
  *) read_base="$plugin_root" ;;
esac
read_lead_path='def contract_path($base): startswith($base) and test("(^|/)skills/(lead|designer)/SKILL\\.md$") and (test("/\\.(claude|agents)/skills/") | not);'
if [ "$tool" = "Read" ]; then
  [ "$(printf '%s' "$input" | jq -r --arg base "${read_base%/}/" "$read_lead_path"' (.tool_input.path? // .tool_input.file_path? // "") | contract_path($base)' 2>/dev/null)" = "true" ] && exit 0
fi

# a read-only bash command is an inspection, not a build
if [ "$tool" = "Bash" ]; then
  cmd=$(printf '%s' "$input" | jq -r '.tool_input.command // empty' 2>/dev/null)
  . "$plugin_root/hooks/readonly-bash.sh" 2>/dev/null && kru_readonly_bash "$cmd" && exit 0
fi

sid=$(printf '%s' "$input" | jq -r '.session_id // empty' 2>/dev/null)
[ -z "$sid" ] && exit 0
mark_dir="$(kru_path lead-gate)"
mark="$mark_dir/$sid"
[ -e "$mark" ] && exit 0
# every session that reaches a verdict leaves a mark and nothing else reads an
# old one; pruning here runs once per session, off the marked fast path. the
# kill switch and any dotfile share the dir and are not marks
mark_session() {
  mkdir -p "$mark_dir" 2>/dev/null || return
  find "$mark_dir" -maxdepth 1 -type f ! -name off ! -name '.*' -mtime +7 -delete 2>/dev/null
  : > "$mark" 2>/dev/null
}
transcript=$(printf '%s' "$input" | jq -r '.transcript_path // empty' 2>/dev/null)
[ -r "$transcript" ] || { mark_session; exit 0; }

# anchored to how a load is recorded: a Skill call, a Read of
# skills/lead/SKILL.md, or a /kru:lead slash command — never prose or a quoted
# path alone. the designer contract (skills/designer/SKILL.md, /kru:designer)
# passes the same three ways: a design session never builds, so the lead's
# contract is not its precondition. a read matches whole path segments and sits
# under the plugin root, or under a sibling version dir of it when the root is
# one (.../kru/kru/<version>, so a mid-session update still counts): another
# plugin's or a repo's skills/lead or skills/designer, a .claude/ or .agents/
# skills dir included, is not this contract. a Skill load takes bare "lead",
# but the designer needs the kru: prefix: "designer" is a common name for a
# repo's or user's own skill, and loading that one is not loading this contract.
lead_loaded=$(jq -rn --arg base "${read_base%/}/" "$read_lead_path"'
  def read_lead:
    .type == "assistant" and (.message.content | type) == "array" and
    any(.message.content[]?; .type == "tool_use" and .name == "Read" and
      ((.input.path? // .input.file_path? // "") | contract_path($base)));
  [inputs] | any(
    (.type == "assistant" and (.message.content | type) == "array" and
      any(.message.content[]?; .type == "tool_use" and .name == "Skill" and
        ((.input.skill? // "") | test("^((kru:)?lead|kru:designer)$"))))
    or read_lead
    or (.type == "user" and (.message.content | type) == "string" and
      (.message.content | test("<command-name>/?kru:(lead|designer)</command-name>")))
  )
' "$transcript" 2>/dev/null)
[ "$lead_loaded" = "true" ] && { mark_session; exit 0; }

# a /kru:<skill> run is that skill's contract, not the lead's — the ones
# that dispatch load lead themselves. exempt only while the command is still the
# session's latest word, and a call it exempts leaves the session unmarked, so
# the first gated call of a plain turn after the command still decides. the
# harness follows a command with an isMeta user line holding the skill body, and
# that is not the user speaking. a user who types "isMeta":true gets it escaped
# in the compact json, so the unescaped match only hits the harness's field.
cmd_line=$(grep -nE '<command-name>/?kru:' "$transcript" | tail -1 | cut -d: -f1)
if [ -n "$cmd_line" ]; then
  say_line=$(grep -n '"type":"user"' "$transcript" |
    grep -v 'tool_use_id' | grep -v '<command-name>' | grep -v 'local-command' |
    grep -v '"isMeta":true' |
    tail -1 | cut -d: -f1)
  case "$say_line" in ''|*[!0-9]*) say_line=0 ;; esac
  [ "$say_line" -le "$cmd_line" ] && exit 0
fi

mark_session

printf 'kru: this session has not loaded the lead contract. Read %s/skills/lead/SKILL.md (or invoke the kru:lead skill; to design rather than build, invoke kru:designer instead), then take the action again — nothing else about the request has changed. This fires once per session, from the kru plugin, and only plain read-only Bash commands are exempt (ls, cat, grep, git status/log/diff/show and a few more; no redirect, $( or cd); Read, Grep and Glob need the load too. To run without it: touch %s\n' "$plugin_root" "$(kru_path lead-gate/off)" >&2
exit 2
