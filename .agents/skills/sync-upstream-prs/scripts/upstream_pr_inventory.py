#!/usr/bin/env python3
"""Inventory upstream PRs and compute mirror actions for allanclempe/omarchy-m4.

Stdlib-only helper used by the sync-upstream-prs skill. Queries GitHub through
`gh` so the skill gets deterministic scope filtering, stack topology, upstream
health (conflicts, CI, review threads, comments), and safe mirror plans.
"""

from __future__ import annotations

import argparse
import datetime as dt
import json
import os
import re
import subprocess
import sys
import time
from pathlib import Path
from typing import Any

DEFAULT_UPSTREAM_OWNERS = ("omacom", "aurora-silicon", "AsahiLinux")
DEFAULT_UPSTREAM_REPOS = ("joshuaswarren/omarchy-mlx",)

KNOWN_BOT_LOGINS = frozenset(
    {
        "coderabbitai",
        "copilot-pull-request-reviewer",
        "dependabot",
        "github-actions",
        "greptile-apps",
        "greptileai",
        "macroscope",
        "macroscope-app",
        "mergify",
        "renovate",
    }
)

PR_URL_RE = re.compile(
    r"https://github\.com/([A-Za-z0-9_.-]+)/([A-Za-z0-9_.-]+)/pull/(\d+)"
)
SHORTHAND_REF_RE = re.compile(
    r"(?<![A-Za-z0-9_./-])([A-Za-z0-9][A-Za-z0-9_.-]*/[A-Za-z0-9_.-]+)#(\d+)"
    r"((?:(?:\s*,\s*(?:and\s+|&\s+)?|\s+(?:and|&)\s+)#\d+)*)\b"
)
STRUCTURED_UPSTREAM_LINE_RE = re.compile(
    r"^\s*(?:[-*]\s+)?(?:\*\*)?"
    r"(?:(?:draft\s+)?upstream(?:\s+draft)?(?:\s+prs?)?(?:\s+(?:opened|link|url))?|"
    r"sent(?:\s+upstream)?\s+as|"
    r"merged\s+upstream\s+as|"
    r"tracked\s+upstream(?:\s+(?:as|at|in))?)"
    r"(?:\s*\([^)]*\))?(?:\*\*)?\s*[:\-]\s*(.+)$",
    re.IGNORECASE,
)
GREPTILE_FIVE_OF_FIVE_RE = re.compile(r"Confidence Score:\s*5/5\b", re.IGNORECASE)
GRAPHQL_NOT_FOUND_MARKERS = (
    "Could not resolve to a Repository",
    "Could not resolve to an issue or pull request",
    '"type":"NOT_FOUND"',
    '"type": "NOT_FOUND"',
)

NormKey = tuple[str, int]


def norm_key(repo: str, number: int) -> NormKey:
    return (repo.strip().lower(), int(number))
COMMIT_PREFIX_RE = re.compile(
    r"^(?:(?:fix|feat|chore|docs|refactor|test|ci|build|perf|style)"
    r"(?:\([^)]*\))?:\s*|"
    r"(?:oms-\d+):\s*|"
    r"(?:[a-z0-9_./-]+:\s*)+)",
    re.IGNORECASE,
)

STOP_WORDS = frozenset(
    {
        "a",
        "add",
        "an",
        "and",
        "apple",
        "are",
        "as",
        "at",
        "be",
        "by",
        "carry",
        "chore",
        "diagnose",
        "docs",
        "feat",
        "fix",
        "for",
        "from",
        "image",
        "in",
        "instead",
        "into",
        "is",
        "it",
        "its",
        "j616c",
        "mac",
        "no",
        "not",
        "of",
        "omarchy",
        "on",
        "or",
        "record",
        "that",
        "the",
        "this",
        "to",
        "use",
        "via",
        "when",
        "while",
        "with",
        "without",
    }
)

FAILING_CHECK_CONCLUSIONS = frozenset(
    {
        "ACTION_REQUIRED",
        "CANCELLED",
        "FAILURE",
        "STALE",
        "STARTUP_FAILURE",
        "TIMED_OUT",
    }
)
PENDING_CHECK_STATUSES = frozenset(
    {"IN_PROGRESS", "PENDING", "QUEUED", "REQUESTED", "WAITING"}
)
FAILING_STATUS_STATES = frozenset({"ERROR", "FAILURE"})
PENDING_STATUS_STATES = frozenset({"EXPECTED", "PENDING"})


class GhError(RuntimeError):
    """Raised when a `gh` invocation fails."""


def run_gh(args: list[str]) -> str:
    proc = subprocess.run(
        ["gh", *args],
        capture_output=True,
        text=True,
        check=False,
    )
    if proc.returncode != 0:
        msg = (proc.stderr or proc.stdout).strip()
        raise GhError(f"gh {' '.join(args[:4])} failed ({proc.returncode}): {msg}")
    return proc.stdout


def run_gh_json(args: list[str]) -> Any:
    raw = run_gh(args).strip()
    if not raw:
        return None
    try:
        return json.loads(raw)
    except json.JSONDecodeError as exc:
        raise GhError(f"Invalid JSON from gh {' '.join(args[:4])}: {exc}") from exc


def parse_github_repo(remote_url: str) -> str | None:
    url = remote_url.strip()
    m = re.search(r"github\.com[:/]([A-Za-z0-9_.-]+/[A-Za-z0-9_.-]+?)(?:\.git)?$", url)
    if m:
        return m.group(1)
    # Handle SSH host aliases like git@github-work:owner/repo.git
    m = re.match(r"^[^@]+@[^:]+:([A-Za-z0-9_.-]+/[A-Za-z0-9_.-]+?)(?:\.git)?$", url)
    if m:
        return m.group(1)
    return None


def detect_repo_root(explicit: str | None) -> Path:
    if explicit:
        return Path(explicit).resolve()
    proc = subprocess.run(
        ["git", "rev-parse", "--show-toplevel"],
        capture_output=True,
        text=True,
        check=False,
    )
    if proc.returncode == 0 and proc.stdout.strip():
        return Path(proc.stdout.strip()).resolve()
    return Path.cwd().resolve()


def detect_local_repo(explicit: str | None, repo_root: Path) -> str:
    if explicit:
        return explicit.strip()
    proc = subprocess.run(
        ["git", "-C", str(repo_root), "remote", "get-url", "origin"],
        capture_output=True,
        text=True,
        check=False,
    )
    if proc.returncode == 0:
        parsed = parse_github_repo(proc.stdout)
        if parsed:
            return parsed
    return "allanclempe/omarchy-m4"


def detect_author(explicit: str | None) -> str:
    if explicit:
        return explicit.strip()
    out = run_gh(["api", "user", "--jq", ".login"]).strip()
    if not out:
        raise GhError("Could not determine authenticated GitHub login via `gh api user`")
    return out


def parse_patches_readme(
    repo_root: Path,
) -> tuple[dict[str, set[NormKey]], dict[str, set[str]], set[str]]:
    """Parse patches/README.md for patch->upstream PR/repo mappings and upstream repos."""
    readme = repo_root / "patches" / "README.md"
    patch_pr_map: dict[str, set[NormKey]] = {}
    patch_repo_map: dict[str, set[str]] = {}
    repos: set[str] = set()
    if not readme.is_file():
        return patch_pr_map, patch_repo_map, repos

    text = readme.read_text(encoding="utf-8", errors="replace")
    for line in text.splitlines():
        if not line.startswith("|"):
            continue
        cols = [c.strip() for c in line.strip().strip("|").split("|")]
        if len(cols) < 4:
            continue
        patch_match = re.search(r"`([^`]+\.patch)`", cols[0])
        if not patch_match:
            continue
        patch_path = f"patches/{patch_match.group(1)}"
        row_text = " ".join(cols[1:])
        refs = extract_pr_refs(row_text, include_shorthand=True)
        if refs:
            pr_keys = patch_pr_map.setdefault(patch_path, set())
            repo_set = patch_repo_map.setdefault(patch_path, set())
            for repo, num in refs:
                pr_keys.add(norm_key(repo, num))
                repo_set.add(repo.lower())
                repos.add(repo)
        # Also pick up explicit owner/repo in the Upstream column.
        up_match = re.match(r"^([A-Za-z0-9][A-Za-z0-9_.-]*/[A-Za-z0-9_.-]+)\b", cols[1])
        if up_match:
            repo_name = up_match.group(1)
            patch_repo_map.setdefault(patch_path, set()).add(repo_name.lower())
            repos.add(repo_name)
    return patch_pr_map, patch_repo_map, repos


