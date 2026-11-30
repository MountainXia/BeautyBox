#!/usr/bin/env bash
set -euo pipefail
repo=$(git rev-parse --show-toplevel)
unit_dir="${XDG_CONFIG_HOME:-$HOME/.config}/systemd/user"
mkdir -p "$unit_dir"
cat > "$unit_dir/beautybox-git-check.service" <<UNIT
[Unit]
Description=BeautyBox 本地 Git 备份状态

[Service]
Type=oneshot
ExecStart=/bin/bash "$repo/scripts/check-git-backup-status.sh"
SuccessExitStatus=2
UNIT
cat > "$unit_dir/beautybox-git-check.timer" <<'UNIT'
[Unit]
Description=每 30 分钟检查 BeautyBox Git 备份状态

[Timer]
OnCalendar=*-*-* *:00,30:00
Persistent=true

[Install]
WantedBy=timers.target
UNIT
systemctl --user daemon-reload
systemctl --user enable --now beautybox-git-check.timer
systemctl --user start beautybox-git-check.service
systemctl --user list-timers --no-pager beautybox-git-check.timer
