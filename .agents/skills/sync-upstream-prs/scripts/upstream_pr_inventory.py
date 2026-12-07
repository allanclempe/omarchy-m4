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
    r"(?<![A-Za-z0-9_.-/])([A-Za-z0-9_.-]+/[A-Za-z0-9_.-]+)#(\d+)"
    r"((?:(?:\s*,\s*(?:and\s+|&\s+)?|\s+(?:and|&)\s+)#\d+)*)\b"
)
GREPTILE_FIVE_OF_FIVE_RE = re.compile(r"Confidence Score:\s*5/5\b", re.IGNORECASE)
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


def parse_patches_readme(repo_root: Path) -> tuple[dict[str, list[tuple[str, int]]], set[str]]:
    """Parse patches/README.md for patch->upstream PR mappings and upstream repos."""
    readme = repo_root / "patches" / "README.md"
    patch_map: dict[str, list[tuple[str, int]]] = {}
    repos: set[str] = set()
    if not readme.is_file():
        return patch_map, repos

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
            patch_map[patch_path] = sorted(refs)
            for repo, _num in refs:
                repos.add(repo)
        # Also pick up explicit owner/repo in the Upstream column.
        up_match = re.match(r"^([A-Za-z0-9_.-]+/[A-Za-z0-9_.-]+)\b", cols[1])
        if up_match:
            repos.add(up_match.group(1))
    return patch_map, repos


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
                    ... on CheckRun { name status conclusion detailsUrl }
                    ... on StatusContext { context state targetUrl }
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
    if low_login == "coderabbitai" and "<!-- This is an auto-generated comment: summarize by coderabbit.ai -->" in text:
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
    contexts = (rollup.get("contexts") or {}).get("nodes") or []
    checks_by_name: dict[str, dict[str, Any]] = {}
    for ctx in contexts:
        typename = ctx.get("__typename")
        if typename == "CheckRun":
            cname = ctx.get("name") or "unnamed-check"
            checks_by_name[cname] = {
                "name": cname,
                "kind": "CheckRun",
                "status": ctx.get("status") or "",
                "conclusion": ctx.get("conclusion") or "",
                "url": ctx.get("detailsUrl") or "",
            }
        elif typename == "StatusContext":
            cname = ctx.get("context") or "unnamed-status"
            checks_by_name[cname] = {
                "name": cname,
                "kind": "StatusContext",
                "status": ctx.get("state") or "",
                "conclusion": ctx.get("state") or "",
                "url": ctx.get("targetUrl") or "",
            }

    failing_checks: list[dict[str, Any]] = []
    pending_checks: list[dict[str, Any]] = []
    for chk in checks_by_name.values():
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

    # Top-level comments since author's latest comment
    top_comments = (pr.get("comments") or {}).get("nodes") or []
    last_author_comment_at = ""
    for c in top_comments:
        login, _atype = classify_author(c.get("author"))
        ts = c.get("createdAt") or ""
        if login.lower() == author_low and ts > last_author_comment_at:
            last_author_comment_at = ts

    unanswered_comments: list[dict[str, Any]] = []
    has_human_comment = False
    has_bot_comment = False
    for c in top_comments:
        login, atype = classify_author(c.get("author"))
        ts = c.get("createdAt") or ""
        if login.lower() == author_low:
            continue
        if last_author_comment_at and ts <= last_author_comment_at:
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

    # Latest decisive review state per reviewer
    latest_review_by_user: dict[str, dict[str, Any]] = {}
    for rev in (pr.get("reviews") or {}).get("nodes") or []:
        login, atype = classify_author(rev.get("author"))
        if login.lower() == author_low:
            continue
        rstate = rev.get("state") or ""
        if rstate in ("APPROVED", "CHANGES_REQUESTED", "DISMISSED"):
            latest_review_by_user[login.lower()] = {
                "author": login,
                "author_type": atype,
                "state": rstate,
                "submitted_at": rev.get("submittedAt") or "",
                "body": rev.get("body") or "",
                "url": rev.get("url"),
            }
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
    if failing_checks:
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
        "rollup_state": rollup.get("state"),
        "failing_checks": failing_checks,
        "pending_checks": pending_checks,
        "changes_requested_reviews": changes_requested,
        "unresolved_threads": unresolved_threads,
        "unanswered_comments": unanswered_comments,
        "needs_attention": needs_attention,
        "linked_local_prs": [],
        "matched_patch_files": [],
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
) -> dict[str, Any]:
    states = [u["state"].upper() for u in matched_upstreams]
    role = topo["stack_role"]
    child_prs = topo["child_prs"]
    parent_pr = topo["parent_pr"]
    conflicts = (
        local_pr.get("mergeable") == "CONFLICTING"
        or local_pr.get("mergeStateStatus") == "DIRTY"
    )

    reason = ""
    retarget_prs: list[int] = []

    if ambiguous:
        action = "escalate_ambiguous_match"
        reason = "Multiple upstream PRs matched by title similarity; confirm which one corresponds."
    elif any(s == "OPEN" for s in states):
        action = "keep_open"
        open_keys = [u["key"] for u in matched_upstreams if u["state"].upper() == "OPEN"]
        reason = f"Waiting on open upstream PR(s): {', '.join(open_keys)}."
    elif all(s == "MERGED" for s in states):
        if match_confidence != "explicit":
            if role in ("standalone", "stack_bottom"):
                action = "verify_then_merge"
                retarget_prs = child_prs if role == "stack_bottom" else []
                reason = (
                    "Matched by title similarity (no explicit link); inspect diffs to confirm "
                    "identity before merging."
                )
            else:
                action = "escalate_mid_stack"
                reason = (
                    f"Inferred upstream merge on {role} PR (base '{local_pr['baseRefName']}', "
                    f"parent #{parent_pr}); needs decision."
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
        if match_confidence != "explicit":
            if role == "standalone":
                action = "verify_then_close"
                reason = (
                    "Matched by title similarity (no explicit link); inspect diffs to confirm "
                    "identity before closing."
                )
            else:
                action = "escalate_mid_stack"
                reason = (
                    f"Inferred upstream close on stacked PR ({role}); needs decision to avoid "
                    "corrupting child or parent branches."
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
        "is_draft": bool(local_pr.get("isDraft")),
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
        "patch_files": patch_files,
        "action": action,
        "retarget_prs": retarget_prs,
        "reason": reason,
    }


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
    patch_map, readme_repos = parse_patches_readme(repo_root)
    default_branch, local_prs = fetch_local_open_prs(local_repo)
    topo = compute_stack_topology(local_prs, default_branch)

    # Dynamic upstream repo discovery from patches/README.md and open local PR /pull/ URLs.
    allowed_owners = {o.lower() for o in DEFAULT_UPSTREAM_OWNERS}
    allowed_repos = {r.lower() for r in DEFAULT_UPSTREAM_REPOS}
    for repo in readme_repos:
        if repo.lower() != local_repo.lower():
            allowed_repos.add(repo.lower())

    local_refs: dict[int, set[tuple[str, int]]] = {}
    for pr in local_prs:
        texts = [pr.get("body") or ""] + [
            c.get("body") or "" for c in (pr.get("comments") or {}).get("nodes") or []
        ]
        refs: set[tuple[str, int]] = set()
        for t in texts:
            refs |= extract_pr_refs(t, include_shorthand=True, exclude_repo=local_repo)
            for repo in extract_pull_url_repos(t, exclude_repo=local_repo):
                allowed_repos.add(repo.lower())
        for f in (pr.get("files") or {}).get("nodes") or []:
            fpath = f.get("path") or ""
            for pair in patch_map.get(fpath, []):
                if pair[0].lower() != local_repo.lower():
                    refs.add(pair)
                    allowed_repos.add(pair[0].lower())
        local_refs[pr["number"]] = refs

    # Extra individual repos not already covered by allowed_owners.
    extra_repos = sorted(
        r
        for r in allowed_repos
        if r.split("/", 1)[0] not in allowed_owners and r != local_repo.lower()
    )

    # Discover Allan's upstream PRs.
    upstream_index: dict[tuple[str, int], dict[str, Any]] = {}
    explicit_pr_keys: set[tuple[str, int]] | None = None
    if explicit_prs:
        explicit_pr_keys = {parse_pr_spec(s) for s in explicit_prs}
        for repo, num in sorted(explicit_pr_keys):
            detail = fetch_pr_detail(repo, num, include_threads=True)
            if detail:
                upstream_index[(repo, num)] = {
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
                upstream_index[(repo, num)] = {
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

    # Verify any candidate reference from open local PRs that isn't already in upstream_index,
    # keeping ONLY PullRequests authored by `author` (filters out issues & context citations).
    author_low = author.lower()
    verified_non_author: set[tuple[str, int]] = set()
    for _local_num, refs in local_refs.items():
        for repo, num in sorted(refs):
            key = (repo, num)
            if key in upstream_index or key in verified_non_author:
                continue
            if explicit_pr_keys is not None and key not in explicit_pr_keys:
                continue
            if not is_in_scope_repo(
                repo,
                local_repo=local_repo,
                allowed_owners=allowed_owners,
                allowed_repos=allowed_repos,
                only_repos=only_repo_set,
            ):
                continue
            try:
                detail = fetch_pr_detail(repo, num, include_threads=False)
            except GhError:
                verified_non_author.add(key)
                continue
            if not detail:
                verified_non_author.add(key)
                continue
            pr_author = ((detail.get("author") or {}).get("login") or "").lower()
            if pr_author != author_low:
                verified_non_author.add(key)
                continue
            upstream_index[key] = {
                "repo": repo,
                "number": num,
                "key": f"{repo}#{num}",
                "state": (detail.get("state") or "OPEN").upper(),
                "title": detail.get("title") or "",
                "url": detail.get("url") or f"https://github.com/{repo}/pull/{num}",
                "body": detail.get("body") or "",
                "is_draft": bool(detail.get("isDraft")),
                "updated_at": detail.get("updatedAt") or "",
                "author": author,
                "detail": None,
            }

    # Case-insensitive key lookup for upstream_index.
    upstream_by_low: dict[tuple[str, int], tuple[str, int]] = {
        (repo.lower(), num): (repo, num) for repo, num in upstream_index
    }

    # Build upstream -> local backlink map from upstream PR bodies.
    backlinks: dict[int, set[tuple[str, int]]] = {}
    local_repo_low = local_repo.lower()
    for key, up in upstream_index.items():
        for ref_repo, ref_num in extract_pr_refs(up.get("body") or "", include_shorthand=True):
            if ref_repo.lower() == local_repo_low:
                backlinks.setdefault(ref_num, set()).add(key)

    # Hydrate all OPEN in-scope upstream PRs with full health details.
    open_upstream_summaries: dict[tuple[str, int], dict[str, Any]] = {}
    for key, up in sorted(upstream_index.items(), key=lambda kv: (kv[0][0].lower(), kv[0][1])):
        if up["state"] != "OPEN":
            continue
        detail = up.get("detail")
        if detail is None or "reviewThreads" not in detail:
            detail = fetch_pr_detail(up["repo"], up["number"], include_threads=True)
        if not detail:
            continue
        summary = summarize_open_pr_health(up["repo"], detail, author=author)
        open_upstream_summaries[key] = summary

    # Match open local PRs <-> upstream PRs and compute mirror actions.
    mirror_actions: list[dict[str, Any]] = []
    unmatched_local_prs: list[dict[str, Any]] = []

    for pr in local_prs:
        num = pr["number"]
        explicit_keys: list[tuple[str, int]] = []
        seen_keys: set[tuple[str, int]] = set()
        for ref_repo, ref_num in sorted(local_refs.get(num, set())):
            canon = upstream_by_low.get((ref_repo.lower(), ref_num))
            if canon and canon not in seen_keys:
                seen_keys.add(canon)
                explicit_keys.append(canon)
        for back_key in sorted(backlinks.get(num, set())):
            if back_key not in seen_keys:
                seen_keys.add(back_key)
                explicit_keys.append(back_key)

        if explicit_keys:
            matched_keys = explicit_keys
            confidence = "explicit"
            ambiguous = False
            inferred_meta: dict[str, Any] | None = None
        else:
            best_key, score, shared, ambiguous = infer_upstream_match(pr, upstream_index)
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
            confidence = "inferred"
            inferred_meta = {"score": score, "shared_tokens": shared}

        matched_upstreams = [upstream_index[k] for k in matched_keys]
        plan = plan_mirror_action(
            pr,
            topo[num],
            matched_upstreams,
            confidence,
            ambiguous=ambiguous,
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

        # Attach local PR & patch file references back onto any open upstream summary.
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
                existing_patches = set(open_upstream_summaries[k]["matched_patch_files"])
                existing_patches.update(plan["patch_files"])
                open_upstream_summaries[k]["matched_patch_files"] = sorted(existing_patches)

    # Sort mirror actions so actionable mirrors appear first.
    action_order = {
        "auto_merge": 0,
        "auto_merge_and_retarget": 1,
        "auto_close": 2,
        "verify_then_merge": 3,
        "verify_then_close": 4,
        "escalate_stack_bottom_close": 5,
        "escalate_mid_stack": 6,
        "escalate_mixed_upstream": 7,
        "escalate_ambiguous_match": 8,
        "keep_open": 9,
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
            "explicit_prs": sorted(f"{r}#{n}" for r, n in explicit_pr_keys)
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
