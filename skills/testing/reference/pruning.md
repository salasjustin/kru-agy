<!-- Adapted from github.com/henkisdabro/wookstar-claude-plugins @ 41e2a2b12f50fc22ed39b63690cc6ba28e03682d, plugins/prune-tests/skills/prune-tests/SKILL.md. MIT License, Copyright (c) 2026 henkisdabro. Team-adapted, not verbatim: see SOURCES.md → Vendored resources. -->

# Pruning a suite

A test earns its place when it is **anchored**: it depends on intended behaviour, so it changes only when that behaviour changes and goes **red** only when it regresses. Prune every test that is not anchored. A deletion is a claim that nothing is lost, so each one carries evidence a reviewer can re-run.

The principles in `SKILL.md` are the judgment (*Assert something that can fail*, the change-detector rules, *A duplicate-looking test is redundant only when both paths run one implementation*, *mutation-check it*). This file is the sweep that applies them across a suite, with a break behind every verdict that is not obvious.

A prune's diff holds no production file. With none in it, step 6's suite run, type-check and coverage gate are the whole proof and there is nothing else to open. A change the prune wants in production code — an export whose only callers were the deleted tests, a seam a rewrite needs — is listed and goes in its own change, after this one.

## Steps

1. **Scope.** Take the path given. With none, take the whole suite; past about 30 test files or 5,000 lines, propose one package or directory and confirm it before reading. Order the scope by the number of test ids each file holds, largest first, and read it in that order: a file's cases overlap one another before they overlap another file's, so what is redundant concentrates where the count is highest. A confirmed scope that still has to shrink is cut from the small end, never alphabetically. Done when the scope is a named set of files in that order.
2. **Baseline.** Run the scoped suite and record the count of test ids the runner executes (parametrised cases expanded). Already red → stop and report: a red suite cannot tell a broken test from a pruned one. Where the runner cannot hold the whole scope in one run — a memory cap, a worker limit, a sandbox that resets the run — run it file by file with the repo's single-worker flags and sum the counts. Settle the run's shape here: a prune re-runs the scope once per break, so a run that only sometimes survives the scope fails deep in the sweep. Done when the count is recorded and the suite is green.
3. **Classify.** Read every test in scope, the code under it and its callers. Give each one verdict, *keep*, *rewrite* or *delete*, and a category from below. Done when every test has both.
4. **Break-it** on each close call:
   - a test you would delete but suspect is the sole guard of something callers rely on;
   - a test you would delete whose **origin** (the commit that added it: `git log --reverse -S'<test name>' --format='%h %s' -- <file>`, first line) is a fix or names a ticket;
   - a copy whose partner runs other inputs (another call, method, entry, type or value, or a field left out), or whose partner you doubt;
   - a test you would keep whose assertion looks weaker than its name.

   A break changes the one production line the test's call reaches, so that only its case changes, the way its assertion would notice: an edge moved (`>` to `>=`), one member dropped from a set, a failure swallowed into an empty result, a configured value hard-coded, the bug its origin names. Script it: apply the edit, check the diff reaches the test's own input, run the scoped suite and any outside partner, then reverse that one edit. A crash that reddens unrelated tests is no break.

   Safety: a break runs real code, and a broken guard in front of a client the test does not stub reaches live services on whatever credentials the code finds, so break only where the client is stubbed; a close call with no safe break is kept and listed. Reverse by hand-undoing the one edit, because `git checkout` and `git stash` also drop the prune's own work.

   Reading the result (done when every close call has a verdict and its break on record):
   - No test goes red: that is a result about the break, not about the test, until the break is shown to reach the behaviour the test names. The proof is the subject's own output — under the test's own input, a break that arrived changes it. Unchanged → the break never arrived: the verdict is suspended, and a stronger break is aimed at the test's own value, member or call. Changed and the test still green → its assertion cannot see its own subject, so it is *Nothing* whatever it was filed as first: delete it, or rewrite it when the behaviour it names is real and nothing else guards it. When no break can be shown to reach the subject, the test stays in place and is listed. Green on its own is never a licence to delete.
   - Red with a partner: delete it.
   - Red alone: the sole guard, so keep it, unless no caller can tell the broken result from the right one (a slower one, from a dropped index, they can). A branch no production caller reaches is older dead code (step 5).
