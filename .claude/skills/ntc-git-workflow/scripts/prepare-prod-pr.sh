#!/usr/bin/env bash
# prepare-prod-pr.sh — stage an OVERLAY-STRIPPED branch on the fork and emit a plain compare
# link plus a copy-paste PR title and markdown body for a fork -> prod (NascentTranscriptionCore) PR.
#
# The human opens/merges PRs on github.com; the agent is read-only on prod and NEVER opens
# the prod PR itself. This produces:
#   1. a clean, overlay-free branch pushed to the fork (so prod has something to compare to),
#   2. a plain compare URL (opens the PR form at the right base/head — no query-string stuffing), and
#   3. a paste-ready PR title + fenced markdown body to copy into the form.
# The human opens the link -> pastes title+body -> reviews the diff -> "Create pull request" -> merges.
#
# Why overlay-stripped: prod stays overlay-free (NTC-017). The fork carries the `.claude/`
# management overlay on every branch; this removes it (+ the marked CLAUDE.md block, + macOS
# AppleDouble cruft) at the branch tip, so the cross-fork THREE-DOT diff GitHub shows
# (base...head) is the real code change only. (The branch's commit *list* may still include
# the overlay-adding commits; use GitHub "Squash and merge" for pristine prod history, or build
# the branch on the cluster where you can squash onto prod/main directly.)
#
# This is the WEB counterpart to scripts/upstream-diff.sh (which emits a cluster-applied patch).
#
# Usage:
#   prepare-prod-pr.sh <fork-repo-dir> [options]
# Options:
#   --from <ref>        source feature ref to propagate (default: current HEAD of the repo dir)
#   --branch <name>     name for the clean branch to push (default: upstream/<topic-from-source>)
#   --base <branch>     prod base branch for the compare (default: the fork's default branch,
#                       which mirrors prod — master vs main differs per repo)
#   --prod-org <org>    upstream org (default: $NTC_UPSTREAM_ORG or NascentTranscriptionCore)
#   --fork-org <org>    fork org for the head ref (default: $NTC_FORK_ORG or ntc-agnt)
#   --title <str>       PR title (default: the source tip commit subject)
#   --body-file <file>  PR body markdown (default: an auto body from the branch's commits;
#                       generate a fuller one with scripts/ntc-prbody.sh and pass it here)
#   --keep-changelog    keep .claude/ntc-changelog.md in the clean branch (default: strip it)
#   --no-push           build the clean branch locally but do not push (prints what it would do)
# Run in a cloud session (pushes to the fork = origin) or on the cluster (origin = the fork remote).
set -euo pipefail

DEST="${1:?usage: prepare-prod-pr.sh <fork-repo-dir> [--from REF] [--branch NAME] [--base BR] [--title T] [--body-file F] [--keep-changelog] [--no-push]}"
shift
FROM=""; CLEAN_BR=""; BASE=""; PROD_ORG="${NTC_UPSTREAM_ORG:-NascentTranscriptionCore}"
FORK_ORG="${NTC_FORK_ORG:-ntc-agnt}"; TITLE=""; BODY_FILE=""; KEEP_CL=0; PUSH=1
while [ $# -gt 0 ]; do
  case "$1" in
    --from) FROM="$2"; shift 2 ;;
    --branch) CLEAN_BR="$2"; shift 2 ;;
    --base) BASE="$2"; shift 2 ;;
    --prod-org) PROD_ORG="$2"; shift 2 ;;
    --fork-org) FORK_ORG="$2"; shift 2 ;;
    --title) TITLE="$2"; shift 2 ;;
    --body-file) BODY_FILE="$2"; shift 2 ;;
    --keep-changelog) KEEP_CL=1; shift ;;
    --no-push) PUSH=0; shift ;;
    *) echo "prepare-prod-pr: unknown arg '$1'" >&2; exit 2 ;;
  esac
done
[ -d "$DEST/.git" ] || { echo "prepare-prod-pr: '$DEST' is not a git repo" >&2; exit 2; }
DEST="$(cd "$DEST" && pwd)"; NAME="$(basename "$DEST")"
git() { command git -C "$DEST" "$@"; }

# Resolve the source ref and the fork's default branch (the compare base, unless --base given).
[ -n "$FROM" ] || FROM="$(git rev-parse --abbrev-ref HEAD)"
FROM_SHA="$(git rev-parse --verify "$FROM")"
FORKDEF="$(git symbolic-ref -q --short refs/remotes/origin/HEAD 2>/dev/null | sed 's#^origin/##')" || true
[ -n "$FORKDEF" ] || FORKDEF="$(command git ls-remote --symref "$(git remote get-url origin)" HEAD 2>/dev/null | awk '/^ref:/{sub("refs/heads/","",$2);print $2}')"
[ -n "$FORKDEF" ] || FORKDEF=main
[ -n "$BASE" ] || BASE="$FORKDEF"

# Default clean-branch name: upstream/<topic>, topic derived from the source branch.
if [ -z "$CLEAN_BR" ]; then
  topic="$(echo "$FROM" | sed -E 's#^(refs/heads/)?(origin/)?(claude/)?##; s#[^A-Za-z0-9._/-]#-#g')"
  [ -n "$topic" ] && [ "$topic" != "$FORKDEF" ] || topic="$NAME-sync"
  CLEAN_BR="upstream/${topic}"
