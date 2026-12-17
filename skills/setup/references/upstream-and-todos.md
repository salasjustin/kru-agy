# Filing what step 1 finds — inbox lines and todos

Step 1 of `${CLAUDE_PLUGIN_ROOT}/skills/setup/SKILL.md`, after the field table.

**What the repo knows that a skill lacks goes upstream.** The derivation reads the repo's own testing
docs, configs and `.agents/skills/*` (or legacy `.claude/skills/*`); where one carries a recipe a plugin skill would need in the next
repo too — a `vitest` gotcha `skills/vitest/` has no row for, a runner cost the skill doesn't state, a
convention its docs are silent on — append it to the file `bash "${CLAUDE_PLUGIN_ROOT}/scripts/kru-store.sh" path inbox` names, in
`${CLAUDE_PLUGIN_ROOT}/PREFERENCES.md`'s line format: lane `[code]`, source `setup`, citing the repo
file it came from. The sheet still cites the fact for this repo (`SKILL.md` →
*The line between the plugin and the repo*).

**A repo a major behind a skill gets a todo.** Each skill the `skills` field names carries its pin on
the *Reproduced on* line beneath its frontmatter — the packages before its `with` are the claims, the
ones after are context. Where the lockfile resolves one of those packages a major below the pin, the
skill is coaching code the repo can't run, so the upgrade is a want: append it to the file
`bash "${CLAUDE_PLUGIN_ROOT}/scripts/kru-store.sh" path todos` names, `discovered`, `plan: —`, value
`~3`, urgency `~2`, effort `~3` per major behind (cap `~5`), one sub-bullet citing the skill's pin line, the
lockfile entry, and the skill's `reference/migration.md` when it has one. A line already there naming
the package is the want, filed — leave it.

**Every other outdated dependency gets a todo too** — `pnpm outdated` (or the stack's equivalent)
names them. Patch and minor bumps file as one catch-up line; each remaining major files as its own,
same fields as above minus the skill pin. The lockfile is the evidence either way.
