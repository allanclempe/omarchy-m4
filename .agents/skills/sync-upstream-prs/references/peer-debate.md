# Cross-provider peer debate and pre-push cross-check

Consult this reference whenever a ready upstream PR in Step 3 has review
suggestions or comments, changes requested, a non-trivial CI failure, a
substantive rebase conflict, or any non-mechanical commit or public reply to
cross-check before pushing or posting.

One model alone has blind spots when judging reviewer suggestions and drafting
public upstream responses. Pairing the running session with a flagship peer
from a different provider settles factual disputes and competing fix paths
against the actual source code, so only genuine decisions and true deadlocks
reach Allan.

## 1. When peer debate runs

- **Debate + pre-push cross-check:** any ready upstream PR (`is_draft: false`)
  with `unresolved_threads`, `changes_requested_reviews`,
  `unanswered_review_comments`, `unanswered_comments`, a non-trivial CI failure
  with multiple plausible fixes, or a substantive rebase conflict.
- **Pre-push cross-check only (1 peer turn):** any ready upstream PR with no
  review feedback and a single obvious CI/lint fix — implement and verify
  locally, then send the diff for a pre-push cross-check before pushing.
- **Skip peer completely:** Step 2 `omarchy-m4` mirror actions, purely
  mechanical clean rebases (zero conflict ambiguity, no review feedback,
  passing checks), read-only surfacing on draft PRs, and infrastructure-only CI
  flakes that trigger no edit or reply.

## 2. Seat and probe the cross-provider peer

Always pair two **different** providers at high effort. Never pair a provider
with itself, and never substitute your own provider when the peer is
unavailable.

| Session provider | Peer provider | Target model |
| --- | --- | --- |
| Google (Gemini) or OpenAI (GPT/Codex) | Anthropic | Latest Claude Opus (high effort) |
| Anthropic (Claude) | Google | Latest Gemini Neon (high effort) |

Take the first route that works for the peer provider. Resolve
`SCHEMA="$(pwd)/.agents/skills/sync-upstream-prs/references/peer-debate-schema.json"`
from the `omarchy-m4` repo root before changing into any upstream scratch
checkout.

**Anthropic (Claude Opus, high effort)**

- **T3 Code:** `delegate_task` with the Opus model from
  `orchestrator_capabilities` (`search: "opus"`), `role: "review"`,
  `mode: "async"`.
- **Headless Claude Code CLI (`claude`):** output's `.structured_output` is the
  answer, and `.session_id` resumes the same conversation on later rounds.

  ```sh
  claude -p --model opus --effort high --permission-mode plan \
    --output-format json --json-schema "$(cat "$SCHEMA")" "$(cat "$brief")"
  # later rounds for the same PR: add --resume "$session_id"
  ```

**Google (Gemini Neon, high effort)**

- **T3 Code:** `delegate_task` with the Gemini model from
  `orchestrator_capabilities` (`search: "gemini"`), `role: "review"`,
  `mode: "async"`.
- **Headless Antigravity CLI (`agy`):** run `agy models` to pick the latest
  `gemini-*-neon-high` id (for example `gemini-4-neon-high`). Attach the brief
  to `-p` with `=` (`-p="$(cat "$brief")"`). Omit `--mode plan` (it writes a
  plan file instead of answering). Pass `--add-dir` for the git common dir so
  `--sandbox` can inspect linked worktrees. Output's `.structured_output` is
  the answer, and `.conversation_id` resumes the same conversation.

  ```sh
  agy --model "$model" --sandbox \
    --add-dir "$(git rev-parse --path-format=absolute --git-common-dir)" \
    --output-format json --json-schema "$SCHEMA" -p="$(cat "$brief")"
  # later rounds for the same PR: add --conversation "$conversation_id"
  ```

### Probe once per run

Before the first PR debate, probe the chosen headless route once at low effort
(`Reply with exactly: ok`):

- Claude CLI: `claude -p --model opus --effort low --permission-mode plan --no-session-persistence "Reply with exactly: ok"`
- Antigravity CLI: pick the latest `gemini-*-neon-low` from `agy models` and
  run `agy --model "$low_model" --sandbox -p="Reply with exactly: ok"`

Record the peer's model, route, and effort (or the exact failure reason: missing
CLI, signed out, usage limit, timeout, empty output). If no route reaches the
peer, **stop peer-gated writes**: still perform mechanical work (Step 2 mirrors
and clean rebases), escalate all PR items that needed debate or cross-check to
**Needs your decision**, and state in the report why peer debate did not run.

