#!/bin/bash
# tests for scripts/build-agy.sh: repeatable plugin tree, Antigravity-native reflect/text-fix/lead,
# Gemini model tiers, YAML tool lists, named hooks.json, --no-hooks and --root staging, 24,000-byte
# skill body gate, --check mutations, and antigravity plugin validate.
# run: bash scripts/build-agy.test.sh
set -u
here=$(cd "$(dirname "$0")" && pwd)
root=$(dirname "$here")
build="$here/build-agy.sh"
agy() { bash "$build" "$@"; }

sandbox=$(cd "$(mktemp -d)" && pwd -P)
trap 'rm -rf "$sandbox"' EXIT
pass=0 fail=0
report() {
  if [ "$2" = true ]; then pass=$((pass + 1)); else
    fail=$((fail + 1))
    printf 'FAIL: %s\n  %s\n' "$1" "$3"
  fi
}
check() { report "$1" "$( (eval "$2") && echo true || echo false)" "${3:-}"; }

out="$sandbox/out"
msg=$(agy "$out" 2>&1); c=$?
want=$(ls "$root/skills" | wc -l | tr -d ' ')
seats=$(ls "$root/agents" | wc -l | tr -d ' ')
check "build exits 0 and writes plugin.json, hooks.json, skills and agents" '[ "$c" -eq 0 ] && [ -f "$out/plugin.json" ] && [ -f "$out/hooks.json" ] && [ -d "$out/skills" ] && [ -d "$out/agents" ]' "exit $c: $msg"
check "build prints skill and seat counts and emits every seat" 'printf "%s" "$msg" | grep -q "($want skills, $seats seats)" && [ "$seats" -gt 0 ] && [ "$(ls "$out/agents" | wc -l | tr -d " ")" = "$seats" ]' "$msg"
check "built tree passes --check" 'agy --check "$out" >/dev/null 2>&1'
agy "$sandbox/second" >/dev/null 2>&1; c=$?
check "a second build into a fresh folder is byte-identical" '[ "$c" -eq 0 ] && diff -r "$out" "$sandbox/second" >/dev/null' "exit $c: $(diff -rq "$out" "$sandbox/second" 2>&1 | head -3)"

# plugin layout and skills
check "plugin.json carries name, version, description and author matching VERSION" 'jq -e --arg v "$(tr -d "[:space:]" < "$root/VERSION")" ".name == \"kru\" and .version == \$v and (.description | length > 0) and (.author | length > 0)" "$out/plugin.json" >/dev/null'
check "every skill is skills/<name>/SKILL.md one level deep" '[ "$(ls "$out/skills" | wc -l | tr -d " ")" = "$want" ] && for s in $(ls "$root/skills"); do [ -f "$out/skills/$s/SKILL.md" ] || exit 1; done && [ -z "$(find "$out/skills" -mindepth 3 -name SKILL.md)" ]'
manual=$(grep -rl --include=SKILL.md '^disable-model-invocation: true' "$root/skills" | wc -l | tr -d ' ')
check "manual-only skills keep disable-model-invocation: true" '[ "$(grep -l "^disable-model-invocation: true$" "$out"/skills/*/SKILL.md | wc -l | tr -d " ")" = "$manual" ] && grep -q "^disable-model-invocation: true$" "$out/skills/reflect/SKILL.md" && ! grep -q "disable-model-invocation" "$out/skills/lead/SKILL.md"'

