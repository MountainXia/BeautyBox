#!/usr/bin/env bash
set -euo pipefail
cd "$(git rev-parse --show-toplevel)"
# Include staged, unstaged and untracked changes under frozen paths.
for entry in 'f6752ac prototype' 'df99978 database/migrations' 'df99978 database/seeds'; do
  read -r revision directory <<< "$entry"
  git diff --cached --exit-code "$revision" -- "$directory"
  git diff --exit-code -- "$directory"
  if [[ -n "$(git ls-files --others --exclude-standard -- "$directory")" ]]; then
    echo "冻结目录包含未跟踪文件: $directory" >&2
    exit 1
  fi
done
# Only inspect names. Local fixtures, credentials and caches must never be staged.
python3 - <<'PY'
import subprocess
from pathlib import PurePosixPath
paths = set()
for target in (["--cached"], ["df99978", "HEAD"]):
    names = subprocess.check_output(["git", "diff", *target, "--diff-filter=ACMR", "--name-only", "-z"])
    paths.update(names.decode().split("\0"))
for raw in filter(None, paths):
    p = PurePosixPath(raw.lower())
    if (p.suffix in {".sqlite", ".sqlite3", ".db", ".p12", ".key", ".pem", ".mobileprovision", ".heic", ".jpg", ".jpeg"}
        or p.name in {"测试情况.docx", ".env"} or ".build" in p.parts or p.name.endswith(("-wal", "-shm"))):
        raise SystemExit("请先检查暂存的本地数据或凭据文件")
PY
python3 -B -m unittest discover -s database/tests
node prototype/tests/run-tests.mjs
swift test --package-path ios/BeautyBoxCore
swift test --package-path ios/BeautyBoxPersistence
