#!/usr/bin/env bash
# =============================================================
# 03-apps.sh — 应用（base 组，桌面和 WSL 都装）
#   VS Code / DBX / debs/ 里的本地安装包
#   plus 组的桌面软件（Firefox、微信、Obsidian、Steam、Handy…）在
#   03-apps-plus.sh，WSL 不装；分组清单见 config.env 的 APPS_BASE
# 用法：./03-apps.sh
# =============================================================

set -Eeuo pipefail
# shellcheck disable=SC1091
source "$(cd "$(dirname "$0")" && pwd)/lib/common.sh"
# shellcheck disable=SC1091
source "$SCRIPT_DIR/lib/apps.sh"

main() {
  if [[ "${1:-}" == "-h" || "${1:-}" == "--help" ]]; then
    sed -n '2,9p' "$0"
    exit 0
  fi
  apps_group_main base "03 应用（base 组）"
}

main "$@"
