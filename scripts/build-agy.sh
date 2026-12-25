#!/bin/bash
# builds the Antigravity plugin from this tree, generated each time and never committed.
#   build-agy.sh <out-dir>                 the plugin tree: plugin.json, hooks.json, skills, seats, hooks
#   build-agy.sh --no-hooks <out-dir>      same tree without hooks.json or hooks/ (for hooks-free staging)
#   build-agy.sh --root <path> <out-dir>   resolve <plugin-root> directly to <path> instead of leaving it symbolic
#   build-agy.sh --install <home>          write into <home>/.gemini/config/plugins/kru; skips when already
#                                          at this version (--force rebuilds anyway; accepts --no-hooks)
#   build-agy.sh --check <dir>             scan a built tree: manifest, skill names/caps, seat frontmatter,
#                                          hooks (unless built with --no-hooks), leftover Claude names,
#                                          plugin-root paths, and `agy plugin validate` when on PATH
#   build-agy.sh --verify                  build standard and --no-hooks trees into temp dirs, check both, remove
#   build-agy.sh --help                    this text, on stdout
# exit: 0 done · 1 failed · 64 bad flags or arguments.
# needs bash and python3 3.11+. the same input builds the same bytes. every mapping is documented in agy/PORTING.md.
set -u
repo=$(cd "$(dirname "$0")/.." && pwd)
python3 -c 'import sys; sys.exit(sys.version_info < (3, 11))' 2>/dev/null || {
  echo "build-agy: needs python3 3.11 or newer; found: $(python3 --version 2>&1 || echo none)" >&2
  exit 1
}
KRU_REPO=$repo exec python3 - "$@" <<'PY'
import json, os, re, shutil, subprocess, sys, tempfile
from pathlib import Path

REPO = Path(os.environ["KRU_REPO"])
MARKER = ".kru-agy-build"           # a tree this script made; the only kind it replaces
SHORT_ROOT = "<kru>"                # stands for a known install path in a body that path would push past BODY_CAP
ROOT_TOKEN = "<plugin-root>"        # stands for the plugin directory until an install/root knows it
PLUGIN_DIR = ".gemini/config/plugins/kru"
BODY_CAP = 24000                    # Antigravity drops a skill body past 24,000 bytes silently
OVER_CAP = set()                    # skills allowed over cap temporarily; must stay empty when all fit

# ---------------------------------------------------------------------------------------------
# rewrite rules: Claude Code names -> Antigravity names. --check reads the same tables.
# ---------------------------------------------------------------------------------------------

# seat tool allowlist: only active Antigravity CLI/ACP tool names accepted by the subagent registry
# and exposed to models (matching Antigravity's Claude Code migration map). an unknown name fails
# subagent startup, and omitting `tools:` limits a subagent to a small read-only default set, so
# seats without a source `tools:` line receive DEFAULT_SEAT_TOOLS.
SEAT_TOOL_MAP = {
    "Agent": ("invoke_subagent",),
    "Bash": ("run_command", "manage_task"),
    "Edit": ("edit_file",),
    "MultiEdit": ("edit_file",),
    "Write": ("write_file",),
    "Read": ("read_file",),
    "Glob": ("read_file",),
    "Grep": ("read_file",),
    "WebFetch": ("search_web",),
    "WebSearch": ("search_web",),
}
DEFAULT_SEAT_TOOLS = ("read_file", "edit_file", "write_file", "run_command", "manage_task", "search_web")
KNOWN_SEAT_TOOLS = {t for ts in SEAT_TOOL_MAP.values() for t in ts} | set(DEFAULT_SEAT_TOOLS)
INVALID_AGY_TOOLS = ("grep_files", "read_url_content", "notebook_edit")

# prose tool rewrites: every backticked Claude tool name in markdown becomes its Antigravity tool.
PROSE_TOOL_NAMES = {
    "Agent": "`invoke_subagent`",
    "Bash": "`run_command`",
    "Edit": "`edit_file`",
    "Write": "`write_file`",
    "Read": "`read_file`",
    "Grep": "`rg`",
    "WebFetch": "`search_web`",
    "WebSearch": "`search_web`",
    "NotebookEdit": "`edit_file`",
    "SendMessage": "`send_message`",
    "AskUserQuestion": "`ask_question`",
    "TaskCreate": "`update_steps`",
    "TaskUpdate": "`update_steps`",
    "TaskList": "`update_steps`",
    "TaskGet": "`update_steps`",
    "TodoWrite": "`update_steps`",
    "TaskOutput": "`manage_task`",
    "TaskStop": "`manage_task`",
    "Explore": "`research`",
}
CLAUDE_ONLY_TOOLS = set(PROSE_TOOL_NAMES)

# payload and dispatch keys named in prose: Antigravity uses camelCase protojson and TypeName
FIELD_NAMES = [
    ("session_id", "conversationId"),
    ("stop_hook_active", "continuationActive"),
    ("tool_name", "toolCall.name"),
    ("tool_input", "toolCall.args"),
    ("transcript_path", "transcriptPath"),
    ("hook_event_name", "hookEventName"),
    ("subagent_type", "TypeName"),
]

# skills whose own subject uses these names as vocabulary (Cloudflare classes, Claude Code surfaces, Go rand)
OWN_VOCABULARY = (
    "skills/workers-best-practices/",
    "skills/agents-sdk/",
    "skills/cloudflare/",
    "skills/durable-objects/",
    "skills/nextjs-on-cloudflare/",
    "skills/claude-code-delegation/",
    "skills/eval-review/",
    "skills/update/",
    "skills/go/reference/versions.md",
)

ROOT_NOTE = ("`<plugin-root>` below is the kru plugin directory: the one that holds `skills/`, "
             "`references/` and `agents/`.\n\n")