def extract_structured_upstream_refs(
    text: str,
    *,
    exclude_repo: str | None = None,
) -> set[tuple[str, int]]:
    """Extract PR refs declared on explicit upstream-link lines (e.g. 'Upstream PR opened: ...')."""
    refs: set[tuple[str, int]] = set()
    for line in (text or "").splitlines():
        m = STRUCTURED_UPSTREAM_LINE_RE.match(line)
        if m:
            refs |= extract_pr_refs(
                m.group(1),
                include_shorthand=True,
                exclude_repo=exclude_repo,
            )
    return refs


def extract_pr_refs(
    text: str,
    *,
    include_shorthand: bool = True,
    exclude_repo: str | None = None,
) -> set[tuple[str, int]]:
    refs: set[tuple[str, int]] = set()
    excl = exclude_repo.lower() if exclude_repo else None
    for owner, name, num_s in PR_URL_RE.findall(text or ""):
        repo = f"{owner}/{name}"
        if excl and repo.lower() == excl:
            continue
        refs.add((repo, int(num_s)))
    if include_shorthand:
        for repo, num_s, tail in SHORTHAND_REF_RE.findall(text or ""):
            if excl and repo.lower() == excl:
                continue
            refs.add((repo, int(num_s)))
            for extra_num in re.findall(r"#(\d+)", tail or ""):
                refs.add((repo, int(extra_num)))
    return refs


def extract_pull_url_repos(text: str, exclude_repo: str | None = None) -> set[str]:
    repos: set[str] = set()
    excl = exclude_repo.lower() if exclude_repo else None
    for owner, name, _num in PR_URL_RE.findall(text or ""):
        repo = f"{owner}/{name}"
        if excl and repo.lower() == excl:
            continue
        repos.add(repo)
    return repos


def classify_author(author: dict[str, Any] | None) -> tuple[str, str]:
    if not author:
        return ("unknown", "human")
    login = str(author.get("login") or "unknown")
    typename = str(author.get("__typename") or "")
    low = login.lower()
    if typename == "Bot" or low.endswith("[bot]") or low in KNOWN_BOT_LOGINS:
        return (login, "bot")
    return (login, "human")


def is_in_scope_repo(
    repo: str,
    *,
    local_repo: str,
    allowed_owners: set[str],
    allowed_repos: set[str],
    only_repos: set[str] | None = None,
) -> bool:
    low = repo.lower()
    if low == local_repo.lower():
        return False
    if only_repos:
        return low in only_repos
    if low in allowed_repos:
        return True
    owner = low.split("/", 1)[0]
    return owner in allowed_owners


def parse_pr_spec(spec: str) -> tuple[str, int]:
    m = PR_URL_RE.fullmatch(spec.strip())
    if m:
        return (f"{m.group(1)}/{m.group(2)}", int(m.group(3)))
    m2 = re.fullmatch(r"([A-Za-z0-9_.-]+/[A-Za-z0-9_.-]+)#(\d+)", spec.strip())
    if m2:
        return (m2.group(1), int(m2.group(2)))
    raise ValueError(f"Invalid PR spec '{spec}' (expected owner/repo#N or GitHub PR URL)")


def fetch_local_open_prs(local_repo: str) -> tuple[str, list[dict[str, Any]]]:
    owner, name = local_repo.split("/", 1)
    query = """
query($owner: String!, $name: String!, $cursor: String) {
  repository(owner: $owner, name: $name) {
    defaultBranchRef { name }
    pullRequests(states: OPEN, first: 50, after: $cursor, orderBy: {field: UPDATED_AT, direction: DESC}) {
      pageInfo { hasNextPage endCursor }
      nodes {
        number
        title
        url
        headRefName
        baseRefName
        isDraft
        mergeable
        mergeStateStatus
        updatedAt
        body
        commits(last: 1) {
          nodes {
            commit {
              statusCheckRollup { state }
            }
          }
        }
        comments(first: 100) {
          nodes {
            body
            createdAt
            author { login __typename }
          }
        }
        files(first: 100) {
          nodes { path }
        }
      }
    }
  }
}
"""
    default_branch = "main"
    prs: list[dict[str, Any]] = []
    cursor: str | None = None
    while True:
        args = [
            "api",
            "graphql",
            "-f",
            f"query={query}",
            "-F",
            f"owner={owner}",
            "-F",
            f"name={name}",
        ]
        if cursor:
            args.extend(["-F", f"cursor={cursor}"])
        data = run_gh_json(args)
        repo_data = (data or {}).get("data", {}).get("repository") or {}
        if repo_data.get("defaultBranchRef", {}).get("name"):
            default_branch = repo_data["defaultBranchRef"]["name"]
        conn = repo_data.get("pullRequests") or {}
        prs.extend(conn.get("nodes") or [])
        page_info = conn.get("pageInfo") or {}
        if not page_info.get("hasNextPage"):
            break
        cursor = page_info.get("endCursor")
        if not cursor:
            break
    return default_branch, prs


def compute_stack_topology(
    local_prs: list[dict[str, Any]],
    default_branch: str,
) -> dict[int, dict[str, Any]]:
    by_head: dict[str, list[int]] = {}
    for pr in local_prs:
        by_head.setdefault(pr["headRefName"], []).append(pr["number"])

    children_map: dict[int, list[int]] = {pr["number"]: [] for pr in local_prs}
    parent_map: dict[int, int | None] = {pr["number"]: None for pr in local_prs}

    for pr in local_prs:
        num = pr["number"]
        base = pr["baseRefName"]
        if base != default_branch and base in by_head:
            # Prefer a parent PR whose head matches this PR's base (ignoring self).
            parents = [p for p in by_head[base] if p != num]
            if parents:
                parent_num = parents[0]
                parent_map[num] = parent_num
                children_map[parent_num].append(num)

    topo: dict[int, dict[str, Any]] = {}
    for pr in local_prs:
        num = pr["number"]
        is_base_default = pr["baseRefName"] == default_branch
        parent = parent_map[num]
        children = sorted(children_map[num])
        if is_base_default and not children:
            role = "standalone"
        elif is_base_default and children:
            role = "stack_bottom"
        elif children:
            role = "stack_mid"
        else:
            role = "stack_top"
        topo[num] = {
            "stack_role": role,
            "parent_pr": parent,
            "child_prs": children,
            "is_base_default": is_base_default,
        }
    return topo


def search_author_prs(
    *,
    author: str,
    state: str,
    owners: list[str] | None = None,
    repos: list[str] | None = None,
    limit: int = 100,
) -> list[dict[str, Any]]:
    fields = "repository,number,state,title,url,updatedAt,body,isDraft"
    args = [
        "search",
        "prs",
        "--author",
        author,
        "--state",
        state,
        "--sort",
        "updated",
        "--limit",
        str(limit),
        "--json",
        fields,
    ]
    for owner in sorted(set(owners or [])):
        args.extend(["--owner", owner])
    for repo in sorted(set(repos or [])):
        args.extend(["--repo", repo])
    result = run_gh_json(args)
    return result if isinstance(result, list) else []


def is_graphql_not_found(err_text: str) -> bool:
    return any(marker in err_text for marker in GRAPHQL_NOT_FOUND_MARKERS)


def fetch_pr_detail(repo: str, number: int, *, include_threads: bool = True) -> dict[str, Any] | None:
    owner, name = repo.split("/", 1)
    if include_threads:
        query = """
query($owner: String!, $name: String!, $number: Int!) {
  repository(owner: $owner, name: $name) {
    issueOrPullRequest(number: $number) {
      __typename
      ... on PullRequest {
        number
        title
        url
        state
        isDraft
        mergedAt
        closedAt
        updatedAt
        body
        author { login __typename }
        baseRefName
        headRefName
        headRefOid
        headRepository { nameWithOwner }
        headRepositoryOwner { login }
        maintainerCanModify
        mergeable
        mergeStateStatus
        reviewDecision
        commits(last: 1) {
          nodes {
            commit {
              oid
              committedDate
              statusCheckRollup {
                state
                contexts(first: 100) {
                  nodes {
                    __typename
                    ... on CheckRun {
                      name
                      status
                      conclusion
                      startedAt
                      completedAt
                      detailsUrl
                      checkSuite {
                        id
                        workflowRun { workflow { name } }
                      }
                    }
                    ... on StatusContext { context state targetUrl createdAt }
                  }
                }
              }
            }
          }
        }
        reviewThreads(first: 100) {
          pageInfo { hasNextPage endCursor }
          nodes {
            id
            isResolved
            isOutdated
            path
            line
            comments(first: 50) {
              nodes {
                id
                databaseId
                author { login __typename }
                body
                createdAt
                url
              }
            }
          }
        }
        comments(last: 50) {
          nodes {
            id
            databaseId
            author { login __typename }
            body
            createdAt
            url
          }
        }
        reviews(last: 50) {
          nodes {
            id
            author { login __typename }
            state
            body
            submittedAt
            url
          }
        }
      }
    }
  }
}
"""
    else:
        query = """
query($owner: String!, $name: String!, $number: Int!) {
  repository(owner: $owner, name: $name) {
    issueOrPullRequest(number: $number) {
      __typename
      ... on PullRequest {
        number
        title
        url
        state
        isDraft
        mergedAt
        closedAt
        updatedAt
        body
        author { login __typename }
      }
    }
  }
}
"""
    try:
        data = run_gh_json(
            [
                "api",
                "graphql",
                "-f",
                f"query={query}",
                "-F",
                f"owner={owner}",
                "-F",
                f"name={name}",
                "-F",
                f"number={number}",
            ]
        )
    except GhError as exc:
        if is_graphql_not_found(str(exc)):
            return None
        raise
    node = ((data or {}).get("data", {}).get("repository") or {}).get("issueOrPullRequest")
    if not node or node.get("__typename") != "PullRequest":
        return None

    # Paginate additional reviewThreads if there are more than 100.
    if include_threads:
        threads_conn = node.get("reviewThreads") or {}
        page_info = threads_conn.get("pageInfo") or {}
        if page_info.get("hasNextPage") and page_info.get("endCursor"):
            more_threads = fetch_more_review_threads(
                owner, name, number, page_info["endCursor"]
            )
            threads_conn.setdefault("nodes", []).extend(more_threads)
    return node


