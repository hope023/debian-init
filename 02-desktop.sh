#!/usr/bin/env bash
# =============================================================
# 02-desktop.sh — 桌面环境
#   GNOME + GDM3（默认 Wayland，也装了 Xorg 会话）/ 中文字体 / locale 与时区
#   fcitx5 中文输入法（预置拼音 + 自启动）
#   Windows 风格任务栏：顶部栏整合到底部（左图标 / 右时间托盘，Dash to Panel 扩展）
#   开机默认进入 GNOME 会话（graphical.target + x-session-manager + ~/.dmrc）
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

# 让系统启动后默认进入 GNOME：
#   1) systemd 默认 target = graphical.target（见 install_gnome）
#   2) x-session-manager 指向 gnome-session（startx / 老式 DM 也用 GNOME）
#   3) ~/.dmrc 写 Session=gnome（GDM 记住该用户的默认会话）
set_default_gnome_session() {
  # 开机自动登录 hope（或 TARGET_USER），免得停在 GDM 登录界面、看不到桌面/扩展效果。
  # 这是本地虚拟机/开发机；生产多用户机器请把 ENABLE_AUTOLOGIN 设为 0。
  if [[ "${ENABLE_AUTOLOGIN:-1}" == "1" ]]; then
    local auto_user="${TARGET_USER:-hope}"
    if have getent && getent passwd "$auto_user" >/dev/null 2>&1; then
      local gdm_conf=/etc/gdm3/custom.conf
      # 用 tee 写（heredoc 经 $SUDO 不会丢换行）
      $SUDO tee "$gdm_conf" >/dev/null <<EOF
[daemon]
AutomaticLoginEnable=true
AutomaticLogin=$auto_user

[security]
AllowMultipleSessions=true
EOF
      ok "已配置 GDM 自动登录：$auto_user"
    fi
  fi

  # gdm.service 是 static（unit 里没有 [Install] 段），重启后能否被 graphical.target
  # 拉起全靠 display-manager.service 这个别名。Debian 包靠 update-alternatives 建它，
  # 但极简安装里这条经常缺失，结果 graphical.target active 却没有任何显示管理器在跑。
  # 这里补上链接并让 systemd 重新加载，保证重启后自动进 GNOME。
  if [[ -f /usr/lib/systemd/system/gdm.service ]]; then
    $SUDO ln -sf /usr/lib/systemd/system/gdm.service /etc/systemd/system/display-manager.service
    $SUDO systemctl daemon-reload
    $SUDO systemctl set-default graphical.target || warn "设置默认 graphical.target 失败"
  fi

  if have update-alternatives && [[ -x /usr/bin/gnome-session ]]; then
    $SUDO update-alternatives --set x-session-manager /usr/bin/gnome-session \
      || warn "设置 x-session-manager 为 gnome-session 失败"
  fi

  local dmrc="$HOME/.dmrc" tmp
  mkdir -p "$(dirname "$dmrc")"
  if [[ ! -f "$dmrc" ]]; then
    printf '[Desktop]\nSession=gnome\n' >"$dmrc"
  else
    # 在 [Desktop] 段里把 Session= 改成 gnome；没有就补到段内
    tmp="$(mktemp)"
    awk -v s=gnome '
      /^[[:space:]]*\[/ {
        if (in_desktop && !done) { print "Session=" s; done=1 }
        in_desktop = ($0 ~ /^[[:space:]]*\[Desktop\]/)
        print; next
      }
      in_desktop && /^[[:space:]]*Session[[:space:]]*=/ { print "Session=" s; done=1; next }
      { print }
      END { if (!done) { if (!in_desktop) print "[Desktop]"; print "Session=" s } }
    ' "$dmrc" >"$tmp"
    mv "$tmp" "$dmrc"
  fi
  chmod 644 "$dmrc"

  # 当场拉起 GDM，免去这次必须重启才能看到桌面的麻烦
  if [[ -f /usr/lib/systemd/system/gdm.service ]] \
     && [[ "$(cat /proc/1/comm 2>/dev/null)" == "systemd" ]]; then
    if ! $SUDO systemctl is-active --quiet gdm.service; then
      $SUDO systemctl start gdm.service || warn "启动 gdm.service 失败，重启后再试"
    fi
  fi
  ok "已设置默认会话为 GNOME（~/.dmrc Session=gnome），显示管理器已就绪"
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

# 顶部栏自动隐藏 + 底部 Dock 固定显示。
# 用 Debian 自带扩展包，不依赖 extensions.gnome.org（公司网络够不到）：
#   gnome-shell-extension-dashtodock  → dash-to-dock@micxgx.gmail.com
#   gnome-shell-extension-autohidetopbar → hidetopbar@mathieu.bidon.ca
configure_dock_layout() {
  section "配置任务栏（Windows 风格：底部左边图标 + 右边时间/托盘）"

  # GNOME 图形会话里的 packagekit 常在后台占 dpkg 锁，先停掉再装
  $SUDO systemctl stop packagekit 2>/dev/null || true
  apt_install gnome-shell-extension-dash-to-panel

  # 写真实 session bus，正在运行的 GNOME Shell 才能立刻收到设置变化
  local bus
  bus="/run/user/$(id -u)/bus"
  local -a gs=(gsettings)
  if [[ -S "$bus" ]]; then
    gs=(env DBUS_SESSION_BUS_ADDRESS="unix:path=$bus" gsettings)
  elif have dbus-run-session; then
    gs=(dbus-run-session -- gsettings)
  fi

  # 扩展版本间键名会有出入（例如 stockgs-force-hotcorner 只在部分版本存在）；
  # 单个键写失败只提示，不能让 set -e 把整个脚本带走
  gs_set() {
    "${gs[@]}" set "$@" >/dev/null 2>&1 || warn "gsettings 不支持该项，已跳过：$*"
  }

  # 只启用 Dash to Panel，禁用会打架的 Dash to Dock / Hide Top Bar；
  # 保留 ubuntu-appindicators（微信/FlClash 托盘图标要用）
  gs_set org.gnome.shell enabled-extensions \
    "['dash-to-panel@jderose9.github.com', 'ubuntu-appindicators@ubuntu.com']"

  # 顶部栏整体搬家到底部：左边应用图标、右边状态图标+时钟，跟 Windows 任务栏一样
  local s=org.gnome.shell.extensions.dash-to-panel
  gs_set $s panel-position 'BOTTOM'
  gs_set $s stockgs-keep-top-panel false     # 干掉原来的顶部栏
  gs_set $s stockgs-keep-dash false          # 干掉 Overview 里的 dash
  gs_set $s stockgs-force-hotcorner false
  gs_set $s panel-size 40
  gs_set $s show-favorites true
  gs_set $s show-running-apps true
  gs_set $s show-showdesktop-hover true      # 右下角「显示桌面」按钮
  gs_set $s dot-position 'BOTTOM'
  gs_set $s group-apps true                  # 同应用合并，像 Windows
  gs_set $s intellihide false                # 固定不自动隐藏

  ok "已配置：顶部栏整合到底部任务栏（左图标 / 右时间托盘）"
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

  configure_dock_layout

  section "设置开机默认进入 GNOME"
  set_default_gnome_session

  ok "02 桌面环境完成，建议重启：sudo reboot"
  info "日志：$LOG_FILE"
}

main "$@"
