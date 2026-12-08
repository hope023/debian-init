#!/usr/bin/env bash
# =============================================================
# managed-by: debian-init/lib/hide.sh — gocryptfs 密库命令行
#   安装位置：~/.local/bin/hide（由 06-vault.sh 复制安装）
#   路径来源：~/.config/hide/config（同样由 06 生成，这里不写死任何路径）
#
#   设计原则：
#     · 密码只在内存里过一遍，磁盘上永远只有密文 + gocryptfs.conf
#     · 挂载是前台进程：Ctrl-C、关终端、关机都会让明文消失，不会忘在那儿
#     · 不做开机自动挂载：自动挂载就必须把密码/keyfile 存到磁盘上，等于自拆防线
# =============================================================
set -uo pipefail

# 配置文件位置遵循 XDG 约定；XDG_CONFIG_HOME 没设时就是 ~/.config
CFG="${XDG_CONFIG_HOME:-$HOME/.config}/hide/config"

if [[ ! -r "$CFG" ]]; then
  echo "找不到 $CFG：先运行 06-vault.sh 生成配置" >&2
  exit 1
fi
# shellcheck disable=SC1090
. "$CFG"

CIPHER="${VAULT_CIPHER:-}"
MOUNT="${VAULT_MOUNT:-}"
if [[ -z "$CIPHER" || -z "$MOUNT" ]]; then
  echo "配置缺 VAULT_CIPHER / VAULT_MOUNT：重跑 06-vault.sh" >&2
  exit 1
fi

# 判断挂载点当前是不是 gocryptfs 挂着（目录不存在时 mountpoint 会报错，顺便挡掉）
is_mounted() { [[ -d "$MOUNT" ]] && mountpoint -q "$MOUNT" 2>/dev/null; }

usage() {
  cat <<EOF
hide — gocryptfs 密库（密文 $CIPHER → 明文 $MOUNT）

用法：
  hide init      首次创建密库（设密码，打印 Masterkey，务必抄下来）
  hide init -n   只建库不挂载（给批处理脚本用）
  hide           挂载（前台运行，Ctrl-C / 关终端 = 卸载）
  hide -u        卸载
  hide st        查看状态（是否挂载 + 密文占用）
  hide passwd    改密码（需先卸载）
  hide check     完整性检查 gocryptfs -fsck（需先卸载）
  hide path      打印密文与明文路径
EOF
}

# ---------- 初始化 ----------
# --no-mount：只建库不挂载（给 06-vault.sh 这种批处理脚本用，建完不阻塞）
cmd_init() {
  local no_mount=0
  case "${1:-}" in
    --no-mount|-n) no_mount=1 ;;
  esac

  if is_mounted; then
    echo "已经挂载在 $MOUNT，先 hide -u"
    exit 1
  fi

  # 两个目录都收紧到 700：密文目录不该被别人列目录，明文目录更不该
  mkdir -p "$CIPHER" "$MOUNT"
  chmod 700 "$CIPHER" "$MOUNT"

  if [[ -e "$CIPHER/gocryptfs.conf" ]]; then
    echo "密库已存在：$CIPHER"
    echo "直接 hide 挂载；要改密码 hide passwd"
    return 0
  fi
  # gocryptfs 只肯在空目录上建库，避免把已有明文当成密文闷进去
  if [[ -n "$(ls -A "$CIPHER" 2>/dev/null)" ]]; then
    echo "密文目录不是空的，拒绝初始化：$CIPHER"
    exit 1
  fi

  # 交互输入两次密码；在终端上还会打印 Masterkey
  # 非终端（管道、脚本）时 gocryptfs 不打印 Masterkey，这里先提醒一句，
  # 免得建完库却不知道 Masterkey 是什么——它是密码忘记后唯一的救援钥匙
  # HIDE_PASSWORD_FILE：由 06-vault.sh 在配了 VAULT_PASSWORD 时传入，
  #   密码从 600 的临时文件读，不经过 stdin、不进日志
  if [[ -n "${HIDE_PASSWORD_FILE:-}" ]]; then
    [[ -r "$HIDE_PASSWORD_FILE" ]] || { echo "读不到 HIDE_PASSWORD_FILE：$HIDE_PASSWORD_FILE" >&2; exit 1; }
    gocryptfs -init -passfile "$HIDE_PASSWORD_FILE" "$CIPHER" || exit 1
  else
    if [[ ! -t 0 ]]; then
      echo "注意：当前不是终端，gocryptfs 不会打印 Masterkey；建议在终端里执行 hide init" >&2
    fi
    gocryptfs -init "$CIPHER" || exit 1
  fi

  echo
  echo "== 把上面打印的 Masterkey 抄到密码管理器 / 纸上 =="
  echo "   它是密码忘记时唯一的救命钥匙，脚本不保存它。"
  echo

  # 批处理模式到此为止，不占用终端
  if [[ "$no_mount" -eq 1 ]]; then
    echo "密库已创建，没有挂载。用 hide 挂载。"
    return 0
  fi

  # 建完直接挂上，省一步；这一步是前台阻塞的，退出即卸载
  gocryptfs "$CIPHER" "$MOUNT" || exit 1
  is_mounted && echo "已挂载：$MOUNT（这个终端就是它的宿主，Ctrl-C 卸载）"
}