def fetch_more_review_threads(
    owner: str, name: str, number: int, cursor: str
) -> list[dict[str, Any]]:
    query = """
query($owner: String!, $name: String!, $number: Int!, $cursor: String!) {
  repository(owner: $owner, name: $name) {
    pullRequest(number: $number) {
      reviewThreads(first: 100, after: $cursor) {
        pageInfo { hasNextPage endCursor }
        nodes {
          id
          isResolved
          isOutdated
          path
          line
          comments(first: 50) {
            nodes {
              id
              databaseId
              author { login __typename }
              body
              createdAt
              url
            }
          }
        }
      }
    }
  }
}
"""
    extra: list[dict[str, Any]] = []
    cur: str | None = cursor
    while cur:
        data = run_gh_json(
            [
                "api",
                "graphql",
                "-f",
                f"query={query}",
                "-F",
                f"owner={owner}",
                "-F",
                f"name={name}",
                "-F",
                f"number={number}",
                "-F",
                f"cursor={cur}",
            ]
        )
        conn = (
            ((data or {}).get("data", {}).get("repository") or {})
            .get("pullRequest", {})
            .get("reviewThreads")
            or {}
        )
        extra.extend(conn.get("nodes") or [])
        pi = conn.get("pageInfo") or {}
        cur = pi.get("endCursor") if pi.get("hasNextPage") else None
    return extra


def is_informational_bot_comment(login: str, author_type: str, body: str) -> bool:
    """Return True only for well-known non-actionable bot summary/promo banners."""
    if author_type != "bot":
        return False
    low_login = login.lower()
    text = body or ""
    if low_login in ("greptile-apps", "greptileai"):
        if "<!-- greptile_summary -->" in text and GREPTILE_FIVE_OF_FIVE_RE.search(text):
            return True
        if "Want your agent to iterate on Greptile's feedback?" in text:
            return True
    if low_login == "coderabbitai":
        if "<!-- This is an auto-generated comment: summarize by coderabbit.ai -->" in text:
            return True
        if "Actionable comments posted:" in text:
            low_text = text.lower()
            if (
                "outside diff range comments" not in low_text
                and "nitpick comments" not in low_text
            ):
                return True
            return False
    if low_login == "copilot-pull-request-reviewer" and "## Pull Request Overview" in text:
        return True
    return False


def resolve_mergeable_via_rest(
    repo: str,
    number: int,
    *,
    retries: int = 2,
    delay_s: float = 1.5,
) -> tuple[str, str]:
    """Query REST pulls endpoint to trigger GitHub's lazy mergeability calculation."""
    mergeable = "UNKNOWN"
    merge_state = "UNKNOWN"
    attempts = max(1, retries)
    for attempt in range(attempts):
        try:
            data = run_gh_json(["api", f"repos/{repo}/pulls/{number}"]) or {}
        except GhError:
            break
        raw_m = data.get("mergeable")
        raw_s = (data.get("mergeable_state") or "unknown").upper()
        if raw_m is True:
            mergeable = "MERGEABLE"
        elif raw_m is False:
            mergeable = "CONFLICTING"
        else:
            mergeable = "UNKNOWN"
        merge_state = raw_s if raw_s else "UNKNOWN"
        if mergeable != "UNKNOWN" and merge_state != "UNKNOWN":
            break
        if attempt + 1 < attempts and delay_s > 0:
            time.sleep(delay_s)
    return mergeable, merge_state