5. **Prune.**
   - Before deleting or rewriting a test, check each of its assertions against the tests that stay. An assertion no survivor makes moves into a survivor with the same setup, or the test is trimmed down to it. A kept test keeps its assertions.
   - Rewrite each *rewrite* against the behaviour at its seam, with an exact, independent expected value (a literal, a worked example, the spec) that goes red on every break the old test caught.
   - Clear this prune's **orphans** inside the test files: the fixtures and helpers that went unused; repoint comments and docs that name a deleted test, except one that sits in a production file, which is listed instead. Production code whose only callers were the removed tests (test-only resets, getters, exports) is listed for its own change, since removing it puts a production file in this diff. Older dead code is listed, not deleted, and so are the tests whose only subject it is. Done when every deleted or rewritten test has its ledger line and no orphan is left in a test file.
6. **Verify.** Run the scoped suite: green, with the count down by exactly what the ledger removes. Then attack every deletion with the step-4 script on the **unpruned** tree (the baseline commit in a separate worktree, since reversing by checkout or stash is off the table), aiming the break only that test would catch (its own value, member or call, or its origin's bug; the line's general behaviour is the survivors' too):
   - It turns that test red → run the same break on the **pruned** tree. No survivor goes red → restore the test. Deleted cases may share a break; list the groups and check their counts sum to the deleted total.
   - It stays green → the break may be too weak. Aim a stronger one at the test's own value before restoring the test. Red now: the first break missed it, so treat it as the case above and run it on the pruned tree. Still green: hold it to the step-4 proof — under that test's input the subject's output has to move. Moved and still green, the test cannot see its own subject, so it is *Nothing* whatever it was filed as (step 4), and the deletion stands on that break, aimed at its own assertion and at its origin's bug. Never moved, the break never arrived and nothing has been learned: restore the test and list the break that missed. Code that never runs has no output to move, so a *past* deletion on it stands on the proof instead (no production caller, the flag's fixed value, the runner not collecting it). A deletion lacking its evidence is restored too.

   Then run the repo's type-check, and its coverage gate where it has one: a deletion can drop a covered line even with no production file in the diff.
7. **Report**, each section present, "none" when empty. A reviewer checks every deletion from them. In a PR description they go under `## How it works` as bold labels, not headings:
   - **Ledger**: one line per pruned or rewritten test, with category and a few words of evidence (group parametrised cases and long ledgers), then the counts from the ledger: before, after, deleted, rewritten.
   - **Break-its**: each step-4 check (break, red tests, verdict), then the step-6 groups and every test restored.
   - **Listed**: decisions left in place, the pins kept on purpose, follow-ups, older dead code, weaker partners outside the scope, the production orphans, and the gaps in coverage that reading every test surfaced. A gap is recorded as its own work in the tracker and described here in words, with its tracker key in the return: the prune neither fixes it nor argues it in the diff.

## Categories

**The past.** It guards code that is gone or will never run again (a backfill already applied, a flag permanently off), or never runs itself: skipped, commented out, never collected, unless the skip is a decision. A test that a removed feature is gone, a file is absent or a module left its old path guards the past too, unless the removal fixed a fault or code still refuses the old form. Regression stubs for removed deployment-stage branches (`STAGE`, `NODE_ENV`, `VERCEL_ENV`) belong here — delete them (migrating any sole unguarded non-fallback assertion per step 5 first) so stage names do not linger in the suite, test any fault-fix replacement behavior without stage stubs, and keep only tests where code still refuses the old form, or tests exercising the repo's static lint rule.

**Nothing.** No plausible change to production code can fail it: existence or no-throw on code that cannot return nothing or throw, bounds so loose no bug crosses them, an expected set that admits every outcome, or a pure config-getter check that merely echoes a pass-through env or config literal supplied by the test or repo itself (unlike a wiring pin or a test proving a parser/validator handles valid boundary shapes and rejects missing or malformed input). A check on a fixture, list, sample or helper that other tests rely on is not Nothing: when it breaks, those tests pass while testing nothing. Nor is a check over a registry or repo data that is empty today.

Nor is a **pin**, `SKILL.md`'s check kept because it alone goes red when its subject is wrong or gone: a condition the suite runs under, the wiring between a part and the part it delegates to, or a value whose wrongness is a one-way door. Its subject going wrong or missing is a plausible change, and the pin is the one test that goes red for it. A pin asserts no logic, so it reads as a tautology to the next reader: give it a comment naming what it pins, and list it in the report. A plain constant is no pin.

**The implementation.** It changes whenever the code does, even when behaviour did not: an expected value computed the way the code computes it, private state, call order, which helper ran, what a mock of a collaborator the project owns returned, a snapshot or pinned literal re-recorded with each change (the git log shows it). Mock only at system boundaries (network, clock, randomness, third-party services, the project's thin wrapper around one); a stub that only trims the setup is no verdict. Rewrite to assert the few values a caller depends on. Implementation-coupled and red alone is still the sole guard: it stays, and a better seam is a follow-up.

**A copy.** Another test already guards the same behaviour. The partner counts only when it goes red on every regression the copy catches, survives this prune itself (of two tests that name each other, delete one), asserts the behaviour succeeding, runs inputs that tell the cases apart (a default fixture cannot tell a configured value from a hard-coded one) and expects a value not derived the way the code derives it. Where the guarding assertion is incidental to the partner's subject, a comment beside it names what it guards, so a later prune keeps it.

Keep one at the higher seam, closest to what a caller sees; at the same seam, the one with an independent expected value, then the easier to read; delete the rest. Four rules follow from a test's value being what it can tell apart:

- **A lower function with production callers besides that seam is a seam of its own**, so its tests are no copies.
- **A wrapper that adds no branch of its own** (a command line, a route, a loader that only gathers inputs, a component that only forwards props) has nothing for the rules to run on twice. The rules run at the layer that owns them; the wrapper keeps its wiring tests, the ones that alone go red when it hard-codes or drops what it forwards. Rule tests re-run through the wrapper are copies. Illustration: a `Form` that wraps `Fieldset` and defaults `busy` to `false` keeps the test that a `busy` of `true` reaches `Fieldset`, and loses the focus and announcement tests `Fieldset` already runs.
- **Table-driven cases count as one** only when a break shows their values interchangeable: no break changes one case's result without the others'. Another interpreter, flag order or sibling flag is its own case until a break says otherwise. Keep the boundaries and one ordinary case each side. Each member a condition admits is a boundary, and so is each lookalike it must not admit. A failure that falls straight into the same catch as another counts as one; another call's failure, or one with its own branch, is its own case. One case per entry of a lookup table guards that entry, so each stays unless a partner guards it.
- **A test holding two implementations equal** (two copies of a pattern, a port and its source) is no copy of either side's tests.

A partner outside the scope counts as a guard when the checks that run on a change to the code under the rule run it too. Where it is the weaker copy, list it; the scope stays.

## Decisions and follow-ups

A skip or expected-fail with a comment or ticket, a platform guard, a skip-list entry, or a snapshot the repo keeps on purpose to flag changes is a **decision**: leave it and list it. A comment explaining an ordinary test is not one; judge the test.

When a rewrite needs more than the test itself (a seam that does not exist, a new fixture), keep the test as it is and list it as a **follow-up**. Unsure → keep and list.

## Done

- Every deleted test has its step-6 evidence, each break proved to have reached its subject.
- No production file is in the diff; every production change the prune wanted is listed.
- Apart from listed follow-ups, no test left asserts absent code, a mock's own return value or a value derived from the code under test, and no two tests guard the same behaviour at the same seam. No orphan fixture or helper is left in a test file.
