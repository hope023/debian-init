#!/usr/bin/env bash
# =============================================================
# 02-desktop.sh — 桌面环境
#   GNOME + GDM3（默认 Wayland，也装了 Xorg 会话）/ 中文字体 / locale 与时区
#   fcitx5 中文输入法（预置拼音 + 自启动）
# 用法：./02-desktop.sh
# 说明：装完重启进入 GNOME；输入法在注销重新登录后生效
# =============================================================

set -Eeuo pipefail
# shellcheck disable=SC1091
source "$(cd "$(dirname "$0")" && pwd)/lib/common.sh"

preseed_gdm() {
  # 避免安装 gdm3 时弹出“默认显示管理器”选择框
  echo "gdm3 shared/default-x-display-manager select gdm3" | $SUDO debconf-set-selections
}

install_gnome() {
  # gnome-core 本身已依赖 gdm3；这里显式补上 Xorg 会话与基础主题
  # （脚本用 --no-install-recommends，下列 Recommends 都不会被自动装上）
  #   · network-manager 只 Recommends wpasupplicant/iw：不补就没有 Wi-Fi
  #   · xserver-xorg-core 只 Recommends libgl1-mesa-dri/libegl-mesa0：不补 GL/EGL 起不来
  apt_install gnome-core gnome-tweaks gnome-shell-extension-manager \
    network-manager-gnome network-manager wpasupplicant iw modemmanager dnsmasq-base \
    libgl1-mesa-dri libegl-mesa0 libglx-mesa0 \
    xdg-user-dirs gnome-color-manager gnome-remote-desktop \
    xserver-xorg x11-xkb-utils desktop-base at-spi2-core zenity
  # non-free-firmware 里的显卡 / 无线固件：安装器没勾时桌面会缺驱动
  apt_install_optional firmware-linux
  # 有 systemd 时确保默认进图形界面（WSL 已在 main 里挡掉）
  if [[ "$(cat /proc/1/comm 2>/dev/null)" == "systemd" ]]; then
    $SUDO systemctl set-default graphical.target || warn "设置默认 graphical.target 失败"
  fi
  ok "GNOME 桌面安装完成（含 Xorg 会话，重启后进入图形界面）"
}

install_fonts() {
  apt_install fonts-noto-cjk fonts-noto-cjk-extra fonts-noto-color-emoji \
    fonts-jetbrains-mono fonts-liberation2
  ok "中文字体与等宽字体安装完成"
}

setup_locale() {
  local lang_re
  apt_install locales tzdata
  # zh_CN.UTF-8 里的 . 在正则里要写成 \.
  lang_re="${SYSTEM_LANG//./\\.}"
  if ! grep -qE "^${lang_re} UTF-8" /etc/locale.gen 2>/dev/null; then
    if grep -qE "^# *${lang_re} UTF-8" /etc/locale.gen 2>/dev/null; then
      $SUDO sed -i "s/^# *${lang_re} UTF-8/${SYSTEM_LANG} UTF-8/" /etc/locale.gen
    else
      # 极简安装里 /etc/locale.gen 可能连注释行都没有，直接补一行
      printf '%s UTF-8\n' "$SYSTEM_LANG" | $SUDO tee -a /etc/locale.gen >/dev/null
    fi
  fi
  $SUDO locale-gen
  $SUDO update-locale LANG="$SYSTEM_LANG"
  $SUDO timedatectl set-timezone "$SYSTEM_TIMEZONE" || warn "时区设置失败（非 systemd 环境？）"
  if ! locale -a 2>/dev/null | grep -qi "^${SYSTEM_LANG%%.*}\.utf8$"; then
    warn "locale $SYSTEM_LANG 未生成，检查 /etc/locale.gen"
  fi
  ok "语言：$SYSTEM_LANG，时区：$SYSTEM_TIMEZONE"
}

