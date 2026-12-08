#!/usr/bin/env bash
# =============================================================
# lib/common.sh — 公共函数库
# 由 01-base.sh / 02-desktop.sh / 03-apps.sh source，不单独运行
# 提供：日志、sudo 保活、apt 封装、下载缓存、GitHub 资源解析
# =============================================================

set -Eeuo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"

# ---------- 默认值（config.env 中的同名变量会覆盖） ----------
APT_MIRROR="${APT_MIRROR:-auto}"
APT_MIRROR_CANDIDATES="${APT_MIRROR_CANDIDATES:-https://mirrors.aliyun.com https://mirrors.ustc.edu.cn https://deb.debian.org}"
APT_COMPONENTS="${APT_COMPONENTS:-main contrib non-free non-free-firmware}"
CACHE_DIR="${CACHE_DIR:-$SCRIPT_DIR/cache}"
TMP_DIR="${TMP_DIR:-$SCRIPT_DIR/tmp}"
LOG_DIR="${LOG_DIR:-$SCRIPT_DIR/logs}"
NPM_REGISTRY="${NPM_REGISTRY:-https://registry.npmmirror.com}"
NODE_MIRROR="${NODE_MIRROR:-https://npmmirror.com/mirrors/node/}"
PYPI_INDEX="${PYPI_INDEX:-https://mirrors.aliyun.com/pypi/simple/}"
RUSTUP_DIST_SERVER="${RUSTUP_DIST_SERVER:-https://rsproxy.cn}"
GIT_USER_NAME="${GIT_USER_NAME:-}"
GIT_USER_EMAIL="${GIT_USER_EMAIL:-}"
NVM_VERSION="${NVM_VERSION:-v0.40.3}"
FORCE_DOWNLOAD="${FORCE_DOWNLOAD:-0}"
SYSTEM_LANG="${SYSTEM_LANG:-zh_CN.UTF-8}"
SYSTEM_TIMEZONE="${SYSTEM_TIMEZONE:-Asia/Shanghai}"
GNOME_DARK_MODE="${GNOME_DARK_MODE:-0}"
GITHUB_TOKEN="${GITHUB_TOKEN:-}"

SUDO=""
CODENAME=""
ARCH=""
TEE_PID=""
SUDO_KEEPALIVE_PID=""
# 本次进程是否已经成功跑过 apt update（0 = 还没有，apt_install 会先补一次）
APT_INDEX_READY="${APT_INDEX_READY:-0}"

if [[ -f "$SCRIPT_DIR/config.env" ]]; then
  # shellcheck disable=SC1091
  source "$SCRIPT_DIR/config.env"
fi

# ---------- 普通用户与 sudo（统一在这里处理，不写死用户名） ----------
# 仓库里所有脚本都以普通用户运行：家目录、日志、~/.config 都落在该用户名下。
# 但真机/WSL 里经常是 root 在跑，所以：
#   · root       → 自动判断用户名，确保 sudo 已装、该用户在 sudo 组，然后以该用户重跑自己
#   · 非 root    → 检查是否在 sudo 组；不在且 sudo 可用就补组，补不了就明确报错
# 用户名判断顺序：TARGET_USER 环境变量 → SUDO_USER → 第一个 uid>=1000 且能登录的用户
detect_target_user() {
  local u
  if [[ -n "${TARGET_USER:-}" ]]; then
    printf '%s\n' "$TARGET_USER"
    return 0
  fi
  if [[ -n "${SUDO_USER:-}" && "${SUDO_USER}" != "root" ]]; then
    printf '%s\n' "$SUDO_USER"
    return 0
  fi
  u="$(getent passwd 2>/dev/null | awk -F: '$3 >= 1000 && $3 < 60000 && $7 !~ /nologin|false/ {print $1; exit}')"
  [[ -n "$u" ]] && printf '%s\n' "$u"
}