# targeted Antigravity-native rewords. every pair must match in its source file or the build stops,
# so an upstream edit that moves a passage is caught during sync instead of shipping Claude wording.
REWORDS = {
    "agents/dispatch-auditor.md": [
        ("The SubagentStop hook (`hooks/log-return.sh`) removes the ledger when you stop, and its absence is how the Stop hook reads *audited*.",
         "The `Stop` hook (`hooks/log-return.sh`, which runs for a seat here) removes the ledger when you stop, and its absence is how the lead's own `Stop` hook reads *audited*."),
    ],
    "ROSTER.md": [
        ("The SubagentStop hook (`hooks/log-return.sh`) deletes the ledger when the seat stops, as its completion mark (absence == audited).",
         "The `Stop` hook (`hooks/log-return.sh`, which runs for a seat here) deletes the ledger when the seat stops, as its completion mark (absence == audited)."),
        ("Built-ins: `Explore` (codebase mapping), `Plan` (architecture).",
         "Built-ins: `research` (read-only codebase mapping, `flash` for broad sweeps), `self` (full-capability subagent)."),
    ],
    "skills/lead/SKILL.md": [
        ("The lead never runs the bundled Claude Code `design` skill (designer loads), mockups, or a design step.",
         "The lead never runs mockups or a design step (designer loads)."),
        ("It binds you too, and your stack is Claude Code itself. Subagent dispatch and context isolation,\nworktrees, model selection, skill invocation, parallel tool calls",
         "It binds you too, and your stack is Antigravity itself. Subagent dispatch (`invoke_subagent`),\nmulti-agent fan-outs (`run_workflow`), read-only sweeps (`research` on `flash`), live worklists\n(`update_steps`), batched edits (`edit_file` `Edits`), model tiers (`pro`/`flash`/`flash_lite`/`inherit`), and\nskill invocation"),
        ("Keep a running worklist in the task tools (`TaskCreate` ·\n`TaskUpdate`, or `TodoWrite` where those are off).",
         "Keep a running worklist with `update_steps`. Use `run_workflow` for multi-seat or multi-file\nfan-outs, and `invoke_subagent` with `TypeName: \"research\"` and `Model: \"flash\"` for broad\nread-only sweeps."),
        ("A repo that has run **`skills/setup/SKILL.md`** carries its **answers** in `.agents/rules/kru.md` (imported by `.claude/CLAUDE.md` and pointed to from `AGENTS.md`; older repos carry them directly in `.claude/CLAUDE.md`) — already in your context before you loaded this skill, written in the repo's own voice and stamped with the plugin version they came from.",
         "Antigravity auto-loads `AGENTS.md`, `.agents/rules/*.md`, and `.agents/skills/` inside a repo, but does not auto-load `.claude/CLAUDE.md` or `.claude/skills/`, and sessions rooted outside a repo do not auto-load its docs. Before planning, editing, or dispatching, read the target repo's `.agents/rules/kru.md` (or legacy `.claude/CLAUDE.md`), root `AGENTS.md` and `CLAUDE.md` (if present), the nearest nested `AGENTS.md`/`CLAUDE.md` in any touched app or package, and check `.agents/skills/` (or legacy `.claude/skills/`) for project skills; pass relevant repo doc and skill paths in every subagent brief (`invoke_subagent` / `run_workflow`)."),
    ],
    "skills/lead/references/dispatch-brief.md": [
        ("A rule restated from a file the seat already loads — its prompt's shared blocks, a CLAUDE.md, a skill it carries — is that paraphrase: cut it and leave the pointer.",
         "A rule restated from a file the seat loads or a doc path the brief points at — its prompt's shared blocks, a repo doc or skill path, a skill it carries — is that paraphrase: cut it and leave the pointer."),
        ("every rule an always-loaded CLAUDE.md carries — the working repo's, or the user's own `~/.claude/CLAUDE.md`: its machine budget, its comment standard, its dependency policy, whatever it states). Point at it or say nothing — and a CLAUDE.md section, repo or user, loads into every seat on its own, so there saying nothing is the whole move.",
         "every rule a repo instruction file carries — `.agents/rules/kru.md` (or legacy `.claude/CLAUDE.md`), root/nested `AGENTS.md`/`CLAUDE.md`, or user-level rules: its machine budget, its comment standard, its dependency policy, whatever it states). Point at the file path — subagents do not auto-load `.agents/rules/kru.md`, `.claude/CLAUDE.md`, root/nested `AGENTS.md`/`CLAUDE.md`, or repo `.agents/skills/` / `.claude/skills/`, so pass relevant repo doc and skill paths in every brief instead of leaving them implicit or paraphrasing their text."),
    ],
    "skills/setup/SKILL.md": [
        ("A seat's source chain names an MCP server or a plugin, and both are enabled **per project** — so a repo\nthat never enabled one leaves that seat holding the tool names and none of the tools. Run\n`claude mcp list` and `claude plugin list`, diff against what the step-1 seats reach for\n(**`${CLAUDE_PLUGIN_ROOT}/SOURCES.md`**), and wire the gap.\n\n**Scope is the server's blast radius, not habit.** A server encoding a fact about *this* project —\nSentry, Stripe, an auth provider, a queue — is project-scoped: `claude mcp add --scope local`, and\n`claude plugin enable --scope project` (`--scope local` in a shared repo, so it stays out of the\ncommit). The cache is one shared copy, so a per-project entry costs a line of JSON rather than disk.\nUser scope is for a server genuinely reached from every engagement, and that set stays small — today\n`kru`, `context7`, `typescript-lsp`, `chrome-devtools`. **Count the footprint before promoting one**:\na config byte-identical across twenty repos is the duplication the project rule prevents, not an\ninstance of it, and a server sitting in one repo's list out of twenty is a project fact wearing a\nuser-scope coat.\n\n**The lead's board is user-scoped too.** The task tools it tracks work in ship off on newer models,\nand their one switch is `CLAUDE_CODE_ENABLE_TODO_TOOLS=1` in `~/.claude/settings.json` → `env`. Check\n`env`; unset, hand the user the line `${CLAUDE_PLUGIN_ROOT}/hooks/check-task-tools.sh` prints — it\nlands on their next restart.",
         "A seat's source chain names an MCP server or a plugin, so a workspace or runtime that never wired\none leaves that seat holding the tool names and none of the tools. Inspect configured MCP servers\n(`mcp_config.json`) and installed plugins (`antigravity plugin list` or workspace `.agents/plugins.json`),\ndiff against what the step-1 seats reach for (**`${CLAUDE_PLUGIN_ROOT}/SOURCES.md`**), and wire the gap\nout of VCS in the workspace or runtime config — never commit plugins or local settings into the repo\n(`${CLAUDE_PLUGIN_ROOT}/skills/setup/references/layout.md`).\n\n**Scope is the server's blast radius, not habit.** Keep project-specific servers (Sentry, Stripe, an\nauth provider, a queue) scoped to the workspace or runtime handling that project rather than global\n`~/.gemini/`. Keep shared user-level servers small — today `context7`, `typescript-lsp`,\n`chrome-devtools`."),
    ],
    "skills/setup/references/grants.md": [
        ("either the plugin's *Store repo* option\n(`claude plugin configure kru`) or `~/.claude/settings.json` → `env` carries it, so both ends sync\none store. Check both. Unset in both and the user runs cloud sessions: offer it. On a yes, add\n`\"KRU_STORE_REPO\": \"<owner>/<store-repo>\"` to that `env`",
         "the `KRU_STORE_REPO` environment variable in your shell or runtime config carries it, so both ends sync\none store. If `KRU_STORE_REPO` is unset and the user runs cloud sessions: offer it. On a yes, export\n`KRU_STORE_REPO=\"<owner>/<store-repo>\"` in your shell or runtime config"),
        ("a `CLAUDE.md` line would be the cache bar",
         "a sheet line would be the cache bar"),
    ],
    "skills/reflect/SKILL.md": [
        ("4. **Dispatch in waves, parallel inside a wave.** Every seat in a wave goes out in a single message; the next wave waits.",
         "4. **Dispatch in waves, parallel inside a wave.** Dispatch every seat in a wave in one turn via `invoke_subagent`, or fan out across lanes with `run_workflow`; the next wave waits."),
        ("This binds however reflect is invoked: a `claude -p` caller has only the last message, as `.result`.",
         "A headless `antigravity acp` caller has only the last message."),
    ],
    "SOURCES.md": [
        ("| **Orchestration / harness mechanics** (the `lead` skill's own stack: subagent dispatch + context isolation, worktrees, the task tools (`TaskCreate` · `TodoWrite`), `SendMessage`/resume semantics, model tiers, plugin-root resolution, skill invocation, parallel tool calls, hooks/permissions) → **`lead`** | **`claude-code-guide`** (built-in agent) → the **Claude Code + Agent SDK docs** (`code.claude.com/docs`; hooks at `code.claude.com/docs/en/hooks`) → the **`claude-api` skill** for model ids/pricing/tool-use/caching → **`writing-for-agents`** for any document handed to an agent | The one seat whose stack isn't a framework: everything the lead *does* is harness behavior, so *official sources first* binds it like any builder. Reach for this before asserting a harness fact (what a subagent can spawn, what `SendMessage` reuses, what a worktree isolates, what `${CLAUDE_PLUGIN_ROOT}` resolves to on web) and before a **model-tier choice** in a dispatch — \"cheap for mechanical checks, capable for judgment\" is a routing decision with prices behind it, and `claude-api` holds the current ids and rates. `claude-code-guide` is a built-in, same category as `Explore`/`Plan`: **check for a running or recent one and continue it via `SendMessage`** rather than spawning a second.",
         "| **Orchestration / harness mechanics** (the `lead` skill's own stack: `invoke_subagent`, `run_workflow`, `research` sweeps, `update_steps`, `send_message`, model tiers `pro`/`flash`/`flash_lite`/`inherit`, plugin-root resolution, skill invocation, hooks/permissions) → **`lead`** | **`antigravity-guide`** (built-in skill) → **`agy-customizations`** (plugins, skills, hooks, agents) → **`run-workflow`** (multi-agent Python workflows) → **`writing-for-agents`** for any document handed to an agent | The one seat whose stack isn't a framework: everything the lead *does* is harness behavior, so *official sources first* binds it like any builder. Reach for this before asserting a harness fact (what `invoke_subagent` can spawn, what `send_message` reuses, what `Workspace` isolates, how plugins and hooks load) and before picking a **model tier** (`pro`, `flash`, `inherit`) in a dispatch."),
    ],
}

