# GitHub permission / 403 matrix (NTC)

The cloud session reaches GitHub through a policy proxy scoped to the **ntc-agnt forks + the
meta-repo**. The cluster has the human's full `git` + `gh`. Authoritative current scope = the
session's system prompt; environment specifics = `read_documentation github.access`.

| Operation | Cloud session | Cluster |
|---|---|---|
| commit / push / fetch on **agent** (ntc-agnt) fork | ✅ | ✅ |
| `gh api` REST read/write on an in-scope fork | ✅ | ✅ |
| fork-internal PR (agent branch → agent default) | ✅ (via `gh api`) | ✅ |
| **delete a remote branch** (`git push --delete`) | ❌ 403 (ref-deletion policy) | ✅ |
| **repo settings** (default branch: `gh api -X PATCH … default_branch`) | ❌ 403 "settings writes not permitted" | ✅ (or UI) |
| **cross-fork compare** (`compare/base...owner:head`) | ❌ 400 "cross-fork selectors not permitted" | ✅ |
| read / push **prod** (NascentTranscriptionCore) | ❌ 403 "not enabled for this session" | ✅ |
| open **agent→prod** PR | ❌ (prod out of scope) → hand title/body to the human | ✅ (human does it in the UI) |
| `gh pr` / `gh issue` porcelain, `gh` GraphQL | ❌ refused → use `gh api` REST | ✅ |

**Rule:** never retry a policy 403/400 in a cloud session — it's a hard boundary, not a flake.
Normal pushes to the fork still work; only the rows marked ❌ are blocked. Route those to the
cluster or the human (who manages PRs/merges in the GitHub UI anyway).

`add_repo` can attach another in-scope repo to a cloud session, but it **refuses a same-named
repo** that would collide with one already checked out — to read `prod` from a session, start a
new session with it as a source, or just work on the cluster.

**Getting code into prod (the model — see BACKLOG NTC-034).** The agent never opens or merges a
prod PR; it stays **read-only on prod**. To propagate, run `scripts/prepare-prod-pr.sh` — it pushes
an overlay-stripped `upstream/<topic>` branch to the fork and emits a **plain cross-fork compare
link** (plus a paste-ready PR title + markdown body) the human opens in the browser (the
`compare/base...owner:head` 400 above is the *agent* calling the API from the session; the *human's
browser* opens cross-fork PRs fine). Prod master/main
is hard-protected (require PR + human review + no bypass + merge restricted to the human), with the
`reference/prod-overlay-guard.yml` required check as the automatic overlay backstop.