### Process isolation and read-only rules

- Run each headless call from the upstream PR's scratch checkout root, in the
  background, with a 10-minute timeout. Multiple PRs may run their Round-1 peer
  calls in parallel in separate scratch checkouts.
- Store `brief.md` and peer JSON output in a scratch temp directory outside any
  git repository (for example `debate_dir=$(mktemp -d)`), and remove it when
  done.
- Wait for the peer to finish a round before editing, rebasing, or switching
  commits in that upstream checkout.
- The peer is strictly **read-only**: it edits no files, commits nothing,
  pushes nothing, posts nothing to GitHub, and starts no sub-reviewers.

## 3. Build the item ledger and run Round 1

If the PR needs a clean mechanical rebase with zero substantive conflicts,
rebase onto `origin/<base_ref>` first (without pushing yet) so both sides
inspect the up-to-date diff and line numbers. If the rebase hits substantive
conflicts, do not guess — record the conflict as an item in the ledger so both
sides evaluate the resolution path.

Assign each actionable item on the PR a stable ID (`I1`, `I2`, ...): one ID per
unresolved review thread, distinct review-body point, unanswered PR comment,
non-trivial CI failure, or substantive rebase conflict. Keep a **ledger** per
PR tracking `id`, source URL / author (`human` vs `bot`), `file:line`, summary,
session position, peer position, and status (`open`, `settled`, `deadlock`,
`decision`).

### Independent Round 1 (avoid anchoring)

Send the peer a neutral Round-1 brief **without** revealing the session's own
conclusion first. Include:

- Repository, PR number/title/URL/body, base branch, `git diff origin/<base_ref>...HEAD`,
  and `git log origin/<base_ref>..HEAD --oneline` commands to inspect the branch.
- Paths to the upstream repo's own rules (`AGENTS.md`, `CLAUDE.md`,
  `CONTRIBUTING.md`, `.github/`, `.macroscope/`) plus the applicable constraints
  from [`repo-rules.md`](repo-rules.md) (scope, AI-policy, IP-policy).
- Every item `I1..In` with verbatim comment/thread text, file/line, author type,
  CI failure log excerpt, or conflict hunks.
- Instructions to read the surrounding source code (not just the diff), evaluate
  each item independently, choose the best path within PR scope, and answer
  using `peer-debate-schema.json` (`diffFindings: []`, `replyFindings: []`,
  `approved: false`).

While the peer runs in the background, perform your own independent check of
every item against the actual source code, logs, and upstream rules (editing no
files until the peer returns).

### Item verdicts

Every item position uses one of four verdicts:

- **`fix`**: real bug, valid suggestion, or necessary change inside PR scope;
  `proposedPath` specifies the exact edit and verification plan.
- **`push_back`**: suggestion fails against code, hardware facts, or upstream
  rules, or is a worse trade-off; `proposedPath` states the concise technical
  reply and exact code/test evidence to cite.
- **`no_action`**: already addressed in HEAD, purely informational, or
  advisory noise warranting neither an edit nor a reply.
- **`escalate`**: requires Allan's decision before editing, pushing, or taking
  a public stance — fill `escalationReason` with the human-decision ground and
  `proposedPath` with the single concrete option recommended to Allan.

Valid human-decision grounds for `escalate`:

- Design, architecture, or scope change reaching beyond the PR's goal
- Upstream-policy or maintainer trade-off committing Allan to a public position
- Change requiring live hardware verification (e.g. J616c / M5 Pro run) that
  cannot be verified locally
- Closing, abandoning, or splitting an open upstream PR
- Substantive conflict where intent is genuinely ambiguous

### Merge Round 1 into the ledger

Verify every file/line claim and technical argument the peer made directly
against the checkout before sorting each item:

- **Settled (`fix`, `push_back`, `no_action`):** both session and peer chose
  the same verdict **and** a compatible concrete `proposedPath`, every cited
  fact holds against the code, and neither side raised a valid human-decision
  ground.
- **Settled (`decision`):** both chose `escalate`, or either side chose
  `escalate` with a valid human-decision ground that holds against the code and
  PR scope (a valid escalation overrides a unilateral `fix` or `push_back`).
- **Open:** verdicts differ, both chose `fix` or `push_back` with materially
  different approaches, a factual claim failed code verification, or deeper
  reading is needed to settle whether a case is real.