TIERS = ("pro", "flash", "flash_lite", "inherit")
EVENTS = ("SessionStart", "PreToolUse", "PostToolUse", "PreInvocation", "PostInvocation", "Stop")
FLAT_EVENTS = ("SessionStart", "PreInvocation", "PostInvocation", "Stop")
WRITE_GROUP = "write_to_file|write_file|replace_file_content|edit_file|notebook_edit|run_command"

# hooks wired into Antigravity's hooks.json. it has no SubagentStop: Stop fires for a seat too, and the
# adapter runs log-return there and the session hooks for the lead only
HOOKS = [
    ("SessionStart", None, "setup-nudge", [], 10),
    ("SessionStart", None, "lead-first", [], 10),
    ("SessionStart", None, "store-sync", ["start"], 60),
    ("PreInvocation", None, "record-prompt", [], 10),
    ("PreToolUse", "*", "require-lead", [], 10),
    ("PreToolUse", "invoke_subagent", "check-handoff", [], 10),
    ("PreToolUse", WRITE_GROUP, "brainstorm-guard", [], 10),
    ("PostToolUse", "invoke_subagent", "record-seat", [], 10),
    ("PostToolUse", "invoke_subagent", "log-dispatch", [], 10),
    ("PostToolUse", "run_command|read_file", "record-read", [], 10),
    ("Stop", None, "log-return", [], 10),
    ("Stop", None, "nudge-audit", [], 10),
    ("Stop", None, "store-sync", ["stop"], 30),
]
ADAPTER_HOOKS = ("record-prompt", "record-read", "record-seat")

ROOT_DOCS = ["ROSTER.md", "SOURCES.md", "TRACKER.md", "PREFERENCES.md"]
COPY_DIRS = ["references", "scripts/asset"]
RUNTIME_SCRIPTS = ["scripts/kru-store.sh", "scripts/kru-merge-lines.sh"]
LEGAL = ["LICENSE", "NOTICE", "VERSION"]

ROSTER_MODEL_START = "## Model tiers\n"
ROSTER_MODEL_END = "Fable N is the premium tier"
ROSTER_MODEL_END_RE = r"Fable [0-9]+(?:\.[0-9]+)* is the premium tier"

NO_HOOKS = False
FORCE = False
EXPLICIT_ROOT = None
WARNINGS = []
REWORDS_USED = set()

# ---------------------------------------------------------------------------------------------

def die(msg):
    print(f"build-agy: {msg}", file=sys.stderr)
    sys.exit(1)

def split_fm(text, where):
    if not text.startswith("---\n"):
        die(f"{where}: no frontmatter")
    end = text.find("\n---\n", 4)
    if end < 0:
        die(f"{where}: frontmatter not closed")
    return text[4:end], text[end + 5:]

def parse_fm(fm):
    """top-level keys of a frontmatter block, as strings; block scalars and wrapped values joined."""
    out, key, val = {}, None, []
    def flush():
        if key is not None:
            first, rest = val[0], [v.strip() for v in val[1:] if v.strip()]
            if first in (">", "|", ">-", "|-", ">+", "|+"):
                out[key] = " ".join(rest)
            else:
                s = " ".join([first] + rest).strip()
                if len(s) >= 2 and s[0] == s[-1] and s[0] in "'\"":
                    if s[0] == '"':
                        try:
                            s = json.loads(s)
                        except ValueError:
                            s = s[1:-1]
                    else:
                        s = s[1:-1].replace("''", "'")
                out[key] = s
    for line in fm.split("\n"):
        m = re.match(r"^([A-Za-z0-9_-]+):\s*(.*)$", line)
        if m:
            flush(); key, val = m.group(1), [m.group(2).strip()]
        elif key is not None:
            val.append(line)
    flush()
    return out

def keep_keys(fm, keys):
    out, keep = [], False
    for line in fm.split("\n"):
        m = re.match(r"^([A-Za-z0-9_-]+):", line)
        if m:
            keep = m.group(1) in keys
        if keep:
            out.append(line)
    return "\n".join(out)

