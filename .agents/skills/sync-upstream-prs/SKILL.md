---
name: sync-upstream-prs
description: >-
  Audit and maintain Allan's upstream pull requests across Omarchy and Aurora
  repositories, debate review suggestions and fix paths with a cross-provider
  peer before pushing or replying, refresh matching patches in omarchy-m4, and
  mirror settled upstream PRs in omarchy-m4. Use when asked to check, sync,
  update, or tend upstream PRs.
---

# Sync upstream PRs

Check Allan's pull requests in Omarchy/Aurora upstream repositories (`omacom/*`,
`aurora-silicon/*`, `joshuaswarren/omarchy-mlx`, `AsahiLinux/*`, plus any
external repo linked from `allanclempe/omarchy-m4` PRs or `patches/README.md`),
keep them mergeable and responsive to review feedback, mirror settled upstream
PRs in `allanclempe/omarchy-m4`, and report back only what requires Allan's
decision.

This skill operates on upstream PRs and their `omarchy-m4` counterparts. Leave
`omarchy-m4`-only PRs (listed under `unmatched_local_prs`) untouched.

## 1. Run the inventory

Run the helper script from the `omarchy-m4` repository root:

```bash
python3 .agents/skills/sync-upstream-prs/scripts/upstream_pr_inventory.py --format json
```

Pass `--only-repo owner/repo` or `--pr owner/repo#N` when the user narrows the
run to specific repos or PRs.

*Done when:* you have the complete JSON inventory (`mirror_actions` and
`upstream_prs`).

## 2. Mirror settled upstream PRs in `allanclempe/omarchy-m4`

Process every entry in `mirror_actions` whose `action` is not `keep_open`:

- **`auto_merge`:**
  - If `needs_conflict_resolution` is true, check out the PR branch in a clean
    worktree and merge `origin/main` only if conflicts are strictly additive
    (adjacent entries in `AGENTS.md`, `JOURNEY.md`, or `patches/README.md`);
    push, wait for `MERGEABLE`, and otherwise escalate.
  - Merge with `gh pr merge <n> --repo allanclempe/omarchy-m4 --merge`.
- **`auto_merge_and_retarget`:**
  - Resolve additive conflicts if needed, merge with
    `gh pr merge <n> --repo allanclempe/omarchy-m4 --merge`, then immediately
    retarget each PR in `retarget_prs` to `main`:
    `gh pr edit <child> --repo allanclempe/omarchy-m4 --base main`.
  - After retargeting, re-check whether the newly promoted `stack_bottom` child
    is itself settled upstream and eligible to mirror in the same pass.
- **`auto_close`:**
  - Leave a one-line comment citing the closed upstream PR URL (no AI
    attribution), then run `gh pr close <n> --repo allanclempe/omarchy-m4`.
- **`verify_then_merge` / `verify_then_close`** (`cited` body/comment mentions
  or `inferred` title matches without a structured upstream link):
  - Inspect both PRs' changed files and diffs. If they unambiguously implement
    the exact same change, follow the matching merge/retarget/close path above;
    if any doubt remains, escalate instead of guessing.
- **`escalate_*`** (`escalate_draft_local`, `escalate_local_ci_failing`,
  `escalate_unverified_refs`, `escalate_non_author_upstream`,
  `escalate_mid_stack`, `escalate_stack_bottom_close`,
  `escalate_mixed_upstream`, `escalate_ambiguous_match`):
  - Leave the `omarchy-m4` PR untouched and add it to **Needs your decision**.

*Done when:* every settled `omarchy-m4` PR is merged, closed, or queued for
decision.

## 3. Tend every open upstream PR

Before editing, pushing, or commenting on any upstream repository, read
[`references/repo-rules.md`](references/repo-rules.md) and inspect the target
repository's own `AGENTS.md`, `CONTRIBUTING.md`, and `.github/` policies. When
any ready upstream PR has review suggestions or comments, changes requested, a
non-trivial CI failure, a substantive rebase conflict, or any non-mechanical
edit or public reply, also read
[`references/peer-debate.md`](references/peer-debate.md) before touching that
PR.

Work in a clean scratch clone/worktree (e.g. under `mktemp -d`), pushing fixes
to the PR's `head_repo` and `head_ref` (`--force-with-lease` after rebases).
Never dirty the user's current checkout.

### Draft upstream PRs (`is_draft: true`)

