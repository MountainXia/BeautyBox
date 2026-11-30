#!/usr/bin/env bash
set -euo pipefail

usage() {
  cat <<'EOF'
Usage: check-git-backup-status.sh [OPTIONS]

Lightweight, read-only, zero-AI-token Git backup & worktree inventory check for BeautyBox.

Options:
  --repo PATH   Target Git repository path (default: script parent repo root)
  --fetch       Run 'git fetch origin --prune' before inspecting refs (default: offline)
  --json        Emit machine-readable JSON report
  --quiet       Only print output when unbacked commits, stashes, or dirty files exist
  -h, --help    Show this help message

Exit codes:
  0  Clean: no dirty worktrees, no stashes, and all active non-main branches are backed up on origin
  2  Action/Backup needed: unpushed commits, stashes, or uncommitted changes detected
  1  Script or Git execution error
EOF
}

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_PATH=""
DO_FETCH=0
JSON_OUT=0
QUIET=0

while [[ $# -gt 0 ]]; do
  case "$1" in
    --repo)
      [[ $# -ge 2 ]] || { echo "Error: --repo requires a path" >&2; exit 1; }
      REPO_PATH="$2"
      shift 2
      ;;
    --fetch)
      DO_FETCH=1
      shift
      ;;
    --json)
      JSON_OUT=1
      shift
      ;;
    --quiet)
      QUIET=1
      shift
      ;;
    -h|--help)
      usage
      exit 0
      ;;
    *)
      echo "Error: Unknown option: $1" >&2
      usage >&2
      exit 1
      ;;
  esac
done

if [[ -z "$REPO_PATH" ]]; then
  if git -C "$SCRIPT_DIR" rev-parse --show-toplevel >/dev/null 2>&1; then
    REPO_PATH="$(git -C "$SCRIPT_DIR" rev-parse --show-toplevel)"
  else
    REPO_PATH="$(pwd)"
  fi
fi

if ! git -C "$REPO_PATH" rev-parse --git-dir >/dev/null 2>&1; then
  echo "Error: Not a git repository: $REPO_PATH" >&2
  exit 1
fi

if [[ "$DO_FETCH" -eq 1 ]]; then
  git -C "$REPO_PATH" fetch origin --prune >/dev/null
fi

python3 - "$REPO_PATH" "$JSON_OUT" "$QUIET" "$DO_FETCH" <<'PY'
import json
import subprocess
import sys
from datetime import datetime, timezone

repo_path = sys.argv[1]
json_out = sys.argv[2] == "1"
quiet = sys.argv[3] == "1"
did_fetch = sys.argv[4] == "1"

RETAINED_UNTRACKED = {"测试情况.docx"}


def run_git(cwd, *args):
    proc = subprocess.run(
        ["git", "-C", cwd, *args],
        capture_output=True,
        text=True,
        check=True,
    )
    return proc.stdout


def parse_worktrees(repo):
    raw = run_git(repo, "worktree", "list", "--porcelain")
    worktrees = []
    cur = {}
    for line in raw.splitlines():
        if not line.strip():
            if cur:
                worktrees.append(cur)
                cur = {}
            continue
        key, _, val = line.partition(" ")
        if key == "worktree":
            cur["path"] = val
        elif key == "HEAD":
            cur["head"] = val
        elif key == "branch":
            cur["branch"] = val.removeprefix("refs/heads/")
        elif key == "detached":
            cur["detached"] = True
        elif key == "prunable":
            cur["prunable"] = val or True
    if cur:
        worktrees.append(cur)

    for wt in worktrees:
        wt.setdefault("branch", None)
        wt.setdefault("detached", False)
        wt.setdefault("prunable", False)
        status_raw = run_git(wt["path"], "-c", "core.quotePath=false", "status", "--porcelain=v1")
        dirty_tracked = []
        untracked_other = []
        retained_files = []
        for sline in status_raw.splitlines():
            if not sline:
                continue
            code = sline[:2]
            rel_path = sline[3:]
            if code == "??":
                if rel_path in RETAINED_UNTRACKED:
                    retained_files.append(rel_path)
                else:
                    untracked_other.append(rel_path)
            else:
                dirty_tracked.append({"status": code.strip(), "path": rel_path})
        wt["dirty_tracked"] = dirty_tracked
        wt["untracked_other"] = untracked_other
        wt["retained_user_files"] = retained_files
        wt["is_clean_code"] = (len(dirty_tracked) == 0 and len(untracked_other) == 0)
    return worktrees