# root 身份下给目标用户配好 sudo：装 sudo 包、补 sudo 组、补 %sudo 规则
grant_sudo_to_user() {
  local u="$1"
  # 极简安装可能没带 sudo
  if ! command -v sudo >/dev/null 2>&1; then
    printf '[信息] 未找到 sudo，先安装…\n'
    DEBIAN_FRONTEND=noninteractive apt-get update -q >/dev/null 2>&1 || true
    DEBIAN_FRONTEND=noninteractive apt-get install -y -q sudo >/dev/null 2>&1 || return 1
  fi

  getent group sudo >/dev/null 2>&1 || groupadd sudo

  # Debian 默认 /etc/sudoers 里就有 "%sudo ALL=(ALL:ALL) ALL"；
  # 没有时才写一个 drop-in（不直接改 /etc/sudoers，避免改坏主文件）
  if ! grep -qE '^[[:space:]]*%sudo[[:space:]]' /etc/sudoers 2>/dev/null; then
    if printf '%%sudo ALL=(ALL:ALL) ALL\n' >/etc/sudoers.d/90-debian-init-sudo \
       && chmod 0440 /etc/sudoers.d/90-debian-init-sudo \
       && visudo -c -f /etc/sudoers.d/90-debian-init-sudo >/dev/null 2>&1; then
      printf '[信息] 已写入 /etc/sudoers.d/90-debian-init-sudo（%%sudo 规则）\n'
    else
      rm -f /etc/sudoers.d/90-debian-init-sudo
      printf '[警告] 写 sudo 规则失败，请手动确认 /etc/sudoers 里有 %%sudo 规则\n' >&2
      return 1
    fi
  fi

  usermod -aG sudo "$u" || return 1
  printf '[信息] 已把 %s 加入 sudo 组\n' "$u"
}

# 以目标用户重跑当前脚本：保留参数、保留工作目录（runuser 不 chdir）
reexec_as_target_user() {
  local u="$1" home
  home="$(getent passwd "$u" | cut -d: -f6)"
  [[ -n "$home" && -d "$home" ]] || {
    printf '[错误] 用户 %s 的家目录不存在：%s\n' "$u" "${home:-（空）}" >&2
    exit 1
  }
  command -v runuser >/dev/null 2>&1 || {
    printf '[错误] 缺少 runuser（util-linux），请手动执行：su - %s 后重跑本脚本\n' "$u" >&2
    exit 1
  }
  printf '[信息] 当前是 root：已为 %s 配好 sudo，改以该用户重跑本脚本\n' "$u"
  exec runuser -u "$u" -- env \
    HOME="$home" USER="$u" LOGNAME="$u" \
    PATH="/usr/local/bin:/usr/bin:/bin:$home/.local/bin" \
    DEBIAN_INIT_REEXEC=1 \
    bash "$SCRIPT_DIR/$(basename "$0")" "$@"
}

if [[ "$EUID" -eq 0 ]]; then
  # 防止 runuser 没真正切换身份时无限重跑
  if [[ "${DEBIAN_INIT_REEXEC:-0}" == "1" ]]; then
    printf '[错误] 已尝试以普通用户重跑，但当前仍是 root；请手动 su - <用户名> 后执行\n' >&2
    exit 1
  fi
  target_user="$(detect_target_user)"
  if [[ -z "$target_user" ]]; then
    printf '[错误] 找不到可用的普通用户：先 adduser <用户名>，或用 TARGET_USER=<用户名> 指定\n' >&2
    exit 1
  fi
  grant_sudo_to_user "$target_user" || {
    printf '[错误] 无法为 %s 配置 sudo（安装 sudo 或写 sudo 规则失败）\n' "$target_user" >&2
    exit 1
  }
  reexec_as_target_user "$target_user" "$@"
  exit 1
fi

mkdir -p "$CACHE_DIR" "$LOG_DIR" "$TMP_DIR"

# 每次运行一个独立的临时目录，放在仓库 tmp/ 下；退出时清掉。
# 这样 mktemp 产生的中间文件不会散落在 /tmp，也不会跨次运行互相干扰。
RUN_TMP="$(mktemp -d "$TMP_DIR/run-XXXXXX")"
export TMPDIR="$RUN_TMP"