# ---------- 挂载 ----------
cmd_mount() {
  if [[ ! -e "$CIPHER/gocryptfs.conf" ]]; then
    echo "还没初始化：先 hide init"
    exit 1
  fi
  if is_mounted; then
    echo "已挂载：$MOUNT"
    return 0
  fi
  mkdir -p "$MOUNT"
  chmod 700 "$MOUNT"
  # 前台运行：这个进程活着 = 明文可访问；进程退出 = 自动卸载
  gocryptfs "$CIPHER" "$MOUNT" || { echo "挂载失败：$CIPHER → $MOUNT" >&2; exit 1; }
  if is_mounted; then
    echo "已挂载：$MOUNT（Ctrl-C / 关终端 = 卸载；想常驻可放 tmux）"
  fi
}

# ---------- 卸载 ----------
cmd_umount() {
  if ! is_mounted; then
    echo "未挂载"
    return 0
  fi
  # fusermount3 是非 root 用户的标准卸载方式；老系统/特殊环境兜底再试 umount
  if fusermount3 -u "$MOUNT" 2>/dev/null \
     || fusermount -u "$MOUNT" 2>/dev/null \
     || umount "$MOUNT" 2>/dev/null; then
    echo "已卸载，磁盘上只剩密文"
  else
    echo "卸载失败：还有进程占用（先 cd 离开 $MOUNT，关掉库内打开的文件/播放器）" >&2
    exit 1
  fi
}

# ---------- 状态 ----------
cmd_status() {
  local state='未挂载'
  is_mounted && state='已挂载'
  printf '密文目录：%s\n明文挂载：%s\n状态：%s\n' "$CIPHER" "$MOUNT" "$state"
  if [[ -d "$CIPHER" ]]; then
    printf '密文占用：%s\n' "$(du -sh "$CIPHER" 2>/dev/null | cut -f1)"
  fi
}

# ---------- 改密码 ----------
# gocryptfs 改密码用的是「旧密码解密主密钥 → 新密码重新包裹」，文件本身不动
cmd_passwd() {
  if is_mounted; then
    echo "先 hide -u 卸载再改密码"
    exit 1
  fi
  gocryptfs -passwd "$CIPHER"
}

# ---------- 完整性检查 ----------
cmd_check() {
  if is_mounted; then
    echo "先 hide -u 卸载再检查"
    exit 1
  fi
  gocryptfs -fsck "$CIPHER"
}

# ---------- 分发 ----------
case "${1:-mount}" in
  init)       cmd_init "${2:-}" ;;
  ""|mount)   cmd_mount ;;
  -u|umount)  cmd_umount ;;
  st|status)  cmd_status ;;
  passwd)     cmd_passwd ;;
  check|fsck) cmd_check ;;
  path)       printf '%s\n%s\n' "$CIPHER" "$MOUNT" ;;
  -h|--help|help) usage ;;
  *) usage; exit 1 ;;
esac
