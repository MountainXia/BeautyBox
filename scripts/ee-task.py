#!/usr/bin/env python3
"""One bounded ee review or patch proposal from explicitly selected committed source."""
import argparse
import fcntl
import hashlib
import json
import os
import sys
from pathlib import Path
import re
import shutil
import signal
import subprocess
import tempfile

parser = argparse.ArgumentParser(description=__doc__)
parser.add_argument("--repo", type=Path, default=Path.cwd())
parser.add_argument("--base", required=True)
parser.add_argument("--head", required=True)
parser.add_argument("--task", required=True)
parser.add_argument("--verified-tests", action="store_true", help="Run the unified tests locally before sending the exit status")
parser.add_argument("--timeout", type=int, choices=range(10, 181), metavar="10–180", default=120)
parser.add_argument("--model", help="Explicit model listed by agy models; omit to inherit the signed-in account default")
parser.add_argument("--patch", action="store_true", help="Return a proposed diff only")
parser.add_argument("files", nargs="+")
args = parser.parse_args()

def finish(status, **fields):
    print(json.dumps({"status": status, **fields}, ensure_ascii=False))
    raise SystemExit(0 if status == "ok" else 1)

def git(*params):
    return subprocess.check_output(["git", "-C", str(args.repo), *params], text=True)

common_dir = git("rev-parse", "--path-format=absolute", "--git-common-dir").strip()
state_home = Path(os.environ.get("XDG_STATE_HOME") or Path.home() / ".local/state")
state = state_home / "beautybox" / hashlib.sha256(common_dir.encode()).hexdigest()[:16]
state.mkdir(mode=0o700, parents=True, exist_ok=True)
if (state / "paused").exists():
    finish("paused")
with (state / "ee.lock").open("a") as lock:
    try:
        fcntl.flock(lock, fcntl.LOCK_EX | fcntl.LOCK_NB)
    except BlockingIOError:
        finish("busy")
    # Retain a duplicate descriptor until the single invocation exits.
    lock_fd = os.dup(lock.fileno())
if (state / "paused").exists():
    finish("paused")
if os.environ.get("BEAUTYBOX_AGENT_ACTIVE"):
    finish("recursive_call")
os.environ["BEAUTYBOX_AGENT_ACTIVE"] = "1"

for rev in (args.base, args.head):
    if not re.fullmatch(r"[a-fA-F0-9]{7,40}", rev):
        finish("invalid_revision")
base, head = (git("rev-parse", "--verify", rev + "^{commit}").strip() for rev in (args.base, args.head))
for name in args.files:
    if not re.fullmatch(r"(ios|database|docs|scripts)/[\w./-]+\.(swift|py|sql|md|sh)|ios/BeautyBox\.xcodeproj/project\.pbxproj|AGENTS\.md|README\.md", name) or ".." in Path(name).parts:
        finish("invalid_scope")
rules = git("show", head + ":AGENTS.md")
diff = git("diff", "--no-ext-diff", "--no-textconv", base, head, "--", *args.files)
directive = 'Return {"patch": "<git unified diff>"} limited to listed existing source files.' if args.patch else 'Return {"findings": [{"file": "<listed path>", "line": 1, "evidence": "<specific issue>"}]} or an empty findings list.'
payload = {"base": base, "head": head, "paths": args.files, "rules": rules, "task": args.task, "diff": diff}
if args.verified_tests:
    if git("rev-parse", "HEAD").strip() != head or git("status", "--porcelain").strip():
        finish("test_checkout_mismatch")
    try:
        test = subprocess.run(["bash", "scripts/test-all.sh"], cwd=args.repo,
                              stdout=sys.stderr, stderr=sys.stderr, timeout=1800)
    except subprocess.TimeoutExpired:
        finish("test_timeout")
    if test.returncode:
        finish("test_failure", exit_code=test.returncode)
    payload["tests"] = {"command": "bash scripts/test-all.sh", "commit": head, "exit_code": 0}