Between `fix`/`push_back` and `open`, choose `open`. Between `open` and
`decision`, ask whether more code reading could settle it: if yes, keep it
`open`.

## 4. Debate open items to consensus

Skip this step when no items are `open`.

Continue numbering from Round 2, resuming the **same** peer session for that PR
(`--resume` / `--conversation`) so it keeps its Round-1 reading. Each round's
brief carries only the still-open item IDs: for each open ID, state your
verdict, concrete `proposedPath`, exact code/log evidence, and what your check
confirmed or refuted in the peer's previous position. Ask the peer to verify
your evidence against the actual files rather than deferring to it, and return
updated `positions` in the same JSON schema.

Check each returned position against the code before updating the ledger:

- Settle an item once both sides converge on the same verdict and compatible
  `proposedPath` backed by verified code evidence (or a verified human-decision
  ground).
- Agree with what the code proves — never concede just to end the debate.
- **Round budget:** up to **3 debate rounds** (Rounds 2–4), extended to **5
  rounds** (Rounds 2–6) when an open item involves security, permissions, data
  loss, concurrency, kernel/hardware safety, or IP/clean-room policy.
- **Deadlock:** if an item is still split when the budget runs out, mark it
  `deadlock` and escalate it to Allan with each side's argument in 2–3 lines,
  who took which side, and your recommended option. A spent budget is never
  consensus.
- **Peer drop mid-debate:** if the peer fails or times out in Round 2+, leave
  its seat empty for the rest of this PR (do not start a fresh peer lacking
  prior rounds), stop peer-gated writes for open items, and escalate them to
  Allan noting why the peer dropped.

### Coupled escalations on the same PR

If any item on the PR ends as `decision` or `deadlock` and Allan's answer could
redesign, rewrite, split, or close the PR, hold **all** pushes and public
replies on that PR until Allan decides. Only push or reply to settled items
that are cleanly independent of the open decision.

## 5. Implement, draft replies, and run pre-push cross-check

Skip this step when the PR has no settled commits to push and no public replies
to post.

1. Apply all settled `fix` items in the upstream scratch checkout and run the
   upstream repo's tests, builds, and linters. If a fix breaks a check and
   cannot be made to pass cleanly, revert it and reopen or escalate the item
   with the failing output.
2. Commit with clean human-style commit messages following the upstream repo's
   conventions and [`repo-rules.md`](repo-rules.md).
3. Draft the exact public reply text for every settled `fix` and `push_back`
   item, plus the list of threads you plan to resolve (bot or clear-fix threads
   only; leave human reviewers' substantive threads open for them to resolve).
4. **Pre-push cross-check:** resume the PR's peer session (or start a fresh
   peer session for a single-path CI/lint fix that skipped Round 1) with:
   - `git diff <before-sha>..HEAD`, the new commit message(s), and local
     test/lint command results
   - Each drafted public reply mapped to its item ID / thread URL and planned
     resolution action
   - Instructions to inspect for bugs, broken callers, scope creep, missing
     tests, or repo-rule breaches (`diffFindings`), and for inaccurate claims,
     wrong tone, thread-resolution mistakes, IP-policy issues, or accidental AI
     attribution in drafted replies (`replyFindings`), setting `approved: true`
     only when zero `blocking` findings remain (`positions: []`).
5. Verify every reported finding against the code and [`repo-rules.md`](repo-rules.md):
   - **`approved: true` (zero blocking findings):** push (`--force-with-lease`
     if rebased), post the replies, resolve only eligible threads after each
     reply succeeds, and proceed to Step 4 (`patches/*.patch` sync).
   - **Blocking finding (`approved: false` or any `blocking` entry):** if
     verified against the code/rules, fix the code or reply locally and re-run
     checks; if refuted by the code, gather the exact counter-evidence. Then
     run **one** re-check pass on the same peer session (maximum 2 cross-check
     passes). Never push over an unresolved `approved: false`: if a blocking
     finding remains unresolved or disputed after the re-check, hold the
     push/reply and escalate to Allan with the exact blocker.

## 6. Keep the debate private

The peer debate is strictly internal quality control:

- Never mention Claude, Gemini, a peer, a council, debate rounds, or AI
  attribution in any upstream commit message, PR description, review reply, PR
  comment, or `omarchy-m4` commit/comment.
- Every public commit and reply must obey [`repo-rules.md`](repo-rules.md) and
  the target repository's own policy first.
- Summarize the peer debate only in the final Step 5 report back to Allan.
