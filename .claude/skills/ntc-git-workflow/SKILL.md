---
name: ntc-git-workflow
description: >
  Use for any NTC git/GitHub work — staging a branch, pushing to the fork, deciding what's
  allowed where (cloud vs cluster), writing a PR title+body to paste into GitHub, or
  troubleshooting repo state and merges on the cluster. The human tests and opens/merges PRs
  through the GitHub UI; the agent stages clean branches and WALKS THE HUMAN THROUGH cluster
  git commands to diagnose state and resolve merges. Knows the two-remote topology
  (prod = NascentTranscriptionCore, agent = ntc-agnt fork), where 403s happen, and that prod
  stays overlay-free. Aliases: git, github, stage branch, push, commit, open PR, pull request,
  PR body, PR title, compare link, prod PR, propagate to prod, merge conflict, reconcile,
  diverged, fork sync, sync fork, resync fork, update fork from prod, repo state, version tag,
  versioning, tag scheme, propose version, git help.
---

# NTC git / GitHub workflow

## Topology (two remotes)
- **`prod`** = `NascentTranscriptionCore/<repo>` — canonical/production. **The human tests here
  and opens/merges PRs through the GitHub UI.** Kept **overlay-free**.
- **`agent`** = `ntc-agnt/<repo>` — the fork. Agents push `claude/<topic>` branches here; it
  carries the `.claude/` management overlay on its default branch.
- **Cluster** clone has **both** remotes. **Cloud session** has only the fork (as `origin`);
  `prod` is out of scope.

## What's allowed where (don't fight 403s) — detail in `reference/permissions.md`
Cloud sessions can commit + push/fetch the **agent** fork and use `gh api` REST on it.
**Blocked in cloud (route to the cluster/human, never retry):** deleting a remote branch,
changing repo settings (default branch), cross-fork compare, reading/pushing **prod**,
opening an agent→prod PR, `gh` GraphQL/porcelain. On the cluster the human has full git+gh.