# 文件名带 PID，避免同一秒内重跑或并发运行时把上一份日志截断
LOG_FILE="$LOG_DIR/$(basename "${BASH_SOURCE[1]:-setup}" .sh)-$(date +%Y%m%d-%H%M%S)-$$.log"
# 日志里可能出现 Masterkey、密码提示等敏感内容：只给自己读写
install -m 600 /dev/null "$LOG_FILE"
# 本次 apt 索引的“已更新”时间戳，供后续子脚本复用，避免重复 apt update
APT_STAMP="$LOG_DIR/.apt-index"

# 终端判定必须在重定向之前：exec 到 tee 管道后，stdout/stderr 都不再是 tty
IS_TTY=0
[[ -t 1 ]] && IS_TTY=1

# 保留原始终端写端（fd 3）：需要绕开日志的东西（例如 Masterkey）往这里写
exec 3>&1

exec > >(tee -a "$LOG_FILE") 2>&1
TEE_PID=$!

# 退出时先关掉自己的 stdout/stderr，等 tee 把缓冲写完再退出，
# 否则 die / 最后一行提示可能来不及落盘，日志和终端都看不到
on_exit() {
  if [[ -n "${SUDO_KEEPALIVE_PID:-}" ]]; then
    kill "$SUDO_KEEPALIVE_PID" 2>/dev/null || true
  fi
  exec 1>&- 2>&-
  if [[ -n "${TEE_PID:-}" ]]; then
    wait "$TEE_PID" 2>/dev/null || true
  fi
  # 本次运行的临时文件（nvm 包、SDKMAN zip 解压、daemon.json 草稿等）用完即删
  if [[ -n "${RUN_TMP:-}" && -d "$RUN_TMP" ]]; then
    rm -rf "$RUN_TMP"
  fi
}
trap on_exit EXIT

if [[ "$IS_TTY" -eq 1 ]]; then
  C_RESET=$'\033[0m'; C_INFO=$'\033[36m'; C_OK=$'\033[32m'
  C_WARN=$'\033[33m'; C_ERR=$'\033[31m'; C_STEP=$'\033[1;35m'
else
  C_RESET=''; C_INFO=''; C_OK=''; C_WARN=''; C_ERR=''; C_STEP=''
fi

# 10 分钟内别的子脚本刚成功跑过 apt update，就直接复用索引
if [[ "$APT_INDEX_READY" != "1" && -f "$APT_STAMP" ]] \
   && (( $(date +%s) - $(stat -c %Y "$APT_STAMP" 2>/dev/null || echo 0) < ${APT_INDEX_TTL:-600} )); then
  APT_INDEX_READY=1
fi

section() { printf '\n%s==> %s%s\n' "$C_STEP" "$*" "$C_RESET"; }
info()    { printf '%s[信息]%s %s\n' "$C_INFO" "$C_RESET" "$*"; }
ok()      { printf '%s[完成]%s %s\n' "$C_OK" "$C_RESET" "$*"; }
warn()    { printf '%s[警告]%s %s\n' "$C_WARN" "$C_RESET" "$*" >&2; }
die()     { printf '%s[错误]%s %s\n' "$C_ERR" "$C_RESET" "$*" >&2; exit 1; }

trap 'warn "命令失败：${BASH_COMMAND}（第 ${LINENO} 行）"' ERR

have() { command -v "$1" >/dev/null 2>&1; }

# 提示缺失的命令，但不中断（单个脚本被独立运行时用）
require_cmd() {
  local c
  for c in "$@"; do
    have "$c" || warn "缺少命令 $c，建议先运行 01-base.sh"
  done
}

