#!/usr/bin/env bash
# =============================================================
# 02-desktop.sh — 桌面环境（KDE Plasma 6 + SDDM）
#   Plasma 默认就是「底部任务栏 + Kickoff 启动器」，和 Windows 手习惯最接近；
#   同时装 X11 与 Wayland 两套会话文件，VM 里默认走 X11（virtio/spice 更稳）
#   中文字体 / locale 与时区 / fcitx5 拼音 / 开机自动登录
# 用法：./02-desktop.sh
# 说明：装完重启进入 Plasma；输入法在注销重新登录后生效
# =============================================================

set -Eeuo pipefail
# shellcheck disable=SC1091
source "$(cd "$(dirname "$0")" && pwd)/lib/common.sh"

preseed_sddm() {
  # 避免安装 sddm 时弹出「默认显示管理器」选择框
  echo "sddm shared/default-x-display-manager select sddm" | $SUDO debconf-set-selections
}

# kwriteconfig6 来自 kde-cli-tools，写的是用户级 ~/.config 下的 ini
kc_write() {
  local file=$1 group=$2 key=$3 val=$4
  if have kwriteconfig6; then
    kwriteconfig6 --file "$file" --group "$group" --key "$key" "$val"
  elif have kwriteconfig5; then
    kwriteconfig5 --file "$file" --group "$group" --key "$key" "$val"
  else
    return 1
  fi
}