def parse_branches(repo, worktrees):
    wt_by_branch = {wt["branch"]: wt["path"] for wt in worktrees if wt.get("branch")}
    remote_refs = {}
    for rline in run_git(repo, "for-each-ref", "--format=%(refname:short)\t%(objectname)", "refs/remotes/origin").splitlines():
        if not rline.strip():
            continue
        rname, rsha = rline.split("\t", 1)
        remote_refs[rname] = rsha

    raw = run_git(
        repo,
        "for-each-ref",
        "--format=%(refname:short)\t%(objectname:short)\t%(objectname)\t%(upstream:short)",
        "refs/heads",
    )
    branches = []
    for line in raw.splitlines():
        if not line.strip():
            continue
        parts = line.split("\t")
        name = parts[0]
        short_sha = parts[1]
        full_sha = parts[2]
        upstream = parts[3] if len(parts) > 3 and parts[3] else None

        unbacked_count = int(
            run_git(repo, "rev-list", "--count", name, "--not", "--remotes=origin").strip()
        )
        unbacked_commits = []
        if unbacked_count > 0:
            log_raw = run_git(
                repo,
                "log",
                "--format=%h\t%ci\t%s",
                name,
                "--not",
                "--remotes=origin",
            )
            for cline in log_raw.splitlines():
                csha, cdate, csubj = cline.split("\t", 2)
                unbacked_commits.append({"sha": csha, "date": cdate, "subject": csubj})

        target_remote = upstream or (f"origin/{name}" if f"origin/{name}" in remote_refs else None)
        ahead_target = 0
        behind_target = 0
        upstream_synced = False
        if target_remote and target_remote in remote_refs:
            upstream_synced = (remote_refs[target_remote] == full_sha)
            if not upstream_synced:
                counts = run_git(repo, "rev-list", "--left-right", "--count", f"{target_remote}...{name}").strip()
                behind_s, ahead_s = counts.split()
                behind_target = int(behind_s)
                ahead_target = int(ahead_s)

        if target_remote and upstream_synced:
            sync_state = "SYNCED"
        elif target_remote and (ahead_target > 0 or behind_target > 0):
            sync_state = f"AHEAD/BEHIND {target_remote} (+{ahead_target}/-{behind_target})"
        elif unbacked_count > 0:
            sync_state = f"LOCAL ONLY (+{unbacked_count} commits)"
        else:
            sync_state = "AT ORIGIN BASELINE (branch ref not on origin)"

        branches.append(
            {
                "name": name,
                "sha": short_sha,
                "full_sha": full_sha,
                "upstream": upstream,
                "compared_remote": target_remote,
                "upstream_synced": upstream_synced,
                "ahead_remote": ahead_target,
                "behind_remote": behind_target,
                "commits_not_on_origin": unbacked_count,
                "sync_state": sync_state,
                "unbacked_commits": unbacked_commits,
                "worktree": wt_by_branch.get(name),
            }
        )

    # Check if any unbacked local branch has all its commits cherry-picked into another branch.
    for br in branches:
        br["superseded_by"] = None
        if br["commits_not_on_origin"] == 0:
            continue
        for other in branches:
            if other["name"] == br["name"]:
                continue
            cherry_raw = run_git(repo, "cherry", other["name"], br["name"])
            lines = [ln for ln in cherry_raw.splitlines() if ln.strip()]
            if lines and all(ln.startswith("- ") for ln in lines):
                br["superseded_by"] = other["name"]
                break

    return branches