fi

# Build a cleaned copy of the source tree in a throwaway worktree (mirrors upstream-diff.sh).
WT="$(mktemp -d)"; trap 'command git -C "$DEST" worktree remove --force "$WT" >/dev/null 2>&1 || true; rm -rf "$WT"' EXIT
git worktree add -q --detach "$WT" "$FROM_SHA"
w() { command git -C "$WT" "$@"; }

OVERLAY=(.claude/skills .claude/reference .claude/ntc-ecosystem.md .claude/ntc-coding-style.md .claude/ntc-todo.md .claude/ntc-stub.json .claude/README-ntc.md '.claude/ntc-brief-*.md' REVIEW.md)
[ "$KEEP_CL" -eq 1 ] || OVERLAY+=(.claude/ntc-changelog.md)
w rm -r -q --ignore-unmatch "${OVERLAY[@]}" >/dev/null 2>&1 || true
# AppleDouble / macOS cruft.
find "$WT" -name '._*' -o -name '.DS_Store' 2>/dev/null | while read -r f; do w rm -q -f --ignore-unmatch "${f#"$WT"/}" >/dev/null 2>&1 || true; done

# Strip the marked CLAUDE.md block, preserving any real content (same rule as upstream-diff.sh).
if [ -f "$WT/CLAUDE.md" ]; then
  sed -i '/<!-- BEGIN NTC ECOSYSTEM CONTEXT/,/<!-- END NTC ECOSYSTEM CONTEXT (generated) -->/d' "$WT/CLAUDE.md"
  # Keep CLAUDE.md only if real content survives stripping the block + the stub H1; a stub-only
  # file means prod had no real CLAUDE.md (a real one would leave content), so drop it. (We can't
  # check prod directly from a cloud session; this content test is equivalent and prod-free.
  # Edge case: if prod genuinely has its own CLAUDE.md, review the compare for a spurious deletion
  # — or build on the cluster with scripts/upstream-diff.sh, which can see upstream.)
  if sed "/^# ${NAME}\$/d" "$WT/CLAUDE.md" | grep -q '[^[:space:]]'; then
    w add CLAUDE.md
  else
    w rm -q -f --ignore-unmatch CLAUDE.md >/dev/null 2>&1 || true
  fi
fi

if [ -z "$(w status --porcelain)" ]; then
  echo "prepare-prod-pr: note — no overlay/cruft found to strip on $FROM (branch already clean)" >&2
else
  w -c user.email=ntc@local -c user.name=ntc commit -q --no-verify -m "code-only: strip ntc-agnt management overlay for prod PR"
fi
CLEAN_SHA="$(w rev-parse HEAD)"

# Defaults for title/body.
[ -n "$TITLE" ] || TITLE="$(git log -1 --format=%s "$FROM_SHA")"
if [ -n "$BODY_FILE" ]; then
  BODY="$(cat "$BODY_FILE")"
else
  range=""; git rev-parse -q --verify "origin/$FORKDEF" >/dev/null 2>&1 && \
    [ "$(git rev-parse "origin/$FORKDEF")" != "$FROM_SHA" ] && range="origin/$FORKDEF..$FROM_SHA"
  BODY="## Summary
<!-- what & why (1-2 lines) -->

## Changes
$( [ -n "$range" ] && git log --format='- %s' "$range" || git log -1 --format='- %s' "$FROM_SHA" )

## Testing
<!-- what was validated; cluster run pending? -->

## Affects results: <yes|no>"
fi

# Push the clean branch to the fork.
if [ "$PUSH" -eq 1 ]; then
  w branch -f "$CLEAN_BR" "$CLEAN_SHA"
  for i in 1 2 3 4; do
    command git -C "$WT" push -q -f origin "refs/heads/$CLEAN_BR:refs/heads/$CLEAN_BR" 2>/dev/null && { pushed=1; break; } || sleep $((i*3))
  done
  [ "${pushed:-0}" -eq 1 ] && echo "pushed clean branch: $CLEAN_BR -> origin  (${CLEAN_SHA:0:9})" || { echo "prepare-prod-pr: PUSH FAILED for $CLEAN_BR" >&2; exit 4; }
else
  echo "[--no-push] clean branch built at ${CLEAN_SHA:0:9}; would push as $CLEAN_BR"
fi

# Emit a plain compare link + a paste-ready PR title and markdown body (no query-string stuffing).
COMPARE_URL="https://github.com/${PROD_ORG}/${NAME}/compare/${BASE}...${FORK_ORG}:${NAME}:${CLEAN_BR}?expand=1"

echo
echo "=== compare link (fork -> prod) — opens the PR form at the right base/head ==="
echo "$COMPARE_URL"
echo
echo "=== PR title (copy) ==="
echo "$TITLE"
echo
echo "=== PR body (copy the block between the fences) ==="
echo '```markdown'
printf '%s\n' "$BODY"
echo '```'
echo
echo "Next: open the link, paste the title + body, review the diff, Create pull request, then review+merge."
echo "Agent does NOT open or merge the prod PR (read-only on prod); prod master is human-merge-only."