# ---------- 环境检查 ----------
require_debian() {
  [[ -r /etc/os-release ]] || die "读不到 /etc/os-release"
  # shellcheck disable=SC1091
  . /etc/os-release
  if [[ "${ID:-}" != "debian" ]]; then
    die "本脚本只支持 Debian，当前系统：${PRETTY_NAME:-未知}"
  fi
  CODENAME="${VERSION_CODENAME:-}"
  [[ -n "$CODENAME" ]] || die "无法识别 Debian 版本代号（VERSION_CODENAME）"
  ARCH="$(dpkg --print-architecture)"
  info "系统：${PRETTY_NAME:-Debian}（$CODENAME / $ARCH）"
}

require_user() {
  # root 的情况已经在 common.sh 加载时处理过（自动配 sudo 并以普通用户重跑）；
  # 走到这里还发现是 root，说明重跑失败，直接停下。
  [[ "$EUID" -ne 0 ]] || die "当前仍是 root：请手动 su - <用户名> 后重跑，或用 TARGET_USER=<用户名> bash 本脚本"

  # 普通用户但不在 sudo 组：sudo 可用就顺手补组，不可用就要用户先修
  if ! id -nG "$USER" 2>/dev/null | tr ' ' '\n' | grep -qx sudo; then
    if have sudo && sudo -n true 2>/dev/null; then
      sudo usermod -aG sudo "$USER" || warn "把 $USER 加入 sudo 组失败"
      warn "已把 $USER 加入 sudo 组，重新登录后长期生效"
    else
      die "$USER 不在 sudo 组，且现在用不了 sudo。用 root 执行一次：usermod -aG sudo $USER（Debian 默认已有 %sudo 规则），重新登录后再跑；也可以在 WSL 里直接以 root 运行本脚本，它会自动配好 sudo 并以 $USER 重跑"
    fi
  fi

  have sudo || die "未找到 sudo：用 root 执行 apt install -y sudo && usermod -aG sudo $USER"
  # sudo 授权顺序：免密 → config.env 里的 USER_PASSWORD（sudo -S）→ 交互 sudo -v。
  # 用配置密码可以让 SSH / CI 这类非交互场景也能无人值守跑完，不必配 NOPASSWD。
  # sudo -v 只刷新时间戳，配合下面的保活循环，长任务期间不会再问密码。
  if sudo -n true 2>/dev/null; then
    :
  elif [[ -n "${USER_PASSWORD:-}" ]]; then
    if printf '%s\n' "$USER_PASSWORD" | sudo -S -v >/dev/null 2>&1; then
      info "已用 config.env 的 USER_PASSWORD 自动授权 sudo"
    else
      die "USER_PASSWORD 授权 sudo 失败：确认密码正确，且 $USER 在 sudo 组"
    fi
  elif [[ -t 0 ]]; then
    sudo -v || die "sudo 授权失败（需要输密码就在这里输）"
  else
    die "sudo 需要密码，但当前不是交互终端。先在终端里执行 sudo -v，或给 $USER 配 NOPASSWD，或在 config.env 里填 USER_PASSWORD"
  fi
  SUDO="sudo"
  # 长任务期间保持 sudo 票据有效（退出时由 on_exit 统一清理）
  # 必须丢弃 stdout/stderr：否则它的 sleep 子进程会一直握着 tee 的管道写端，
  # on_exit 里 wait tee 就会卡到 sleep 结束（最长 60 秒）
  # 用密码授权时不能只靠 sudo -n（它每次都要票据，票据一过期就退出），
  # 用 -S 每分钟重新认证一次；免密场景才走 -n
  (
    while true; do
      if [[ -n "${USER_PASSWORD:-}" ]]; then
        printf '%s\n' "$USER_PASSWORD" | sudo -S -v >/dev/null 2>&1 || exit
      else
        sudo -n true 2>/dev/null || exit
      fi
      sleep 60
    done
  ) >/dev/null 2>&1 &
  SUDO_KEEPALIVE_PID=$!
  ok "sudo 已授权（$USER）"
}

