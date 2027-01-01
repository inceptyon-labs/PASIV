#!/usr/bin/env bash
# close-shipped-issues.sh: after a release, comment on each GitHub issue the release fixes, naming the
# version, and close the ones still open.
#
# The issues come from the commit messages between the previous release tag and HEAD: "Fixes #12",
# "Closes #12", "Resolves #12" or "Refs #12", in any case. An issue that a "Fixes #12" push already
# closed still gets the comment, so the reporter learns where the fix shipped. Pull requests are
# skipped, and so is an issue that already has this version's comment, so a re-run posts nothing twice.
#
# Usage: close-shipped-issues.sh <version> "<where it is now>" [since-ref]
#   version  the bare version, e.g. 1.0.1 (the release tag is v<version>)
#   where    a sentence for the comment, e.g. "It's on TestFlight now and reaches the App Store once
#            Apple approves it."
#   since    where the release's commits start; default: the latest v* tag other than v<version>
# Env: BUILD=<n> adds "(build <n>)" after the version. DRY_RUN=1 prints what it would do.
#
# It never fails the release that calls it: every problem is printed, and it exits 0.

set -uo pipefail

VERSION="${1:-}"
WHERE="${2:-}"
[ -n "$VERSION" ] && [ -n "$WHERE" ] || { echo "usage: close-shipped-issues.sh <version> \"<where>\" [since-ref]" >&2; exit 0; }
SINCE="${3:-$(git describe --tags --abbrev=0 --match 'v[0-9]*' --exclude "v$VERSION" HEAD 2>/dev/null || true)}"

say() { echo "issues: $*"; }
if [ -z "$SINCE" ]; then say "no earlier v* tag to start from; pass a since-ref. Nothing posted."; exit 0; fi
command -v gh >/dev/null 2>&1 || { say "gh not installed; nothing posted."; exit 0; }
# Named from origin: on its own, gh picks the "upstream" remote, which is someone else's project.
REPO=$(gh repo view "$(git remote get-url origin)" --json nameWithOwner --jq .nameWithOwner 2>/dev/null) || { say "not a GitHub repo, or gh isn't signed in; nothing posted."; exit 0; }

NUMBERS=$(git log --format=%B "$SINCE..HEAD" \
  | grep -oiE '\b(fix(e[sd])?|close[sd]?|resolve[sd]?|refs?)[: ]+#[0-9]+' \
  | grep -oE '[0-9]+$' | sort -un)
if [ -z "$NUMBERS" ]; then say "no commits since $SINCE name an issue."; exit 0; fi

MARKER="<!-- shipped:v$VERSION -->"
BODY="Fixed in **$VERSION**${BUILD:+ (build $BUILD)}. $WHERE

$MARKER"

ERR=$(mktemp); trap 'rm -f "$ERR"' EXIT
UNDONE=""
undone() { say "#$n: $1$(sed -n '1s/^/ /p' "$ERR")"; UNDONE="$UNDONE #$n"; }

for n in $NUMBERS; do
  info=$(gh api "repos/$REPO/issues/$n" --jq '[.state, (.pull_request != null)] | @tsv' 2>"$ERR") || {
    # Only a 404 means there's no such issue.
    if grep -q 'HTTP 404' "$ERR"; then say "#$n: not found, skipped."; else undone "couldn't be read, nothing posted."; fi
    continue
  }
  state=${info%%$'\t'*}; is_pr=${info##*$'\t'}
  [ "$is_pr" = "true" ] && continue
  comments=$(gh api "repos/$REPO/issues/$n/comments" --paginate --jq '.[].body' 2>"$ERR") \
    || { undone "its comments couldn't be read, nothing posted."; continue; }
  if grep -qF "$MARKER" <<<"$comments"; then
    say "#$n: already has the $VERSION comment."
    continue
  fi
  if [ "${DRY_RUN:-0}" = "1" ]; then
    say "$REPO#$n ($state): would comment$([ "$state" = "open" ] && echo " and close")."
    continue
  fi
  url=$(gh issue comment "$n" -R "$REPO" --body "$BODY" 2>"$ERR") || { undone "comment failed."; continue; }
  if [ "$state" = "open" ]; then
    gh issue close "$n" -R "$REPO" --reason completed >/dev/null && say "#$n: commented and closed: $url" || say "#$n: commented; close failed: $url"
  else
    say "#$n: commented (already closed): $url"
  fi
done
if [ -n "$UNDONE" ]; then
  say "not done:$UNDONE. Run it again once GitHub answers:"
  printf '  %s%q %q %q %q\n' "${BUILD:+BUILD=$BUILD }" "$0" "$VERSION" "$WHERE" "$SINCE"
fi
exit 0
