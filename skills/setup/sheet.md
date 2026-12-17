<!-- The sheet's content and its renderings. `skills/setup/SKILL.md` writes this into a repo's
     `.agents/rules/kru.md` (imported by `.claude/CLAUDE.md` and pointed to from `AGENTS.md`) in the
     repo's own idiom. What each line says is derived from the repo; how it is laid out matches the
     repo's docs. A repo's copy is a cache the next re-run rewrites. -->

## Fixed wording

Each fenced block in this section is a line written exactly, because the job it does is decided by its phrasing.
This section is the one list `skills/text-fix/SKILL.md` reads, so a new fixed line is a new block here.

**The pointer** — the one line that makes the sheet act rather than sit, since a session that never
loads `lead` has answers and no practice:

```
Load **`skills/lead/SKILL.md`** before building, reviewing, or dispatching a seat — it carries how the
team works.
```

**The gate**, which decides what happens at the edge of those answers, since a nearby seat is
always available and an uncovered slice otherwise routes itself. It closes the team section, below the
seat lines and `uncovered`, because its "no seat above" reads them:

```
A slice reaching a stack no seat above covers is a question for the user, naming the seat it would
need — never a nearby seat pressed into the gap.
```

**The `AGENTS.md` sheet pointer** — the one line in root `AGENTS.md` so harnesses that auto-load
`AGENTS.md` without `.agents/rules/` (such as Codex) reach `.agents/rules/kru.md` (`references/layout.md`):

```
Read .agents/rules/kru.md for Kru seats, skills, MCPs, and verify gates.
```

**The browser-support line**, for a repo that renders client-side web UI (`screens`), goes into
`AGENTS.md`'s conventions section (or `.agents/rules/kru.md` if `AGENTS.md` has none); Modern Web Guidance
(`${CLAUDE_PLUGIN_ROOT}/SOURCES.md` → *Client-side web platform*) reads its wording:

```
**Browser Support:** Baseline Widely available
```

Where the repo's `AGENTS.md`, `.agents/rules/kru.md`, or `CLAUDE.md` already carries a `**Browser Support:**` line, leave it
alone and write no second one: it is the repo's own policy, and a re-run must not reset it.

## The answers

Everything else in the team section is this repo's answers, one line per key: the key, its value, then `←` and its derivation. The
fixed keys are setup step 1's fields, spelled as there: `project seats` · `skills` · `tokens` · `screens`
· `uncovered` · `test` · `verify` · `mcp`. A seat line's key is the one-word lane it owns in this repo (`routes`, `ui`,
`data`, `api`), and the line itself names the seat. Each line cites what it was derived
from — a manifest entry, or on a blank repo the decision standing in for one (`← decided 2026-09-04 · /setup`).
A seat line names the directories its seat owns, each in backticks: the handoff gate checks every file
a brief names against them, so a file under another seat's directory shows up as a grouping miss. A directory two seats split goes
by path: the gate credits every backticked path on a seat line to that seat, and the longest match
wins, so each seat line names only the paths it keeps, and the shared directory itself sits on the line
of the seat that keeps the rest. The split follows the `${CLAUDE_PLUGIN_ROOT}/references/routing.md` tie-break for
that seat pair (Hono's is *Hono splits by what a route renders*).

**`uncovered`** is the line for what no seat owns, each entry a backticked path or a stack name (a
WebSocket room server, a renderer, an in-app SDK agent). It is the gate's evidence: a slice reaching an
entry there asks the user.

**Shared code is listed by path, never described.** A directory client and server both import gets its backticked
paths on a seat line, because the routing above reads paths and a description matches nothing. Split
it by what the files are, with the longest-match rule above: wire-contract files (the request,
response and event types, the contract the server owns) go on the server seat's line; shared logic
both sides run goes on the line of a seat that owns it, or on `uncovered` by path.

## Renderings

Match the host file. The same sheet, in the two idioms most files are already written in — an aligned
block for a file that reaches for code fences and tables:

```
routes         kru:react-router-builder       ← react-router 8.5.4 framework mode, `app/routes`
ui             kru:react-ui-builder           ← `packages/ui` components, tailwind 4
data           kru:postgres-architect         ← drizzle-orm, `apps/api/.server/pg/migrations`
skills         kru:drizzle · zod · conform    ← drizzle-orm 0.44 · zod 4.1 · @conform-to/react 1.9
project seats  .agents/skills/db-admin · e2e  ← prefer these over a plugin seat
```

and bold-led bullets for a file written in prose:

```markdown
- **routes** → `kru:react-router-builder` — react-router 8.5.4 framework mode, `app/routes`
- **ui** → `kru:react-ui-builder` — `packages/ui` components, tailwind 4
- **data** → `kru:postgres-architect` — drizzle-orm, `apps/api/.server/pg/migrations`
- **skills** → `kru:drizzle`, `zod`, `conform` — drizzle-orm 0.44, zod 4.1, `@conform-to/react` 1.9
- **project seats** — `.agents/skills/db-admin`, `e2e`; prefer these over a plugin seat where they overlap
```

Both read in one pass, which is the property to preserve when the host file's idiom is a third thing.

**`skills` stays one line** whatever the idiom — this repo's answered conditionals, each with the
manifest entry it came from (`${CLAUDE_PLUGIN_ROOT}/references/routing.md` → *Conditional skills*).

## The fields past the seats

A repo whose own always-loaded docs already carry its commands, its token file and the gate that
closes it **ends at the seats, their skills, `uncovered` and the gate line under them (*Fixed wording*)**; the commands, token
file and token gate are the repo's lines to state and the sheet's to leave alone.
Where one of them is genuinely unwritten anywhere, it joins `.agents/rules/kru.md` in the same shape,
with its evidence:

```
tokens     packages/brand/src/colors.css      ← gate: lefthook test-brand (colors.ts ↔ colors.css)
⚠ test     ~9 min cold, no watch mode         ← measured; no config states it
mcp        sentry · stripe                    ← required by seats (`SOURCES.md`); wire per harness
```

**`mcp` stays harness-neutral**: name only the servers this repo's seats depend on and why — never
harness CLI commands or machine-local scopes, so re-running setup from another harness leaves the line
untouched. Shared user-scope servers (`context7`, `typescript-lsp`, `chrome-devtools`) stay in local
config rather than the committed sheet.

A cost line is the one field with no file to read it off, so it is the one to be most careful about:
measure it or cite the config that sets it. A plausible cost asserted from the runner's reputation is
the failure this shape invites — the sheet is read as derived fact on every later session.