install_fcitx5() {
  # fcitx5-chinese-addons 已带拼音引擎，不必单独装 fcitx5-pinyin
  apt_install fcitx5 fcitx5-chinese-addons im-config
  # 这些包名在不同版本可能缺失，失败只警告
  apt_install_optional fcitx5-frontend-gtk3 fcitx5-frontend-gtk4 \
    fcitx5-frontend-qt5 fcitx5-frontend-qt6 fcitx5-config-qt

  im-config -n fcitx5 || warn "im-config 设置失败，可稍后手动运行 im-config"

  ensure_kv /etc/environment GTK_IM_MODULE fcitx
  ensure_kv /etc/environment QT_IM_MODULE fcitx
  ensure_kv /etc/environment XMODIFIERS @im=fcitx
  ensure_kv /etc/environment SDL_IM_MODULE fcitx

  setup_fcitx5_defaults
  ok "fcitx5 已配置：注销重新登录后生效，Ctrl+空格 切换中英文"
}

# fcitx5 包不自带 autostart，im-config 的钩子只在 X11 会话生效；
# Wayland 下需要自己写自启项，同时预置「拼音」为默认输入法
setup_fcitx5_defaults() {
  local conf="$HOME/.config/fcitx5" auto="$HOME/.config/autostart"
  mkdir -p "$conf" "$auto"

  if [[ ! -f "$conf/profile" ]]; then
    cat >"$conf/profile" <<'EOF'
[Groups/0]
Name=Default
Default Layout=us
DefaultIM=pinyin

[Groups/0/Items/0]
Name=keyboard-us
Layout=

[Groups/0/Items/1]
Name=pinyin
Layout=

[GroupOrder]
0=Default
EOF
    ok "已写入 fcitx5 默认配置（拼音为默认输入法）"
  else
    info "fcitx5 已有配置，跳过"
  fi

  if [[ ! -f "$auto/fcitx5.desktop" ]]; then
    cat >"$auto/fcitx5.desktop" <<'EOF'
[Desktop Entry]
Type=Application
Name=Fcitx 5
Exec=fcitx5 -d
X-GNOME-Autostart-enabled=true
EOF
    ok "已写入 fcitx5 自启动项 ~/.config/autostart/fcitx5.desktop"
  fi
}

tweak_gnome() {
  if ! have gsettings; then
    warn "没有 gsettings，跳过 GNOME 字体/主题设置"
    return 0
  fi
  local -a gs=(gsettings)
  if [[ -z "${DBUS_SESSION_BUS_ADDRESS:-}" ]]; then
    # 在 SSH / tty 下没有会话总线：用 dbus-run-session 起一个临时总线，
    # 设置仍会写进 dconf，登录后生效
    if ! have dbus-run-session; then
      warn "没有 dbus-run-session，跳过 GNOME 外观设置"
      return 0
    fi
    gs=(dbus-run-session -- gsettings)
  fi
  "${gs[@]}" set org.gnome.desktop.interface font-name 'Noto Sans CJK SC 11' || true
  "${gs[@]}" set org.gnome.desktop.interface document-font-name 'Noto Sans CJK SC 11' || true
  "${gs[@]}" set org.gnome.desktop.interface monospace-font-name 'JetBrains Mono 11' || true
  if [[ "$GNOME_DARK_MODE" == "1" ]]; then
    "${gs[@]}" set org.gnome.desktop.interface color-scheme 'prefer-dark' || true
  fi
  ok "GNOME 外观设置完成"
}

main() {
  if [[ "${1:-}" == "-h" || "${1:-}" == "--help" ]]; then
    sed -n '2,7p' "$0"
    exit 0
  fi

  require_debian
  require_user
  if grep -qi 'microsoft' /proc/version 2>/dev/null; then
    die "当前在 WSL 里，02 会装 gdm3/Xorg 但起不来图形界面；请只在真机执行"
  fi
  section "02 桌面环境"

  section "安装 GNOME 桌面"
  ensure_apt_index gnome-core
  preseed_gdm
  install_gnome

  section "安装中文字体"
  install_fonts

  section "配置 locale 与时区"
  setup_locale

  section "安装并配置 fcitx5 中文输入法"
  install_fcitx5

  section "GNOME 外观微调"
  tweak_gnome

  ok "02 桌面环境完成，建议重启：sudo reboot"
  info "日志：$LOG_FILE"
}

main "$@"