## Workflow 1 — stage a branch (the rote path)
Run `scripts/ntc-stage.sh` (reads the commit message, incl. this session's footer, from stdin):
it guards against committing on a default branch, **strips AppleDouble/macOS cruft**
(`._*`, `.DS_Store`) and gitignores it, commits, and pushes to `agent`/`origin` with retry.
- **Commit footer:** keep the full attribution footer (`Co-Authored-By:` + `Claude-Session:`)
  on the **commit**. (The PR body does NOT get the session URL — see Workflow 2.)
- After pushing, append a dated line to `.claude/ntc-changelog.md` (the agent→EO channel).

## Workflow 2 — PR title + body for the GitHub UI (you don't open the PR)
The human opens/merges PRs in the browser, so the deliverable is **paste-ready text**. Run
`scripts/ntc-prbody.sh [base]` to gather the commits + diffstat, then present a fenced block:

````
**Title:** <conventional prefix>: <concise topic>

```markdown
## Summary
<1–2 lines: what & why>

## Changes
- <bullet per meaningful change>

## Testing
<what was validated — e.g. slurmless e2e green off-cluster; cluster run pending>

## Affects results: <yes|no>
```
````
Rules: **omit the Claude-Session URL** from the PR body; mirror a repo PR template if one
exists (none do today); for an **agent→prod** PR confirm the diff is **overlay-free and
AppleDouble-free** (Workflow 4).

## Workflow 3 — diagnose repo state & troubleshoot merges on the cluster (the core)
When a merge or sync goes sideways, **walk the human through commands and interpret the
output** — don't guess. The full decision tree is in `reference/merge-troubleshooting.md`.
First moves, always:
```bash
git status -sb && git remote -v
git fetch --all
git log --oneline --left-right --graph prod/main...agent/main   # < prod-only | > fork-only
git branch -vv
```
Then branch to: merge-conflict resolution · fork↔prod divergence (resync with `sync-from-prod.sh`
/ Workflow 6 — merge prod into the fork, overlay stays fork-only — **never** `git reset --hard`
blind or the GitHub "Sync fork" button)
· "is my change upstream?" (`git branch --contains`, `git log prod/main..agent/main -- <file>`)
· AppleDouble cruft in `status`/`diff` (clean it). Hand the human exact commands; read back
their output before the next step.

## Workflow 4 — propagate code agent → prod (overlay-stripped)
Prod stays overlay-free, so **never** merge/PR a whole fork branch to prod (it would drag the
`.claude/` overlay + AppleDouble). The agent is **read-only on prod**: it prepares a clean branch
and hands the human a ready link; **the human opens AND merges the prod PR in the UI.** Two routes:

- **Web-streamlined (preferred) — `scripts/prepare-prod-pr.sh <fork-dir>`** (ships with this skill):
  strips the overlay (+ the marked `CLAUDE.md` block + AppleDouble) at the branch tip, pushes a
  clean `upstream/<topic>` branch to the fork, and prints a **plain compare link**
  (`https://github.com/NascentTranscriptionCore/<repo>/compare/<base>...ntc-agnt:<repo>:<clean>?expand=1`)
  plus a **copy-paste PR title and fenced markdown body**. The human opens the link → pastes
  title+body → reviews the diff → **Create pull request** → merges. Pass `--title/--body-file`
  (from Workflow 2 / `ntc-prbody.sh`) for a full body; `--base` if prod's default isn't the fork's.
  The cross-fork **three-dot** diff is overlay-free; for pristine prod *history* use GitHub **Squash and merge**.
- **Cluster patch — `scripts/upstream-diff.sh <fork-dir> --from upstream/main`** (meta-repo script):
  emits an overlay-stripped patch to `git apply` on a prod checkout when you'd rather build the
  branch on the cluster (e.g. squashed onto `prod/main`).

**Prod protection (human-configured; see BACKLOG NTC-034).** Prod master/main is hard-protected:
require PR + your approving review + "do not allow bypass" + restrict who can merge → you. Add the
required status check from `reference/prod-overlay-guard.yml` so any PR that still carries overlay
or AppleDouble files is blocked automatically. The agent cannot merge prod (read-only) *and* cannot
satisfy the review (it authors the PR; GitHub forbids self-approval).

## Workflow 5 — version tagging (NTC-016): you PROPOSE, the human TAGS
Significant tool states get informal **annotated git tags** `vMAJOR.MINOR` on the **canonical NTC**
repo. **The agent never creates or pushes tags** (read-only on prod; tagging is a human action after
merge) — it proposes the version in the PR. Full scheme: meta-repo `docs/version-tagging-proposal.md`;
repo-specific state (current tag, in-flight mapping) lives in that fork's `.claude/ntc-brief-versioning.md`.

**The rule (results-oriented — "could this change the data?"):**
- **MAJOR** (`x.0`→`(x+1).0`): results **can** change — algorithm/params/defaults, reference or layout
  handling, an underlying-tool upgrade that changes output, a wrong-output fix.
- **MINOR** (`x.y`→`x.(y+1)`): results **unchanged** — refactor, logging/provenance, portability/config,
  perf, **byte-identical tool swap**, docs, crash-only fix.
- No tag: typos/comments/whitespace. **Unsure → MAJOR.**

**Per-PR procedure:**
```bash
git describe --tags --always prod/main      # current version, e.g. v2.0 or v2.0-7-gabc1234
```
Classify your change → compute the next version (MAJOR → `v3.0`; MINOR → `v2.1`) → add a line to the
**PR body** and a note to `.claude/ntc-changelog.md`:
```
Proposed version: vX.Y — affects results: yes|no — <one-line summary>
```
The human then creates it on canonical NTC: `git tag -a vX.Y <merged-sha> -m "<summary>; affects results: …"`
+ `git push prod vX.Y`. Optional runtime provenance = the shared `ntc_version.{sh,R,py}` stamping block
(`ntc_env:claude/add-version-stamp`); wire `ntc_log_version` only if already editing the driver setup.

## Workflow 6 — resync the fork FROM prod (overlay-safe; replaces "Sync fork")
After a feature merges to prod, bring prod's new code into the fork's `main` **without losing the
overlay**. The overlay is a **persistent additive delta** (new files + a fenced `CLAUDE.md` block,
disjoint from all prod code) that lives only on the fork — so the two directions use different tools:
**prod → fork = merge (overlay kept); fork → prod = strip (Workflow 4).** The overlay never flows up.

**Never use the GitHub "Sync fork" button.** On a diverged branch (the fork always is — it carries the
overlay) its only action is *discard N commits and force to upstream*, which **deletes the overlay**.

Instead: `scripts/sync-from-prod.sh [repo-dir]` — merges `prod/<branch>` into the fork's `<branch>`,
keeps the overlay, and pushes. It auto-detects the `prod` (NascentTranscriptionCore) and fork
(ntc-agnt) remotes, no-ops if already in sync, aborts on conflict (nothing pushed), and refuses to
push if the overlay isn't present after the merge. **Run it where prod is reachable — the cluster
clone** (both remotes); in a cloud session prod is out of scope, so it detects no prod remote and
tells you to run on the cluster (`--dry-run` to preview; `--branch` for a non-`main` branch).

## Guardrails (nevers)
Never commit on a default branch (use `claude/<topic>`) · never open/attempt an agent→prod PR
from a cloud session · never whole-branch merge/PR to prod (overlay + AppleDouble leak) ·
never the GitHub "Sync fork" button (it discards the overlay — use `sync-from-prod.sh`, Workflow 6)
or a blind `git reset --hard` ·
**never clone, commit, or push to `slurmless_smartSlurm_testing` (archived/deprecated) — the harness
lives in-tree at `smartSlurm/development_sandbox/` on `master`; drop any stale clone and the matching
setup-script line** ·
**never create or push git tags — propose the version in the PR; the human tags on canonical NTC** ·
never retry a policy 403/400 — route it to the cluster/human · always strip AppleDouble ·
commit footer carries the session URL, the PR body does not ·
**never create a branch/PR without first checking open branches + PRs (`git ls-remote`, `gh api
…/pulls`) for overlapping work — claim non-trivial work with a line in `ntc-changelog.md`; a repo's
code/PRs belong to its specialist, the `.claude/` overlay to EO (NTC-035).**