def summarize_open_pr_health(
    repo: str,
    pr: dict[str, Any],
    *,
    author: str,
    resolve_unknown_mergeable: bool = True,
) -> dict[str, Any]:
    author_low = author.lower()
    commits = (pr.get("commits") or {}).get("nodes") or []
    head_commit = (commits[-1] or {}).get("commit") if commits else {}
    head_committed_at = (head_commit or {}).get("committedDate") or ""

    rollup = (head_commit or {}).get("statusCheckRollup") or {}
    rollup_state = (rollup.get("state") or "").upper() or None
    contexts = (rollup.get("contexts") or {}).get("nodes") or []
    checks_by_key: dict[tuple[str, str, str], dict[str, Any]] = {}
    for ctx in contexts:
        typename = ctx.get("__typename")
        if typename == "CheckRun":
            cname = ctx.get("name") or "unnamed-check"
            suite = ctx.get("checkSuite") or {}
            wf_name = (
                ((suite.get("workflowRun") or {}).get("workflow") or {}).get("name")
                or ""
            )
            suite_scope = wf_name or str(suite.get("id") or "")
            ts = str(ctx.get("completedAt") or ctx.get("startedAt") or "")
            url = ctx.get("detailsUrl") or ""
            # Distinguish checks from different workflows; when neither workflow
            # nor timestamp is available, distinguish by URL so checks don't clobber.
            scope = suite_scope if suite_scope else ("" if ts else url)
            ckey = ("CheckRun", scope, cname)
            entry = {
                "name": cname,
                "workflow": wf_name,
                "kind": "CheckRun",
                "status": ctx.get("status") or "",
                "conclusion": ctx.get("conclusion") or "",
                "timestamp": ts,
                "url": url,
            }
            prev = checks_by_key.get(ckey)
            if prev is None or ts >= prev["timestamp"]:
                checks_by_key[ckey] = entry
        elif typename == "StatusContext":
            cname = ctx.get("context") or "unnamed-status"
            ts = str(ctx.get("createdAt") or "")
            ckey = ("StatusContext", "", cname)
            entry = {
                "name": cname,
                "workflow": "",
                "kind": "StatusContext",
                "status": ctx.get("state") or "",
                "conclusion": ctx.get("state") or "",
                "timestamp": ts,
                "url": ctx.get("targetUrl") or "",
            }
            prev = checks_by_key.get(ckey)
            if prev is None or ts >= prev["timestamp"]:
                checks_by_key[ckey] = entry

    failing_checks: list[dict[str, Any]] = []
    pending_checks: list[dict[str, Any]] = []
    for chk in checks_by_key.values():
        if chk["kind"] == "CheckRun":
            if chk["status"] in PENDING_CHECK_STATUSES:
                pending_checks.append(chk)
            elif chk["conclusion"] in FAILING_CHECK_CONCLUSIONS:
                failing_checks.append(chk)
        else:
            if chk["status"] in PENDING_STATUS_STATES:
                pending_checks.append(chk)
            elif chk["status"] in FAILING_STATUS_STATES:
                failing_checks.append(chk)

    # Unresolved review threads
    unresolved_threads: list[dict[str, Any]] = []
    has_bot_thread = False
    has_human_thread = False
    for thread in (pr.get("reviewThreads") or {}).get("nodes") or []:
        if thread.get("isResolved"):
            continue
        t_comments = (thread.get("comments") or {}).get("nodes") or []
        if not t_comments:
            continue
        starter_login, starter_type = classify_author(t_comments[0].get("author"))
        last_login, last_type = classify_author(t_comments[-1].get("author"))
        last_by_author = last_login.lower() == author_low
        awaiting_author = not last_by_author
        if awaiting_author:
            if last_type == "bot":
                has_bot_thread = True
            else:
                has_human_thread = True
        unresolved_threads.append(
            {
                "id": thread.get("id"),
                "path": thread.get("path"),
                "line": thread.get("line"),
                "is_outdated": bool(thread.get("isOutdated")),
                "starter_login": starter_login,
                "starter_type": starter_type,
                "last_login": last_login,
                "last_type": last_type,
                "awaiting_author": awaiting_author,
                "url": t_comments[-1].get("url"),
                "comments": [
                    {
                        "author": classify_author(c.get("author"))[0],
                        "author_type": classify_author(c.get("author"))[1],
                        "created_at": c.get("createdAt"),
                        "body": c.get("body") or "",
                        "url": c.get("url"),
                    }
                    for c in t_comments
                ],
            }
        )

    # Track author's latest activity timestamp across top-level comments and non-empty reviews.
    top_comments = (pr.get("comments") or {}).get("nodes") or []
    reviews = (pr.get("reviews") or {}).get("nodes") or []
    last_author_activity_at = ""
    for c in top_comments:
        login, _atype = classify_author(c.get("author"))
        ts = c.get("createdAt") or ""
        if login.lower() == author_low and ts > last_author_activity_at:
            last_author_activity_at = ts
    for rev in reviews:
        login, _atype = classify_author(rev.get("author"))
        ts = rev.get("submittedAt") or ""
        if (
            login.lower() == author_low
            and (rev.get("body") or "").strip()
            and ts > last_author_activity_at
        ):
            last_author_activity_at = ts

    unanswered_comments: list[dict[str, Any]] = []
    has_human_comment = False
    has_bot_comment = False
    for c in top_comments:
        login, atype = classify_author(c.get("author"))
        ts = c.get("createdAt") or ""
        if login.lower() == author_low:
            continue
        if last_author_activity_at and ts <= last_author_activity_at:
            continue
        after_head = bool(head_committed_at and ts > head_committed_at)
        body_text = c.get("body") or ""
        info_bot = is_informational_bot_comment(login, atype, body_text)
        if atype == "human":
            has_human_comment = True
        elif after_head and not info_bot:
            has_bot_comment = True
        unanswered_comments.append(
            {
                "id": c.get("id"),
                "author": login,
                "author_type": atype,
                "is_informational_bot": info_bot,
                "created_at": ts,
                "after_latest_commit": after_head,
                "body": body_text,
                "url": c.get("url"),
            }
        )

    # Track inline thread comment timestamps per bot so a bot's COMMENTED review
    # wrapper body doesn't double-flag when the review already posted inline threads.
    bot_thread_timestamps: dict[str, list[str]] = {}
    for thread in (pr.get("reviewThreads") or {}).get("nodes") or []:
        for tc in (thread.get("comments") or {}).get("nodes") or []:
            tc_login, tc_type = classify_author(tc.get("author"))
            tc_ts = tc.get("createdAt") or ""
            if tc_type == "bot" and tc_ts:
                bot_thread_timestamps.setdefault(tc_login.lower(), []).append(tc_ts)

    def bot_review_has_inline_threads(login: str, submitted_at: str) -> bool:
        if not submitted_at:
            return False
        try:
            rev_dt = dt.datetime.fromisoformat(submitted_at.replace("Z", "+00:00"))
        except ValueError:
            return False
        for tc_ts in bot_thread_timestamps.get(login.lower(), []):
            try:
                tc_dt = dt.datetime.fromisoformat(tc_ts.replace("Z", "+00:00"))
            except ValueError:
                continue
            if abs((rev_dt - tc_dt).total_seconds()) <= 120:
                return True
        return False

    # Latest decisive review state per reviewer + non-empty COMMENTED review bodies.
    latest_review_by_user: dict[str, dict[str, Any]] = {}
    unanswered_review_comments: list[dict[str, Any]] = []
    has_unanswered_review_comment = False
    for rev in reviews:
        login, atype = classify_author(rev.get("author"))
        if login.lower() == author_low:
            continue
        rstate = rev.get("state") or ""
        ts = rev.get("submittedAt") or ""
        body_text = (rev.get("body") or "").strip()
        if rstate in ("APPROVED", "CHANGES_REQUESTED", "DISMISSED"):
            latest_review_by_user[login.lower()] = {
                "author": login,
                "author_type": atype,
                "state": rstate,
                "submitted_at": ts,
                "body": rev.get("body") or "",
                "url": rev.get("url"),
            }
        elif rstate == "COMMENTED" and body_text:
            if last_author_activity_at and ts <= last_author_activity_at:
                continue
            after_head = bool(head_committed_at and ts > head_committed_at)
            info_bot = is_informational_bot_comment(login, atype, body_text) or (
                atype == "bot" and bot_review_has_inline_threads(login, ts)
            )
            if atype == "human" or (after_head and not info_bot):
                has_unanswered_review_comment = True
            unanswered_review_comments.append(
                {
                    "id": rev.get("id"),
                    "author": login,
                    "author_type": atype,
                    "is_informational_bot": info_bot,
                    "submitted_at": ts,
                    "after_latest_commit": after_head,
                    "body": body_text,
                    "url": rev.get("url"),
                }
            )
    changes_requested = [
        r for r in latest_review_by_user.values() if r["state"] == "CHANGES_REQUESTED"
    ]

    mergeable = pr.get("mergeable") or "UNKNOWN"
    merge_state = pr.get("mergeStateStatus") or "UNKNOWN"
    if resolve_unknown_mergeable and (mergeable == "UNKNOWN" or merge_state == "UNKNOWN"):
        rest_m, rest_s = resolve_mergeable_via_rest(repo, int(pr["number"]))
        if rest_m != "UNKNOWN":
            mergeable = rest_m
        if rest_s != "UNKNOWN":
            merge_state = rest_s

    needs_attention: list[str] = []
    if mergeable == "CONFLICTING" or merge_state == "DIRTY":
        needs_attention.append("conflicts")
    elif mergeable == "UNKNOWN":
        needs_attention.append("mergeability_unknown")
    if merge_state == "BEHIND":
        needs_attention.append("behind")
    if failing_checks or rollup_state in ("FAILURE", "ERROR"):
        needs_attention.append("failing_ci")
    if changes_requested:
        needs_attention.append("changes_requested")
    if has_human_thread:
        needs_attention.append("unresolved_human_threads")
    if has_bot_thread:
        needs_attention.append("unresolved_bot_threads")
    if has_human_comment:
        needs_attention.append("unanswered_human_comments")
    if has_bot_comment:
        needs_attention.append("unanswered_bot_comments")
    if has_unanswered_review_comment:
        needs_attention.append("unanswered_review_comments")

    head_repo_info = pr.get("headRepository") or {}
    return {
        "repo": repo,
        "number": pr["number"],
        "key": f"{repo}#{pr['number']}",
        "title": pr.get("title") or "",
        "url": pr.get("url") or f"https://github.com/{repo}/pull/{pr['number']}",
        "state": pr.get("state") or "OPEN",
        "is_draft": bool(pr.get("isDraft")),
        "updated_at": pr.get("updatedAt") or "",
        "base_ref": pr.get("baseRefName") or "",
        "head_ref": pr.get("headRefName") or "",
        "head_repo": head_repo_info.get("nameWithOwner") or "",
        "head_oid": pr.get("headRefOid") or "",
        "head_committed_at": head_committed_at,
        "maintainer_can_modify": bool(pr.get("maintainerCanModify")),
        "mergeable": mergeable,
        "merge_state_status": merge_state,
        "review_decision": pr.get("reviewDecision"),
        "rollup_state": rollup_state,
        "failing_checks": failing_checks,
        "pending_checks": pending_checks,
        "changes_requested_reviews": changes_requested,
        "unresolved_threads": unresolved_threads,
        "unanswered_comments": unanswered_comments,
        "unanswered_review_comments": unanswered_review_comments,
        "needs_attention": needs_attention,
        "linked_local_prs": [],
        "matched_patch_files": [],
        "unmapped_local_patch_files": [],
    }


def normalize_title_tokens(title: str) -> set[str]:
    text = COMMIT_PREFIX_RE.sub("", title or "").lower()
    # Normalize common variations
    text = text.replace("3.5 mm", "35mm").replace("3.5mm", "35mm")
    raw_words = re.findall(r"[a-z0-9]+(?:-[a-z0-9]+)*", text)
    tokens: set[str] = set()
    for word in raw_words:
        parts = word.split("-")
        for part in parts:
            if len(part) >= 2 and part not in STOP_WORDS:
                tokens.add(part)
        if len(parts) > 1 and word not in STOP_WORDS:
            tokens.add(word)
    return tokens


