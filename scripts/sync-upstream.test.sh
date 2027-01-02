#!/bin/bash
# Run the release job with local remotes, a small verification script and a GitHub CLI stub.
set -eu
sync=$(cd "$(dirname "$0")" && pwd)/sync-upstream.sh
sandbox=$(cd "$(mktemp -d)" && pwd -P)
trap 'rm -rf "$sandbox"' EXIT
export HOME="$sandbox" GIT_ALLOW_PROTOCOL=file GIT_CONFIG_NOSYSTEM=1
export GIT_CONFIG_GLOBAL="$HOME/.gitconfig"
export PATH="$HOME:$PATH" GITHUB_STEP_SUMMARY="$HOME/summary" RUN_URL=https://example.org/run
unset GH_TOKEN GITHUB_TOKEN GIT_DIR GIT_WORK_TREE GIT_INDEX_FILE
cd "$HOME"
git config --global user.name test
git config --global user.email test@example.org
git config --global url."$HOME/source".insteadOf https://github.com/ap-justin/kru
cat > gh <<'STUB'
#!/bin/bash
case "$1 $2" in
  'release view')
    filter=.
    while (( $# )); do
      if [[ $1 == --jq ]]; then filter=$2; break; fi
      shift
    done
    jq -nr --argjson release "$METADATA" "\$release | $filter" ;;
  'issue '*)
    echo "$*" >> "$HOME/issues"
    [ "$HAS_ISSUES" = true ] || exit 1
    if [ "$2" = list ]; then echo "${OPEN_ISSUE:-}"; fi
    if [ "$2" = view ]; then echo "${LAST_REPORT:-}"; fi ;;
  *) exit 2 ;;
esac
STUB
chmod +x gh
git init -qb main source
cd source
echo 1.0.0 > VERSION
git add VERSION
git commit -qm base
git clone -q . ../fork
echo 1.1.0 > VERSION
git commit -qam bump
# The previous commit has the same version and tree. Only the tag distinguishes the release.
untagged=$(git rev-parse HEAD)
git commit -qm release --allow-empty
git tag v1.1.0
release=$(git rev-parse HEAD)
echo pending > pending
git add pending
git commit -qm unreleased

cd ../fork
mkdir scripts
cat > scripts/verify.sh <<'VERIFY'
set -e
echo verify >> "$HOME/checks"
case "${CHANGE:-}" in
  edit) echo edited >> VERSION ;;
  commit) git commit -qm extra --allow-empty ;;
esac
if [[ -n ${CHANGE:-} ]]; then touch "$HOME/verified-$CHANGE"; fi
exit "$VERIFY_EXIT"
VERIFY
git add scripts
git commit -qm fork
git clone --bare -q . ../origin
base=$(git rev-parse HEAD)
# Compute the expected tree independently, with only the released change.
echo 1.1.0 > VERSION
git add VERSION
tree=$(git write-tree)
cd "$HOME"
stable='{"tagName":"v1.1.0","isDraft":false,"isPrerelease":false,"publishedAt":"2026-01-01T00:00:00Z"}'

run() {
  local dir
  dir=$(mktemp -d "$HOME/runner.XXXXXX")
  git clone -q "${fixture_remote:-origin}" "$dir"
  : > issues
  : > summary
  code=0
  (cd "$dir" && env -u CLAUDE_PLUGIN_ROOT -u KRU_HOME -u KRU_PROJECT_STORE \
    TAG=v1.1.0 SHA="$release" TREE="$tree" HAS_ISSUES=false METADATA="$stable" VERIFY_EXIT=0 \
    "$@" bash "$sync") > log 2>&1 || code=$?
  head=$(git -C "${fixture_remote:-origin}" rev-parse main)
}
check() {
  if ! eval "$2"; then
    echo "FAIL: $1 (exit $code, remote $head)"
    cat log summary issues
    exit 1
  fi
  echo "PASS: $1"
}
for state in 'publishedAt=null' 'isDraft=true' 'isPrerelease=true'; do
  run METADATA="$(jq -c ".$state" <<< "$stable")"
  check "release with $state stops before verification" '[ "$code" != 0 ] && [ "$head" = "$base" ] && [ ! -e checks ] && grep -q "Failed step: release" summary'