# Antigravity-native reflect, text-fix, lead and SOURCES.md
check "reflect is Antigravity-native (full look-back workflow, invoke_subagent/run_workflow, no Claude-only stub)" 'grep -q "## Look back" "$out/skills/reflect/SKILL.md" && grep -q "invoke_subagent" "$out/skills/reflect/SKILL.md" && grep -q "run_workflow" "$out/skills/reflect/SKILL.md" && ! grep -q "needs a Claude Code session" "$out/skills/reflect/SKILL.md" && ! grep -q "claude -p" "$out/skills/reflect/SKILL.md"'
check "text-fix is Antigravity-native (full four-pass workflow, no Claude-only stub)" 'grep -q "## Do" "$out/skills/text-fix/SKILL.md" && grep -q "comment-fix/SKILL.md" "$out/skills/text-fix/SKILL.md" && ! grep -q "needs a Claude Code session" "$out/skills/text-fix/SKILL.md"'
check "lead uses Antigravity-native orchestration (invoke_subagent, run_workflow, research, update_steps, edit_file)" 'grep -q "your stack is Antigravity itself" "$out/skills/lead/SKILL.md" && grep -q "run_workflow" "$out/skills/lead/SKILL.md" && grep -q "update_steps" "$out/skills/lead/SKILL.md" && grep -q "TypeName: \"research\"" "$out/skills/lead/SKILL.md" && ! grep -q "your stack is Claude Code itself" "$out/skills/lead/SKILL.md"'
check "lead Step 0 and dispatch-brief explicitly read repo docs/skills and pass them to subagents" 'grep -qF "does not auto-load \`.claude/CLAUDE.md\`" "$out/skills/lead/SKILL.md" && grep -qF "\`.agents/rules/kru.md\`" "$out/skills/lead/SKILL.md" && grep -qF "root \`AGENTS.md\` and \`CLAUDE.md\`" "$out/skills/lead/SKILL.md" && grep -qF "nested \`AGENTS.md\`/\`CLAUDE.md\`" "$out/skills/lead/SKILL.md" && grep -qF "check \`.agents/skills/\` (or legacy \`.claude/skills/\`) for project skills" "$out/skills/lead/SKILL.md" && grep -qF "subagent brief" "$out/skills/lead/SKILL.md" && ! grep -qF "already in your context" "$out/skills/lead/SKILL.md" && grep -qF "subagents do not auto-load" "$out/skills/lead/references/dispatch-brief.md" && grep -qF "repo doc and skill paths" "$out/skills/lead/references/dispatch-brief.md" && ! grep -qF "loads into every seat on its own" "$out/skills/lead/references/dispatch-brief.md" && ! grep -qF "every rule an always-loaded CLAUDE.md carries" "$out/skills/lead/references/dispatch-brief.md"'
setup_cli_re='\bclaude[[:space:]]+(mcp|plugin)\b|\bCLAUDE_CODE_ENABLE_TODO_TOOLS\b'
grep -rqE "$setup_cli_re" "$out/skills/setup"; setup_cli_scan=$?
check "setup uses cross-harness .agents/ layout without Claude-only CLI commands" 'grep -qF "skills/setup/references/layout.md" "$out/skills/setup/SKILL.md" && grep -qF "antigravity plugin list" "$out/skills/setup/SKILL.md" && grep -qF "24,000-byte cap" "$out/skills/setup/SKILL.md" && grep -qF ".agents/rules/kru.md" "$out/skills/setup/references/layout.md" && grep -qF "@../AGENTS.md" "$out/skills/setup/references/layout.md" && grep -qF ".codex/config.toml" "$out/skills/setup/references/layout.md" && grep -qF "24,000 bytes" "$out/skills/setup/references/layout.md" && grep -qF "harness-neutral" "$out/skills/setup/sheet.md" && grep -qF "Read .agents/rules/kru.md for Kru seats, skills, MCPs, and verify gates." "$out/skills/setup/sheet.md" && grep -qF "shell or runtime config" "$out/skills/setup/references/grants.md" && ! grep -qF "Check both." "$out/skills/setup/references/grants.md" && ! grep -qF "to that \`env\`" "$out/skills/setup/references/grants.md" && [ "$setup_cli_scan" -eq 1 ]' "cli scan exit $setup_cli_scan"
check "SOURCES.md orchestration row names antigravity-guide, agy-customizations and run-workflow" 'grep -q "antigravity-guide" "$out/SOURCES.md" && grep -q "agy-customizations" "$out/SOURCES.md" && grep -q "run-workflow" "$out/SOURCES.md" && ! grep -q "claude-code-guide" "$out/SOURCES.md"'

