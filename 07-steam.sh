#!/usr/bin/env bash
# =============================================================
# 07-steam.sh — 完成 Steam 客户端安装（引导器之外的那一步）
#   问题：Debian 的 steam-installer 只装了引导器，菜单图标是 "Install Steam"，
#        必须首次运行一次才下载真正的客户端。但 /usr/games/steam 会弹 zenity
#        确认框（"Steam 是专有软件..."），SSH/xvfb 下没人点就卡住。
#   做法：直接复刻引导脚本的下载+解压逻辑，无人值守完成 bootstrap：
#        下载 steam_<ver>.tar.gz → 校验 → 解出 bootstrap → 解到 Steam 目录。
#   用法：./07-steam.sh    （普通用户运行即可，不需要图形会话）
# =============================================================

set -Eeuo pipefail
# shellcheck disable=SC1091
source "$(cd "$(dirname "$0")" && pwd)/lib/common.sh"

STEAM_DIR="${STEAM_DIR:-$HOME/.local/share/Steam}"
STEAM_BIN="$STEAM_DIR/ubuntu12_32/steam"
BOOT_DIR="$HOME/.steam/debian-installer"

main() {
  if [[ "${1:-}" == "-h" || "${1:-}" == "--help" ]]; then
    sed -n '2,12p' "$0"
    exit 0
  fi

  require_debian
  require_user
  section "07 Steam 客户端安装"

  # 1) 确认引导器已装；没装就装（含 i386 架构）
  if ! deb_installed steam-installer && ! have steam; then
    info "未找到 steam-installer，先安装引导器"
    if ! dpkg --print-foreign-architectures 2>/dev/null | grep -qx i386; then
      info "启用 i386 架构"
      $SUDO dpkg --add-architecture i386
      apt_update || warn "加 i386 后索引更新失败，Steam 可能装不上"
    fi
    apt_install steam-installer steam-devices || die "steam-installer 安装失败"
  fi
  ok "Steam 引导器已就绪"

  # 2) 已经装过完整客户端就跳过
  if [[ -x "$STEAM_BIN" ]]; then
    ok "Steam 客户端已安装（$STEAM_BIN），无需重复 bootstrap"
    return 0
  fi

  # 3) 从 /usr/games/steam 读取官方 URL / 版本 / 校验和，避免写死
  local src=/usr/games/steam
  [[ -f "$src" ]] || die "找不到 $src"
  local ver sha url got
  ver="$(sed -n 's/^version="\([^"]*\)".*/\1/p' "$src" | head -1)"
  sha="$(sed -n 's/^sha256="\([^"]*\)".*/\1/p' "$src" | head -1)"
  url="$(sed -n 's|^url="\(.*\)".*|\1|p' "$src" | head -1 | sed "s/\${version}/$ver/g")"
  [[ -n "$ver" && -n "$sha" && -n "$url" ]] || die "无法从 $src 解析版本/校验和/下载地址"

  section "下载并解压 Steam 客户端（版本 $ver）"
  info "下载地址：$url"
  local tmp="$CACHE_DIR/steam_${ver}.tar.gz"
  mkdir -p "$CACHE_DIR" "$BOOT_DIR" "$STEAM_DIR"
  download "$url" "$tmp" || die "Steam 客户端下载失败。检查网络到 repo.steampowered.com"

  got="$(sha256sum -b "$tmp" | awk '{print $1}')"
  if [[ "$got" != "$sha" ]]; then
    die "SHA256 校验失败：期望 $sha，实际 $got"
  fi
  ok "下载完成且校验通过"

  # 解压 bootstrap 到 ~/.steam/debian-installer，再解到 Steam 数据目录
  tar -C "$BOOT_DIR" -zxf "$tmp" \
    steam-launcher/bootstraplinux_ubuntu12_32.tar.xz \
    steam-launcher/icons steam-launcher/steam.desktop
  tar -C "$STEAM_DIR" -xf "$BOOT_DIR/steam-launcher/bootstraplinux_ubuntu12_32.tar.xz"
  printf '%s\n' "$ver" >"$BOOT_DIR/version"

  if [[ ! -x "$STEAM_BIN" ]]; then
    die "解压完成但找不到 $STEAM_BIN，请检查日志"
  fi

  # 引导包写的 desktop 文件 Name 是 "Install Steam"，客户端装完不会自动改，
  # 这里直接改成 "Steam"，免得桌面一直显示「安装 Steam」
  local desktop=/usr/share/applications/steam.desktop
  if [[ -f "$desktop" ]] && grep -q '^Name=Install Steam$' "$desktop"; then
    $SUDO sed -i 's/^Name=Install Steam$/Name=Steam/' "$desktop"
    ok "已把菜单图标名从 'Install Steam' 改为 'Steam'"
  fi

  # GNOME「软件」把 desktop 文件名和显示名缓存在 ~/.cache/gnome-software，
  # 只改 desktop 文件的话它还会一直显示 “Install Steam”，这里顺手清掉并重启软件服务
  if grep -qs 'Install Steam' "$HOME"/.cache/gnome-software/*.xmlb; then
    rm -rf "$HOME/.cache/gnome-software/appstream" "$HOME"/.cache/gnome-software/*.xmlb 2>/dev/null || true
    pkill -f 'gnome-software' 2>/dev/null || true
    ok "已清掉 GNOME 软件的 appstream 缓存（软件里不会再显示 'Install Steam'）"
  fi

  ok "Steam 客户端已安装：$STEAM_BIN"
  # 注意：不要在这里调用 "$STEAM_BIN -version"——它会触发 Steam 启动/自检，
  # 在无图形会话下可能挂住，让脚本无法结束。
  info "日志：$LOG_FILE"
}

main "$@"