done
run SHA="$untagged"
check "a release tag cannot authorize another commit" '[ "$code" != 0 ] && [ "$head" = "$base" ] && [ ! -e checks ]'
echo 1.0.1 > fork/VERSION
git -C fork commit -qam conflicting-version
git clone --bare -q fork conflict
fixture_remote=conflict run
check "merge conflict stays red with Issues off" '[ "$code" != 0 ] && [ "$head" = "$(git -C fork rev-parse HEAD)" ] && [ ! -s issues ] && grep -q "Failed step: merge" summary'
run TREE="$base"
check "a different tree stops the push" '[ "$code" != 0 ] && [ "$head" = "$base" ]'
run VERIFY_EXIT=1
check "failed checks stay red and visible with Issues off" '[ "$code" != 0 ] && [ "$head" = "$base" ] && [ ! -s issues ] && grep -q verify summary && grep -q "$RUN_URL" summary'
for change in edit commit; do
  run CHANGE="$change"
  check "an extra $change during verification stops the push" '[ "$code" != 0 ] && [ "$head" = "$base" ] && [ -e "verified-$change" ] && grep -q "Failed step: verify" summary'
done
run VERIFY_EXIT=1 HAS_ISSUES=true
check "a blocked sync reports when Issues is on" '[ "$code" != 0 ] && [ "$head" = "$base" ] && grep -q "^issue create " issues'
run VERIFY_EXIT=1 HAS_ISSUES=true OPEN_ISSUE=12
check "a new failure updates the open issue" '[ "$code" != 0 ] && grep -q "^issue comment 12 " issues'
run VERIFY_EXIT=1 HAS_ISSUES=true OPEN_ISSUE=12 LAST_REPORT="$(cat summary)"
check "the same failure stays red without a duplicate comment" '[ "$code" != 0 ] && grep -q "^issue view 12 " issues && ! grep -q "^issue comment " issues'
git clone -q origin checked-out
git -C checked-out config receive.denyCurrentBranch refuse
fixture_remote=checked-out run
check "a rejected push fails the run" '[ "$code" != 0 ] && [ "$head" = "$base" ] && grep -q "Failed step: push" summary'
git clone --bare -q origin moved
cat > moved/hooks/post-receive <<'HOOK'
#!/bin/bash
read -r old new ref
git update-ref "$ref" "$old" "$new" && touch "$HOME/changed-remote"
HOOK
chmod +x moved/hooks/post-receive
fixture_remote=moved run
check "main moving after an accepted push fails the run" '[ -e changed-remote ] && [ "$code" != 0 ] && [ "$head" = "$base" ] && grep -q "Failed step: push" summary'
: > checks
run
check "only the verified release lands with Issues off" '[ "$code" = 0 ] && [ ! -s issues ] && [ "$(cat checks)" = verify ] && [ "$(git -C origin rev-parse main^2)" = "$release" ] && [ "$(git -C origin rev-parse main^{tree})" = "$tree" ]'
landed=$head
run
check "a repeat skips the merge and scripts/verify.sh" '[ "$code" = 0 ] && [ "$head" = "$landed" ] && [ "$(cat checks)" = verify ] && [ ! -s issues ]'
run HAS_ISSUES=true OPEN_ISSUE=12
check "current release closes a blocked issue when enabled" '[ "$code" = 0 ] && [ "$head" = "$landed" ] && grep -q "^issue close 12 " issues'
run TREE="$base"
check "already current still checks the tree" '[ "$code" != 0 ] && [ "$head" = "$landed" ]'