def fm_list(fm_text, key):
    found, block, items = False, False, []
    for line in fm_text.split("\n"):
        m = re.match(r"^([A-Za-z0-9_-]+):\s*(.*)$", line)
        if m:
            found = m.group(1) == key
            if found:
                block, items = not m.group(2), ([m.group(2)] if m.group(2) else [])
            continue
        li = re.match(r"^\s+-\s+(.*)$", line)
        if found and li:
            items.append(li.group(1).strip())
    return (block, items) if (block or items) else None

def one_line(s):
    return " ".join(s.split())

def rewrite_root(text, root):
    return text.replace("${CLAUDE_PLUGIN_ROOT}", root).replace("$CLAUDE_PLUGIN_ROOT", root)

def agy_model(model):
    """a seat's Claude model id as Antigravity's Gemini tier: opus -> pro, sonnet -> flash, haiku -> flash_lite."""
    m = re.fullmatch(r"(?:claude-)?(opus|sonnet|haiku)(?:-[0-9][0-9.-]*)?", (model or "").strip())
    if m:
        return {"opus": "pro", "sonnet": "flash", "haiku": "flash_lite"}[m.group(1)]
    return model.strip() if (model or "").strip() in TIERS else "inherit"

def roster_model_section():
    tiers = {t: [] for t in TIERS}
    for f in sorted((REPO / "agents").glob("*.md")):
        fm = parse_fm(split_fm(f.read_text(encoding="utf-8"), f.name)[0])
        tiers[agy_model(fm.get("model"))].append(f.stem)
    rows = ["| `model:` | seats |", "|---|---|"]
    rows += [f"| `{t}` | {', '.join('`' + s + '`' for s in names)} |" for t, names in tiers.items() if names]
    return (ROSTER_MODEL_START + "\n"
            "Antigravity takes four model tiers, `pro`, `flash`, `flash_lite` and `inherit`, and skips a seat that "
            "names a model id. In this build a seat that Claude Code pins to an Opus model runs on `pro`, one pinned "
            "to a Sonnet model runs on `flash`, one pinned to a Haiku model runs on `flash_lite`, and one with no pin "
            "inherits. A tier fixes the reasoning effort, so a seat's `effort:` is dropped. "
            "The lead runs on the session's model.\n\n"
            + "\n".join(rows) + "\n")

def roster_models(text):
    starts = [m.start() for m in re.finditer(r"(?m)^" + re.escape(ROSTER_MODEL_START), text)]
    ends = [m.start() for m in re.finditer(r"(?m)^" + ROSTER_MODEL_END_RE, text)]
    if len(starts) != 1 or len(ends) != 1 or ends[0] < starts[0]:
        die(f"ROSTER.md: the model section needs one {ROSTER_MODEL_START.strip()!r} heading followed by one "
            f"paragraph starting {ROSTER_MODEL_END!r} (found {len(starts)} and {len(ends)}); "
            "update ROSTER_MODEL_START / ROSTER_MODEL_END_RE in scripts/build-agy.sh to match ROSTER.md")
    blank = re.compile(r"\n[ \t]*\n").search(text, ends[0])
    start, end = starts[0], (blank.start() + 1 if blank else len(text))
    between = text[start + len(ROSTER_MODEL_START):ends[0]]
    if re.search(r"(?m)^#{1,6} ", between):
        die(f"ROSTER.md: a heading sits between {ROSTER_MODEL_START.strip()!r} and the paragraph starting "
            f"{ROSTER_MODEL_END!r}; update ROSTER_MODEL_START / ROSTER_MODEL_END_RE in scripts/build-agy.sh")
    return text[:start] + roster_model_section() + text[end:]

DOC_TRANSFORMS = {"ROSTER.md": roster_models}

def rewrite(text, root, rel):
    for old, new in REWORDS.get(rel, []):
        if old in text:
            text = text.replace(old, new)
            REWORDS_USED.add((rel, old))
    text = rewrite_root(text, root)
    if rel.startswith(OWN_VOCABULARY):
        return text
    text = re.sub(r"`(" + "|".join(PROSE_TOOL_NAMES) + r")`", lambda m: PROSE_TOOL_NAMES[m.group(1)], text)
    for old, new in FIELD_NAMES:
        text = re.sub(r"\b" + old + r"\b", new, text)
    return text

def is_text(path):
    try:
        path.read_text(encoding="utf-8"); return True
    except (UnicodeDecodeError, OSError):
        return False

def write(path, text):
    path.parent.mkdir(parents=True, exist_ok=True)
    path.write_text(text, encoding="utf-8")

def tracked(f):
    return not {"node_modules", ".DS_Store"} & set(f.parts)

def prepend_note(text, note):
    if text.startswith("---\n"):
        end = text.find("\n---\n", 4)
        if end >= 0:
            cut = end + 5
            return text[:cut] + "\n" + note.rstrip("\n") + "\n" + text[cut:]
    return note + text

def copy_file(src, dst, root, rel, md_rules=True):
    dst.parent.mkdir(parents=True, exist_ok=True)
    if is_text(src):
        text = src.read_text(encoding="utf-8")
        if rel in DOC_TRANSFORMS:
            text = DOC_TRANSFORMS[rel](text)
        text = rewrite(text, root, rel) if md_rules and src.suffix == ".md" else rewrite_root(text, root)
        if root == ROOT_TOKEN and src.suffix == ".md" and ROOT_TOKEN in text and "install dir" not in text:
            text = prepend_note(text, ROOT_NOTE)
        write(dst, text)
        shutil.copymode(src, dst)
    else:
        shutil.copy2(src, dst)

# ---- skills -----------------------------------------------------------------------------------

def skill_head(fm, manual):
    head = f"---\nname: {fm['name']}\ndescription: {json.dumps(one_line(fm['description']), ensure_ascii=False)}\n"
    return head + ("disable-model-invocation: true\n" if manual else "") + "---\n"

def cap_problem(name, size):
    if size > BODY_CAP and name not in OVER_CAP:
        return "over", (f"skills/{name}/SKILL.md: body is {size} bytes, over the {BODY_CAP} Antigravity keeps; "
                        "it drops the rest at load with no message. split the skill")
    if size <= BODY_CAP and name in OVER_CAP:
        return "stale", f"skills/{name}/SKILL.md: body is {size} bytes and fits; remove {name!r} from OVER_CAP"
    if size > BODY_CAP:
        return "known", (f"skills/{name}/SKILL.md: body is {size} bytes, {size - BODY_CAP} over the "
                         f"{BODY_CAP} Antigravity keeps; the rest is cut at load (listed in OVER_CAP)")
    return None

def check_cap(name, size):
    kind, line = cap_problem(name, size) or (None, None)
    if kind in ("over", "stale"):
        die(line)
    if kind == "known":
        WARNINGS.append(line)

