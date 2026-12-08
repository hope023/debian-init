#!/usr/bin/env bash
# =============================================================
# 08-gnome-layout.sh — GNOME「显示应用程序」的图标布局 / dock 收藏
#
#   能脚本化的部分只有两个键（其余顺序是 GNOME 自己排的）：
#     · org.gnome.shell favorite-apps      —— 左侧 dock 里固定哪几个、按什么顺序
#     · org.gnome.shell app-picker-layout  —— 应用网格里每个图标的位置、以及文件夹
#
#   应用网格本身按显示名自动排序（跟随 LANG 的本地化排序），不能逐个拖成任意顺序；
#   但可以用文件夹分组（把一个图标拖到另一个图标上就成文件夹），
#   文件夹和顺序都记在 app-picker-layout 里，所以脚本能整套复制。
#
#   用法：
#     ./08-gnome-layout.sh            把 desktop/gnome-layout.env 套到当前用户
#     ./08-gnome-layout.sh --export   把当前用户现在的布局导出到那个文件
#   推荐流程：虚拟机里手工拖好 → --export 存进仓库 → 新机器装完自动套用
# =============================================================

set -Eeuo pipefail
# shellcheck disable=SC1091
source "$(cd "$(dirname "$0")" && pwd)/lib/common.sh"

LAYOUT_FILE="${GNOME_LAYOUT_FILE:-$SCRIPT_DIR/desktop/gnome-layout.env}"

export_layout() {
  mkdir -p "$(dirname "$LAYOUT_FILE")"
  {
    printf '# 由 08-gnome-layout.sh --export 生成：GNOME 应用网格布局与 dock 收藏\n'
    printf '# 换机器：装好桌面后 ./08-gnome-layout.sh 套回去\n'
    printf 'GNOME_FAVORITE_APPS=%s\n' "$(gsettings get org.gnome.shell favorite-apps)"
    printf 'GNOME_APP_PICKER_LAYOUT=%s\n' "$(gsettings get org.gnome.shell app-picker-layout)"
  } >"$LAYOUT_FILE"
  chmod 600 "$LAYOUT_FILE"
  ok "已导出到 $LAYOUT_FILE（$(wc -l <"$LAYOUT_FILE") 行）"
}

apply_layout() {
  if [[ ! -f "$LAYOUT_FILE" ]]; then
    info "没有 $LAYOUT_FILE，跳过（先在虚拟机里整理好，再跑 ./08-gnome-layout.sh --export）"
    return 0
  fi
  # 文件就是两行 shell 赋值；这里只取等号右边的 GVariant 文本，不整份 source，
  # 免得以后有人往文件里塞别的命令
  local v_fav="" v_layout=""
  v_fav="$(sed -n 's/^GNOME_FAVORITE_APPS=//p' "$LAYOUT_FILE" | head -1)"
  v_layout="$(sed -n 's/^GNOME_APP_PICKER_LAYOUT=//p' "$LAYOUT_FILE" | head -1)"

  if [[ -n "$v_fav" ]]; then
    gsettings set org.gnome.shell favorite-apps "$v_fav" && ok "已恢复 dock 收藏（favorite-apps）"
  fi
  if [[ -n "$v_layout" ]]; then
    gsettings set org.gnome.shell app-picker-layout "$v_layout" && ok "已恢复应用网格布局与文件夹（app-picker-layout）"
  fi
}

main() {
  if [[ "${1:-}" == "-h" || "${1:-}" == "--help" ]]; then
    sed -n '2,16p' "$0"
    exit 0
  fi
  require_debian
  # 纯用户级配置；WSL 里没有 GNOME 会话，也没有意义
  if grep -qi microsoft /proc/version 2>/dev/null; then
    info "WSL 里没有 GNOME 桌面，跳过"
    return 0
  fi
  require_user
  section "08 GNOME 应用网格布局"
  # gsettings 要写 dconf，需要用户会话总线；SSH 进来时自己拼一个，
  # 这样开机脚本（run-all）里也能直接跑
  if [[ -z "${DBUS_SESSION_BUS_ADDRESS:-}" && -S "/run/user/$(id -u)/bus" ]]; then
    export XDG_RUNTIME_DIR="/run/user/$(id -u)"
    export DBUS_SESSION_BUS_ADDRESS="unix:path=$XDG_RUNTIME_DIR/bus"
  fi
  if [[ "${1:-}" == "--export" ]]; then
    export_layout
  else
    apply_layout
  fi
  info "日志：$LOG_FILE"
}

main "$@"