if not diff or args.patch:
    payload["sources"] = {name: git("show", head + ":" + name) for name in args.files}
request = directive + " Return one JSON object. Use only supplied data.\n" + json.dumps(payload, ensure_ascii=False)
if len(request.encode()) > 90000:
    finish("split_task")
binary = shutil.which("agy") or str(Path.home() / ".local/bin/agy")
if not os.access(binary, os.X_OK):
    finish("cli_missing")
deny = [action + "(*)" for action in ("command", "read_file", "write_file", "read_url", "execute_url", "mcp")]
cmd = [binary, "--mode", "plan", "--sandbox", "--disable-slash-commands", "--settings",
       json.dumps({"permissions": {"deny": deny}}), "--output-format", "json", "--print-timeout", f"{args.timeout}s", "-p", request]
if args.model:
    cmd[1:1] = ["--model", args.model]
with tempfile.TemporaryDirectory(prefix="beautybox-ee-") as scratch:
    proc = subprocess.Popen(cmd, cwd=scratch, stdin=subprocess.DEVNULL, stdout=subprocess.PIPE,
                            stderr=subprocess.PIPE, text=True, start_new_session=True)
    try:
        out, err = proc.communicate(timeout=args.timeout + 15)
    except subprocess.TimeoutExpired:
        os.killpg(proc.pid, signal.SIGKILL)
        out, err = proc.communicate()
        if "authentication required" in (out + err).lower():
            finish("authentication_required")
        finish("timeout")
if re.search(r"(tool|permission|operation).{0,50}(denied|blocked)", err, re.I):
    finish("permission_denied")
try:
    envelope = json.loads(out)
    if not proc.returncode and envelope["status"] == "SUCCESS":
        response = envelope["response"]
        if isinstance(response, str):
            response = response.strip()
            fence = re.fullmatch(r"```(?:json)?\s*(.*?)\s*```", response, re.S | re.I)
            try:
                result = json.loads(fence.group(1) if fence else response)
            except ValueError:
                finish("non_json_response")
        else:
            result = response
        if not isinstance(result, dict):
            finish("invalid_response")
        if args.patch:
            patch = result.get("patch")
            if not isinstance(patch, str) or not patch.strip():
                finish("invalid_patch")
            # Let Git parse the patch, including rename and mode metadata.
            with tempfile.TemporaryDirectory(prefix="beautybox-check-") as check:
                checked = subprocess.run(["git", "apply", "--numstat", "-z", "-"], cwd=check,
                                         input=patch, text=True, capture_output=True)
                paths = [row.split("\t", 2)[-1] for row in checked.stdout.split("\0") if row]
                if (checked.returncode or not paths or not set(paths) <= set(args.files)
                    or re.search(r"^(rename |copy |(?:old|new|deleted file) mode |GIT binary patch)", patch, re.M)):
                    finish("patch_out_of_scope")
        else:
            findings = result.get("findings")
            if not isinstance(findings, list) or not all(
                isinstance(f, dict) and f.get("file") in args.files and type(f.get("line")) is int
                and f["line"] > 0 and isinstance(f.get("evidence"), str) and f["evidence"].strip()
                for f in findings
            ):
                finish("invalid_findings")
        usage = envelope.get("usage") or {}
        finish("ok", base=base, head=head, requested_model=args.model,
               total_tokens=usage.get("total_tokens"), result=result)
except (KeyError, TypeError, ValueError):
    pass
message = (err + out).lower()
for status, terms in {"authentication_required": ["authentication required", "unauthenticated"],
                      "quota_exhausted": ["quota", "resource_exhausted", "429"],
                      "permission_denied": ["denied", "permission"],
                      "timeout": ["timed out", "deadline exceeded", "timeout"]}.items():
    if any(term in message for term in terms):
        finish(status)
finish("cli_or_response_error", exit_code=proc.returncode)