def build_skills(out, root):
    src_root = REPO / "skills"
    for sdir in sorted(p for p in src_root.iterdir() if p.is_dir()):
        skill = sdir / "SKILL.md"
        if not skill.is_file():
            die(f"{sdir.relative_to(REPO)}: no SKILL.md")
        for f in sorted(sdir.rglob("*")):
            if not f.is_file() or not tracked(f) or f == skill:
                continue
            rel = f.relative_to(REPO).as_posix()
            copy_file(f, out / rel, root, rel)
        rel = skill.relative_to(REPO).as_posix()
        fm_text, body = split_fm(skill.read_text(encoding="utf-8"), rel)
        fm = parse_fm(fm_text)
        manual = fm.get("disable-model-invocation", "").lower() == "true"
        body = rewrite(body, root, rel)
        def with_note(body):
            text = skill_head(fm, manual) + body
            if root == ROOT_TOKEN and ROOT_TOKEN in text and "install dir" not in text:
                text = prepend_note(text, ROOT_NOTE)
            return text
        text = with_note(body)
        # over the cap, a path into the skill's own folder goes relative: shorter, and often no root note
        if len(split_fm(text, rel)[1].encode()) > BODY_CAP:
            body = body.replace(f"{root}/skills/{sdir.name}/", "")
            text = with_note(body)
        # a long install path repeated through a body can push it past the cap: name the path once instead
        if root != ROOT_TOKEN and root in body and len(split_fm(text, rel)[1].encode()) > BODY_CAP:
            text = prepend_note(skill_head(fm, manual) + body.replace(root, SHORT_ROOT),
                                f"`{SHORT_ROOT}` below is `{root}`, the kru plugin directory.\n\n")
        check_cap(sdir.name, len(split_fm(text, rel)[1].encode()))
        write(out / rel, text)

# ---- seats ------------------------------------------------------------------------------------

def seat_tools(src):
    names = []
    for t in [t.strip() for t in src.split(",") if t.strip()]:
        for new in SEAT_TOOL_MAP.get(t, ()):
            if new not in names:
                names.append(new)
    return names

def seat_head(name, desc, fm, fm_text):
    lines = ["---", f"name: {name}", f"description: {json.dumps(desc, ensure_ascii=False)}"]
    if "tools" in fm:
        tools = seat_tools(fm["tools"])
        if not tools:
            die(f"agents/{name}.md: none of its tools {fm['tools']!r} has an Antigravity name")
    else:
        tools = list(DEFAULT_SEAT_TOOLS)
    lines += ["tools:"] + [f"  - {t}" for t in tools]
    lines += ["subagent: true", "mainAgent: false", f"model: {agy_model(fm.get('model'))}"]
    kept = keep_keys(fm_text, ("experimental",))
    if kept:
        lines.append(kept)
    return "\n".join(lines) + "\n---\n"

def build_seats(out, root):
    count = 0
    for f in sorted((REPO / "agents").glob("*.md")):
        rel = f.relative_to(REPO).as_posix()
        fm_text, body = split_fm(f.read_text(encoding="utf-8"), rel)
        fm = parse_fm(fm_text)
        name = fm["name"]
        if name != f.stem:
            die(f"{rel}: name {name!r} differs from the file name")
        body = rewrite(body, root, rel).strip("\n")
        if root == ROOT_TOKEN and ROOT_TOKEN in body:
            body = ROOT_NOTE.rstrip("\n") + "\n\n" + body
        write(out / "agents" / f.name, seat_head(name, one_line(fm["description"]), fm, fm_text) + body + "\n")
        count += 1
    return count

# ---- hooks ------------------------------------------------------------------------------------

def hooks_json():
    sets = {}
    for event, matcher, hook, args, timeout in HOOKS:
        cmd = " ".join(['bash "./hooks/agy-adapter.sh"', event, hook] + args + ['"."'])
        entry = {"type": "command", "command": cmd, "timeout": timeout}
        if event in FLAT_EVENTS:
            sets.setdefault(event, []).append(entry)
        else:
            sets.setdefault(event, []).append({"matcher": matcher or "*", "hooks": [entry]})
    return {"kru": sets}

def build_hooks(out):
    (out / "hooks").mkdir(exist_ok=True)
    for f in sorted((REPO / "hooks").glob("*.sh")):
        if f.name.endswith(".test.sh"):
            continue
        shutil.copyfile(f, out / "hooks" / f.name)
        shutil.copymode(f, out / "hooks" / f.name)
    write(out / "hooks.json", json.dumps(hooks_json(), indent=2) + "\n")

# ---- plugin tree ------------------------------------------------------------------------------

def marker_fields(marker):
    out = {}
    for line in Path(marker).read_text(encoding="utf-8").split("\n"):
        if "=" in line:
            k, v = line.split("=", 1)
            out[k] = v
    return out

def up_to_date(tree, expected_root=None):
    if FORCE:
        return False
    marker = Path(tree) / MARKER
    if not marker.is_file():
        return False
    fields = marker_fields(marker)
    want_hooks = "false" if NO_HOOKS else "true"
    if expected_root is not None and fields.get("root") != str(expected_root):
        return False
    return (fields.get("version") == (REPO / "VERSION").read_text(encoding="utf-8").strip()
            and fields.get("hooks", "true") == want_hooks)

def claim(out):
    if not out.exists():
        return
    if not out.is_dir():
        die(f"{out} is not a directory")
    if any(out.iterdir()) and not (out / MARKER).is_file():
        die(f"{out} exists and is not a tree this script built; pick an empty directory")

def build_tree(out, root):
    REWORDS_USED.clear()
    WARNINGS.clear()
    version = (REPO / "VERSION").read_text(encoding="utf-8").strip()
    claude = json.loads((REPO / ".claude-plugin/plugin.json").read_text(encoding="utf-8"))
    manifest = {"name": "kru", "version": version, "description": claude["description"], "author": claude["author"]}
    write(out / "plugin.json", json.dumps(manifest, indent=2) + "\n")
    build_skills(out, root)
    seats = build_seats(out, root)
    if not NO_HOOKS:
        build_hooks(out)
    for name in ROOT_DOCS:
        copy_file(REPO / name, out / name, root, name)
    for d in COPY_DIRS:
        for f in sorted((REPO / d).rglob("*")):
            if f.is_file() and tracked(f):
                rel = f.relative_to(REPO).as_posix()
                copy_file(f, out / rel, root, rel)
    for s in RUNTIME_SCRIPTS:
        copy_file(REPO / s, out / s, root, s)
    for name in LEGAL:
        shutil.copyfile(REPO / name, out / name)
    unused = [f"{rel}: {old[:60]!r}" for rel, pairs in REWORDS.items() for old, _ in pairs
              if (rel, old) not in REWORDS_USED]
    if unused:
        die("REWORDS has a passage the source no longer has; update it in scripts/build-agy.sh:\n  "
            + "\n  ".join(unused))
    hooks_flag = "false" if NO_HOOKS else "true"
    write(out / MARKER, f"root={root}\nhooks={hooks_flag}\nversion={version}\n")
    return seats