def infer_upstream_match(
    local_pr: dict[str, Any],
    upstream_candidates: dict[tuple[str, int], dict[str, Any]],
) -> tuple[tuple[str, int] | None, float, list[str], bool]:
    """Return (best_key, score, shared_tokens, ambiguous) for title similarity."""
    local_tokens = normalize_title_tokens(local_pr.get("title") or "")
    if len(local_tokens) < 3:
        return (None, 0.0, [], False)

    scored: list[tuple[float, int, tuple[str, int], list[str]]] = []
    local_text_low = (
        (local_pr.get("title") or "") + " " + (local_pr.get("body") or "")
    ).lower()

    for key, up in upstream_candidates.items():
        up_tokens = normalize_title_tokens(up.get("title") or "")
        if len(up_tokens) < 3:
            continue
        shared = sorted(local_tokens & up_tokens)
        overlap = len(shared)
        if overlap < 3:
            continue
        min_len = min(len(local_tokens), len(up_tokens))
        min_ratio = overlap / min_len
        jaccard = overlap / len(local_tokens | up_tokens)
        if min_ratio < 0.5 or jaccard < 0.30:
            continue
        repo_name = key[0].split("/", 1)[1].lower()
        bonus = 0.05 if repo_name in local_text_low else 0.0
        score = round(jaccard + bonus, 4)
        scored.append((score, overlap, key, shared))

    if not scored:
        return (None, 0.0, [], False)
    scored.sort(key=lambda item: (item[0], item[1]), reverse=True)
    best_score, _best_ov, best_key, best_shared = scored[0]
    ambiguous = len(scored) > 1 and (best_score - scored[1][0]) < 0.05
    return (best_key, best_score, best_shared, ambiguous)


def plan_mirror_action(
    local_pr: dict[str, Any],
    topo: dict[str, Any],
    matched_upstreams: list[dict[str, Any]],
    match_confidence: str,
    ambiguous: bool = False,
    unverified_refs: list[str] | None = None,
    non_author_upstreams: list[dict[str, Any]] | None = None,
) -> dict[str, Any]:
    states = [u["state"].upper() for u in matched_upstreams]
    role = topo["stack_role"]
    child_prs = topo["child_prs"]
    parent_pr = topo["parent_pr"]
    is_draft = bool(local_pr.get("isDraft"))
    conflicts = (
        local_pr.get("mergeable") == "CONFLICTING"
        or local_pr.get("mergeStateStatus") == "DIRTY"
    )
    local_commits = (local_pr.get("commits") or {}).get("nodes") or []
    local_head = (local_commits[-1] or {}).get("commit") if local_commits else {}
    local_rollup_state = (
        (((local_head or {}).get("statusCheckRollup") or {}).get("state") or "").upper()
        or None
    )

    reason = ""
    retarget_prs: list[int] = []
    unverified_list = sorted(unverified_refs or [])
    non_author_list = list(non_author_upstreams or [])

    all_linked = list(matched_upstreams) + non_author_list
    all_states = [u["state"].upper() for u in all_linked]

    if unverified_list:
        action = "escalate_unverified_refs"
        reason = (
            "Could not verify linked upstream reference(s) due to GitHub API errors "
            f"({', '.join(unverified_list)}); refusing to auto-merge or auto-close."
        )
    elif ambiguous:
        action = "escalate_ambiguous_match"
        reason = "Multiple upstream PRs matched by title similarity; confirm which one corresponds."
    elif any(s == "CLOSED" for s in all_states) and not all(s == "CLOSED" for s in all_states):
        action = "escalate_mixed_upstream"
        mixed_states = ", ".join(
            f"{u['key']}={u['state']}" for u in all_linked
        )
        reason = (
            f"Local PR maps to multiple upstream PRs with mixed states ({mixed_states})."
        )
    elif any(s == "OPEN" for s in all_states):
        action = "keep_open"
        open_keys = [u["key"] for u in all_linked if u["state"].upper() == "OPEN"]
        reason = f"Waiting on open upstream PR(s): {', '.join(open_keys)}."
    elif non_author_list:
        action = "escalate_non_author_upstream"
        na_summary = ", ".join(
            f"{u['key']} [{u['state']}, author={u['author']}]" for u in non_author_list
        )
        reason = (
            f"All linked upstream PR(s) settled, including PR(s) authored by someone else ({na_summary}); "
            "confirm before mirroring."
        )
    elif all(s == "MERGED" for s in states):
        if is_draft:
            action = "escalate_draft_local"
            reason = (
                "All linked upstream PR(s) merged, but local PR is still a draft; "
                "confirm before marking ready and merging."
            )
        elif local_rollup_state in ("FAILURE", "ERROR"):
            action = "escalate_local_ci_failing"
            reason = (
                f"All linked upstream PR(s) merged, but local PR checks are {local_rollup_state}."
            )
        elif match_confidence != "explicit":
            if role in ("standalone", "stack_bottom"):
                action = "verify_then_merge"
                retarget_prs = list(child_prs) if role == "stack_bottom" else []
                label = (
                    "body/comment citation (not a structured upstream link)"
                    if match_confidence == "cited"
                    else "title similarity (no explicit link)"
                )
                reason = (
                    f"Matched by {label}; inspect diffs to confirm identity before merging."
                )
            else:
                action = "escalate_mid_stack"
                reason = (
                    f"Upstream merge ({match_confidence} match) on {role} PR "
                    f"(base '{local_pr['baseRefName']}', parent #{parent_pr}); needs decision."
                )
        elif role == "standalone":
            action = "auto_merge"
            reason = "All linked upstream PR(s) merged; standalone PR targeting default branch."
        elif role == "stack_bottom":
            action = "auto_merge_and_retarget"
            retarget_prs = list(child_prs)
            reason = (
                "All linked upstream PR(s) merged; bottom of stack targeting default branch. "
                f"Merge then retarget child PR(s) {child_prs} to default branch."
            )
        else:
            action = "escalate_mid_stack"
            reason = (
                f"Upstream PR(s) merged, but local PR is {role} "
                f"(base '{local_pr['baseRefName']}', parent #{parent_pr}); do not rewrite stack automatically."
            )
    elif all(s == "CLOSED" for s in states):
        if is_draft:
            action = "escalate_draft_local"
            reason = (
                "Linked upstream PR(s) closed without merge, but local PR is still a draft; "
                "confirm whether to close or keep as WIP."
            )
        elif match_confidence != "explicit":
            if role == "standalone":
                action = "verify_then_close"
                label = (
                    "body/comment citation (not a structured upstream link)"
                    if match_confidence == "cited"
                    else "title similarity (no explicit link)"
                )
                reason = (
                    f"Matched by {label}; inspect diffs to confirm identity before closing."
                )
            else:
                action = "escalate_mid_stack"
                reason = (
                    f"Upstream close ({match_confidence} match) on stacked PR ({role}); "
                    "needs decision to avoid corrupting child or parent branches."
                )
        elif role == "standalone":
            action = "auto_close"
            reason = "All linked upstream PR(s) closed without merge; standalone PR."
        elif role == "stack_bottom":
            action = "escalate_stack_bottom_close"
            reason = (
                f"Upstream PR(s) closed without merge, but local PR is stack_bottom with child PR(s) "
                f"{child_prs}; closing without rebasing --onto would leave rejected commits in children."
            )
        else:
            action = "escalate_mid_stack"
            reason = (
                f"Upstream PR(s) closed without merge, and local PR is {role} "
                f"(base '{local_pr['baseRefName']}', parent #{parent_pr}); needs decision."
            )
    else:
        action = "escalate_mixed_upstream"
        mixed_states = ", ".join(
            f"{u['key']}={u['state']}" for u in matched_upstreams
        )
        reason = (
            f"Local PR maps to multiple upstream PRs with mixed states ({mixed_states})."
        )

    patch_files = sorted(
        f["path"]
        for f in (local_pr.get("files") or {}).get("nodes") or []
        if f.get("path", "").startswith("patches/") and f.get("path", "").endswith(".patch")
    )

    return {
        "local_pr": local_pr["number"],
        "local_url": local_pr.get("url") or "",
        "local_title": local_pr.get("title") or "",
        "head_ref": local_pr.get("headRefName") or "",
        "base_ref": local_pr.get("baseRefName") or "",
        "is_draft": is_draft,
        "local_rollup_state": local_rollup_state,
        "stack_role": role,
        "parent_pr": parent_pr,
        "child_prs": child_prs,
        "needs_conflict_resolution": conflicts and action in (
            "auto_merge",
            "auto_merge_and_retarget",
            "verify_then_merge",
        ),
        "match_confidence": match_confidence,
        "upstream_prs": [
            {
                "key": u["key"],
                "repo": u["repo"],
                "number": u["number"],
                "state": u["state"],
                "url": u["url"],
                "title": u["title"],
                "is_draft": bool(u.get("is_draft")),
            }
            for u in matched_upstreams
        ],
        "unverified_refs": unverified_list,
        "non_author_upstreams": non_author_list,
        "patch_files": patch_files,
        "action": action,
        "retarget_prs": retarget_prs,
        "reason": reason,
    }


