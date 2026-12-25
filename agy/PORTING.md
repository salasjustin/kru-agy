# The Antigravity build

`scripts/build-agy.sh` generates an Antigravity plugin from this tree. Nothing it writes is committed, so the build stays in sync with upstream `ap-justin/kru`: both come from the same skills, seat definitions and hook scripts. `scripts/verify.sh` builds both standard and `--no-hooks` trees into temporary directories and checks them on every run. *What newer Antigravity releases brought* holds the version this build was checked on and the verdict on each change.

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
| `agents/<seat>.md` | `agents/<seat>.md` | Frontmatter rewritten to `subagent: true`, `mainAgent: false`, `model` tier (`pro`, `flash`, `flash_lite`, `inherit`), YAML list `tools:` (mapped from source or Antigravity's default builder toolset when omitted), plus `experimental`. |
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

Antigravity's plugin loader validates `model:` against four tiers (`pro`, `flash`, `flash_lite`, `inherit`) and skips an agent that names a model id:

- Claude Opus seats map to `pro`.
- Claude Sonnet seats map to `flash`, Claude Haiku seats to `flash_lite`.
- Explicit tier values stay as written; absent or unknown values map to `inherit`.
- `effort:` is dropped: a tier fixes the reasoning effort, and the loader ignores the key.
- `ROSTER.md`'s `## Model tiers` section is regenerated from the seat map.

Seat `tools:` frontmatter is converted from a comma string to a YAML list restricted to active Antigravity CLI/ACP tool names (`KNOWN_SEAT_TOOLS`), matching Antigravity's Claude Code migration map (`Read`/`Glob`/`Grep` → `read_file`, `Edit`/`MultiEdit` → `edit_file`, `Write` → `write_file`, `Bash` → `run_command` + `manage_task`, `WebSearch`/`WebFetch` → `search_web`, `Agent` → `invoke_subagent`). Unrecognized names such as `grep_files` fail subagent executor construction, and retired or SDK-only names are omitted so every listed tool is active. Tools without an Antigravity seat equivalent (`Skill`, `NotebookEdit`, `mcp__*`) are dropped from the allowlist. Seats without a `tools:` line in source receive `DEFAULT_SEAT_TOOLS` (`read_file`, `edit_file`, `write_file`, `run_command`, `manage_task`, `search_web`), because Antigravity limits custom subagents with an omitted `tools:` field to a small read-only default set.

## Hooks

`hooks.json` defines one named set (`kru`). Flat events (`SessionStart`, `PreInvocation`, `Stop`) carry direct command entries with no matcher wrapper; tool events (`PreToolUse`, `PostToolUse`) carry matcher groups (`*`, `invoke_subagent`, `run_command|read_file`, and the write tool group).

Every command runs through `hooks/agy-adapter.sh`, which is self-contained:

- Maps Antigravity camelCase payloads (`conversationId`, `rootConversationId`, `continuationActive`, `toolCall.{name,args}`, `lastUserInput`) into the snake_case shape upstream hook scripts expect, supporting `TypeName`/`Role`/`Prompt` (and fallback key spellings) on `invoke_subagent` and `Path`/`AbsolutePath` on file tools.
- Keeps a bounded shadow transcript under `$(kru_path tmp)/agy-transcripts/<session>.jsonl` from `PreInvocation` (`record-prompt`, matching both `$kru:<skill>` and `/kru:<skill>`) and `PostToolUse` (`record-read`, covering both native `read_file` and strict single-file shell reads).
- Maps exit 2 stderr blocks and `permissionDecision` (`deny`/`ask`) to Antigravity `{decision, reason}`, `updatedInput` to `{decision: "allow", overwrite: ...}`, and `Stop` `block` to `{decision: "continue"}`.
- Turns `SessionStart` `additionalContext` into one injected system message (`injectSteps`), and a script's `systemMessage` into that message's `metadata.user_markdown`, which only the person sees.
- Prints nothing on a no-opinion path: a key Antigravity does not know makes it discard the whole output.

### Seats and their lead

Antigravity runs a plugin's hooks in a seat's conversation as well as the lead's. A payload whose `conversationId` differs from its `rootConversationId` comes from a seat, and the adapter:

- keys the shadow transcript, the dispatch ledger and the gate's mark on the root, so a seat dispatched from a locked brainstorm cannot write either;
- adds `agent_id` to a seat's payload, which is what `require-lead.sh` reads to let a seat through;
- skips the hooks that speak to the lead or record what the lead did (`setup-nudge`, `lead-first`, `store-sync`, `nudge-audit`, `record-prompt`, `record-read`, `record-seat`).

`Stop` stands in for the missing `SubagentStop`. A seat's `Stop` does not name the seat, so `record-seat` reads the new conversation's id from the `invoke_subagent` result and writes the seat name to `$(kru_path tmp)/agy-seats/<session>.<conversation>`. When that conversation stops with nothing left running, the adapter hands `log-return.sh` a transcript in Claude Code's format, built from the seat's brief, its replies and its `send_message` texts. A seat allowed to stop gets a `.done` mark, cleared when it runs again, and `nudge-audit` holds its reminder until every seat has one or the session is fully idle.

### Prompts

`PreInvocation` fires before every model call and repeats the last prompt, and a seat's message that wakes the lead starts the count at 0 again. `record-prompt` therefore records a prompt once per `USER_INPUT` step in Antigravity's own transcript, so an old `/kru:<skill>` mention or go-ahead cannot count twice.

When hosting inside an environment that already enforces its own hooks (such as OpenBot workspaces), build with `--no-hooks --root <path>` and mount via `.agents/plugins.json`.

## What newer Antigravity releases brought

Checked against **1.6.4**. Start the next look there, from Antigravity's changelog. What is under *Adopted* and *Current* was confirmed on that version, in sessions against a local stand-in for the model, except a line that cites the changelog; *Considered* was read, not run.

Adopted:

- `rootConversationId` in hook payloads (1.5.22): a seat is told from its lead. Before, the lead gate refused every seat's first call.
- `injectSteps` on `SessionStart`: the start-up reminders and a failed store sync reach the model. Before, they were dropped.
- `Stop` in a seat's conversation, with `fullyIdle`: `log-return` runs, the auditor's stop deletes the ledger, and the audit reminder waits for seats still out.
- One prompt record per user turn: see *Prompts*.
- `flash_lite` tier: the Haiku seat (`dispatch-auditor`).

Considered, left for a need:

- `mcpServers` and `inheritMcp` on an agent: no seat needs a server its session lacks.
- `agents:` on an agent, a list of the seats it may dispatch: a seat dispatches only when its brief says so.
- `with_budget` in `run_workflow` (1.6.1): a cap for a caller to choose. No skill sets one.
- `swarm` and `/swarm`: `run_workflow` covers the same fan-out.
- `overwriteResult` on `PostToolUse` (1.5.21): no hook changes a result.

Declined:

- Model ids on an agent: the loader skips the agent.
- `effort` on an agent: no effect, so the build drops it.
- `skills:` preload on an agent: the seat's prompt did not change.
- `commandExecutionPolicy` (read, not run): loosening permissions is the user's choice.
- The Agent Plugins manifest format and `plugin import`: this build writes the native format, and `UserPromptSubmit` is the one event the other adds.

Current, no change needed:

- Tool names, hook matchers, `deny` and `overwrite` behave as built.
- Listing: all 41 seats and the 94 skills that are not manual-only fit the 20,000-token budget.
- The 24,000-byte skill cap is still documented, and `plugin validate` warns past it.
- `PLUGIN_ROOT` is not filled in inside a hook `command`, so commands stay relative to the plugin.
- A hook that fails or answers with an unknown decision allows the call (changelog, 1.5.25), so a refusal is always an explicit `deny`.
- A seat's final text reaches its lead by itself; seats have no `ask_question` or `update_steps` (1.6.0).
- `plugin` hook review (1.6.2 and 1.6.4) is a step on the interactive plugin screen, not tried here; hooks of a plugin installed into the config folder ran without it in a headless session.