def build(out, root):
    out = Path(out).resolve()
    claim(out)
    out.parent.mkdir(parents=True, exist_ok=True)
    tmp = Path(tempfile.mkdtemp(prefix=f".{out.name}.", suffix=".kru-tmp", dir=out.parent))
    old = tmp.with_name(tmp.name + ".old")
    moved_old = False
    try:
        umask = os.umask(0); os.umask(umask)
        tmp.chmod(0o777 & ~umask)
        seats = build_tree(tmp, root)
        if out.exists():
            out.rename(old)
            moved_old = True
        try:
            tmp.rename(out)
        except OSError:
            if moved_old and old.exists() and not out.exists():
                old.rename(out)
            raise
    finally:
        shutil.rmtree(tmp, ignore_errors=True)
        shutil.rmtree(old, ignore_errors=True)
    return seats

def install(home):
    home = Path(home).resolve()
    plugin = home / PLUGIN_DIR
    if up_to_date(plugin, expected_root=plugin) and (plugin / "plugin.json").is_file():
        print(f"kru {(REPO / 'VERSION').read_text(encoding='utf-8').strip()} for Antigravity is already installed in {plugin}")
        print("Nothing was written. Pass --force to build it again, which a source change that keeps")
        print("the same version needs.")
        return
    seats = build(plugin, str(plugin))
    for line in WARNINGS:
        print(f"build-agy: warning: {line}", file=sys.stderr)
    print(f"installed kru {(REPO / 'VERSION').read_text(encoding='utf-8').strip()} for Antigravity")
    print(f"  plugin  {plugin}")
    print(f"  seats   {seats}")
    print(f"  hooks   {'none (--no-hooks)' if NO_HOOKS else 'enabled'}")
    print(f"Antigravity reads {home}/.gemini, or the .agents folder of a workspace: run it with HOME set to {home}.")
    print("Never install into the shared ~/.gemini of a machine where OpenBot bots run: that config is global to every session there.")

# ---- check ------------------------------------------------------------------------------------