install_kde() {
  # kde-plasma-desktop = Plasma 桌面 + 基础组件的最小集合；
  # 脚本统一用 --no-install-recommends，所以下面这些 Recommend 必须点名补上：
  #   · network-manager 只 Recommends wpasupplicant/iw：不补就没有 Wi-Fi
  #   · libgl1-mesa-dri/libegl-mesa0：不补 GL/EGL 起不来，Plasma 会黑屏
  apt_install kde-plasma-desktop sddm konsole dolphin \
    plasma-nm plasma-pa kde-config-gtk-style \
    network-manager wpasupplicant iw modemmanager dnsmasq-base \
    libgl1-mesa-dri libegl-mesa0 libglx-mesa0 \
    xdg-user-dirs desktop-base at-spi2-core zenity x11-xkb-utils
  # 包名随 Plasma 版本有出入（kwin-x11 是 Plasma 6 才拆出来的），装不上只警告
  apt_install_optional kwin-x11 kde-spectacle systemsettings kde-cli-tools \
    breeze-gtk-theme plasma-widgets-addons
  apt_install_optional firmware-linux

  if [[ "$(cat /proc/1/comm 2>/dev/null)" == "systemd" ]]; then
    $SUDO systemctl set-default graphical.target || warn "设置默认 graphical.target 失败"
  fi
  ok "KDE Plasma 安装完成（X11 + Wayland 两套会话，重启后进入图形界面）"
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
  apt_install_optional fcitx5-frontend-gtk3 fcitx5-frontend-gtk4 \
    fcitx5-frontend-qt5 fcitx5-frontend-qt6 fcitx5-config-qt kde-config-fcitx5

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

tweak_kde() {
  if ! have kwriteconfig6 && ! have kwriteconfig5; then
    warn "没有 kwriteconfig，跳过 KDE 字体/点击行为设置"
    return 0
  fi
  # 字体：KDE 用 X11 字体串，「字族,字号」这种简写它自己会补全其余字段
  kc_write kdeglobals General font "Noto Sans CJK SC,11" || true
  kc_write kdeglobals General fixed "JetBrains Mono,11" || true
  kc_write kdeglobals General menuFont "Noto Sans CJK SC,11" || true
  kc_write kdeglobals General toolbarFont "Noto Sans CJK SC,11" || true
  kc_write kdeglobals General taskbarFont "Noto Sans CJK SC,11" || true
  kc_write kdeglobals General smallestReadableFont "Noto Sans CJK SC,9" || true

  # Windows 用户最不适应的两件事：单击打开文件、窗口按钮在左边
  kc_write kdeglobals KDE SingleClick "false" || true
  kc_write kwinrc org.kde.kdecoration2 ButtonsOnLeft "" || true
  kc_write kwinrc org.kde.kdecoration2 ButtonsOnRight "IAX" || true  # 最小化 / 最大化 / 关闭
  # KDE Wallet 每次登录都弹「创建钱包」对开发机没意义
  kc_write kwalletrc Wallet Enabled "false" || true
  kc_write kwalletrc Wallet FirstUse "false" || true

  if [[ "${KDE_DARK_MODE:-0}" == "1" ]]; then
    if have plasma-apply-colorscheme; then
      plasma-apply-colorscheme BreezeDark >/dev/null 2>&1 || warn "切换深色配色失败"
    else
      kc_write kdeglobals General ColorScheme "BreezeDark" || true
    fi
    ok "已切换到 Breeze Dark 配色"
  fi
  ok "KDE 外观设置完成（字体、单/双击、窗口按钮位置）"
}

# Plasma 6 的会话文件名：
#   X11     → /usr/share/xsessions/plasmax11.desktop（SDDM 里 Session=plasmax11）
#   Wayland → /usr/share/wayland-sessions/plasma.desktop（Session=plasma）
# 虚拟机里 virtio-gpu / Hyper-V 视频驱动对 Wayland 仍不总稳，默认走 X11。
pick_plasma_session() {
  local x11=/usr/share/xsessions/plasmax11.desktop
  local wl=/usr/share/wayland-sessions/plasma.desktop
  if [[ -f "$x11" ]]; then
    printf 'plasmax11'
  elif [[ -f "$wl" ]]; then
    printf 'plasma'
  else
    printf ''
  fi
}

set_default_kde_session() {
  local session
  session="$(pick_plasma_session)"
  if [[ -z "$session" ]]; then
    warn "没找到 Plasma 会话文件（plasmax11 / plasma），开机只能停在 SDDM 登录界面"
  fi

  if [[ "${ENABLE_AUTOLOGIN:-1}" == "1" ]]; then
    local auto_user="${TARGET_USER:-hope}"
    if have getent && getent passwd "$auto_user" >/dev/null 2>&1; then
      $SUDO mkdir -p /etc/sddm.conf.d
      # 用 tee 写（heredoc 经 $SUDO 不会丢换行）
      $SUDO tee /etc/sddm.conf.d/10-debian-init.conf >/dev/null <<EOF
[Autologin]
User=$auto_user
Session=$session
Relogin=false
EOF
      ok "已配置 SDDM 自动登录：$auto_user（会话 ${session:-默认}）"
    fi
  fi

  # sddm.service 是 static（unit 里没有 [Install] 段），重启后能否被 graphical.target
  # 拉起全靠 display-manager.service 这个别名。Debian 包靠 update-alternatives 建它，
  # 但极简安装里这条经常缺失，结果 graphical.target active 却没有任何显示管理器在跑。
  if [[ -f /usr/lib/systemd/system/sddm.service ]]; then
    $SUDO ln -sf /usr/lib/systemd/system/sddm.service /etc/systemd/system/display-manager.service
    $SUDO systemctl daemon-reload
    $SUDO systemctl set-default graphical.target || warn "设置默认 graphical.target 失败"
  fi

  if have update-alternatives && [[ -x /usr/bin/startplasma-x11 ]]; then
    $SUDO update-alternatives --set x-session-manager /usr/bin/startplasma-x11 \
      || warn "设置 x-session-manager 为 startplasma-x11 失败"
  fi

  # 当场拉起 SDDM，免去这次必须重启才能看到桌面的麻烦
  if [[ -f /usr/lib/systemd/system/sddm.service ]] \
     && [[ "$(cat /proc/1/comm 2>/dev/null)" == "systemd" ]]; then
    if ! $SUDO systemctl is-active --quiet sddm.service; then
      $SUDO systemctl start sddm.service || warn "启动 sddm.service 失败，重启后再试"
    fi
  fi
  ok "显示管理器已就绪（SDDM，会话 ${session:-未识别}）"
}

main() {
  if [[ "${1:-}" == "-h" || "${1:-}" == "--help" ]]; then
    sed -n '2,7p' "$0"
    exit 0
  fi

  require_debian
  require_user
  if grep -qi 'microsoft' /proc/version 2>/dev/null; then
    die "当前在 WSL 里，02 会装 sddm/Plasma 但起不来图形界面；请只在真机执行"
  fi
  section "02 桌面环境（KDE Plasma）"

  section "安装 KDE Plasma 桌面"
  ensure_apt_index kde-plasma-desktop
  preseed_sddm
  install_kde

  section "安装中文字体"
  install_fonts

  section "配置 locale 与时区"
  setup_locale

  section "安装并配置 fcitx5 中文输入法"
  install_fcitx5

  section "KDE 外观微调"
  tweak_kde

  section "设置开机默认进入 Plasma"
  set_default_kde_session

  ok "02 桌面环境完成，建议重启：sudo reboot"
  info "日志：$LOG_FILE"
}

main "$@"
