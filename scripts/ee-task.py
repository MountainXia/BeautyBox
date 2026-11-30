#!/usr/bin/env python3
"""One bounded ee review or patch proposal from explicitly selected committed source."""
import argparse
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
parser.add_argument("--patch", action="store_true", help="Return a proposed diff only")
parser.add_argument("files", nargs="+")
args = parser.parse_args()

def finish(status, **fields):
    print(json.dumps({"status": status, **fields}, ensure_ascii=False))
    raise SystemExit(0 if status == "ok" else 1)

def git(*params):
    return subprocess.check_output(["git", "-C", str(args.repo), *params], text=True)

for rev in (args.base, args.head):
    if not re.fullmatch(r"[a-fA-F0-9]{7,40}", rev):
        finish("invalid_revision")
base, head = (git("rev-parse", "--verify", rev + "^{commit}").strip() for rev in (args.base, args.head))
for name in args.files:
    if not re.fullmatch(r"(ios|database|docs|scripts)/[\w./-]+\.(swift|py|sql|md|sh)|AGENTS\.md|README\.md", name) or ".." in Path(name).parts:
        finish("invalid_scope")
rules = git("show", head + ":AGENTS.md")
diff = git("diff", "--no-ext-diff", "--no-textconv", base, head, "--", *args.files)
directive = "Propose a unified diff limited to the listed paths." if args.patch else "Review only. Return specific findings with file, line and evidence, or an empty findings list."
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
       json.dumps({"permissions": {"deny": deny}}), "--output-format", "json", "--print-timeout", "120s", "-p", request]
with tempfile.TemporaryDirectory(prefix="beautybox-ee-") as scratch:
    proc = subprocess.Popen(cmd, cwd=scratch, stdin=subprocess.DEVNULL, stdout=subprocess.PIPE,
                            stderr=subprocess.PIPE, text=True, start_new_session=True)
    try:
        out, err = proc.communicate(timeout=135)
    except subprocess.TimeoutExpired:
        os.killpg(proc.pid, signal.SIGKILL)
        out, err = proc.communicate()
        if "authentication required" in (out + err).lower():
            finish("authentication_required")
        finish("timeout")
try:
    envelope = json.loads(out)
    if not proc.returncode and envelope["status"] == "SUCCESS":
        result = json.loads(envelope["response"])
        if not isinstance(result, dict):
            finish("invalid_response")
        finish("ok", base=base, head=head, result=result)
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