# ---------- apt ----------
# 本地是否真的有一份可用的索引（按列表文件判断，不信 apt-cache 的二进制缓存：
# 换了源之后 pkgcache.bin 还可能留着旧镜像的内容，让 apt-cache 误报“有索引”）
# 已经 dpkg --add-architecture i386 的机器要求 i386 的列表也在，否则 apt 会因为
# 「steam-libs-i386 没有候选」这类问题报依赖错误，而 amd64 索引看起来完全正常
lists_present() {
  local arch file n=0
  local -a arches=(amd64)
  while read -r arch; do
    [[ -n "$arch" ]] && arches+=("$arch")
  done < <(dpkg --print-foreign-architectures 2>/dev/null)
  for arch in "${arches[@]}"; do
    n=0
    while read -r file; do
      [[ -n "$file" ]] && n=$((n + 1))
    done < <(find /var/lib/apt/lists -maxdepth 1 -name "*_binary-${arch}_Packages" -size +0 2>/dev/null)
    (( n > 0 )) || return 1
  done
  return 0
}

apt_update() {
  # 单独运行 02/03/04/06（没跑过 01）时，APT_MIRROR 可能还是 auto、源也还没切：
  # 这里先选源并写入，避免拿一个不可达的官方源反复重试后直接失败
  if [[ "$APT_MIRROR" == "auto" && -n "$CODENAME" ]] && { have curl || have wget; }; then
    select_apt_mirror
  fi
  if [[ -n "$CODENAME" && "$APT_MIRROR" != "auto" ]]; then
    configure_apt_sources "$CODENAME"
  fi
  info "更新 APT 索引…"
  local i out
  for i in 1 2 3; do
    if out=$($SUDO apt-get update -q -o Acquire::Retries=2 -o Acquire::ForceIPv4=true 2>&1); then
      APT_INDEX_READY=1
      touch "$APT_STAMP" 2>/dev/null || true
      ok "APT 索引更新完成"
      return 0
    fi
    warn "apt update 失败（第 $i 次）"
    # 只打印错误/警告行，避免整段输出刷屏
    printf '%s\n' "$out" | grep -E '^(E|W|错误|警告):' | head -20 | sed 's/^/  /' >&2 || true

    # 索引是否真的可用，只看本地有没有当前源的 Package 列表；
    # 不能看 apt-cache（它读的是 pkgcache.bin，可能是别的镜像留下的旧数据）
    if lists_present; then
      APT_INDEX_READY=1
      touch "$APT_STAMP" 2>/dev/null || true
      warn "apt update 返回失败，但本地索引可用，停止重试继续安装"
      return 0
    fi
    sleep 3
  done

  if lists_present; then
    APT_INDEX_READY=1
    touch "$APT_STAMP" 2>/dev/null || true
    ok "APT 索引可用"
    return 0
  fi

  # 当前镜像连索引都取不到时，按候选顺序换源再试一次（DNS 抖动 / 单站限速时很常见）
  if [[ -n "$CODENAME" ]]; then
    local m
    for m in $APT_MIRROR_CANDIDATES; do
      [[ "$m" == "$APT_MIRROR" ]] && continue
      warn "当前镜像 $APT_MIRROR 取不到索引，换 $m 重试"
      APT_MIRROR="$m"
      configure_apt_sources "$CODENAME"
      if $SUDO apt-get update -q -o Acquire::Retries=2 -o Acquire::ForceIPv4=true >/dev/null 2>&1; then
        APT_INDEX_READY=1
        touch "$APT_STAMP" 2>/dev/null || true
        ok "已切换到 $m 并更新索引"
        return 0
      fi
      warn "$m 也取不到索引"
    done
  fi

  warn "apt update 失败且本地索引不可用，当前镜像 $APT_MIRROR"
  return 1
}

# 单独运行 02/03 时，若索引里查不到包就先更新
ensure_apt_index() {
  if ! lists_present || ! apt-cache show "$1" >/dev/null 2>&1; then
    apt_update || die "APT 索引更新失败：检查网络或 config.env 里的镜像设置"
  fi
}

