#!/usr/bin/env bash
# =============================================================
# managed-by: debian-init/lib/apps.sh — opencode 密库启动器
#   安装位置：~/.local/bin/opencode-vault（由 install_opencode 复制安装）
#
#   作用：open code 的配置、会话、日志、缓存全部落在 gocryptfs 明文目录里，
#   cwd 也固定在密库里，不在家目录留下任何明文痕迹。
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

OPENCODE="${OPENCODE_BIN:-$HOME/.opencode/bin/opencode}"
if [[ ! -x "$OPENCODE" ]]; then
  OPENCODE="$(command -v opencode || true)"
fi
if [[ -z "$OPENCODE" || ! -x "$OPENCODE" ]]; then
  echo "找不到 opencode：先运行 install_opencode（03-apps-plus.sh）" >&2
  exit 1
fi

D="$MOUNT/.opencode"
WORK="$MOUNT/work/opencode"
mkdir -p "$D/config" "$D/data" "$D/state" "$D/cache" "$WORK"

export XDG_CONFIG_HOME="$D/config"
export XDG_DATA_HOME="$D/data"
export XDG_STATE_HOME="$D/state"
export XDG_CACHE_HOME="$D/cache"

cd "$WORK"
exec "$OPENCODE" "$@"
