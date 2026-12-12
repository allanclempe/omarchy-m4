# Upstream repository rules and patch sync reference

Consult this reference before committing, pushing, commenting on an upstream PR,
or regenerating a `patches/*.patch` file in `allanclempe/omarchy-m4`.

## Rule precedence

Each target repository's own rules (`AGENTS.md`, `CLAUDE.md`, `CONTRIBUTING.md`,
`.github/PULL_REQUEST_TEMPLATE.md`, and policy files it links) win over any
default below or any global skill. Read them in the upstream checkout before
writing a commit, PR description, or PR comment.

## Upstream families

### `aurora-silicon/*` (e.g. `aurora-silicon/linux`, `aura`, `mesa`, `alarm-aurora`)

- **No AI attribution anywhere:** never put AI tool names, model names, robot
  headers, or `Co-Authored-By` trailers in commit messages, PR descriptions,
  code comments, or PR review replies. Human author and human `Signed-off-by`
  only (checked in CI).
- **IP policy (`policy/ip-and-tainted-data.md`):** keep Apple's proprietary
  material out of public text — no disassembly, no Apple symbol names beyond
  what is needed to interoperate. Justify values from our own traces, the ADT,
  and hardware runs.
- **PR conventions:** target `main` from a `fix/` or `feat/` branch; preserve
  the `What` / `Tested` / `Risk` / `Not yet` structure.
- **Routing rule:** kernel work (drivers, device trees, kernel config) belongs
  in `aurora-silicon/linux`, never in an `omacom/*` repository.

### `omacom/*` (`omarchy`, `omarchy-pkgs`, `omarchy-mac-pkgs`, `omarchy-mac-installer`, `omarchy-maclab`)

- **Review bots:**
  - Read `.macroscope/check-run-agents/*.md` before replying to Macroscope
    findings.
  - CodeRabbit is advisory — verify real bugs it finds, but never hold up a PR
    or block on it.
  - Greptile reviews can be re-requested after a fix push if the repo uses
    `@greptileai`.
- **PR comment format:** write plain, direct comments (conclusion first,
  citing code/check evidence) with no callout banner, model name, or tool
  attribution; only when a repo explicitly requires disclosing agent
  authorship, prefix the comment with `[Allan's agent]`. Resolve a review
  thread only after the reply succeeds, and let human colleagues resolve their
  own substantive threads unless they asked you to.

### `allanclempe/omarchy-m4` (this repository)

- **Public repo:** never commit or post Wi-Fi network names, home network
  addresses, Allan's location, device serial numbers, credentials/tokens, other
  people's private details, or private Basecamp content.
- **No AI credit lines anywhere:** no AI tool/model headers or `Co-Authored-By`
  trailers in files, commits, PR bodies, or comments.
- **Commits & merges:** use conventional commit scope matching the branch's OMS
  key (`fix(oms-NN): ...`). Merge settled PRs with `--merge` (matching `main`'s
  merge-commit history).

## Regenerating `patches/*.patch` in `omarchy-m4`

When an upstream PR gets new commits and maps to an open `omarchy-m4` PR that
carries one or more `patches/*.patch` files:

1. Check the existing patch format in the `omarchy-m4` PR branch:
   - Starts with `From <40-hex>` → regenerate with `git format-patch --stdout <base>..HEAD`
     (preserving Allan's `Signed-off-by` when present).
   - Starts with `diff --git` → regenerate with `git -c diff.mnemonicPrefix=false diff <base>..HEAD`.
2. In the upstream checkout, verify the regenerated patch applies cleanly to
   `<base>` with `git apply --check`.
3. In a clean worktree for the `omarchy-m4` PR branch:
   - Write the regenerated `patches/<name>.patch`.
   - If the upstream PR was rebased onto a newer `<base>` commit, update that
     patch's base commit SHA in `patches/README.md` (leave unrelated entries
     untouched).
   - Run any matching test scripts in `tools/tests/`.
   - Commit with the branch's OMS scope (`fix(oms-NN): sync <patch> with upstream PR #<n>`)
     and push to the PR branch.

## Safety guardrails

- Always push rebased branches with `--force-with-lease`, never bare `--force`.
- Never open a new upstream PR or close an open upstream PR without Allan's
  explicit decision.
- If GraphQL rate limits are exhausted (`gh api rate_limit --jq .resources.graphql`),
  stop and report the reset time instead of retrying in a loop.