apt_install() {
  # 单独运行 02/03/04/06 时索引可能是空的；本次进程第一次安装前补一次 apt update
  if [[ "${APT_INDEX_READY:-0}" != "1" ]]; then
    apt_update || die "APT 索引更新失败：检查网络或 config.env 里的镜像设置"
  fi
  if $SUDO env DEBIAN_FRONTEND=noninteractive apt-get install -y -q \
      -o Dpkg::Options::=--force-confdef \
      -o Dpkg::Options::=--force-confold \
      --no-install-recommends "$@"; then
    return 0
  fi
  # 偶发失败多半是索引只下了一半（换源 / DNS 抖动）：重建索引后再试一次
  warn "安装失败，重建索引后重试一次：$*"
  APT_INDEX_READY=0
  rm -f "$APT_STAMP" 2>/dev/null || true
  apt_update || return 1
  $SUDO env DEBIAN_FRONTEND=noninteractive apt-get install -y -q \
    -o Dpkg::Options::=--force-confdef \
    -o Dpkg::Options::=--force-confold \
    --no-install-recommends "$@"
}

# 批量安装，个别包不存在时逐个重试，失败只警告不中断
apt_install_optional() {
  if apt_install "$@" 2>/dev/null; then
    return 0
  fi
  warn "批量安装失败，逐个尝试：$*"
  local p
  for p in "$@"; do
    if deb_installed "$p"; then
      continue
    fi
    apt_install "$p" || warn "跳过 $p（仓库中不存在或安装失败）"
  done
}

deb_installed() {
  dpkg-query -W -f='${Status}' "$1" 2>/dev/null | grep -q 'install ok installed'
}

# 判断某个 deb 文件的「包名 + 版本」是否已经装过，用于跳过重复安装
deb_file_installed() {
  local f="$1" name ver
  [[ -f "$f" ]] || return 1
  name="$(dpkg-deb -f "$f" Package 2>/dev/null)" || return 1
  ver="$(dpkg-deb -f "$f" Version 2>/dev/null)" || return 1
  [[ -n "$name" && "$(dpkg-query -W -f='${Version}' "$name" 2>/dev/null)" == "$ver" ]]
}

# ---------- 文件与下载 ----------
# GitHub 直链的候选下载地址：GITHUB_PROXY 可以写多个前缀（空格分隔），按顺序试
# 例：GITHUB_PROXY="https://ghfast.top https://gh-proxy.com"
gh_candidates() {
  local url="$1" p
  if [[ -n "${GITHUB_PROXY:-}" ]]; then
    case "$url" in
      https://github.com/*|https://objects.githubusercontent.com/*)
        for p in $GITHUB_PROXY; do
          printf '%s/%s\n' "${p%/}" "$url"
        done
        return 0
        ;;
    esac
  fi
  printf '%s\n' "$url"
}