- If `conflicts` or `behind` (where base commits touch the PR's files): rebase
  onto `origin/<base_ref>`. If the rebase resolves cleanly and local checks
  pass, push with `--force-with-lease`; if conflicts are substantive, escalate.
- Surface any CI failures or review comments in the report, without marking the
  PR ready for review and without posting replies unless the user asked.

### Ready upstream PRs (`is_draft: false`)

For each PR with non-empty `needs_attention`:

- **Mechanical clean rebase only** (`conflicts` or `behind` where base commits
  touch the PR's files, with zero substantive conflicts, no review feedback,
  and no CI failures): rebase onto `origin/<base_ref>`, verify local checks,
  and push with `--force-with-lease` without invoking peer debate. Note
  infrastructure-only CI flakes without churning commits.
- **Review feedback, CI failures, substantive conflicts, or any non-mechanical
  edit/reply:** follow [`references/peer-debate.md`](references/peer-debate.md):
  1. **Seat and probe the cross-provider peer once per run:** pair with Claude
     Opus when running on Gemini/OpenAI, or Gemini Neon when running on Claude
     (never your own provider). If unreachable, skip peer-gated writes and
     escalate those items with the probe failure reason.
  2. **Prepare and run independent Round 1:** rebase cleanly first if there are
     no substantive conflicts (do not push yet). Inspect failed CI logs
     (`gh run view <run-id> --repo <repo> --log-failed`), substantive
     conflicts, `unresolved_threads`, `changes_requested_reviews`,
     `unanswered_review_comments` (`COMMENTED` review bodies), and
     `unanswered_comments`. Assign stable item IDs (`I1`, `I2`, ...) and send a
     neutral Round-1 brief while checking every item against the code yourself
     (never edit while the peer reads). For a single-path CI/lint fix with no
     review feedback, fix and verify locally and go straight to item 4 below
     (pre-push cross-check).
  3. **Debate open items to consensus:** merge Round 1 into the ledger. Items
     with matching verdict (`fix`, `push_back`, `no_action`) and compatible
     concrete path backed by verified code evidence settle immediately; valid
     human-decision grounds (scope/design beyond PR, upstream-policy stance,
     live hardware verification, closing/splitting PR, ambiguous conflict)
     settle as `escalate`. Debate remaining open items on the resumed peer
     session (up to 3 rounds; 5 for security, permissions, data loss,
     concurrency, kernel/hardware safety, or IP policy) until verified code
     evidence settles each item or the budget expires (`deadlock` → escalate
     with both sides). Hold coupled edits/replies if an escalated or deadlocked
     item could redesign, split, or close the PR.
  4. **Implement, verify, and run pre-push cross-check:** apply settled `fix`
     items, run the upstream repo's tests and linters, commit cleanly, and
     draft the exact public replies and thread-resolution plan. Resume the peer
     session with `git diff <before-sha>..HEAD`, check results, and drafted
     replies; push and post only after `approved: true` with zero blocking
     findings (at most 1 re-check after fixing or refuting a blocking finding;
     otherwise hold and escalate).
  5. **Reply and resolve (keep debate private):** post concise, evidence-backed
     replies following [`references/repo-rules.md`](references/repo-rules.md) —
     never mention the peer debate, model names, rounds, or AI attribution in
     commits, PR descriptions, or GitHub comments. Resolve a thread only after
     its reply posts successfully, and only for bot or clear-fix threads you
     addressed; leave human reviewers' substantive threads open for them to
     resolve.

*Done when:* every open upstream PR with `needs_attention` is updated after
verified peer consensus and pre-push cross-check (or clean mechanical rebase),
or added to **Needs your decision**.

## 4. Sync matching `patches/*.patch` in `allanclempe/omarchy-m4`

For every upstream PR you pushed commits to in Step 3 that lists
`matched_patch_files` on an open `omarchy-m4` PR, regenerate each matching
patch in a clean worktree for that `omarchy-m4` PR branch following
[`references/repo-rules.md`](references/repo-rules.md), verify `git apply --check`
and relevant `tools/tests/*`, commit with the branch's `oms-NN` scope, and push.
If `unmapped_local_patch_files` is non-empty (a multi-upstream local PR with
patches not yet in `patches/README.md`), inspect each patch's target files
before regenerating so only the patch for that upstream repository is updated.
Escalate if the local PR branch conflicts or cannot be updated cleanly.

*Done when:* every modified upstream PR's local `patches/*.patch` counterpart
is pushed in sync or escalated.

## 5. Report decisions first

Keep the reply concise and actionable:

1. **Needs your decision** (lead here; if empty, say `Nothing needs your decision.`):
   numbered items, each with clickable PR link(s), exact blocker or trade-off,
   and a concrete recommendation. For deadlocked items, summarize both sides in
   2–3 lines, name who took each side, and give the recommended option.
2. **Automated actions** (omit if none): one bullet per merged/closed
   `omarchy-m4` PR (including retargeted children), rebased/fixed upstream PR
   (noting peer consensus and cross-check outcome when debated), and refreshed
   `patches/*.patch`.
3. **Peer debate** (omit when no PR needed debate): one line giving the peer
   model, route, and effort, PRs debated, and items settled by consensus vs.
   escalated/deadlocked — or why the peer was unavailable.
4. **Healthy / waiting**: one-line count of open upstream PRs that needed no
   action (omit per-PR chatter).

*Done when:* every decision item has a recommendation and every automated
write is listed.
