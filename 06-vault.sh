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
#     · 默认不保存密码、不保存 Masterkey；只有显式配了 VAULT_PASSWORD 才会无人值守建库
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
# 建库密码：留空 = 交互输入（密码不落盘）；填了 = 无人值守建库（忽略 VAULT_INIT）
VAULT_PASSWORD="${VAULT_PASSWORD:-}"
# 无人值守建库时把 Masterkey 写到这里；留空 = 不落盘
VAULT_MASTERKEY_FILE="${VAULT_MASTERKEY_FILE:-}"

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
  case "$VAULT_CIPHER" in
    "$VAULT_MOUNT"/*) die "密文目录不能放在挂载点里面（挂载后密文会被遮住）：$VAULT_CIPHER" ;;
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
VAULT_CIPHER=$(printf '%q' "$VAULT_CIPHER")
VAULT_MOUNT=$(printf '%q' "$VAULT_MOUNT")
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

# ---------- 无人值守建库（VAULT_PASSWORD 已配置时） ----------
# 密码经一个 600 的临时文件交给 gocryptfs（-passfile），用完立刻删；密码不打印、不进日志。
# Masterkey 只有 gocryptfs 认为自己在终端上时才打印，所以这里用 script(1) 造一个 pty，
# 把整段输出抄进临时文件再抠出 Masterkey——这串东西是密码忘掉后唯一的救援钥匙。
init_auto() {
  local pf="" out="" rc=0 mk=""
  mkdir -p "$TMP_DIR"
  pf="$TMP_DIR/vault-pass.$$"
  out="$TMP_DIR/vault-init.$$.out"
  ( umask 077; printf '%s' "$VAULT_PASSWORD" >"$pf" )
  info "VAULT_PASSWORD 已配置，无人值守建库（密码不打印）"

  if command -v script >/dev/null 2>&1; then
    # -e 透传子进程退出码；pty 让 gocryptfs 肯打印 Masterkey
    HIDE_PASSWORD_FILE="$pf" script -qec "$HIDE_BIN init --no-mount" "$out" >/dev/null 2>&1 || rc=$?
  else
    HIDE_PASSWORD_FILE="$pf" "$HIDE_BIN" init --no-mount >"$out" 2>&1 || rc=$?
  fi
  rm -f "$pf"
  chmod 600 "$out" 2>/dev/null || true

  if [[ "$rc" -ne 0 || ! -e "$VAULT_CIPHER/gocryptfs.conf" ]]; then
    warn "建库失败（rc=$rc），输出前几行："
    sed -n '1,15p' "$out" >&2 || true
    rm -f "$out"
    return 1
  fi

  # Masterkey 形如 8 段 8 位 hex：xxxxxxxx-xxxxxxxx-...；pty 里会被折行 + 带颜色，
  # 先去掉 ANSI 转义符和所有空白，再按 8 段匹配
  if [[ -f "$out" ]]; then
    mk="$(sed -e 's/\x1b\[[0-9;]*m//g' "$out" 2>/dev/null \
          | tr -d ' \t\r\n' \
          | grep -Eo '[0-9a-fA-F]{8}(-[0-9a-fA-F]{8}){7}' | head -1 || true)"
  fi

  if [[ -n "$mk" ]]; then
    if [[ -n "$VAULT_MASTERKEY_FILE" ]]; then
      mkdir -p "$(dirname "$VAULT_MASTERKEY_FILE")"
      ( umask 077; printf '%s\n' "$mk" >"$VAULT_MASTERKEY_FILE" )
      chmod 600 "$VAULT_MASTERKEY_FILE"
      warn "Masterkey 已写入 $VAULT_MASTERKEY_FILE（600）：抄进密码管理器后建议删掉这个文件"
    else
      warn "Masterkey 没有落盘，只出现在本次输出/日志里：$mk"
      warn "务必抄走；日志是 $LOG_FILE，抄完记得清掉"
    fi
  else
    warn "没从输出里抠到 Masterkey，这次没拿到；"
    warn "忘记密码时它才是唯一的救援钥匙——在意的话用 hide passwd 换一次密码（终端里会重新打印）"
  fi
  rm -f "$out"
  ok "密库已创建：$VAULT_CIPHER（挂载用 hide，密码见 config.env 的 VAULT_PASSWORD）"
}

# ---------- 可选：交互式顺手初始化 ----------
# 只建库不挂载（gocryptfs -init 会要求输两次密码并打印 Masterkey）
maybe_init() {
  if [[ -e "$VAULT_CIPHER/gocryptfs.conf" ]]; then
    ok "密库已存在，未改动：$VAULT_CIPHER"
    return 0
  fi
  # 配了密码就无人值守建库，不管 VAULT_INIT 是几
  if [[ -n "$VAULT_PASSWORD" ]]; then
    init_auto
    return $?
  fi
  if [[ "$VAULT_INIT" != "1" ]]; then
    info "VAULT_INIT=$VAULT_INIT 且没配 VAULT_PASSWORD，跳过初始化；之后手动执行 hide init"
    return 0
  fi
  # 密码必须从终端敲；输出不是终端时也不初始化，避免 Masterkey 被重定向进日志
  if [[ ! -t 0 || "$IS_TTY" -ne 1 ]]; then
    info "当前不是交互终端，跳过初始化；之后手动执行 hide init"
    return 0
  fi
  local ans=""
  read -r -p "密库还没建，现在初始化？会要求设置密码 [Y/n] " ans || true
  if [[ "$ans" =~ ^[Nn] ]]; then
    info "跳过初始化；之后手动执行 hide init"
    return 0
  fi
  # gocryptfs -init 会把 Masterkey 打到 stdout；stdout 已被 tee 到日志，
  # 所以终端里必须绕开日志（fd 3 是 common.sh 保存的原始终端），Masterkey 不落盘
  warn "接下来会打印 Masterkey：只抄到密码管理器 / 纸上，不要截图、录屏或保存终端输出"
  read -r -p "准备好后按回车开始（Ctrl-C 取消）..." _ || { info "已取消初始化"; return 0; }
  local rc=0
  "$HIDE_BIN" init --no-mount >&3 2>&3 || rc=$?
  if [[ "$rc" -ne 0 ]]; then
    warn "初始化没完成，可稍后重跑 hide init"
    if [[ -e "$VAULT_CIPHER/gocryptfs.conf" ]]; then
      warn "注意：gocryptfs.conf 已生成，但 Masterkey 可能没抄到；库内没有数据时可删掉密文目录重建"
    fi
    return 1
  fi
  # 不要立刻滚到下一步：给用户确认 Masterkey 已抄走的时间
  read -r -p "确认 Masterkey 已抄好后按回车继续..." _ || true
  ok "密库已创建：$VAULT_CIPHER（挂载用 hide）"
}

main() {
  if [[ "${1:-}" == "-h" || "${1:-}" == "--help" ]]; then
    sed -n '2,20p' "$0"
    exit 0
  fi

  require_debian

  if [[ "$VAULT_ENABLE" != "1" ]]; then
    info "VAULT_ENABLE=$VAULT_ENABLE，跳过加密密库"
    return 0
  fi

  require_user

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
