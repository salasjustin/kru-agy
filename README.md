<picture>
  <source media="(prefers-color-scheme: dark)" srcset="brand/kru-header-dark.svg">
  <source media="(prefers-color-scheme: light)" srcset="brand/kru-header-light.svg">
  <img alt="kru" src="brand/kru-header-light.svg">
</picture>

*(said “crew”)*

**kru for Antigravity.** Your engineering department as an Antigravity plugin: kru's skills, its specialist seats mapped to Gemini tiers (`pro`, `flash` and `flash_lite`), native `reflect`, `text-fix` and `lead` orchestration, and kru's hooks, built for Antigravity.

This repository is a fork of [kru](https://github.com/ap-justin/kru) and tracks it as `upstream`. Nothing is ported by hand: `scripts/build-agy.sh` generates the Antigravity plugin from kru's own files, so an upstream merge plus a rebuild brings in every new skill and seat.

## Install

You need bash, Python 3.11 or later, and `jq` (the hooks use it at run time).

```bash
git clone https://github.com/salasjustin/kru-agy && cd kru-agy
bash scripts/build-agy.sh --install "$HOME"
```

`--install <home>` writes the plugin into `<home>/.gemini/config/plugins/kru` and leaves everything else under `<home>/.gemini` untouched. Make `<home>` a run-scoped `HOME`. Never install into the shared `~/.gemini` of a machine where multiple bots share a home directory, because `~/.gemini/config/plugins/` loads into every session on that machine.

An install whose tree is already there at this version and hook mode writes nothing and exits 0. Pass `--force` to rebuild after a source change that keeps the same version.

### Workspace plugin (hooks-free)

For workspaces that manage their own guard hooks and mount kru through `.agents/plugins.json`, build a hooks-free tree into a separate staging directory with resolved plugin-root paths:

```bash
bash scripts/build-agy.sh --no-hooks --root /path/to/kru-agy-plugin /path/to/kru-agy-plugin
```

Then register that staging path in the workspace's `.agents/plugins.json`:

```json
{
  "entries": [
    {
      "path": "/path/to/kru-agy-plugin"
    }
  ]
}
```

Other commands:

```bash
bash scripts/build-agy.sh /tmp/kru-agy            # build the plugin tree without installing
bash scripts/build-agy.sh --check /tmp/kru-agy    # run build checks (plus agy plugin validate if on PATH)
bash scripts/verify.sh                            # run every repo check, including the Antigravity build
```

## What you get

- **Every kru skill**, one level deep under `skills/<name>/SKILL.md`, all under Antigravity's 24,000-byte body cap. Manual-only skills keep `disable-model-invocation: true`.
- **Antigravity-native `lead`, `reflect` and `text-fix`:** `lead` orchestrates with `invoke_subagent`, `run_workflow`, read-only `research` sweeps (`flash`), `update_steps` and batched `edit_file` edits. `reflect` fans out stack seats natively over `invoke_subagent` or `run_workflow`, and `text-fix` runs all four text passes directly.
- **Every specialist seat** under `agents/<seat>.md` (`subagent: true`, `mainAgent: false`, YAML `tools:` lists using verified Antigravity tool names, `experimental.cacheTtl` preserved), mapped to Antigravity's Gemini tiers: Opus seats run on `pro`, Sonnet seats on `flash`, Haiku seats on `flash_lite`, and unpinned seats use `inherit`.
- **kru's hooks** in `hooks.json` under the named `kru` set, routed through one self-contained adapter (`hooks/agy-adapter.sh`). Pass `--no-hooks` to omit `hooks.json` and `hooks/`.

## What differs from Claude Code

- **A seat is its own conversation:** Antigravity has no `SubagentStop` event and runs every hook in a seat's conversation too. The adapter tells the two apart (Antigravity 1.5.22 or later): a seat's `Stop` checks that its report states the look-back line it owes, a seat never hits the gate meant for the lead, and the audit reminder waits for the seats still working.
- **Hook output is translated:** `hooks/agy-adapter.sh` maps `PreToolUse` decisions/overwrites, `Stop` continuations and `SessionStart` reminders (injected as a system message) and prints nothing for any other output.
- **No `effort`:** a tier fixes the reasoning effort, so a seat's `effort:` line is dropped.
- **Unmapped seat tools are dropped from `tools:` allowlists:** `Glob`, `Skill` and `mcp__*` have no Antigravity seat-tool name and are omitted from seat frontmatter so subagent execution never hangs. Seats without a `tools:` line get the standard builder toolset.
- **Domain-specific skills keep their own vocabulary:** skills whose subject uses matching names (Cloudflare, Claude Code surfaces, Go `rand`) skip tool/field rewrites; `agy/PORTING.md` lists the exact paths.

`agy/PORTING.md` documents the layout, every rewrite rule, the Gemini tier mapping and the hook adapter.

## Keeping up with kru

For each stable [kru release](https://github.com/ap-justin/kru/releases), the release process starts [sync-upstream](.github/workflows/sync-upstream.yml) with the published tag, its full commit SHA and the tree ID of a verified trial merge. The workflow checks all three, runs `scripts/verify.sh` for a new merge and pushes to this fork's `main`. Repeating a sync with the same release and tree leaves the branch unchanged.

A conflict or failed check stops the push. Check the Actions summary for the failed step, or the run log if setup failed. Where GitHub Issues is enabled, the sync script also opens or updates `Upstream sync blocked` and closes it after a successful sync.

To update, start on a clean `main` branch and run both commands.

```bash
git pull --ff-only origin main
bash scripts/verify.sh
```

Once both succeed, repeat the [home install](#install) with the original run-scoped `HOME` and hook settings, or rebuild the [hooks-free workspace plugin](#workspace-plugin-hooks-free) at its original staging path.

For manual upstream merges, run `git config merge.ours.driver true` once per clone. This enables the `merge=ours` rule in `.gitattributes` that keeps the fork's README when both sides change it.

## License

Same as kru: see `LICENSE` and `NOTICE`.