# seats
seat_head() { sed -n '2,/^---$/p' "$1" | sed '$d'; }
check "read-only seat has YAML tools list, subagent: true, mainAgent: false, pro tier and cacheTtl, with the effort dropped" '[ "$(seat_head "$out/agents/code-reviewer.md" | grep -v "^description:")" = "$(printf "%s\n" "name: code-reviewer" "tools:" "  - read_file" "  - run_command" "  - manage_task" "  - search_web" "subagent: true" "mainAgent: false" "model: pro" "experimental:" "  cacheTtl: \"1h\"")" ]' "$(seat_head "$out/agents/code-reviewer.md" | grep -v '^description:')"
check "read-only seat without Bash gets only read_file and search_web" '[ "$(seat_head "$out/agents/conversion-copywriter.md" | grep -v "^description:")" = "$(printf "%s\n" "name: conversion-copywriter" "tools:" "  - read_file" "  - search_web" "subagent: true" "mainAgent: false" "model: pro")" ]' "$(seat_head "$out/agents/conversion-copywriter.md" | grep -v '^description:')"
check "seat without tools line gets Antigravity default builder tools" '[ "$(seat_head "$out/agents/react-ui-builder.md" | grep -v "^description:")" = "$(printf "%s\n" "name: react-ui-builder" "tools:" "  - read_file" "  - edit_file" "  - write_file" "  - run_command" "  - manage_task" "  - search_web" "subagent: true" "mainAgent: false" "model: pro" "experimental:" "  cacheTtl: \"1h\"")" ]' "$(seat_head "$out/agents/react-ui-builder.md" | grep -v '^description:')"
check "every seat uses a pro, flash or flash_lite tier, no effort and no Claude model id" '[ "$(grep -l "^subagent: true$" "$out"/agents/*.md | wc -l | tr -d " ")" = "$seats" ] && [ "$(grep -l "^mainAgent: false$" "$out"/agents/*.md | wc -l | tr -d " ")" = "$seats" ] && ! grep -q "^model: claude" "$out"/agents/*.md && [ "$(grep -h "^model: " "$out"/agents/*.md | grep -cE "^model: (pro|flash|flash_lite)$")" = "$seats" ] && ! grep -q "^effort:" "$out"/agents/*.md'
opus=$(grep -l '^model: claude-opus' "$root"/agents/*.md | wc -l | tr -d ' ')
sonnet=$(grep -l '^model: claude-sonnet' "$root"/agents/*.md | wc -l | tr -d ' ')
haiku=$(grep -l '^model: claude-haiku' "$root"/agents/*.md | wc -l | tr -d ' ')
check "opus seats map to pro, sonnet seats to flash and haiku seats to flash_lite" '[ "$(grep -l "^model: pro$" "$out"/agents/*.md | wc -l | tr -d " ")" = "$opus" ] && [ "$(grep -l "^model: flash$" "$out"/agents/*.md | wc -l | tr -d " ")" = "$sonnet" ] && [ "$(grep -l "^model: flash_lite$" "$out"/agents/*.md | wc -l | tr -d " ")" = "$haiku" ]'

# model and tool mapping edge cases on a temp source copy
src="$sandbox/src"; mkdir -p "$src"
(cd "$root" && git ls-files -z --cached --others --exclude-standard | tar --null -T - -cf -) | tar -C "$src" -xf -
sed -i 's/^model: claude-opus-\([0-9]*-[0-9]*\)$/model: claude-sonnet-\1/' "$src/agents/stripe-specialist.md"
sed -i 's/^model: .*/model: gemini-4-neon/' "$src/agents/paypal-specialist.md"
sed -i '/^model: /d' "$src/agents/node-developer.md"
sed -i 's/^model: .*/model: pro/' "$src/agents/python-developer.md"
sed -i 's/^model: .*/model: haiku/' "$src/agents/zig-developer.md"
sed -i 's/^model: .*/model: inherit/' "$src/agents/express-builder.md"
sed -i '/^model:/a tools: Read, Write, Edit, MultiEdit, Bash, Grep, Glob, Skill, WebSearch, WebFetch, Agent, NotebookEdit, mcp__x__y' "$src/agents/hono-builder.md"
printf '\nUse `NotebookEdit` for notebooks.\n' >> "$src/agents/hono-builder.md"
msg=$(bash "$src/scripts/build-agy.sh" "$sandbox/maps" 2>&1); c=$?
mod() { sed -n 's/^model: //p' "$sandbox/maps/agents/$1.md"; }
check "model tier mapping covers sonnet, haiku, unknown, absent and explicit tiers" '[ "$c" -eq 0 ] && [ "$(mod stripe-specialist)" = flash ] && [ "$(mod zig-developer)" = flash_lite ] && [ "$(mod paypal-specialist)" = inherit ] && [ "$(mod node-developer)" = inherit ] && [ "$(mod python-developer)" = pro ] && [ "$(mod express-builder)" = inherit ] && [ "$(mod cloudflare-builder)" = pro ]' "exit $c: $msg"
tools_of() { seat_head "$sandbox/maps/agents/$1.md" | sed -n '/^tools:/,/^[a-z]*:/p' | grep '^  - ' | sed 's/^  - //' | tr '\n' ' '; }
check "seat tool names map cleanly, dedupe and drop Skill, NotebookEdit and mcp__ tools" '[ "$(tools_of hono-builder)" = "read_file write_file edit_file run_command manage_task search_web invoke_subagent " ]' "[$(tools_of hono-builder)]"
check "NotebookEdit in prose rewrites to edit_file" 'grep -q "Use \`edit_file\` for notebooks\." "$sandbox/maps/agents/hono-builder.md" && ! grep -q "NotebookEdit\|notebook_edit" "$sandbox/maps/agents/hono-builder.md"'
check "mapped tree passes --check" 'bash "$src/scripts/build-agy.sh" --check "$sandbox/maps" >/dev/null 2>&1'
sed -i 's/^tools:.*/tools: Skill, NotebookEdit, mcp__x__y/' "$src/agents/hono-builder.md"
msg=$(bash "$src/scripts/build-agy.sh" "$sandbox/unmapped" 2>&1); c=$?
check "seat with only unmapped tools fails the build" '[ "$c" -eq 1 ] && printf "%s" "$msg" | grep -q "has an Antigravity name"' "exit $c: $msg"
sed -i 's/^tools:.*/tools:/' "$src/agents/hono-builder.md"
msg=$(bash "$src/scripts/build-agy.sh" "$sandbox/emptytools" 2>&1); c=$?
check "seat with explicit empty tools fails instead of escalating to default builder tools" '[ "$c" -eq 1 ] && printf "%s" "$msg" | grep -q "has an Antigravity name"' "exit $c: $msg"
cp "$root/agents/hono-builder.md" "$src/agents/hono-builder.md"
# the closing anchor takes any Fable version, and a ROSTER.md without it fails instead of shipping the Claude table
sed -i 's/^Fable [0-9.]* is the premium tier/Fable 6 is the premium tier/' "$src/ROSTER.md"
bash "$src/scripts/build-agy.sh" "$sandbox/fable6" >/dev/null 2>&1; c=$?
check "a closing paragraph naming another Fable version is swapped out" '! cmp -s "$src/ROSTER.md" "$root/ROSTER.md" && [ "$c" -eq 0 ] && grep -q "Antigravity takes four model tiers" "$sandbox/fable6/ROSTER.md" && ! grep -q "premium tier" "$sandbox/fable6/ROSTER.md"' "exit $c"
sed -i 's/^Fable [0-9.]* is the premium tier/The premium tier/' "$src/ROSTER.md"
msg=$(bash "$src/scripts/build-agy.sh" "$sandbox/noanchor" 2>&1); c=$?
check "a source ROSTER.md without the closing paragraph fails the build and says so" '[ "$c" -eq 1 ] && printf "%s" "$msg" | grep -qF "paragraph starting '"'"'Fable N is the premium tier'"'"'" && [ ! -e "$sandbox/noanchor" ]' "exit $c: $msg"
cp "$root/ROSTER.md" "$src/ROSTER.md"

# prose rewrites and support files
check "backticked Claude tool names in prose become Antigravity tool names without invalid tool names" '! grep -rq "\`Agent\`\|\`Bash\`\|\`Read\`\|\`Grep\`\|\`WebFetch\`\|\`NotebookEdit\`\|\`SendMessage\`\|\`TaskCreate\`\|\`TodoWrite\`\|\`Explore\`\|grep_files\|read_url_content\|notebook_edit" "$out/skills/lead" "$out/agents" "$out/SOURCES.md" && grep -q "\`invoke_subagent\`" "$out/skills/lead/references/dispatch-brief.md" && grep -q "\`send_message\`" "$out/skills/lead/references/dispatch-brief.md" && grep -q "\`rg\`" "$out/agents/visual-reviewer.md" && grep -q "\`search_web\`" "$out/SOURCES.md"'
check "Claude Code's own surface skills keep their own vocabulary" 'grep -q "\`Bash\`\|session_id" "$out/skills/claude-code-delegation/SKILL.md" && grep -q "removes \`Read\`" "$out/skills/go/reference/versions.md"'
check "payload and dispatch field names rewritten and CLAUDE_PLUGIN_ROOT gone" '! grep -rq "CLAUDE_PLUGIN_ROOT" "$out/skills" "$out/agents" "$out/references" && ! grep -rqE "\b(tool_input|transcript_path|hook_event_name|stop_hook_active|subagent_type)\b" "$out/agents" "$out/references"'
check "ROSTER.md uses Antigravity tier table, built-ins and seat Stop note" 'grep -q "Antigravity takes four model tiers" "$out/ROSTER.md" && grep -q "Built-ins: \`research\`" "$out/ROSTER.md" && grep -q "The .Stop. hook (.hooks/log-return\.sh., which runs for a seat here)" "$out/ROSTER.md" && ! grep -q "The SubagentStop hook" "$out/ROSTER.md" && ! grep -qE "claude-(opus|sonnet|haiku|fable)|premium tier" "$out/ROSTER.md"'
check "support files and self-contained agy-adapter.sh are in tree with no codex files or tests" '[ -f "$out/references/routing.md" ] && [ -f "$out/ROSTER.md" ] && [ -f "$out/scripts/kru-store.sh" ] && [ -f "$out/hooks/agy-adapter.sh" ] && [ ! -e "$out/hooks/codex-adapter.sh" ] && [ -z "$(find "$out" -name "*.test.sh")" ]'

# hooks.json
hj="$out/hooks.json"
check "hooks.json has named set kru with expected events" 'jq -e "keys == [\"kru\"] and (.kru | keys | sort) == [\"PostToolUse\",\"PreInvocation\",\"PreToolUse\",\"SessionStart\",\"Stop\"]" "$hj" >/dev/null'
check "flat events have no matcher or inner hooks" 'jq -e "[.kru.SessionStart[], .kru.Stop[], .kru.PreInvocation[]] | all(.type == \"command\" and (has(\"matcher\") | not) and (has(\"hooks\") | not))" "$hj" >/dev/null && jq -e ".kru.SessionStart | length == 3" "$hj" >/dev/null'
check "tool events carry matcher groups for invoke_subagent, run_command|read_file and write group" 'jq -e ".kru.PreToolUse | map(.matcher) == [\"*\", \"invoke_subagent\", \"write_to_file|write_file|replace_file_content|edit_file|notebook_edit|run_command\"]" "$hj" >/dev/null && jq -e ".kru.PostToolUse | map(.matcher) == [\"invoke_subagent\", \"invoke_subagent\", \"run_command|read_file\"]" "$hj" >/dev/null'
check "all 13 hook commands run through ./hooks/agy-adapter.sh" 'jq -e "[.. | .command? // empty] | length == 13 and all(test(\"^bash \\\"\\\\./hooks/agy-adapter\\\\.sh\\\" [A-Za-z]+ [a-z-]+( [a-z]+)* \\\"\\\\.\\\"\$\"))" "$hj" >/dev/null'

check "a seat's return is recorded on dispatch and read on Stop, before the audit nudge" 'jq -e "[.kru.PostToolUse[] | select(.matcher == \"invoke_subagent\") | .hooks[].command | select(test(\" record-seat \"))] | length == 1" "$hj" >/dev/null && jq -e "[.kru.Stop[].command | capture(\"Stop (?<h>[a-z-]+)\").h] == [\"log-return\", \"nudge-audit\", \"store-sync\"]" "$hj" >/dev/null'

# --no-hooks and --root staging mode
staged="$sandbox/staged"
msg=$(agy --no-hooks --root "$staged/" "$staged" 2>&1); c=$?
check "--no-hooks --root (trailing slash stripped) builds a hooks-free plugin and passes --check" '[ "$c" -eq 0 ] && [ -f "$staged/plugin.json" ] && [ ! -e "$staged/hooks.json" ] && [ ! -e "$staged/hooks" ] && ! grep -rq "<plugin-root>" "$staged/skills" "$staged/agents" && grep -q "$staged/references/routing.md" "$staged/skills/lead/SKILL.md" && ! grep -q "$staged//references" "$staged/skills/lead/SKILL.md" && agy --check "$staged" >/dev/null 2>&1' "exit $c: $msg"
cp -R "$staged" "$sandbox/staged-bad" && printf '{}\n' > "$sandbox/staged-bad/hooks.json"
msg=$(agy --check "$sandbox/staged-bad" 2>&1); c=$?
check "hooks.json in a --no-hooks tree fails --check" '[ "$c" -eq 1 ] && printf "%s" "$msg" | grep -q "hooks.json present in a --no-hooks build"' "exit $c [$msg]"
mkdir -p "$sandbox/foreign" && printf 'keep\n' > "$sandbox/foreign/file.txt"
msg=$(agy "$sandbox/foreign" 2>&1); c=$?
check "non-empty non-kru directory is refused without wiping" '[ "$c" -eq 1 ] && [ "$(cat "$sandbox/foreign/file.txt")" = keep ] && printf "%s" "$msg" | grep -q "not a tree this script built"' "exit $c [$msg]"

# 24,000-byte gate
mkdir -p "$src/skills/zz-big"
bigskill() {
  { printf -- '---\nname: zz-big\ndescription: a skill for the size test\n---\n'; head -c $(($1 - 1)) /dev/zero | tr '\0' 'a'; echo; } > "$src/skills/zz-big/SKILL.md"
}
{ printf -- '---\nname: zz-big\ndescription: a skill for the size test\n---\n'; head -c 23000 /dev/zero | tr '\0' 'a'; for _ in $(seq 20); do printf '\n`${CLAUDE_PLUGIN_ROOT}/VERSION`'; done; echo; } > "$src/skills/zz-big/SKILL.md"
long="$sandbox/a-long-install-path-that-repeats-through-the-body"
msg=$(bash "$src/scripts/build-agy.sh" --root "$long" "$long" 2>&1); c=$?
check "a body the install path would push over the cap names that path once" '[ "$c" -eq 0 ] && [ "$(grep -cF "$long" "$long/skills/zz-big/SKILL.md")" = 1 ] && [ "$(grep -cF "<kru>/VERSION" "$long/skills/zz-big/SKILL.md")" = 20 ] && ! grep -qF "<kru>" "$long/skills/tdd/SKILL.md"' "exit $c: $msg"
own=extra/more.md big='${CLAUDE_PLUGIN_ROOT}'/skills/zz-big
mkdir -p "$src/skills/zz-big/extra" && printf 'more\n' > "$src/skills/zz-big/$own"
{ printf -- '---\nname: zz-big\ndescription: a skill for the size test\n---\n'; head -c 23932 /dev/zero | tr '\0' 'a'; printf '\n%s\n' "$big/$own"; } > "$src/skills/zz-big/SKILL.md"
msg=$(bash "$src/scripts/build-agy.sh" "$sandbox/own" 2>&1); c=$?
check "a body its own folder's path would push over the cap links that path relative" '[ "$c" -eq 0 ] && grep -qxF "$own" "$sandbox/own/skills/zz-big/SKILL.md" && ! grep -qF "<plugin-root>" "$sandbox/own/skills/zz-big/SKILL.md"' "exit $c: $msg"
rm -rf "$src/skills/zz-big/extra"
bigskill 24000
msg=$(bash "$src/scripts/build-agy.sh" "$sandbox/big24" 2>&1); c=$?
check "a skill body of exactly 24000 bytes builds" '[ "$c" -eq 0 ] && [ -f "$sandbox/big24/skills/zz-big/SKILL.md" ]' "exit $c: $msg"
bigskill 24001
msg=$(bash "$src/scripts/build-agy.sh" "$sandbox/big25" 2>&1); c=$?
check "a skill body of 24001 bytes fails the build and leaves no tree" '[ "$c" -eq 1 ] && printf "%s" "$msg" | grep -qF "skills/zz-big/SKILL.md: body is 24001 bytes, over the 24000" && [ ! -e "$sandbox/big25" ]' "exit $c: $msg"
sed -i 's/^OVER_CAP = .*/OVER_CAP = {"zz-big"}/' "$src/scripts/build-agy.sh"
bash "$src/scripts/build-agy.sh" "$sandbox/warn" 2>"$sandbox/warn-stderr" >"$sandbox/warn-stdout"; c=$?
check "a listed over-cap skill builds with warning on stderr only" '[ "$c" -eq 0 ] && [ "$(grep -c "^build-agy: warning: " "$sandbox/warn-stderr")" = 1 ] && ! grep -q "warning" "$sandbox/warn-stdout"' "exit $c"
rm -rf "$src/skills/zz-big"
cp "$build" "$src/scripts/build-agy.sh"
sed -i 's/^OVER_CAP = .*/OVER_CAP = {"tdd"}/' "$src/scripts/build-agy.sh"
msg=$(bash "$src/scripts/build-agy.sh" "$sandbox/stale" 2>&1); c=$?
check "a listed skill that fits again fails the build" '[ "$c" -eq 1 ] && printf "%s" "$msg" | grep -q "remove .tdd. from OVER_CAP"' "exit $c: $msg"
cp "$build" "$src/scripts/build-agy.sh"
sed -i 's/^The SubagentStop hook (`hooks\/log-return.sh`) removes/The stop hook removes/' "$src/agents/dispatch-auditor.md"
msg=$(bash "$src/scripts/build-agy.sh" "$sandbox/moved" 2>&1); c=$?
check "a reworded passage missing upstream stops the build" '[ "$c" -eq 1 ] && printf "%s" "$msg" | grep -q "REWORDS has a passage the source no longer has"' "exit $c: $msg"
rm -rf "$src"

# --check mutations
edit() { sed "$1" "$2" > "$sandbox/x" && cp "$sandbox/x" "$2"; }
mutate() {
  rm -rf "$sandbox/leak"; cp -R "$out" "$sandbox/leak"
  (cd "$sandbox/leak" && eval "$3")
  msg=$(agy --check "$sandbox/leak" 2>&1); c=$?
  report "$1" "$([ "$c" -ne 0 ] && printf '%s' "$msg" | grep -qF -- "$2" && echo true || echo false)" "exit $c, wanted [$2] in: $msg"
}
mutate "non-Antigravity seat tool fails check" "agents/code-reviewer.md: tool 'Read' is not an Antigravity tool name" 'edit "s/^  - read_file\$/  - Read/" agents/code-reviewer.md'
mutate "unknown grep_files seat tool fails check" "agents/code-reviewer.md: tool 'grep_files' is not an Antigravity tool name" 'edit "s/^  - read_file\$/  - grep_files/" agents/code-reviewer.md'
mutate "SDK-only read_url_content seat tool fails check" "agents/code-reviewer.md: tool 'read_url_content' is not an Antigravity tool name" 'edit "s/^  - search_web\$/  - read_url_content/" agents/code-reviewer.md'
mutate "omitted tools list on builder seat fails check" "agents/react-ui-builder.md: needs a YAML tools list" 'edit "/^tools:/,/^subagent:/{/^subagent:/!d;}" agents/react-ui-builder.md'
mutate "inline tools string fails check" "agents/code-reviewer.md: needs a YAML tools list" 'edit "/^tools:/,/^subagent:/{/^subagent:/!d;}" agents/code-reviewer.md; edit "/^subagent:/i tools: read_file" agents/code-reviewer.md'
mutate "empty tools block fails check" "agents/code-reviewer.md: needs a YAML tools list" 'edit "/^tools:/,/^subagent:/{/^tools:/b; /^subagent:/b; d;}" agents/code-reviewer.md'
mutate "read-only seat tool drift fails check" "agents/code-reviewer.md: tools are not the source's, in Antigravity names" 'edit "/^  - read_file\$/a \  - edit_file" agents/code-reviewer.md'
mutate "default builder seat tool drift fails check" "agents/react-ui-builder.md: tools are not the source's, in Antigravity names" 'edit "/^  - manage_task\$/d" agents/react-ui-builder.md'
mutate "invalid Antigravity tool name in prose fails check" 'invalid Antigravity tool name `grep_files` left' 'printf "\nuse \`grep_files\`\n" >> skills/lead/SKILL.md'
mutate "misspelled seat tool fails check" "tool 'run_comand' is not an Antigravity tool name" 'edit "s/^  - run_command\$/  - run_comand/" agents/code-reviewer.md'
mutate "non-tier model fails check" "agents/code-reviewer.md: model 'claude-opus-5-5' is not one of pro, flash, flash_lite, inherit" 'edit "s/^model: pro\$/model: claude-opus-5-5/" agents/code-reviewer.md'
mutate "an effort line fails check" "agents/code-reviewer.md: effort has no effect in Antigravity" 'edit "s/^model: pro\$/&\neffort: high/" agents/code-reviewer.md'
mutate "wrong tier fails check" "agents/code-reviewer.md: model 'flash' is not the one the source's" 'edit "s/^model: pro\$/model: flash/" agents/code-reviewer.md'
mutate "stubbed reflect fails check" "skills/reflect/SKILL.md: stubbed out instead of Antigravity-native" 'printf "\nThis pass needs a Claude Code session.\n" >> skills/reflect/SKILL.md'
mutate "Claude CLI command left in setup fails check" "skills/setup/SKILL.md: Claude-only CLI/switch 'claude mcp' left" 'printf "\nrun claude mcp list\n" >> skills/setup/SKILL.md'
mutate "Claude plugin command left in setup reference fails check" "skills/setup/references/grants.md: Claude-only CLI/switch 'claude plugin' left" 'printf "\nrun claude plugin configure kru\n" >> skills/setup/references/grants.md'
mutate "CLAUDE_CODE_ENABLE_TODO_TOOLS left in setup fails check" "skills/setup/SKILL.md: Claude-only CLI/switch 'CLAUDE_CODE_ENABLE_TODO_TOOLS' left" 'printf "\nset CLAUDE_CODE_ENABLE_TODO_TOOLS=1\n" >> skills/setup/SKILL.md'
mutate "missing Step 0 explicit read rule fails check" "skills/lead/SKILL.md: missing Antigravity repo-doc rule" 'edit "s/does not auto-load/auto-loads/" skills/lead/SKILL.md'
mutate "missing dispatch-brief explicit read rule fails check" "skills/lead/references/dispatch-brief.md: missing Antigravity repo-doc rule" 'edit "s/subagents do not auto-load/subagents auto-load/" skills/lead/references/dispatch-brief.md'
mutate "missing setup layout.md @../AGENTS.md rule fails check" "skills/setup/references/layout.md: missing layout rule" 'edit "s/@\.\.\/AGENTS\.md/AGENTS.md/g" skills/setup/references/layout.md'
mutate "missing setup SKILL.md antigravity plugin rule fails check" "skills/setup/SKILL.md: missing Antigravity setup rule" 'edit "s/antigravity plugin list/plugin list/g" skills/setup/SKILL.md'
mutate "missing setup sheet.md harness-neutral rule fails check" "skills/setup/sheet.md: missing setup sheet rule" 'edit "s/harness-neutral/neutral/g" skills/setup/sheet.md'
mutate "missing setup grants.md KRU_STORE_REPO guidance fails check" "skills/setup/references/grants.md: missing Antigravity KRU_STORE_REPO guidance" 'edit "s/shell or runtime config/other config/g" skills/setup/references/grants.md'
mutate "dangling Claude settings wording in grants.md fails check" "skills/setup/references/grants.md: dangling Claude settings wording left" 'printf "\nCheck both.\n" >> skills/setup/references/grants.md'
mutate "Claude tool name left in skill fails check" 'Claude Code tool name `Bash` left' 'printf "\nuse \`Bash\`\n" >> skills/lead/SKILL.md'
mutate "subagent_type left in reference fails check" "subagent_type left" 'printf "\nset subagent_type\n" >> references/routing.md'
mutate "CLAUDE_PLUGIN_ROOT left fails check" "CLAUDE_PLUGIN_ROOT left" 'printf "\n\${CLAUDE_PLUGIN_ROOT}/x\n" >> skills/lead/SKILL.md'
mutate "missing agy-adapter.sh fails check" "hooks/agy-adapter.sh is not in the tree" 'rm hooks/agy-adapter.sh'
mutate "SubagentStop entry fails check" "hooks.json kru: SubagentStop is not an Antigravity event" 'jq ".kru.SubagentStop = []" hooks.json > "$sandbox/x" && cp "$sandbox/x" hooks.json'

# antigravity plugin validate stand-in
mkdir -p "$sandbox/bin"
fake() {
  printf '#!/bin/bash\nprintf "%%s\\n" "$*" >> "%s/calls"\nprintf "%%s\\n" %q\nexit %s\n' "$sandbox" "$2" "$1" > "$sandbox/bin/agy"
  chmod +x "$sandbox/bin/agy"
}
fake 0 '{"findings":[{"severity":"warning","message":"advisory"}]}'
msg=$(PATH="$sandbox/bin:$PATH" agy --check "$out" 2>&1); c=$?
check "validator with warnings only passes --check" '[ "$c" -eq 0 ] && grep -qxF "plugin validate $out --json" "$sandbox/calls" && printf "%s" "$msg" | grep -q "antigravity plugin validate: ok"' "exit $c [$msg]"
fake 0 '{"findings":[{"severity":"error","message":"bad plugin"}]}'
msg=$(PATH="$sandbox/bin:$PATH" agy --check "$out" 2>&1); c=$?
check "validator reporting error fails --check even on exit 0" '[ "$c" -eq 1 ] && printf "%s" "$msg" | grep -q "antigravity plugin validate: exit 0"' "exit $c [$msg]"
rm -f "$sandbox/bin/agy"

# --install and fast path
home="$sandbox/home"
mkdir -p "$home/.gemini/config/plugins/other"
printf 'keep\n' > "$home/.gemini/config/plugins/other/plugin.json"
msg=$(agy --install "$home" 2>&1); c=$?
plug="$home/.gemini/config/plugins/kru"
check "install writes into <home>/.gemini/config/plugins/kru and leaves sibling plugins alone" '[ "$c" -eq 0 ] && [ -f "$plug/plugin.json" ] && [ -f "$plug/hooks.json" ] && [ "$(cat "$home/.gemini/config/plugins/other/plugin.json")" = keep ] && agy --check "$plug" >/dev/null 2>&1' "exit $c [$msg]"
printf 'x' > "$plug/.sentinel"
msg=$(agy --install "$home" 2>&1); c=$?
check "second install at same version writes nothing" '[ "$c" -eq 0 ] && [ -f "$plug/.sentinel" ] && printf "%s" "$msg" | grep -q "already installed"' "exit $c [$msg]"
agy --install "$home" --force >/dev/null 2>&1; c=$?
check "--force rebuilds at same version" '[ "$c" -eq 0 ] && [ ! -e "$plug/.sentinel" ]' "exit $c"
agy --install "$home" --no-hooks >/dev/null 2>&1; c=$?
check "switching to --no-hooks rebuilds even at same version" '[ "$c" -eq 0 ] && [ ! -e "$plug/hooks.json" ] && [ ! -e "$plug/hooks" ] && agy --check "$plug" >/dev/null 2>&1' "exit $c"

# flags and --verify
agy --nope >/dev/null 2>&1; c=$?
check "unknown flag exits 64" '[ "$c" -eq 64 ]' "exit $c"
agy --install --bogus >/dev/null 2>&1; c=$?
check "--install with flag-shaped path exits 64" '[ "$c" -eq 64 ]' "exit $c"
agy --root --no-hooks "$sandbox/r1" >/dev/null 2>&1; c=$?
check "--root with flag-shaped path exits 64" '[ "$c" -eq 64 ]' "exit $c"
agy --check --bogus >/dev/null 2>&1; c=$?
check "--check with flag-shaped path exits 64" '[ "$c" -eq 64 ]' "exit $c"
agy --force "$sandbox/r1" >/dev/null 2>&1; c=$?
check "--force without --install exits 64" '[ "$c" -eq 64 ]' "exit $c"
check "--help prints usage and HOME caveat" 'agy --help | grep -q "^usage:" && agy --help | grep -q "never"'
msg=$(agy --verify 2>&1); c=$?
check "--verify checks both standard and --no-hooks trees" '[ "$c" -eq 0 ] && [ "$(printf "%s\n" "$msg" | grep -c "^build-agy: ok (")" -eq 2 ]' "exit $c [$msg]"

printf '%d passed, %d failed\n' "$pass" "$fail"
[ "$fail" -eq 0 ]