def select_patches_for_upstream(
    patch_files: list[str],
    upstream_key: NormKey,
    *,
    num_matched_upstreams: int,
    patch_pr_map: dict[str, set[NormKey]],
    patch_repo_map: dict[str, set[str]],
) -> tuple[list[str], list[str]]:
    """Return (matched_patches, unmapped_patches) for one upstream PR without cross-contamination."""
    if not patch_files:
        return ([], [])
    repo_low = upstream_key[0]
    exact = [p for p in patch_files if upstream_key in patch_pr_map.get(p, set())]
    if exact:
        return (sorted(exact), [])

    by_repo = [
        p
        for p in patch_files
        if repo_low in patch_repo_map.get(p, set())
        and not (patch_pr_map.get(p) and upstream_key not in patch_pr_map[p])
    ]
    if by_repo:
        return (sorted(by_repo), [])

    # Unmapped patches (e.g. new patches whose README row isn't on main yet):
    # filter out patches explicitly owned by another upstream PR or repo.
    candidates = [
        p
        for p in patch_files
        if not (patch_pr_map.get(p) and upstream_key not in patch_pr_map[p])
        and not (patch_repo_map.get(p) and repo_low not in patch_repo_map[p])
    ]
    if num_matched_upstreams == 1:
        return (sorted(candidates), [])
    return ([], sorted(candidates))