def check(out):
    out = Path(out)
    bad = []
    def fail(msg): bad.append(msg)
    marker = out / MARKER
    if not out.is_dir():
        die(f"{out} is not a directory")
    if not marker.is_file():
        die(f"{out} is not an agy tree this script built")
    fields = marker_fields(marker)
    root = fields.get("root", "")
    has_hooks = fields.get("hooks", "true") != "false"
    try:
        man = json.loads((out / "plugin.json").read_text(encoding="utf-8"))
    except Exception as e:
        die(f"plugin.json does not parse: {e}")
    for key in ("name", "version", "description", "author"):
        if not man.get(key):
            fail(f"plugin.json has no {key}")
    if man.get("version") != (REPO / "VERSION").read_text(encoding="utf-8").strip():
        fail(f"plugin.json version {man.get('version')!r} is not VERSION")
    # skills
    src_skills = {p.name: p for p in (REPO / "skills").iterdir() if p.is_dir()}
    built = {p.name: p for p in (out / "skills").iterdir() if p.is_dir()} if (out / "skills").is_dir() else {}
    known = []
    if set(src_skills) != set(built):
        fail(f"skills differ from the source: {sorted(set(src_skills) ^ set(built))}")
    for name, d in sorted(built.items()):
        f = d / "SKILL.md"
        if not f.is_file():
            fail(f"skills/{name}: no SKILL.md one level deep"); continue
        head, body = split_fm(f.read_text(encoding="utf-8"), name)
        fm = parse_fm(head)
        if fm.get("name") != name:
            fail(f"skill folder {name}: frontmatter name is {fm.get('name')!r}")
        if not fm.get("description"):
            fail(f"skill {name}: no description")
        if name in src_skills:
            src_fm = parse_fm(split_fm((src_skills[name] / "SKILL.md").read_text(encoding="utf-8"), name)[0])
            manual = src_fm.get("disable-model-invocation", "").lower() == "true"
            if (fm.get("disable-model-invocation", "").lower() == "true") != manual:
                fail(f"skill {name}: disable-model-invocation does not match the source")
        kind = cap_problem(name, len(body.encode()))
        if kind and kind[0] == "known":
            known.append(kind[1])
        elif kind:
            fail(kind[1])
    # native reflect and text-fix must keep their real bodies, never a Claude-only stub
    for native in ("reflect", "text-fix"):
        nf = out / "skills" / native / "SKILL.md"
        if nf.is_file() and "needs a Claude Code session" in nf.read_text(encoding="utf-8"):
            fail(f"skills/{native}/SKILL.md: stubbed out instead of Antigravity-native")
    # lead Step 0 and dispatch-brief must explicitly read repo docs/skills and pass them to subagents
    lead_file = out / "skills/lead/SKILL.md"
    if not lead_file.is_file():
        fail("skills/lead/SKILL.md: missing")
    else:
        ltext = lead_file.read_text(encoding="utf-8")
        for needle in (
            "does not auto-load `.claude/CLAUDE.md`",
            "`.agents/rules/kru.md`",
            "root `AGENTS.md` and `CLAUDE.md`",
            "nested `AGENTS.md`/`CLAUDE.md`",
            "check `.agents/skills/` (or legacy `.claude/skills/`) for project skills",
            "subagent brief",
        ):
            if needle not in ltext:
                fail(f"skills/lead/SKILL.md: missing Antigravity repo-doc rule {needle!r}")
    dispatch_file = out / "skills/lead/references/dispatch-brief.md"
    if not dispatch_file.is_file():
        fail("skills/lead/references/dispatch-brief.md: missing")
    else:
        dtext = dispatch_file.read_text(encoding="utf-8")
        for needle in ("subagents do not auto-load", "repo doc and skill paths"):
            if needle not in dtext:
                fail(f"skills/lead/references/dispatch-brief.md: missing Antigravity repo-doc rule {needle!r}")
    # setup uses the cross-harness .agents/ layout without Claude-only CLI commands
    setup_file = out / "skills/setup/SKILL.md"
    if not setup_file.is_file():
        fail("skills/setup/SKILL.md: missing")
    else:
        stext = setup_file.read_text(encoding="utf-8")
        for needle in (
            "antigravity plugin list",
            "skills/setup/references/layout.md",
            "24,000-byte cap",
            "`.agents/rules/*`",
        ):
            if needle not in stext:
                fail(f"skills/setup/SKILL.md: missing Antigravity setup rule {needle!r}")
    layout_file = out / "skills/setup/references/layout.md"
    if not layout_file.is_file():
        fail("skills/setup/references/layout.md: missing")
    else:
        lytext = layout_file.read_text(encoding="utf-8")
        for needle in (
            ".agents/rules/kru.md",
            ".agents/skills/",
            "@../AGENTS.md",
            ".codex/config.toml",
            "24,000 bytes",
        ):
            if needle not in lytext:
                fail(f"skills/setup/references/layout.md: missing layout rule {needle!r}")
    sheet_file = out / "skills/setup/sheet.md"
    if not sheet_file.is_file():
        fail("skills/setup/sheet.md: missing")
    else:
        shtext = sheet_file.read_text(encoding="utf-8")
        for needle in (
            "harness-neutral",
            "Read .agents/rules/kru.md for Kru seats, skills, MCPs, and verify gates.",
        ):
            if needle not in shtext:
                fail(f"skills/setup/sheet.md: missing setup sheet rule {needle!r}")
    grants_file = out / "skills/setup/references/grants.md"
    if not grants_file.is_file():
        fail("skills/setup/references/grants.md: missing")
    else:
        gtext = grants_file.read_text(encoding="utf-8")
        if "shell or runtime config" not in gtext:
            fail("skills/setup/references/grants.md: missing Antigravity KRU_STORE_REPO guidance")
        if "Check both." in gtext or "to that `env`" in gtext:
            fail("skills/setup/references/grants.md: dangling Claude settings wording left")
    claude_cli_re = re.compile(r"\bclaude\s+(?:mcp|plugin)\b|\bCLAUDE_CODE_ENABLE_TODO_TOOLS\b")
    for sf in sorted((out / "skills/setup").rglob("*.md")) if (out / "skills/setup").is_dir() else []:
        m = claude_cli_re.search(sf.read_text(encoding="utf-8"))
        if m:
            fail(f"{sf.relative_to(out).as_posix()}: Claude-only CLI/switch {m.group(0)!r} left")
    # seats
    seat_files = sorted((out / "agents").glob("*.md")) if (out / "agents").is_dir() else []
    src_seats = sorted((REPO / "agents").glob("*.md"))
    if [f.stem for f in seat_files] != [f.stem for f in src_seats]:
        fail("seats differ from the source: " + str(sorted({f.stem for f in seat_files} ^ {f.stem for f in src_seats})))
    for f in seat_files:
        head, body = split_fm(f.read_text(encoding="utf-8"), f.name)
        fm = parse_fm(head)
        where = f"agents/{f.name}"
        if fm.get("name") != f.stem or not fm.get("description") or not body.strip():
            fail(f"{where}: needs name = file name, a description and a body")
        if fm.get("subagent") != "true" or fm.get("mainAgent") != "false":
            fail(f"{where}: needs subagent: true and mainAgent: false")
        if fm.get("model") not in TIERS:
            fail(f"{where}: model {fm.get('model')!r} is not one of {', '.join(TIERS)}")
        tools = fm_list(head, "tools")
        tools_ok = bool(tools and tools[0] and tools[1])
        if not tools_ok:
            fail(f"{where}: needs a YAML tools list")
        else:
            for t in tools[1]:
                if t not in KNOWN_SEAT_TOOLS:
                    fail(f"{where}: tool {t!r} is not an Antigravity tool name")
        src = REPO / "agents" / f.name
        if src.is_file():
            sfm_text = split_fm(src.read_text(encoding="utf-8"), f.stem)[0]
            sfm = parse_fm(sfm_text)
            if fm.get("model") != agy_model(sfm.get("model")):
                fail(f"{where}: model {fm.get('model')!r} is not the one the source's {sfm.get('model')!r} maps to")
            expected_tools = seat_tools(sfm["tools"]) if "tools" in sfm else list(DEFAULT_SEAT_TOOLS)
            if tools_ok and tools[1] != expected_tools:
                fail(f"{where}: tools are not the source's, in Antigravity names")
            if keep_keys(head, ("experimental",)) != keep_keys(sfm_text, ("experimental",)):
                fail(f"{where}: experimental differs from the source")
            if "effort" in fm:
                fail(f"{where}: effort has no effect in Antigravity, where the tier fixes it")
    roster = out / "ROSTER.md"
    if roster.is_file() and roster_model_section() not in roster.read_text(encoding="utf-8"):
        fail("ROSTER.md: model section is not the one the seat tiers give")
    # hooks
    commands = 0
    if has_hooks:
        try:
            hj = json.loads((out / "hooks.json").read_text(encoding="utf-8"))
            if not isinstance(hj, dict) or "kru" not in hj:
                fail("hooks.json: not a map of named hook sets with a kru set")
            for setname, events in (hj.items() if isinstance(hj, dict) else []):
                for event, entries in events.items():
                    if event not in EVENTS:
                        fail(f"hooks.json {setname}: {event} is not an Antigravity event")
                    for e in entries:
                        if event in FLAT_EVENTS:
                            if "matcher" in e or "hooks" in e:
                                fail(f"hooks.json {setname}.{event}: entries are flat, with no matcher or inner hooks")
                            hs = [e]
                        else:
                            if not e.get("matcher") or not isinstance(e.get("hooks"), list):
                                fail(f"hooks.json {setname}.{event}: an entry needs a matcher and hooks"); continue
                            hs = e["hooks"]
                        for h in hs:
                            commands += 1
                            if h.get("type") != "command":
                                fail(f"hooks.json {event}: hook entry needs type 'command'")
                            m = re.fullmatch(r'bash "\./hooks/agy-adapter\.sh" (\w+) ([\w-]+)((?: [\w-]+)*) "\."', h.get("command", ""))
                            if not m or m.group(1) != event:
                                fail(f"hooks.json {event}: unreadable command {h.get('command')!r}")
                            elif m.group(2) not in ADAPTER_HOOKS and not (out / "hooks" / f"{m.group(2)}.sh").is_file():
                                fail(f"hooks.json {event}: no hooks/{m.group(2)}.sh in the tree")
                            t = h.get("timeout")
                            if isinstance(t, bool) or not isinstance(t, int):
                                fail(f"hooks.json {event}: a command needs an integer timeout")
        except Exception as e:
            fail(f"hooks.json: {e}")
        if not (out / "hooks/agy-adapter.sh").is_file():
            fail("hooks/agy-adapter.sh is not in the tree")
    else:
        if (out / "hooks.json").exists():
            fail("hooks.json present in a --no-hooks build")
        if (out / "hooks").exists():
            fail("hooks/ present in a --no-hooks build")
    # leftovers
    scan = [out / d for d in ROOT_DOCS] + seat_files
    for base in ("skills", "references"):
        scan += [f for f in sorted((out / base).rglob("*")) if f.is_file()] if (out / base).is_dir() else []
    ticked = re.compile(r"`(" + "|".join(sorted(CLAUDE_ONLY_TOOLS)) + r")`")
    bad_agy = re.compile(r"`(" + "|".join(INVALID_AGY_TOOLS) + r")`")
    for f in scan:
        if not f.is_file() or not is_text(f):
            continue
        rel = f.relative_to(out).as_posix()
        text = f.read_text(encoding="utf-8")
        if "CLAUDE_PLUGIN_ROOT" in text:
            fail(f"{rel}: CLAUDE_PLUGIN_ROOT left")
        if rel.startswith(OWN_VOCABULARY) or f.suffix != ".md":
            continue
        for m in ticked.finditer(text):
            fail(f"{rel}: Claude Code tool name `{m.group(1)}` left")
        for m in bad_agy.finditer(text):
            fail(f"{rel}: invalid Antigravity tool name `{m.group(1)}` left")
        for old, _ in FIELD_NAMES:
            if re.search(r"\b" + old + r"\b", text):
                fail(f"{rel}: {old} left")
        for old, _ in REWORDS.get(rel, []):
            if old in text:
                fail(f"{rel}: a Claude-only passage is left: {old[:50]!r}")
    ref = re.compile(f"(?:{re.escape(root)}|{re.escape(SHORT_ROOT)})" + r"/([A-Za-z0-9_][A-Za-z0-9_./-]*)")
    for f in scan:
        if not f.is_file() or not is_text(f):
            continue
        for m in ref.finditer(f.read_text(encoding="utf-8")):
            path = m.group(1).rstrip(".")
            if not has_hooks and path.startswith("hooks/"):
                continue
            if (REPO / path).exists() and not (out / path).exists():
                fail(f"{f.relative_to(out).as_posix()}: {root}/{path} exists in the source but not in the build")
    # Antigravity's own validator when on PATH (throwaway HOME so ~/.gemini is never touched)
    agy = shutil.which("agy") or shutil.which("antigravity")
    note = "antigravity plugin validate: skipped, no agy or antigravity binary on PATH"
    if agy:
        try:
            with tempfile.TemporaryDirectory() as home:
                r = subprocess.run([agy, "plugin", "validate", str(out), "--json"], capture_output=True,
                                   text=True, timeout=300, env={**os.environ, "HOME": home})
            try:
                data = json.loads(r.stdout)
            except ValueError:
                data = None
            findings = data.get("findings") if isinstance(data, dict) else None
            errors = [x for x in findings or [] if isinstance(x, dict) and x.get("severity") == "error"]
            if r.returncode != 0 or not isinstance(data, dict) or errors:
                fail(f"antigravity plugin validate: exit {r.returncode}: {(r.stdout + r.stderr).strip()[:1500]}")
            note = "antigravity plugin validate: ok"
        except (OSError, subprocess.SubprocessError) as e:
            fail(f"antigravity plugin validate: could not run: {e}")
    for line in known:
        print(f"build-agy: warning: {line}", file=sys.stderr)
    if bad:
        print("\n".join(sorted(set(bad))))
        print(f"build-agy: {len(set(bad))} problem(s)")
        sys.exit(1)
    print(f"build-agy: {note}")
    print(f"build-agy: ok ({len(built)} skills, {len(seat_files)} seats, {commands} hook commands)")