download() {
  local url="$1" out="$2" c ok_url="" idx=0
  local -a progress=(--no-progress-meter) cands=() speed_guard=()
  mkdir -p "$(dirname "$out")"
  if [[ "$IS_TTY" -eq 1 ]]; then
    progress=(--progress-bar)
  fi
  if [[ -s "$out" && "$FORCE_DOWNLOAD" != "1" ]]; then
    info "使用缓存 $(basename "$out")"
    return 0
  fi
  mapfile -t cands < <(gh_candidates "$url")
  # 有多个候选时加个速度下限：低于 100KB/s 持续 20 秒就换下一个前缀
  # （国内各代理对同一资产的快慢差别很大，靠时间硬等不划算）；只有一个地址时不设，
  # 免得本来能下完的慢速源被掐断
  if (( ${#cands[@]} > 1 )); then
    speed_guard=(--speed-limit 100000 --speed-time 20)
  fi
  info "下载 $(basename "$out")"
  for c in "${cands[@]}"; do
    idx=$((idx + 1))
    if curl -fL --retry 2 --retry-delay 3 --connect-timeout 15 --max-time 3600 \
        "${speed_guard[@]}" "${progress[@]}" -o "$out.part" "$c"; then
      ok_url="$c"
      break
    fi
    rm -f "$out.part"
    warn "下载失败（第 $idx/${#cands[@]} 个地址）：$c"
  done
  if [[ -z "$ok_url" ]]; then
    warn "下载失败：$url"
    return 1
  fi
  if [[ ! -s "$out.part" ]]; then
    rm -f "$out.part"
    warn "下载内容为空：$ok_url"
    return 1
  fi
  mv "$out.part" "$out"
}

install_deb_file() {
  local file="$1"
  [[ -f "$file" ]] || die "找不到安装包：$file"
  info "安装 $(basename "$file")"
  local -a apt_opts=(-o Dpkg::Options::=--force-confdef -o Dpkg::Options::=--force-confold)
  # 直接用 apt 装本地 deb，依赖会一并解析；失败时先补依赖再重试一次
  if ! $SUDO env DEBIAN_FRONTEND=noninteractive apt-get install -y -q --allow-downgrades \
      "${apt_opts[@]}" "$file"; then
    warn "$(basename "$file") 首次安装失败，尝试补齐依赖后重试"
    $SUDO env DEBIAN_FRONTEND=noninteractive apt-get -f install -y -q || true
    $SUDO env DEBIAN_FRONTEND=noninteractive apt-get install -y -q --allow-downgrades \
      "${apt_opts[@]}" "$file" || { warn "$(basename "$file") 安装失败"; return 1; }
  fi
}

# 从 GitHub Release 里按正则挑一个下载地址
# 先查 latest（不含预发布/草稿），拿不到再退回 releases 第一页，避免项目只有 beta 时永远解析不到
github_asset() {
  local repo="$1" regex="$2" resp code json urls url ep
  local -a auth=()
  if [[ -n "$GITHUB_TOKEN" ]]; then
    auth=(-H "Authorization: Bearer $GITHUB_TOKEN")
  fi
  for ep in "releases/latest" "releases?per_page=10"; do
    # 不用 -f：403/限流也要拿到响应体才能分辨是「没有这个 release」还是「API 限流」
    if ! resp=$(curl -sSL --retry 3 --connect-timeout 15 -w '\n%{http_code}' "${auth[@]}" \
        "https://api.github.com/repos/$repo/$ep" 2>/dev/null); then
      continue
    fi
    code="${resp##*$'\n'}"
    json="${resp%$'\n'*}"
    case "$code" in
      403|429)
        warn "GitHub API 限流（$repo HTTP $code）：config.env 里配 GITHUB_TOKEN 后重跑，或等一小时"
        return 1
        ;;
      200) ;;
      *) continue ;;
    esac
    urls=$(grep -o '"browser_download_url": *"[^"]*"' <<<"$json" \
      | sed 's/.*"\(https:[^"]*\)"/\1/')
    url=$(grep -m1 -E "$regex" <<<"$urls") || true
    if [[ -n "$url" ]]; then
      printf '%s\n' "$url"
      return 0
    fi
  done
  return 1
}

install_github_deb() {
  local repo="$1" regex="$2" name="$3" url file
  info "解析 $name 最新版本…"
  if ! url=$(github_asset "$repo" "$regex"); then
    warn "没有找到 $name 的匹配安装包（$repo）"
    return 1
  fi
  file="$CACHE_DIR/$(basename "$url")"
  download "$url" "$file" || return 1
  install_deb_file "$file"
}

# ---------- 配置文件编辑 ----------
ensure_line() {
  local file="$1" line="$2"
  mkdir -p "$(dirname "$file")"
  touch "$file"
  grep -qxF -- "$line" "$file" 2>/dev/null || printf '%s\n' "$line" >>"$file"
}

ensure_kv() {
  local file="$1" key="$2" value="$3" tmp
  mkdir -p "$(dirname "$file")"
  if [[ -f "$file" ]]; then
    # key 有就替换整行，没有就追加（用 awk 而不是 sed，value 里有 & | / \ 也不会被吃掉）
    tmp="$(mktemp)"
    $SUDO awk -v k="$key" -v v="$value" '
      index($0, k "=") == 1 || $0 ~ "^[[:space:]]+" k "=" { print k "=" v; found=1; next }
      { print }
      END { if (!found) print k "=" v }
    ' "$file" >"$tmp"
    $SUDO cp "$tmp" "$file"
    rm -f "$tmp"
  else
    printf '%s=%s\n' "$key" "$value" | $SUDO tee "$file" >/dev/null
  fi
}