def build_inventory(
    *,
    local_repo: str,
    repo_root: Path,
    author: str,
    only_repos: list[str] | None = None,
    explicit_prs: list[str] | None = None,
    lookback_days: int = 90,
) -> dict[str, Any]:
    only_repo_set = {r.lower() for r in (only_repos or [])} if only_repos else None
    narrowed = bool(only_repo_set or explicit_prs)
    patch_pr_map, patch_repo_map, readme_repos = parse_patches_readme(repo_root)
    default_branch, local_prs = fetch_local_open_prs(local_repo)
    topo = compute_stack_topology(local_prs, default_branch)

    # Dynamic upstream repo discovery from patches/README.md and open local PR /pull/ URLs.
    allowed_owners = {o.lower() for o in DEFAULT_UPSTREAM_OWNERS}
    allowed_repos = {r.lower() for r in DEFAULT_UPSTREAM_REPOS}
    for repo in readme_repos:
        if repo.lower() != local_repo.lower():
            allowed_repos.add(repo.lower())

    # Separate structured explicit declarations from general body/comment citations.
    # Note: do NOT inject main's patches/README.md rows as mirror triggers (they can
    # reference historical already-merged PRs when a local cleanup PR deletes/edits old patches).
    local_strong_refs: dict[int, dict[NormKey, tuple[str, int]]] = {}
    local_cited_refs: dict[int, dict[NormKey, tuple[str, int]]] = {}
    for pr in local_prs:
        texts = [pr.get("body") or ""] + [
            c.get("body") or "" for c in (pr.get("comments") or {}).get("nodes") or []
        ]
        strong: dict[NormKey, tuple[str, int]] = {}
        cited: dict[NormKey, tuple[str, int]] = {}
        for t in texts:
            for repo, num in extract_structured_upstream_refs(t, exclude_repo=local_repo):
                strong.setdefault(norm_key(repo, num), (repo, num))
            for repo, num in extract_pr_refs(
                t, include_shorthand=True, exclude_repo=local_repo
            ):
                k = norm_key(repo, num)
                if k not in strong:
                    cited.setdefault(k, (repo, num))
            for repo in extract_pull_url_repos(t, exclude_repo=local_repo):
                allowed_repos.add(repo.lower())
        local_strong_refs[pr["number"]] = strong
        local_cited_refs[pr["number"]] = cited

    # Extra individual repos not already covered by allowed_owners.
    extra_repos = sorted(
        r
        for r in allowed_repos
        if r.split("/", 1)[0] not in allowed_owners and r != local_repo.lower()
    )

    # Discover Allan's upstream PRs, keyed strictly by normalized (repo.lower(), number).
    upstream_index: dict[NormKey, dict[str, Any]] = {}
    explicit_pr_keys: set[NormKey] | None = None
    explicit_pr_raw: dict[NormKey, tuple[str, int]] = {}
    if explicit_prs:
        explicit_pr_keys = set()
        for spec in explicit_prs:
            repo, num = parse_pr_spec(spec)
            nk = norm_key(repo, num)
            explicit_pr_keys.add(nk)
            explicit_pr_raw[nk] = (repo, num)
        for nk in sorted(explicit_pr_keys):
            repo, num = explicit_pr_raw[nk]
            detail = fetch_pr_detail(repo, num, include_threads=True)
            if detail:
                upstream_index[nk] = {
                    "repo": repo,
                    "number": num,
                    "key": f"{repo}#{num}",
                    "state": (detail.get("state") or "OPEN").upper(),
                    "title": detail.get("title") or "",
                    "url": detail.get("url") or f"https://github.com/{repo}/pull/{num}",
                    "body": detail.get("body") or "",
                    "is_draft": bool(detail.get("isDraft")),
                    "updated_at": detail.get("updatedAt") or "",
                    "author": ((detail.get("author") or {}).get("login") or ""),
                    "detail": detail,
                }
    else:
        cutoff = (
            dt.datetime.now(dt.timezone.utc) - dt.timedelta(days=lookback_days)
        ).strftime("%Y-%m-%dT%H:%M:%SZ")

        def ingest_search_results(items: list[dict[str, Any]], *, check_cutoff: bool) -> None:
            for item in items:
                repo = ((item.get("repository") or {}).get("nameWithOwner") or "").strip()
                if not repo or not is_in_scope_repo(
                    repo,
                    local_repo=local_repo,
                    allowed_owners=allowed_owners,
                    allowed_repos=allowed_repos,
                    only_repos=only_repo_set,
                ):
                    continue
                updated_at = item.get("updatedAt") or ""
                if check_cutoff and updated_at and updated_at < cutoff:
                    continue
                num = int(item["number"])
                state = (item.get("state") or "").upper()
                if state not in ("OPEN", "MERGED", "CLOSED"):
                    state = "OPEN"
                nk = norm_key(repo, num)
                if nk in upstream_index:
                    continue
                upstream_index[nk] = {
                    "repo": repo,
                    "number": num,
                    "key": f"{repo}#{num}",
                    "state": state,
                    "title": item.get("title") or "",
                    "url": item.get("url") or f"https://github.com/{repo}/pull/{num}",
                    "body": item.get("body") or "",
                    "is_draft": bool(item.get("isDraft")),
                    "updated_at": updated_at,
                    "author": author,
                    "detail": None,
                }

        if only_repo_set:
            repos_list = sorted(only_repo_set)
            ingest_search_results(
                search_author_prs(author=author, state="open", repos=repos_list),
                check_cutoff=False,
            )
            ingest_search_results(
                search_author_prs(author=author, state="closed", repos=repos_list),
                check_cutoff=True,
            )
        else:
            owners_list = sorted(allowed_owners)
            ingest_search_results(
                search_author_prs(author=author, state="open", owners=owners_list),
                check_cutoff=False,
            )
            ingest_search_results(
                search_author_prs(author=author, state="closed", owners=owners_list),
                check_cutoff=True,
            )
            if extra_repos:
                ingest_search_results(
                    search_author_prs(author=author, state="open", repos=extra_repos),
                    check_cutoff=False,
                )
                ingest_search_results(
                    search_author_prs(author=author, state="closed", repos=extra_repos),
                    check_cutoff=True,
                )

    def matches_narrow_filter(nk: NormKey) -> bool:
        if explicit_pr_keys is not None:
            return nk in explicit_pr_keys
        if only_repo_set is not None:
            return nk[0] in only_repo_set
        return True

    # Build upstream -> local backlink map from upstream PR bodies already in upstream_index.
    backlinks: dict[int, set[NormKey]] = {}
    local_repo_low = local_repo.lower()
    for nk, up in upstream_index.items():
        for ref_repo, ref_num in extract_pr_refs(up.get("body") or "", include_shorthand=True):
            if ref_repo.lower() == local_repo_low:
                backlinks.setdefault(ref_num, set()).add(nk)

    # Verify candidate refs from open local PRs:
    # - In full runs, verify every external ref (full URL or shorthand) so external repos
    #   referenced via shorthand aren't silently dropped.
    # - In narrowed runs (--pr / --only-repo), if a local PR touches any narrowed target,
    #   still verify ALL of its sibling refs so multi-upstream PRs never falsely auto-merge!
    # - On transient GhError, record in `unverified_refs` (GraphQL NOT_FOUND already returns None).
    # - Record non-author PullRequests separately so structured `Upstream:` lines pointing to
    #   a colleague's companion PR escalate instead of silently dropping out of all-merged checks.
    author_low = author.lower()
    verified_non_author: set[NormKey] = set()
    non_author_prs: dict[NormKey, dict[str, Any]] = {}
    unverified_refs: dict[NormKey, str] = {}
    sibling_only_keys: set[NormKey] = set()
    initial_searched_repos = set(extra_repos)
    newly_discovered_repos: set[str] = set()

    def ensure_verified(nk: NormKey, raw_repo: str, num: int, *, is_sibling: bool = False) -> None:
        if nk in upstream_index or nk in verified_non_author or nk in unverified_refs:
            return
        try:
            detail = fetch_pr_detail(raw_repo, num, include_threads=False)
        except GhError as exc:
            unverified_refs[nk] = str(exc)
            return
        if not detail:
            verified_non_author.add(nk)
            return
        pr_author = ((detail.get("author") or {}).get("login") or "").strip()
        canon_url = detail.get("url") or f"https://github.com/{raw_repo}/pull/{num}"
        url_match = PR_URL_RE.match(canon_url)
        canon_repo = f"{url_match.group(1)}/{url_match.group(2)}" if url_match else raw_repo
        if pr_author.lower() != author_low:
            verified_non_author.add(nk)
            non_author_prs[nk] = {
                "repo": canon_repo,
                "number": num,
                "key": f"{canon_repo}#{num}",
                "state": (detail.get("state") or "OPEN").upper(),
                "url": canon_url,
                "title": detail.get("title") or "",
                "author": pr_author or "unknown",
            }
            return
        upstream_index[nk] = {
            "repo": canon_repo,
            "number": num,
            "key": f"{canon_repo}#{num}",
            "state": (detail.get("state") or "OPEN").upper(),
            "title": detail.get("title") or "",
            "url": canon_url,
            "body": detail.get("body") or "",
            "is_draft": bool(detail.get("isDraft")),
            "updated_at": detail.get("updatedAt") or "",
            "author": author,
            "detail": None,
        }
        if is_sibling and not matches_narrow_filter(nk):
            sibling_only_keys.add(nk)
        elif not narrowed and canon_repo.lower() != local_repo_low:
            repo_low = canon_repo.lower()
            allowed_repos.add(repo_low)
            if repo_low.split("/", 1)[0] not in allowed_owners and repo_low not in initial_searched_repos:
                newly_discovered_repos.add(repo_low)

    for pr in local_prs:
        num = pr["number"]
        strong_map = local_strong_refs.get(num, {})
        cited_map = local_cited_refs.get(num, {})
        all_refs = dict(cited_map)
        all_refs.update(strong_map)
        if not all_refs:
            continue
        if narrowed:
            touches_target = any(matches_narrow_filter(nk) for nk in all_refs) or any(
                matches_narrow_filter(nk) for nk in backlinks.get(num, set())
            )
            if not touches_target:
                continue
        for nk, (raw_repo, ref_num) in sorted(all_refs.items()):
            ensure_verified(nk, raw_repo, ref_num, is_sibling=narrowed)

    # Search any external repos newly discovered via shorthand verification so sibling PRs
    # authored by `author` in those repos aren't missed (F19).
    if not narrowed and newly_discovered_repos:
        new_repos_list = sorted(newly_discovered_repos)
        ingest_search_results(
            search_author_prs(author=author, state="open", repos=new_repos_list),
            check_cutoff=False,
        )
        ingest_search_results(
            search_author_prs(author=author, state="closed", repos=new_repos_list),
            check_cutoff=True,
        )
        for nk, up in upstream_index.items():
            if nk[0] in newly_discovered_repos:
                for ref_repo, ref_num in extract_pr_refs(
                    up.get("body") or "", include_shorthand=True
                ):
                    if ref_repo.lower() == local_repo_low:
                        backlinks.setdefault(ref_num, set()).add(nk)

    # Recompute extra_repos in case shorthand verification discovered an external repo.
    extra_repos = sorted(
        r
        for r in allowed_repos
        if r.split("/", 1)[0] not in allowed_owners and r != local_repo_low
    )

    # Hydrate all OPEN in-scope upstream PRs with full health details.
    open_upstream_summaries: dict[NormKey, dict[str, Any]] = {}
    for nk, up in sorted(upstream_index.items()):
        if up["state"] != "OPEN":
            continue
        if nk in sibling_only_keys:
            continue
        if narrowed and not matches_narrow_filter(nk):
            continue
        detail = up.get("detail")
        if detail is None or "reviewThreads" not in detail:
            detail = fetch_pr_detail(up["repo"], up["number"], include_threads=True)
        if not detail:
            continue
        summary = summarize_open_pr_health(up["repo"], detail, author=author)
        open_upstream_summaries[nk] = summary

    # Match open local PRs <-> upstream PRs and compute mirror actions.
    mirror_actions: list[dict[str, Any]] = []
    unmatched_local_prs: list[dict[str, Any]] = []
    infer_pool = {
        nk: up
        for nk, up in upstream_index.items()
        if not narrowed or matches_narrow_filter(nk)
    }

    for pr in local_prs:
        num = pr["number"]
        strong_map = local_strong_refs.get(num, {})
        cited_map = local_cited_refs.get(num, {})
        back_keys = sorted(backlinks.get(num, set()))

        strong_verified: list[NormKey] = []
        strong_unverified: list[str] = []
        strong_non_author: list[dict[str, Any]] = []
        seen: set[NormKey] = set()
        for nk in sorted(strong_map):
            if nk in upstream_index and nk not in seen:
                seen.add(nk)
                strong_verified.append(nk)
            elif nk in unverified_refs:
                raw_repo, ref_num = strong_map[nk]
                strong_unverified.append(f"{raw_repo}#{ref_num}")
            elif nk in non_author_prs:
                strong_non_author.append(non_author_prs[nk])
        for nk in back_keys:
            if nk in upstream_index and nk not in seen:
                seen.add(nk)
                strong_verified.append(nk)

        cited_verified: list[NormKey] = []
        cited_unverified: list[str] = []
        if not strong_verified and not strong_unverified and not strong_non_author:
            for nk in sorted(cited_map):
                if nk in upstream_index and nk not in seen:
                    seen.add(nk)
                    cited_verified.append(nk)
                elif nk in unverified_refs and is_in_scope_repo(
                    cited_map[nk][0],
                    local_repo=local_repo,
                    allowed_owners=allowed_owners,
                    allowed_repos=allowed_repos,
                    only_repos=only_repo_set,
                ):
                    raw_repo, ref_num = cited_map[nk]
                    cited_unverified.append(f"{raw_repo}#{ref_num}")

        if strong_verified or strong_unverified or strong_non_author:
            matched_keys = strong_verified
            pr_unverified = strong_unverified
            pr_non_author = strong_non_author
            confidence = "explicit"
            ambiguous = False
            inferred_meta: dict[str, Any] | None = None
        elif cited_verified or cited_unverified:
            matched_keys = cited_verified
            pr_unverified = cited_unverified
            pr_non_author = []
            confidence = "cited"
            ambiguous = False
            inferred_meta = None
        else:
            # Block title inference only for refs that weren't resolved as non-author/non-PR
            # (e.g., refs outside a narrowed --pr/--only-repo scope or transient errors).
            # Context citations of other authors' PRs (in verified_non_author) do not block inference.
            all_candidate_keys = set(strong_map) | set(cited_map) | set(back_keys)
            has_unresolved_other_refs = any(
                nk not in verified_non_author for nk in all_candidate_keys
            )
            if has_unresolved_other_refs:
                unmatched_local_prs.append(
                    {
                        "local_pr": num,
                        "local_url": pr.get("url") or "",
                        "local_title": pr.get("title") or "",
                        "base_ref": pr.get("baseRefName") or "",
                        "stack_role": topo[num]["stack_role"],
                    }
                )
                continue
            best_key, score, shared, ambiguous = infer_upstream_match(pr, infer_pool)
            if best_key is None:
                unmatched_local_prs.append(
                    {
                        "local_pr": num,
                        "local_url": pr.get("url") or "",
                        "local_title": pr.get("title") or "",
                        "base_ref": pr.get("baseRefName") or "",
                        "stack_role": topo[num]["stack_role"],
                    }
                )
                continue
            matched_keys = [best_key]
            pr_unverified = []
            pr_non_author = []
            confidence = "inferred"
            inferred_meta = {"score": score, "shared_tokens": shared}

        if (
            narrowed
            and not any(matches_narrow_filter(nk) for nk in matched_keys)
            and not pr_unverified
            and not any(
                matches_narrow_filter(norm_key(u["repo"], u["number"]))
                for u in pr_non_author
            )
        ):
            unmatched_local_prs.append(
                {
                    "local_pr": num,
                    "local_url": pr.get("url") or "",
                    "local_title": pr.get("title") or "",
                    "base_ref": pr.get("baseRefName") or "",
                    "stack_role": topo[num]["stack_role"],
                }
            )
            continue

        matched_upstreams = [upstream_index[k] for k in matched_keys]
        plan = plan_mirror_action(
            pr,
            topo[num],
            matched_upstreams,
            confidence,
            ambiguous=ambiguous,
            unverified_refs=pr_unverified,
            non_author_upstreams=pr_non_author,
        )
        if (
            plan["action"] in ("auto_merge", "auto_merge_and_retarget", "verify_then_merge")
            and (pr.get("mergeable") or "UNKNOWN") == "UNKNOWN"
        ):
            rest_m, rest_s = resolve_mergeable_via_rest(local_repo, num)
            if rest_m == "CONFLICTING" or rest_s == "DIRTY":
                plan["needs_conflict_resolution"] = True
        if inferred_meta:
            plan["inferred_match"] = inferred_meta
        mirror_actions.append(plan)

        # Attach local PR & narrowly-matched patch files onto open upstream summaries.
        for k in matched_keys:
            if k in open_upstream_summaries:
                open_upstream_summaries[k]["linked_local_prs"].append(
                    {
                        "local_pr": num,
                        "url": pr.get("url") or "",
                        "head_ref": pr.get("headRefName") or "",
                        "base_ref": pr.get("baseRefName") or "",
                        "stack_role": topo[num]["stack_role"],
                        "match_confidence": confidence,
                    }
                )
                matched_p, unmapped_p = select_patches_for_upstream(
                    plan["patch_files"],
                    k,
                    num_matched_upstreams=len(matched_keys),
                    patch_pr_map=patch_pr_map,
                    patch_repo_map=patch_repo_map,
                )
                if confidence == "cited":
                    # For prose-cited links, trust only exact patches/README.md PR hits
                    # directly; route other patches through unmapped_local_patch_files so
                    # Step 4 verifies target before regenerating.
                    exact_p = [p for p in matched_p if k in patch_pr_map.get(p, set())]
                    verify_p = [p for p in matched_p if p not in exact_p] + unmapped_p
                    matched_p, unmapped_p = exact_p, verify_p
                existing_patches = set(open_upstream_summaries[k]["matched_patch_files"])
                existing_patches.update(matched_p)
                open_upstream_summaries[k]["matched_patch_files"] = sorted(existing_patches)
                existing_unmapped = set(open_upstream_summaries[k]["unmapped_local_patch_files"])
                existing_unmapped.update(unmapped_p)
                open_upstream_summaries[k]["unmapped_local_patch_files"] = sorted(existing_unmapped)

    # Sort mirror actions so actionable mirrors appear first.
    action_order = {
        "auto_merge": 0,
        "auto_merge_and_retarget": 1,
        "auto_close": 2,
        "verify_then_merge": 3,
        "verify_then_close": 4,
        "escalate_draft_local": 5,
        "escalate_local_ci_failing": 6,
        "escalate_unverified_refs": 7,
        "escalate_non_author_upstream": 8,
        "escalate_stack_bottom_close": 9,
        "escalate_mid_stack": 10,
        "escalate_mixed_upstream": 11,
        "escalate_ambiguous_match": 12,
        "keep_open": 13,
    }
    mirror_actions.sort(key=lambda a: (action_order.get(a["action"], 99), a["local_pr"]))

    open_list = sorted(
        open_upstream_summaries.values(),
        key=lambda u: (0 if u["needs_attention"] else 1, u["is_draft"], u["repo"].lower(), u["number"]),
    )

    return {
        "generated_at": dt.datetime.now(dt.timezone.utc).strftime("%Y-%m-%dT%H:%M:%SZ"),
        "scope": {
            "author": author,
            "local_repo": local_repo,
            "default_branch": default_branch,
            "upstream_owners": sorted(allowed_owners),
            "upstream_extra_repos": extra_repos,
            "only_repos": sorted(only_repo_set) if only_repo_set else None,
            "explicit_prs": sorted(f"{explicit_pr_raw[nk][0]}#{explicit_pr_raw[nk][1]}" for nk in explicit_pr_keys)
            if explicit_pr_keys
            else None,
        },
        "counts": {
            "open_upstream_prs": len(open_list),
            "open_upstream_needing_attention": sum(1 for u in open_list if u["needs_attention"]),
            "open_local_prs": len(local_prs),
            "mirror_actions": len(mirror_actions),
            "unmatched_local_prs": len(unmatched_local_prs),
        },
        "mirror_actions": mirror_actions,
        "upstream_prs": open_list,
        "unmatched_local_prs": unmatched_local_prs,
    }


