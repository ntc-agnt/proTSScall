#!/usr/bin/env bash
# sync-from-prod.sh — overlay-SAFE resync of the ntc-agnt fork's main FROM prod.
#
# Replaces the GitHub "Sync fork" button. On a diverged branch that button's only action is
# "discard N commits and fast-forward to upstream" — which DELETES the fork's overlay commits
# (.claude/*, REVIEW.md, the CLAUDE.md block). This instead MERGES prod/<branch> INTO the fork's
# <branch>, bringing prod's new code in while KEEPING the overlay, then pushes.
#
# Why a merge is always clean: the overlay is additive (new files + a fenced CLAUDE.md block),
# disjoint from every code file prod changes — so prod code + overlay never collide.
#
# WHERE IT RUNS: anywhere prod is reachable as a git remote — i.e. the cluster clone (which has
# both `prod` and `agent`/`origin`). In a cloud session prod is usually out of scope; the script
# detects a missing prod remote and tells you to run it on the cluster (it changes nothing then).
#
# It never force-pushes, never resets, and aborts (leaving nothing pushed) if the merge conflicts
# or if the overlay somehow isn't present after the merge.
#
# Usage:
#   sync-from-prod.sh [repo-dir] [options]
# Options:
#   --branch <name>        branch to sync on both sides (default: main)
#   --prod-remote <name>   remote pointing at NascentTranscriptionCore (default: auto-detect, then 'prod')
#   --fork-remote <name>   remote pointing at ntc-agnt (default: auto-detect, then 'origin')
#   --dry-run              fetch + show what WOULD merge; make no commit and no push
set -euo pipefail

DIR="."; BRANCH="main"; PROD_REMOTE=""; FORK_REMOTE=""; DRY=0
while [ $# -gt 0 ]; do
  case "$1" in
    --branch) BRANCH="$2"; shift 2 ;;
    --prod-remote) PROD_REMOTE="$2"; shift 2 ;;
    --fork-remote) FORK_REMOTE="$2"; shift 2 ;;
    --dry-run) DRY=1; shift ;;
    -*) echo "sync-from-prod: unknown arg '$1'" >&2; exit 2 ;;
    *) DIR="$1"; shift ;;
  esac
done
[ -d "$DIR/.git" ] || { echo "sync-from-prod: '$DIR' is not a git repo" >&2; exit 2; }
DIR="$(cd "$DIR" && pwd)"
git() { command git -C "$DIR" "$@"; }

detect() { git remote -v | awk -v pat="$1" '$0 ~ pat && /\(fetch\)/ {print $1; exit}'; }
[ -n "$PROD_REMOTE" ] || PROD_REMOTE="$(detect NascentTranscriptionCore)"; [ -n "$PROD_REMOTE" ] || PROD_REMOTE="$(detect '/prod ')"
[ -n "$FORK_REMOTE" ] || FORK_REMOTE="$(detect 'ntc-agnt')"; [ -n "$FORK_REMOTE" ] || FORK_REMOTE="origin"

# prod must be reachable (it isn't in a cloud session).
if [ -z "$PROD_REMOTE" ] || ! git remote get-url "$PROD_REMOTE" >/dev/null 2>&1; then
  echo "sync-from-prod: no prod remote (NascentTranscriptionCore) found in this clone." >&2
  echo "  Run this on the cluster clone (which has both 'prod' and 'agent'/'origin'), or add prod" >&2
  echo "  as a remote first. Cloud sessions can't reach prod — nothing was changed." >&2
  exit 3
fi
git remote get-url "$FORK_REMOTE" >/dev/null 2>&1 || { echo "sync-from-prod: fork remote '$FORK_REMOTE' not found" >&2; exit 2; }
echo "sync-from-prod: prod='$PROD_REMOTE'  fork='$FORK_REMOTE'  branch='$BRANCH'"

git fetch -q "$PROD_REMOTE" "$BRANCH" || { echo "sync-from-prod: cannot fetch $PROD_REMOTE/$BRANCH" >&2; exit 3; }
PROD_TIP="$(git rev-parse FETCH_HEAD)"
git fetch -q "$FORK_REMOTE" "$BRANCH" || { echo "sync-from-prod: cannot fetch $FORK_REMOTE/$BRANCH" >&2; exit 3; }
FORK_TIP="$(git rev-parse FETCH_HEAD)"

# Already contains prod? (prod tip is an ancestor of fork tip) -> nothing to do.
if git merge-base --is-ancestor "$PROD_TIP" "$FORK_TIP"; then
  echo "sync-from-prod: $FORK_REMOTE/$BRANCH already contains $PROD_REMOTE/$BRANCH ($(git rev-parse --short "$PROD_TIP")). Nothing to sync."
  exit 0
fi

echo "=== prod commits to merge into the fork (${PROD_REMOTE}/${BRANCH} not yet on the fork) ==="
git log --oneline "$FORK_TIP".."$PROD_TIP" | sed 's/^/  /' || true

if [ "$DRY" -eq 1 ]; then echo "[--dry-run] no merge, no push."; exit 0; fi

# Merge in a throwaway worktree so the caller's checkout/branch is never disturbed.
WT="$(mktemp -d)"; trap 'command git -C "$DIR" worktree remove --force "$WT" >/dev/null 2>&1 || true; rm -rf "$WT"' EXIT
git worktree add -q --detach "$WT" "$FORK_TIP"
w() { command git -C "$WT" "$@"; }

if ! w -c user.email=ntc@local -c user.name=ntc merge --no-edit "$PROD_TIP" >/dev/null 2>&1; then
  w merge --abort >/dev/null 2>&1 || true
  echo "sync-from-prod: MERGE CONFLICT merging $PROD_REMOTE/$BRANCH into the fork — aborted, nothing pushed." >&2
  echo "  This is rare (overlay and code are normally disjoint). Resolve by hand:" >&2
  echo "    git checkout $BRANCH && git merge $PROD_REMOTE/$BRANCH   # resolve, keep .claude/* overlay, commit" >&2
  exit 4
fi

# Safety net: the overlay MUST still be present after the merge, or we do not push.
if ! w ls-tree -r --name-only HEAD | grep -q '^\.claude/'; then
  echo "sync-from-prod: overlay (.claude/) missing after merge — refusing to push. Nothing changed." >&2
  exit 5
fi

MERGED_TIP="$(w rev-parse HEAD)"
for i in 1 2 3 4; do
  command git -C "$WT" push -q "$FORK_REMOTE" "HEAD:$BRANCH" 2>/dev/null && { pushed=1; break; } || sleep $((i*3))
done
[ "${pushed:-0}" -eq 1 ] || { echo "sync-from-prod: push to $FORK_REMOTE/$BRANCH FAILED (nothing forced)." >&2; exit 6; }

echo "sync-from-prod: merged $PROD_REMOTE/$BRANCH -> $FORK_REMOTE/$BRANCH  (${MERGED_TIP:0:9}); overlay intact."