# ---------- 软件源 ----------
# APT_MIRROR=auto 时按候选列表探测，第一个能取到 Release 文件的即选用
probe_mirror() {
  local url="$1/debian/dists/$CODENAME/Release"
  if have curl; then
    curl -fsSL --connect-timeout 8 --max-time 20 -o /dev/null "$url" 2>/dev/null
  elif have wget; then
    # 极简安装可能只有 wget，没有 curl
    wget -q --spider -T 10 -t 1 "$url" 2>/dev/null
  else
    return 1
  fi
}

select_apt_mirror() {
  local m
  if [[ "$APT_MIRROR" != "auto" && -n "$APT_MIRROR" ]]; then
    info "使用指定的软件源 $APT_MIRROR"
    return 0
  fi
  for m in $APT_MIRROR_CANDIDATES; do
    if probe_mirror "$m"; then
      APT_MIRROR="$m"
      ok "自动选择软件源 $m"
      return 0
    fi
    warn "镜像不可用：$m"
  done
  die "候选镜像都不可用，请在 config.env 里指定 APT_MIRROR"
}

# 写入 Debian 软件源：Debian 13 默认已有 deb822 的 debian.sources，就原地改写
configure_apt_sources() {
  local codename="${1:-$CODENAME}"
  local mirror="$APT_MIRROR"
  local keyring="/usr/share/keyrings/debian-archive-keyring.gpg"
  local deb822="/etc/apt/sources.list.d/debian.sources"
  local legacy="/etc/apt/sources.list"

  if [[ -f "$deb822" ]]; then
    if grep -qF "$mirror" "$deb822"; then
      info "软件源已指向 $mirror，跳过"
      return 0
    fi
    $SUDO tee "$deb822" >/dev/null <<EOF
Types: deb
URIs: $mirror/debian
Suites: $codename $codename-updates
Components: $APT_COMPONENTS
Signed-By: $keyring

Types: deb
URIs: $mirror/debian-security
Suites: $codename-security
Components: $APT_COMPONENTS
Signed-By: $keyring
EOF
  else
    # 已经是「三行 deb，且都指向当前镜像」就不重写，避免每次 apt_update 都改文件
    # 注意 trixie-updates 必须单独一行：写成 "trixie trixie-updates" 会被 apt
    # 当成 trixie 源的组件名，导致 updates 索引被跳过（W: doesn't have the component）
    if [[ -f "$legacy" ]] \
       && grep -qF "deb $mirror/debian $codename " "$legacy" 2>/dev/null \
       && grep -qF "deb $mirror/debian $codename-updates " "$legacy" 2>/dev/null \
       && grep -qF "deb $mirror/debian-security $codename-security" "$legacy" 2>/dev/null \
       && [[ "$(grep -c '^deb ' "$legacy" 2>/dev/null || true)" -eq 3 ]]; then
      info "软件源已指向 $mirror，跳过"
      return 0
    fi
    $SUDO tee "$legacy" >/dev/null <<EOF
deb $mirror/debian $codename $APT_COMPONENTS
deb $mirror/debian $codename-updates $APT_COMPONENTS
deb $mirror/debian-security $codename-security $APT_COMPONENTS
EOF
  fi
  # 换了源就必须丢掉旧源的索引：否则 apt-cache 还能读到上一个镜像的 Packages，
  # 让 apt_update 误判“本地索引可用”，随后 apt install 全是 Unable to locate package
  $SUDO rm -rf /var/lib/apt/lists/*
  $SUDO rm -f /var/cache/apt/*.bin
  # 源变了，之前的时间戳作废，下一次安装前必须重新 update
  rm -f "$APT_STAMP" 2>/dev/null || true
  APT_INDEX_READY=0
  ok "软件源已切换为 $mirror"
}
