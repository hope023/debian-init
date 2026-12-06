#!/usr/bin/env bash
# =============================================================
# 03-apps-plus.sh — 应用（plus 组，只在有图形桌面的真机装）
#   Firefox ESR / 微信 / Obsidian / FlClash / Hoppscotch / Helium
#   Steam（顺手关掉开机自启）/ Handy + 语音模型
#   OBS Studio / Timeshift / flameshot + AppIndicator 扩展
# 用法：./03-apps-plus.sh
# 说明：WSL 里不要跑（没有桌面会话），用 run-wsl-all.sh
# =============================================================

set -Eeuo pipefail
# shellcheck disable=SC1091
source "$(cd "$(dirname "$0")" && pwd)/lib/common.sh"
# shellcheck disable=SC1091
source "$SCRIPT_DIR/lib/apps.sh"

main() {
  if [[ "${1:-}" == "-h" || "${1:-}" == "--help" ]]; then
    sed -n '2,8p' "$0"
    exit 0
  fi
  if grep -qi microsoft /proc/version 2>/dev/null; then
    warn "当前在 WSL 里：这些是桌面软件，装了也用不上，建议跳过（WSL 用 run-wsl-all.sh）"
  fi
  apps_group_main plus "03 应用（plus 组）"
}

main "$@"
