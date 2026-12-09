#!/usr/bin/env bash
# =============================================================
# run-wsl-all.sh — WSL / 无桌面环境入口（run-all.sh --no-desktop 的简写）
#   只跑 01-base → 03-apps(base) → 04-docker → 05-imports → 06-vault
#   跳过 02-desktop（没有显示管理器）、03-apps-plus（桌面软件）、07/08/09（Steam 客户端、GNOME 布局、KVM）
# 用法：./run-wsl-all.sh [--yes] [--dry-run]
# =============================================================

set -Eeuo pipefail
exec bash "$(dirname "$0")/run-all.sh" --no-desktop "$@"
