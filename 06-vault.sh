#!/usr/bin/env bash
# =============================================================
# 06-vault.sh — 在【家目录】里建 gocryptfs 加密密库
#
#       磁盘上只有这些密文                平时用的明文目录
#   ~/.local/share/hide/cipher   ──►   ~/vault
#        （700，乱码文件名）               （700，卸载后是空的）
#
#   为什么放在家目录：
#     1. 个人数据跟着用户走，备份/换机器只拷密文目录就行；
#     2. 目录属于你自己，挂载、卸载都不需要 sudo；
#     3. 不占系统目录，系统升级、清理、快照都不会碰它。
#
#   这个脚本只做「装 + 初始化」：
#     · 不自动挂载（密码不落盘，所以开机自动挂载在这里刻意不做）
#     · 不保存密码、不保存 Masterkey
#
#   装完你会得到命令 ~/.local/bin/hide：
#     hide init    建库（设密码，打印 Masterkey，自己抄走）
#     hide         挂载（前台运行，Ctrl-C / 关终端 = 卸载）
#     hide -u      卸载        hide st  看状态
#     hide passwd  改密码      hide check  完整性检查
# =============================================================

set -Eeuo pipefail
# shellcheck disable=SC1091
source "$(cd "$(dirname "$0")" && pwd)/lib/common.sh"

# ---------- 开关与路径（config.env 里的同名变量优先） ----------
# 1 = 装；0 = 整段跳过（不想用加密库就把 VAULT_ENABLE 设成 0）
VAULT_ENABLE="${VAULT_ENABLE:-1}"
# 密文目录：磁盘上真正落盘的东西，权限 700，名字全是乱码
VAULT_CIPHER="${VAULT_CIPHER:-$HOME/.local/share/hide/cipher}"
# 明文挂载点：平时 cd 进去用的目录，就是个普通空目录，卸载后里面什么都没有
VAULT_MOUNT="${VAULT_MOUNT:-$HOME/vault}"
# 1 = 还没建库时，交互终端里顺手问一句要不要现在初始化；0 = 只装不建
VAULT_INIT="${VAULT_INIT:-1}"

# 新命令装在这里（用户级，不需要 sudo）
HIDE_BIN="$HOME/.local/bin/hide"
# hide 自己在运行时读的路径配置（脚本不把路径写死在命令里）
HIDE_CFG="${XDG_CONFIG_HOME:-$HOME/.config}/hide/config"

# ---------- 安装依赖 ----------
# gocryptfs：Go 写的 FUSE 加密文件系统，加解密都在内存里完成
# fuse3：提供 fusermount3，非 root 用户挂载 FUSE 靠它
install_pkgs() {
  apt_install gocryptfs fuse3
  ok "gocryptfs + fuse3 就绪：$(gocryptfs -version 2>/dev/null | head -1)"
}

# ---------- 路径检查 ----------
check_location() {
  # /mnt 是 Windows 盘的 drvfs：又慢又不支持完整的 xattr/权限，密库放这里容易坏
  case "$VAULT_CIPHER" in
    /mnt/*|/media/*|/run/media/*)
      warn "密文目录 $VAULT_CIPHER 在 Windows 盘上：drvfs 上跑 gocryptfs 又慢又容易坏权限，建议留在 Linux 家目录"
      ;;
  esac
  # 密文和明文不能是同一个目录，也不能互相嵌套（否则等于把密文当明文用）
  [[ "$VAULT_CIPHER" == "$VAULT_MOUNT" ]] && die "密文目录和挂载点不能相同：$VAULT_CIPHER"
  case "$VAULT_MOUNT" in
    "$VAULT_CIPHER"/*) die "挂载点不能放在密文目录里面：$VAULT_MOUNT" ;;
  esac
}

# ---------- 建目录 ----------
ensure_dirs() {
  # 密文目录和挂载点都只有自己可读写；父目录按默认权限
  mkdir -p "$VAULT_CIPHER" "$VAULT_MOUNT" "$(dirname "$HIDE_BIN")"
  chmod 700 "$VAULT_CIPHER" "$VAULT_MOUNT" 2>/dev/null || true
}

# ---------- 写路径配置 ----------
# hide 运行时 source 这个文件拿两个路径，所以改路径只要改 config.env 重跑本脚本
write_config() {
  local dir
  dir="$(dirname "$HIDE_CFG")"
  mkdir -p "$dir"
  chmod 700 "$dir" 2>/dev/null || true

  cat >"$HIDE_CFG" <<EOF
# hide 的路径配置（由 06-vault.sh 生成，别手改；改 config.env 后重跑脚本）
VAULT_CIPHER="$VAULT_CIPHER"
VAULT_MOUNT="$VAULT_MOUNT"
EOF
  chmod 600 "$HIDE_CFG"
  ok "已写入 $HIDE_CFG"
}

# ---------- 安装 hide 命令 ----------
install_cmd() {
  mkdir -p "$(dirname "$HIDE_BIN")"
  # 每次都用仓库里的 lib/hide.sh 覆盖安装，保证命令和脚本同版本
  install -m 0755 "$SCRIPT_DIR/lib/hide.sh" "$HIDE_BIN"
  # Debian 默认会把 ~/.local/bin 加进 PATH；root 或老系统不一定，补一行
  ensure_line "$HOME/.bashrc" 'export PATH="$HOME/.local/bin:$PATH"'
  ok "命令已安装：$HIDE_BIN"
}

# ---------- 可选：顺手初始化 ----------
# 只建库不挂载（gocryptfs -init 会要求输两次密码并打印 Masterkey）
maybe_init() {
  if [[ -e "$VAULT_CIPHER/gocryptfs.conf" ]]; then
    ok "密库已存在，未改动：$VAULT_CIPHER"
    return 0
  fi
  if [[ "$VAULT_INIT" != "1" ]]; then
    info "VAULT_INIT=$VAULT_INIT，跳过初始化；之后手动执行 hide init"
    return 0
  fi
  # 密码必须从终端敲，没有终端就问不了，直接跳过（不要卡住 run-all）
  if [[ ! -t 0 ]]; then
    info "当前不是交互终端，跳过初始化；之后手动执行 hide init"
    return 0
  fi
  local ans=""
  read -r -p "密库还没建，现在初始化？会要求设置密码 [Y/n] " ans || true
  if [[ "$ans" =~ ^[Nn] ]]; then
    info "跳过初始化；之后手动执行 hide init"
    return 0
  fi
  "$HIDE_BIN" init --no-mount || { warn "初始化没完成，可稍后重跑 hide init"; return 1; }
  ok "密库已创建：$VAULT_CIPHER（挂载用 hide）"
}

main() {
  if [[ "${1:-}" == "-h" || "${1:-}" == "--help" ]]; then
    sed -n '2,20p' "$0"
    exit 0
  fi

  require_debian
  require_user

  if [[ "$VAULT_ENABLE" != "1" ]]; then
    info "VAULT_ENABLE=$VAULT_ENABLE，跳过加密密库"
    return 0
  fi

  section "06 加密密库（gocryptfs）"
  install_pkgs
  check_location
  ensure_dirs
  write_config
  install_cmd
  maybe_init

  info "日志：$LOG_FILE"
  info "常用：hide 挂载 ｜ hide -u 卸载 ｜ hide st 状态 ｜ hide init 首次建库"
}

main "$@"