USAGE = """\
usage: build-agy.sh [--no-hooks] [--root <path>] <out-dir>
                                             build the Antigravity plugin tree into <out-dir>
       build-agy.sh --install <home> [--no-hooks] [--force]
                                             install into <home>/.gemini/config/plugins/kru; skips when
                                             already at this version (<home> is a run-scoped HOME, never
                                             the shared ~/.gemini of a machine where OpenBot bots run)
       build-agy.sh --check <dir>            scan a built tree (and run `agy plugin validate` if on PATH)
       build-agy.sh --verify                 build standard and --no-hooks trees into temp dirs, check both
exit: 0 done, 1 failed, 64 bad flags or arguments
"""

def main(argv):
    global NO_HOOKS, FORCE, EXPLICIT_ROOT
    args = []
    i = 1
    while i < len(argv):
        a = argv[i]
        if a == "--no-hooks":
            NO_HOOKS = True; i += 1
        elif a == "--force":
            FORCE = True; i += 1
        elif a == "--root":
            if i + 1 >= len(argv) or not argv[i + 1] or argv[i + 1].startswith("-"):
                print("build-agy: --root requires a path\nRun 'build-agy.sh --help' for more.", file=sys.stderr)
                sys.exit(64)
            EXPLICIT_ROOT = argv[i + 1].rstrip("/") or "/"; i += 2
        else:
            args.append(a); i += 1
    if FORCE and (len(args) != 2 or args[0] != "--install"):
        print("build-agy: --force goes with --install\nRun 'build-agy.sh --help' for more.", file=sys.stderr)
        sys.exit(64)
    if EXPLICIT_ROOT is not None and (len(args) != 1 or not args[0] or args[0].startswith("-")):
        print("build-agy: --root goes with <out-dir>\nRun 'build-agy.sh --help' for more.", file=sys.stderr)
        sys.exit(64)
    if len(args) == 1 and args[0] in ("-h", "--help"):
        sys.stdout.write(USAGE)
    elif len(args) == 1 and args[0] and not args[0].startswith("-"):
        root = EXPLICIT_ROOT if EXPLICIT_ROOT is not None else ROOT_TOKEN
        n = build(args[0], root)
        version = (REPO / "VERSION").read_text(encoding="utf-8").strip()
        skills = sum(1 for p in (REPO / "skills").iterdir() if p.is_dir())
        for line in WARNINGS:
            print(f"build-agy: warning: {line}", file=sys.stderr)
        suffix = ", no hooks" if NO_HOOKS else ""
        print(f"built kru {version} for Antigravity into {args[0]} ({skills} skills, {n} seats{suffix})")
    elif len(args) == 2 and args[0] == "--install" and args[1] and not args[1].startswith("-"):
        install(args[1])
    elif len(args) == 2 and args[0] == "--check" and not NO_HOOKS and args[1] and not args[1].startswith("-"):
        check(args[1])
    elif len(args) == 1 and args[0] == "--verify" and not NO_HOOKS:
        tmp = tempfile.mkdtemp()
        try:
            NO_HOOKS = False
            build(Path(tmp) / "full", ROOT_TOKEN)
            check(Path(tmp) / "full")
            NO_HOOKS = True
            build(Path(tmp) / "nohooks", str(Path(tmp) / "nohooks"))
            check(Path(tmp) / "nohooks")
        finally:
            shutil.rmtree(tmp, ignore_errors=True)
    else:
        print("build-agy: usage: build-agy.sh [--no-hooks] [--root <path>] <out-dir> | --install <home> | --check <dir> | --verify\n"
              "Run 'build-agy.sh --help' for more.", file=sys.stderr)
        sys.exit(64)

try:
    main(sys.argv)
except OSError as e:
    die(str(e))
PY
