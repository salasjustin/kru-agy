#!/bin/bash
# Run in the workflow's fresh checkout of the fork's main branch.
set -euo pipefail

[[ $TAG =~ ^v[0-9]+\.[0-9]+\.[0-9]+$ && $SHA =~ ^[0-9a-f]{40}$ && $TREE =~ ^[0-9a-f]{40}$ ]] ||
  { echo "Expected vX.Y.Z, a full commit SHA and a full tree ID" >&2; exit 1; }

finish() {
  local rc=$? issue last body
  if ((rc)); then
    body=$(printf 'Upstream sha: `%s`\n\nFailed step: %s\n\nRelease: %s\n\nRun: %s' "$SHA" "$step" "$TAG" "$RUN_URL")
    echo "$body" >> "$GITHUB_STEP_SUMMARY"
  else
    printf 'Release: %s\n\nUpstream commit: %s\n\nFork main: %s\n' "$TAG" "$SHA" "$(git rev-parse HEAD)" >> "$GITHUB_STEP_SUMMARY"
  fi
  [[ $HAS_ISSUES == true ]] || exit "$rc"

  # If issue cleanup fails after a push, the run fails but the release stays on main.
  issue=$(gh issue list --state open --search 'Upstream sync blocked in:title' \
    --json number,title --jq 'map(select(.title == "Upstream sync blocked"))[0].number // empty')
  if ((rc == 0)); then
    if [[ -n $issue ]]; then gh issue close "$issue" --comment "Synced with $TAG ($SHA)."; fi
  elif [[ -z $issue ]]; then
    gh issue create --title 'Upstream sync blocked' --body "$body"
  else
    # The first report is the issue body. Ignore maintainer replies when checking for duplicates.
    last=$(gh issue view "$issue" --json body,comments \
      --jq '([.comments[].body | select(startswith("Upstream sha: "))] | last) // .body // ""')
    if ! grep -qxF "Upstream sha: \`$SHA\`" <<< "$last" || ! grep -qxF "Failed step: $step" <<< "$last"; then
      gh issue comment "$issue" --body "$body"
    fi
  fi
  exit "$rc"
}

step=release
trap finish EXIT
published=$(gh release view "$TAG" -R ap-justin/kru --json tagName,isDraft,isPrerelease,publishedAt \
  --jq 'select(.publishedAt and (.isDraft or .isPrerelease | not)) | .tagName')
[[ $published == "$TAG" ]] || { echo "$TAG is not a published stable release"; exit 1; }

step=fetch
git fetch --no-tags https://github.com/ap-justin/kru "refs/tags/$TAG"
[[ $(git rev-parse 'FETCH_HEAD^{commit}') == "$SHA" && v$(git show "$SHA:VERSION") == "$TAG" ]] ||
  { echo "Release tag, commit and VERSION must agree"; exit 1; }

step=merge
if git merge-base --is-ancestor "$SHA" HEAD; then
  echo "main already contains $SHA"
  current=true
else
  git config user.name 'github-actions[bot]'
  git config user.email '41898283+github-actions[bot]@users.noreply.github.com'
  git config merge.ours.driver true
  git merge --no-ff "$SHA" -m "Merge upstream release $TAG"
  current=false
fi

step=tree
merged=$(git rev-parse HEAD)
actual=$(git rev-parse 'HEAD^{tree}')
[[ $actual == "$TREE" ]] || { echo "Tree is $actual, expected $TREE"; exit 1; }
[[ v$(cat VERSION) == "$TAG" ]] || { echo "Fork version does not match $TAG"; exit 1; }
if $current; then exit 0; fi

# Push only the commit we checked. A workflow token push does not start verify.yml.
step=verify
bash scripts/verify.sh
changes=$(git status --porcelain)
[[ -z $changes && $(git rev-parse HEAD) == "$merged" ]] || { echo "Checks changed the checkout"; exit 1; }

step=push
git push origin "$merged:refs/heads/main"
remote=$(git ls-remote origin refs/heads/main)
[[ ${remote%%[[:space:]]*} == "$merged" ]] || { echo "Remote main does not match $merged"; exit 1; }
