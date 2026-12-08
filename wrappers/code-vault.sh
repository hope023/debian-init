#!/usr/bin/env bash
# =============================================================
# managed-by: debian-init/lib/apps.sh — VS Code 密库启动器
#   安装位置：~/.local/bin/code-vault（由 install_vscode 复制安装）
#
#   作用：让 VS Code 的用户数据、扩展、缓存全部落在 gocryptfs 明文目录里，
#   等价于「在加密目录中启动、数据都落在加密目录」。
#   前提：密库已经用 hide 挂载好（脚本不自动挂载，密码不落盘）
# =============================================================
set -euo pipefail

CFG="${XDG_CONFIG_HOME:-$HOME/.config}/hide/config"
if [[ ! -r "$CFG" ]]; then
  echo "缺 $CFG：先运行 06-vault.sh 装密库" >&2
  exit 1
fi
# shellcheck disable=SC1090
. "$CFG"
MOUNT="${VAULT_MOUNT:-$HOME/vault}"

if [[ ! -d "$MOUNT" ]] || ! mountpoint -q "$MOUNT" 2>/dev/null; then
  cat >&2 <<EOF
密库没挂载：$MOUNT
先开一个终端运行 hide（挂着别关），再回来运行本命令。
EOF
  exit 1
fi

CODE="$(command -v code || true)"
if [[ -z "$CODE" ]]; then
  echo "找不到 code：先运行 install_vscode（03-apps.sh）" >&2
  exit 1
fi

DATA="$MOUNT/.vscode"
WORK="$MOUNT/work"
mkdir -p "$DATA/user-data" "$DATA/extensions" "$WORK"

if (( $# == 0 )); then
  set -- "$WORK"
fi

cd "$WORK"
exec "$CODE" \
  --user-data-dir "$DATA/user-data" \
  --extensions-dir "$DATA/extensions" \
  "$@"
