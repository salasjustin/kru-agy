# The Antigravity build

`scripts/build-agy.sh` generates an Antigravity plugin from this tree. Nothing it writes is committed, so the build stays in sync with upstream `ap-justin/kru`: both come from the same skills, seat definitions and hook scripts. `scripts/verify.sh` builds both standard and `--no-hooks` trees into temporary directories and checks them on every run.

```
scripts/build-agy.sh <out-dir>                          build the plugin tree
scripts/build-agy.sh --no-hooks --root <path> <out-dir> build a hooks-free tree with resolved root paths
scripts/build-agy.sh --install <home> [--no-hooks] [--force]  install into <home>/.gemini/config/plugins/kru
scripts/build-agy.sh --check <dir>                      validate a built tree (plus agy plugin validate)
scripts/build-agy.sh --verify                           build and check standard + --no-hooks trees
```

## Layout

| kru path | Antigravity path | why |
|---|---|---|
| `.claude-plugin/plugin.json` | `plugin.json` | Antigravity plugin manifest carrying `name`, `version`, `description` and `author`. |
| `skills/<name>/` | `skills/<name>/` | Scanned one folder deep. Frontmatter keeps `name`, `description` and `disable-model-invocation: true` (honored by Antigravity). Bodies are held under Antigravity's 24,000-byte silent truncation cap. |
| `agents/<seat>.md` | `agents/<seat>.md` | Frontmatter rewritten to `subagent: true`, `mainAgent: false`, `model` tier (`pro`, `flash`, `inherit`), YAML list `tools:` (mapped from source or Antigravity's default builder toolset when omitted), plus `effort` and `experimental`. |
| `hooks/hooks.json` | `hooks.json` (omitted with `--no-hooks`) | Named hook set (`kru`) running every hook through `hooks/agy-adapter.sh`. |
| `hooks/*.sh` (not `*.test.sh`) | `hooks/*.sh` (omitted with `--no-hooks`) | Upstream hook scripts plus the self-contained `hooks/agy-adapter.sh`. |
| `references/`, `ROSTER.md`, `SOURCES.md`, `TRACKER.md`, `PREFERENCES.md`, `scripts/kru-store.sh`, `scripts/kru-merge-lines.sh`, `scripts/asset/`, `LICENSE`, `NOTICE`, `VERSION` | same paths | Support files referenced by skills and hooks. `--check` fails if any referenced source path is missing from the build. |

## Skills and native orchestration

Every `skills/<name>/` is built and checked against Antigravity's 24,000-byte body cap (`BODY_CAP = 24000`). A skill exceeding the cap fails the build unless temporarily listed in `OVER_CAP`, and a listed skill that fits again fails the build so the exception list shrinks to empty. When plugin-directory paths push a body over the cap, the build makes paths into the skill's own folder relative, then names a long install path once as `<kru>`.

Unlike harnesses that stub out `reflect` and `text-fix`, Antigravity runs both natively:

- **`skills/lead/SKILL.md` & `dispatch-brief.md`:** rewrites orchestration onto `invoke_subagent`, `run_workflow` for multi-seat/multi-file fan-outs, `research` (`flash`) for broad read-only sweeps, `update_steps` for live worklists and `edit_file` (`Edits`) for batched edits. Step 0 explicitly reads `.agents/rules/kru.md` (or legacy `.claude/CLAUDE.md`), root `AGENTS.md`/`CLAUDE.md`, nearest nested `AGENTS.md`/`CLAUDE.md`, and `.agents/skills/` (or legacy `.claude/skills/`), and passes relevant repo doc and skill paths in every subagent brief instead of assuming auto-loading.
- **`skills/setup/SKILL.md`, `layout.md`, `sheet.md` & `grants.md`:** keeps the upstream cross-harness `.agents/` layout (`skills/setup/references/layout.md`) and `sheet.md`, replacing Claude-only CLI commands (`claude mcp`, `claude plugin`, `CLAUDE_CODE_ENABLE_TODO_TOOLS`) with Antigravity plugin/workspace config inspection (`mcp_config.json`, `antigravity plugin list`, `.agents/plugins.json`, `KRU_STORE_REPO`).
- **`skills/reflect/SKILL.md`:** keeps the full two-phase look-back and fix workflow, dispatching wave seats via `invoke_subagent` or `run_workflow`.
- **`skills/text-fix/SKILL.md`:** keeps the full four-pass text cleanup workflow (`comment-fix`, `prose-fix`, `doc-fix`, `writing-for-agents`).
- **`SOURCES.md`:** points the orchestration row to Antigravity's built-in `antigravity-guide`, `agy-customizations` and `run-workflow` skills.

### Rewrite rules

| rule | in | out |
|---|---|---|
| plugin root | `${CLAUDE_PLUGIN_ROOT}` | resolved install/`--root` path, else `<plugin-root>` with a one-line header note |
| tool names in prose | `Agent`, `Bash`, `Edit`, `Write`, `Read`, `Grep`, `WebFetch`, `WebSearch`, `NotebookEdit` | `invoke_subagent`, `run_command`, `edit_file`, `write_file`, `read_file`, `rg`, `search_web`, `search_web`, `edit_file` |
| orchestration tools | `SendMessage`, `AskUserQuestion`, `TaskCreate`/`TaskUpdate`/`TaskList`/`TaskGet`/`TodoWrite`, `TaskOutput`/`TaskStop`, `Explore` | `send_message`, `ask_question`, `update_steps`, `manage_task`, `research` |
| payload/dispatch fields | `session_id`, `stop_hook_active`, `tool_name`, `tool_input`, `transcript_path`, `hook_event_name`, `subagent_type` | `conversationId`, `continuationActive`, `toolCall.name`, `toolCall.args`, `transcriptPath`, `hookEventName`, `TypeName` |

Skills whose own subject uses those names (`workers-best-practices`, `agents-sdk`, `cloudflare`, `durable-objects`, `nextjs-on-cloudflare`, `claude-code-delegation`, `eval-review`, `update`, `go/reference/versions.md`) skip the tool/field rewrites.

Targeted passages in `REWORDS` must match verbatim in their source files; if an upstream change moves one, the build fails loudly so it is updated instead of silently shipping Claude wording.

## Seats and Gemini tiers

Antigravity's plugin loader validates `model:` against three tiers (`pro`, `flash`, `inherit`) rather than raw model IDs:

- Claude Opus seats map to `pro`.
- Claude Sonnet and Haiku seats map to `flash`.
- Explicit tier values stay as written; absent or unknown values map to `inherit`.
- `ROSTER.md`'s `## Model tiers` section is regenerated from the seat map.

Seat `tools:` frontmatter is converted from a comma string to a YAML list restricted to active Antigravity CLI/ACP tool names (`KNOWN_SEAT_TOOLS`), matching Antigravity's Claude Code migration map (`Read`/`Glob`/`Grep` → `read_file`, `Edit`/`MultiEdit` → `edit_file`, `Write` → `write_file`, `Bash` → `run_command` + `manage_task`, `WebSearch`/`WebFetch` → `search_web`, `Agent` → `invoke_subagent`). Unrecognized names such as `grep_files` fail subagent executor construction, and retired or SDK-only names are omitted so every listed tool is active. Tools without an Antigravity seat equivalent (`Skill`, `NotebookEdit`, `mcp__*`) are dropped from the allowlist. Seats without a `tools:` line in source receive `DEFAULT_SEAT_TOOLS` (`read_file`, `edit_file`, `write_file`, `run_command`, `manage_task`, `search_web`), because Antigravity limits custom subagents with an omitted `tools:` field to a small read-only default set.

## Hooks

`hooks.json` defines one named set (`kru`). Flat events (`SessionStart`, `PreInvocation`, `Stop`) carry direct command entries with no matcher wrapper; tool events (`PreToolUse`, `PostToolUse`) carry matcher groups (`*`, `invoke_subagent`, `run_command|read_file`, and the write tool group).

Every command runs through `hooks/agy-adapter.sh`, which is self-contained:

- Maps Antigravity camelCase payloads (`conversationId`, `continuationActive`, `toolCall.{name,args}`, `lastUserInput`) into the snake_case shape upstream hook scripts expect, supporting `TypeName`/`Role`/`Prompt` (and fallback key spellings) on `invoke_subagent` and `Path`/`AbsolutePath` on file tools.
- Keeps a bounded shadow transcript under `$(kru_path tmp)/agy-transcripts/<sid>.jsonl` from `PreInvocation` (`record-prompt`, matching both `$kru:<skill>` and `/kru:<skill>`) and `PostToolUse` (`record-read`, covering both native `read_file` and strict single-file shell reads).
- Maps exit 2 stderr blocks and `permissionDecision` (`deny`/`ask`) to Antigravity `{decision, reason}`, `updatedInput` to `{decision: "allow", overwrite: ...}`, and `Stop` `block` to `{decision: "continue"}`.
- Emits empty stdout on every no-opinion path because Antigravity treats `{}` as a deny.
- Omits `hooks/log-return.sh` because Antigravity has no `SubagentStop` event.

When hosting inside an environment that already enforces its own hooks (such as OpenBot workspaces), build with `--no-hooks --root <path>` and mount via `.agents/plugins.json`.