origin_url = run_git(repo_path, "remote", "get-url", "origin").strip()
worktrees = parse_worktrees(repo_path)
branches = parse_branches(repo_path, worktrees)
stashes = [ln for ln in run_git(repo_path, "stash", "list").splitlines() if ln.strip()]
tags = [ln for ln in run_git(repo_path, "tag", "-l").splitlines() if ln.strip()]

dirty_worktrees = [wt["path"] for wt in worktrees if not wt["is_clean_code"]]
detached_worktrees = [
    {"path": wt["path"], "head": wt["head"][:7]} for wt in worktrees if wt["detached"]
]
unbacked_non_main = [
    br for br in branches if br["name"] != "main" and (br["commits_not_on_origin"] > 0 or br["ahead_remote"] > 0)
]
main_branch = next((br for br in branches if br["name"] == "main"), None)
main_diverged = bool(
    main_branch and (main_branch["ahead_remote"] > 0 or main_branch["behind_remote"] > 0 or main_branch["commits_not_on_origin"] > 0)
)

needs_attention = bool(dirty_worktrees or stashes or unbacked_non_main)

report = {
    "checked_at_utc": datetime.now(timezone.utc).strftime("%Y-%m-%dT%H:%M:%SZ"),
    "repo_path": repo_path,
    "origin_url": origin_url,
    "fetched_origin": did_fetch,
    "needs_backup_or_attention": needs_attention,
    "main_has_local_divergence": main_diverged,
    "summary": {
        "worktree_count": len(worktrees),
        "dirty_worktree_count": len(dirty_worktrees),
        "detached_worktree_count": len(detached_worktrees),
        "branch_count": len(branches),
        "unbacked_non_main_branch_count": len(unbacked_non_main),
        "stash_count": len(stashes),
        "tags": tags,
    },
    "worktrees": worktrees,
    "branches": branches,
    "stashes": stashes,
}

exit_code = 2 if needs_attention else 0

if json_out:
    print(json.dumps(report, ensure_ascii=False, indent=2))
    sys.exit(exit_code)

if quiet and exit_code == 0:
    sys.exit(0)

print(f"BeautyBox Git Backup Check ({report['checked_at_utc']})")
print(f"Repo: {repo_path} | Origin: {origin_url} | Fetch: {'yes' if did_fetch else 'no (cached)'}")
print("")
print("== Branches ==")
for br in branches:
    status = br["sync_state"]
    if br["superseded_by"]:
        status += f" [already cherry-picked into {br['superseded_by']}]"
    upstream_label = br["upstream"] or (f"matches {br['compared_remote']}" if br["compared_remote"] else "(no upstream)")
    wt_label = br["worktree"] or "(not checked out)"
    print(f"- {br['name']} @ {br['sha']} | {status} | upstream: {upstream_label} | wt: {wt_label}")
    for c in br["unbacked_commits"]:
        print(f"    * {c['sha']} ({c['date']}) {c['subject']}")

print("")
print("== Worktrees ==")
for wt in worktrees:
    ref_label = wt["branch"] if wt["branch"] else f"DETACHED @ {wt['head'][:7]}"
    clean_label = "CLEAN" if wt["is_clean_code"] else "DIRTY"
    notes = []
    if wt["retained_user_files"]:
        notes.append("retained: " + ", ".join(wt["retained_user_files"]))
    if wt["dirty_tracked"]:
        notes.append(f"tracked changes: {len(wt['dirty_tracked'])}")
    if wt["untracked_other"]:
        notes.append(f"untracked: {len(wt['untracked_other'])}")
    note_str = f" ({'; '.join(notes)})" if notes else ""
    print(f"- {wt['path']} [{ref_label}] -> {clean_label}{note_str}")

print("")
print(f"Stashes: {len(stashes)} | Tags: {', '.join(tags) if tags else '(none)'}")
if needs_attention:
    print("RESULT: ACTION NEEDED (unbacked non-main branches, dirty worktrees, or stashes detected)")
else:
    print("RESULT: OK (all non-main branches backed up on origin and all worktrees clean)")

sys.exit(exit_code)
PY
