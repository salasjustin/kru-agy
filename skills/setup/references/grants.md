# Grants — what the team does on every run

Step 1d of `${CLAUDE_PLUGIN_ROOT}/skills/setup/SKILL.md`.

**The store, once, at user scope.** Every engagement reaches the cross-project root, so it takes a user-scope grant. Run
`bash "${CLAUDE_PLUGIN_ROOT}/scripts/kru-store.sh" home` and write the grants against **what it prints**. In `~/.claude/settings.json`:

The rows spell the default root; substitute what `home` printed when it differs.

| grant | covers |
|---|---|
| `"additionalDirectories": ["~/.kru"]` | reads outside the working dir; under `acceptEdits` it also auto-approves `mkdir`/`touch`/`rm`/`mv`/`cp` there |
| `Read(~/.kru/**)` · `Edit(~/.kru/**)` (covers Write too) | a todo appended, a defect file written, a brief rewritten |
| `Bash(rm <home>/.kru/management/*/issues/*)` | the deletion the contract *mandates* — the defect file a landed fix closes (`skills/lead/references/reconcile.md`) |

Three things decide whether those last rules ever fire:

- **A Bash rule matches the command text, not the file it resolves to.** `planner` and
  `dispatch-auditor` carry no `Write` tool, so every store write of theirs is a shell command — and
  the rule has to be written in the form the seat actually types. Expand `<home>`: `~` in a Bash rule
  matches a literal tilde, and a seat writing an absolute path walks straight past it.
- **A grant against a path the files left silently covers nothing.** `TRACKER.md` carries why the
  resolver's path and no other, and `${CLAUDE_PLUGIN_ROOT}/references/store.md` carries the
  surfaces that move it.
- **A cloud session reads none of this.** User settings stay on the machine, so on that surface the
  same grants go in the repo's own `.claude/settings.json` — and the project half needs none of
  them, because the resolver puts it inside the clone, where the working-dir grant already reaches.
  With a store repo set (below), the project half lives under the home on the vm too, so the grants
  cover it there.

**The store repo, when the user runs cloud sessions.** A cloud vm's home dies with the session, so
preferences, plans and the seats' repo memory only survive it through `KRU_STORE_REPO` — a private
repo the user owns, which `hooks/store-sync.sh` keeps the home synced to. It takes two halves,
because a cloud session reads no user settings (above): the cloud session's own environment
variables carry it on the vm, and on this machine either the plugin's *Store repo* option
(`claude plugin configure kru`) or `~/.claude/settings.json` → `env` carries it, so both ends sync
one store. Check both. Unset in both and the user runs cloud sessions: offer it. On a yes, add
`"KRU_STORE_REPO": "<owner>/<store-repo>"` to that `env`, and tell the user to set the same
variable in their cloud sessions' environment variables. The session reaches a private store only
when the user attaches it to the session, and store-sync clones it at session start.

`KRU_NO_STORE_SYNC=1` turns the sync off for one session. The mechanics and the merge rules:
`${CLAUDE_PLUGIN_ROOT}/references/store.md` → *The store repo*.

**The repo's gates, per repo, at project-local scope.** Step 1 derived `test` and `verify`, and each
of those commands prompts on first use in each repo. They go in `.claude/settings.local.json` — the
gates run on this machine, not a teammate's. **Narrow to the commands the sheet names**:
`Bash(pnpm test:*)` grants the suite, `Bash(pnpm:*)` grants the install and the publish with it. The
settings file is the record, so no sheet field states it — a `CLAUDE.md` line would be the cache bar
3 rejects.

**The gate before every commit, as the repo's `verify` skill.** Write the sheet's `verify` line to
`.agents/skills/verify/SKILL.md` (with `.claude/skills` symlinked to `../.agents/skills`, so Claude Code
still runs it automatically before a commit — docs-only and tests-only commits skip it — and Codex and
Antigravity discover it natively). Write it when the sheet has a `verify` line and neither
`.agents/skills/verify/` nor legacy `.claude/skills/verify/` exists; one the repo already has is a
project seat, migrated into `.agents/skills/verify/` and left as it is. The body is the line's commands
and nothing else — the `test` line stays out, since a suite per commit is the cost the sheet's `test`
bound exists to price:

```markdown
---
name: verify
description: Typecheck and lint this repo before a commit. Written by `skills/setup/SKILL.md` from the sheet's `verify` line.
---

Run from the repo root: `<the sheet's verify commands>`. Red → fix it before the commit; the commit waits.
```

A re-run rewrites the body when the sheet's `verify` line changed and the file still carries that
description; an edited description means the repo owns it now.

**The seats' repo memory, ignored.** The seats carrying `memory: local` write what they learn
about this repo to `.claude/agent-memory-local/<seat>/`, and the repo's `.gitignore` is what keeps it out of version control. Add
`.claude/agent-memory-local/` to it when no line already covers the path (`git check-ignore -q
.claude/agent-memory-local/x` answers that), so the first `git add -A` after a build leaves it behind.
