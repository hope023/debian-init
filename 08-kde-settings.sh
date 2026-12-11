#!/usr/bin/env bash
# =============================================================
# 08-kde-settings.sh — KDE 桌面偏好（字体 / 图标 / 点击行为 / 窗口按钮）
#
#   为什么不像 GNOME 那样整套拖布局再导出：
#   Plasma 的面板与图标位置记在 ~/.config/plasma-org.kde.plasma.desktop-appletsrc，
#   每个 applet 都带一个「容器 id」，跨机器、跨分辨率对不齐，硬抄会错位；
#   这里只固化真正跨机器稳定、且 Windows 用户最在意的几个键。
#
#   用法：
#     ./08-kde-settings.sh            把 desktop/kde-settings.env 套到当前用户
#     ./08-kde-settings.sh --export   把当前用户现在的偏好导出到那个文件
# =============================================================

set -Eeuo pipefail
# shellcheck disable=SC1091
source "$(cd "$(dirname "$0")" && pwd)/lib/common.sh"

SETTINGS_FILE="${KDE_SETTINGS_FILE:-$SCRIPT_DIR/desktop/kde-settings.env}"

# 变量名 | kdeglobals/kwinrc 文件 | 组 | 键
KEYS=(
  "KDE_FONT|kdeglobals|General|font"
  "KDE_FIXED_FONT|kdeglobals|General|fixed"
  "KDE_MENU_FONT|kdeglobals|General|menuFont"
  "KDE_TOOLBAR_FONT|kdeglobals|General|toolbarFont"
  "KDE_TASKBAR_FONT|kdeglobals|General|taskbarFont"
  "KDE_ICON_THEME|kdeglobals|Icons|Theme"
  "KDE_COLOR_SCHEME|kdeglobals|General|ColorScheme"
  "KDE_SINGLE_CLICK|kdeglobals|KDE|SingleClick"
  "KDE_BUTTONS_LEFT|kwinrc|org.kde.kdecoration2|ButtonsOnLeft"
  "KDE_BUTTONS_RIGHT|kwinrc|org.kde.kdecoration2|ButtonsOnRight"
)

kw() { # kw write
  if have kwriteconfig6; then
    kwriteconfig6 --file "$1" --group "$2" --key "$3" "$4"
  elif have kwriteconfig5; then
    kwriteconfig5 --file "$1" --group "$2" --key "$3" "$4"
  else
    die "没有 kwriteconfig（装完 02-desktop 的 kde-cli-tools 才有）"
  fi
}

kr() { # kw read
  if have kreadconfig6; then
    kreadconfig6 --file "$1" --group "$2" --key "$3" --default ""
  elif have kreadconfig5; then
    kreadconfig5 --file "$1" --group "$2" --key "$3" --default ""
  fi
}

apply_settings() {
  if [[ ! -f "$SETTINGS_FILE" ]]; then
    info "没有 $SETTINGS_FILE，跳过（在当前桌面里调好后跑 ./08-kde-settings.sh --export）"
    return 0
  fi
  local entry var file group key val n=0
  for entry in "${KEYS[@]}"; do
    IFS='|' read -r var file group key <<<"$entry"
    # 文件就是「变量=值」的纯文本；只取等号右边，并把外层引号去掉
    grep -q "^${var}=" "$SETTINGS_FILE" || continue   # 文件里没这项就不动现状
    val="$(sed -n "s/^${var}=//p" "$SETTINGS_FILE" | head -1)"
    val="${val%\"}"; val="${val#\"}"                   # 允许留空（例如去掉左侧的窗口按钮）
    kw "$file" "$group" "$key" "$val"
    n=$((n + 1))
  done
  # 图标主题改完要让 KDE 重建缓存，否则任务栏/启动器还是旧图标
  have kbuildsycoca6 && kbuildsycoca6 --noincremental >/dev/null 2>&1 || true
  ok "已套用 $n 项偏好（改动在注销重新登录后完全生效）"
}

export_settings() {
  mkdir -p "$(dirname "$SETTINGS_FILE")"
  local entry var file group key val
  {
    printf '# 由 08-kde-settings.sh --export 生成：KDE 桌面偏好\n'
    printf '# 换机器：装好 Plasma 后 ./08-kde-settings.sh 套回去\n'
    for entry in "${KEYS[@]}"; do
      IFS='|' read -r var file group key <<<"$entry"
      val="$(kr "$file" "$group" "$key")"
      printf '%s="%s"\n' "$var" "$val"
    done
  } >"$SETTINGS_FILE"
  chmod 600 "$SETTINGS_FILE"
  ok "已导出到 $SETTINGS_FILE（$(wc -l <"$SETTINGS_FILE") 行）"
}

main() {
  if [[ "${1:-}" == "-h" || "${1:-}" == "--help" ]]; then
    sed -n '2,12p' "$0"
    exit 0
  fi
  require_debian
  # 纯用户级配置；WSL 里没有 Plasma 会话，也没有意义
  if grep -qi microsoft /proc/version 2>/dev/null; then
    info "WSL 里没有 KDE 桌面，跳过"
    return 0
  fi
  require_user
  section "08 KDE 桌面偏好"
  if [[ "${1:-}" == "--export" ]]; then
    export_settings
  else
    apply_settings
  fi
  info "日志：$LOG_FILE"
}

main "$@"
