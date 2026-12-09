#!/usr/bin/env bash
# =============================================================
# managed-by: debian-init/lib/apps.sh - 视频（GNOME Totem）密库启动器
#   安装位置：~/.local/bin/video-vault（由 install_video 复制安装）
#   作用：把「视频」的元数据/状态/缓存指进 gocryptfs 明文目录，
#   播放记录、媒体库索引不落在 ~/.local/share 的明文里。
#   前提：密库已用 hide 挂载好（脚本不自动挂载，密码不落盘）
#   说明：dconf 设置（音量、窗口大小等 org.gnome.totem 键）由 dconf
#   守护进程统一写 ~/.config/dconf/user，重定向 XDG_CONFIG_HOME 无效，
#   这部分仍是明文——只是偏好，不含文件名/播放历史。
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

TOTEM="$(command -v totem || true)"
if [[ -z "$TOTEM" ]]; then
  echo "找不到 totem：先运行 03-apps.sh 装「视频」" >&2
  exit 1
fi

D="$MOUNT/.video"
mkdir -p "$D/data" "$D/cache" "$D/state"

export XDG_DATA_HOME="$D/data"
export XDG_CACHE_HOME="$D/cache"
export XDG_STATE_HOME="$D/state"

exec "$TOTEM" "$@"