def format_text(inv: dict[str, Any]) -> str:
    lines: list[str] = []
    sc = inv["scope"]
    ct = inv["counts"]
    lines.append(
        f"Upstream PR inventory for {sc['author']} (local: {sc['local_repo']}, "
        f"open upstream: {ct['open_upstream_prs']}, needing attention: {ct['open_upstream_needing_attention']})"
    )
    lines.append("")
    lines.append("== Mirror actions (allanclempe/omarchy-m4) ==")
    actionable = [m for m in inv["mirror_actions"] if m["action"] != "keep_open"]
    if not actionable:
        lines.append("  (none)")
    for m in actionable:
        ups = ", ".join(f"{u['key']} [{u['state']}]" for u in m["upstream_prs"])
        extra = ""
        if m["retarget_prs"]:
            extra += f" retarget={m['retarget_prs']}"
        if m["needs_conflict_resolution"]:
            extra += " CONFLICTING"
        lines.append(
            f"  #{m['local_pr']} ({m['stack_role']}, {m['match_confidence']}): "
            f"{m['action']}{extra} <- {ups}"
        )
        lines.append(f"    {m['reason']}")

    lines.append("")
    lines.append("== Open upstream PRs ==")
    if not inv["upstream_prs"]:
        lines.append("  (none)")
    for u in inv["upstream_prs"]:
        draft = " [DRAFT]" if u["is_draft"] else ""
        flags = ", ".join(u["needs_attention"]) if u["needs_attention"] else "healthy"
        local_refs = ", ".join(f"#{lp['local_pr']}" for lp in u["linked_local_prs"])
        local_tag = f" (local: {local_refs})" if local_refs else ""
        lines.append(
            f"  {u['key']}{draft} [{u['mergeable']}/{u['merge_state_status']}] "
            f"({flags}){local_tag}: {u['title']}"
        )
        if u["matched_patch_files"]:
            lines.append(f"    patches: {', '.join(u['matched_patch_files'])}")
        if u.get("unmapped_local_patch_files"):
            lines.append(
                f"    unmapped local patches (verify target): {', '.join(u['unmapped_local_patch_files'])}"
            )
    return "\n".join(lines)


def main(argv: list[str] | None = None) -> int:
    parser = argparse.ArgumentParser(
        description="Inventory Allan's upstream PRs and compute mirror actions for omarchy-m4."
    )
    parser.add_argument("--local-repo", help="Local GitHub repo (default: origin remote)")
    parser.add_argument("--repo-root", help="Path to local omarchy-m4 checkout")
    parser.add_argument("--author", help="GitHub author login (default: authenticated gh user)")
    parser.add_argument(
        "--only-repo",
        action="append",
        help="Restrict upstream inspection to owner/repo (repeatable)",
    )
    parser.add_argument(
        "--pr",
        action="append",
        help="Inspect only specific upstream PR(s) (owner/repo#N or URL, repeatable)",
    )
    parser.add_argument(
        "--lookback-days",
        type=int,
        default=90,
        help="Lookback window for recently merged/closed upstream PRs (default: 90)",
    )
    parser.add_argument(
        "--format",
        choices=("json", "text"),
        default="json",
        help="Output format (default: json)",
    )
    args = parser.parse_args(argv)

    try:
        repo_root = detect_repo_root(args.repo_root)
        local_repo = detect_local_repo(args.local_repo, repo_root)
        author = detect_author(args.author)
        inventory = build_inventory(
            local_repo=local_repo,
            repo_root=repo_root,
            author=author,
            only_repos=args.only_repo,
            explicit_prs=args.pr,
            lookback_days=args.lookback_days,
        )
    except (GhError, ValueError) as exc:
        print(f"error: {exc}", file=sys.stderr)
        return 1

    if args.format == "text":
        print(format_text(inventory))
    else:
        json.dump(inventory, sys.stdout, indent=2)
        sys.stdout.write("\n")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
