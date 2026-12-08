#!/usr/bin/env bash
# =============================================================
# lib/apps.sh — 应用安装库（03-apps.sh / 03-apps-plus.sh 共用）
#   base 组：桌面与 WSL 都装（默认 vscode / dbx / 本地 debs）
#   plus 组：只在有图形桌面的真机上装（WSL 里没意义或与宿主机重复）
#   分组清单在 config.env 的 APPS_BASE / APPS_PLUS 里，改清单不用改代码
# =============================================================

# ---------- 应用清单 ----------
# 允许的名字：firefox vscode wechat obsidian flclash dbx hoppscotch
#            helium steam handy obs timeshift extras local_debs
apps_in_group() {
  case "$1" in
    base) printf '%s\n' "${APPS_BASE:-vscode dbx local_debs}" ;;
    plus) printf '%s\n' "${APPS_PLUS:-firefox wechat obsidian flclash hoppscotch helium steam handy obs timeshift extras}" ;;
    *)    return 1 ;;
  esac
}

# 官方只发 amd64 包的应用，其它架构直接跳过，免得跑一串 404
app_is_amd64_only() {
  case "$1" in
    vscode|wechat|obsidian|flclash|dbx|hoppscotch|helium|steam|handy) return 0 ;;
    *) return 1 ;;
  esac
}

# ---------- base ----------
install_firefox() {
  ensure_apt_index firefox-esr || { warn "APT 索引不可用，Firefox 跳过"; return 1; }
  apt_install firefox-esr firefox-esr-l10n-zh-cn || return 1
  ok "Firefox ESR 安装完成"
}

install_vscode() {
  if have code; then
    ok "VS Code 已安装"
    return 0
  fi

  local deb
  deb="$(find "$SCRIPT_DIR/debs" -maxdepth 1 -name 'code_*_amd64.deb' -print -quit 2>/dev/null || true)"
  if [[ -n "$deb" ]]; then
    install_deb_file "$deb" || return 1
    return 0
  fi

  local url="${VSCODE_DEB_URL:-https://update.code.visualstudio.com/latest/linux-deb-x64/stable}"
  local file="$CACHE_DIR/code_latest_amd64.deb"
  local -a progress=(--no-progress-meter)
  if [[ "$IS_TTY" -eq 1 ]]; then
    progress=(--progress-bar)
  fi
  info "尝试从官方直链下载 VS Code…"
  if curl -fL --retry 2 --connect-timeout 10 --max-time 600 \
      "${progress[@]}" -o "$file.part" "$url"; then
    mv "$file.part" "$file"
    install_deb_file "$file" || return 1
    return 0
  fi
  rm -f "$file.part"
  warn "官方直链不可达，尝试微软 APT 源"
  if add_ms_repo; then
    return 0
  fi
  warn "VS Code 安装失败：请手动下载 deb 放到 $SCRIPT_DIR/debs/ 后重跑"
  return 1
}

add_ms_repo() {
  curl -fsSL --connect-timeout 10 https://packages.microsoft.com/keys/microsoft.asc \
    | gpg --dearmor | $SUDO tee /usr/share/keyrings/microsoft.gpg >/dev/null || return 1
  printf 'deb [arch=amd64 signed-by=/usr/share/keyrings/microsoft.gpg] https://packages.microsoft.com/repos/code stable main\n' \
    | $SUDO tee /etc/apt/sources.list.d/vscode.list >/dev/null
  apt_update || return 1
  apt_install code
}

install_dbx() {
  if have dbx; then
    ok "DBX 已安装"
    return 0
  fi
  local url
  # 优先正式版；没有正式版时才退回 beta
  url="$(github_asset t8y2/dbx 'DBX_[0-9.]+_amd64[.]deb$' || true)"
  if [[ -z "$url" ]]; then
    url="$(github_asset t8y2/dbx 'DBX_.*amd64[.]deb$' || true)"
  fi
  if [[ -z "$url" ]]; then
    warn "没有找到 DBX 的 amd64 deb"
    return 1
  fi
  local file
  file="$CACHE_DIR/$(basename "$url")"
  download "$url" "$file" || return 1
  install_deb_file "$file"
}

# debs/ 里手动放入的其他安装包，一并装上（VS Code 已在上一步处理）
install_local_debs() {
  local f rc=0
  shopt -s nullglob
  for f in "$SCRIPT_DIR"/debs/*.deb; do
    case "$(basename "$f")" in
      code_*_amd64.deb) continue ;;
    esac
    if deb_file_installed "$f"; then
      info "已装同版本，跳过 $(basename "$f")"
      continue
    fi
    install_deb_file "$f" || { warn "安装 $(basename "$f") 失败"; rc=1; }
  done
  shopt -u nullglob
  return "$rc"
}

# ---------- plus ----------
install_wechat() {
  if have wechat; then
    ok "微信已安装"
    return 0
  fi
  local url="${WECHAT_DEB_URL:-https://dldir1.qq.com/weixin/Universal/Linux/WeChatLinux_x86_64.deb}"
  local file="$CACHE_DIR/WeChatLinux_x86_64.deb"
  download "$url" "$file" || { warn "微信下载失败"; return 1; }
  install_deb_file "$file"
}

install_obsidian() {
  if have obsidian; then
    ok "Obsidian 已安装"
    return 0
  fi
  install_github_deb obsidianmd/obsidian-releases 'obsidian_[0-9.]+_amd64[.]deb$' Obsidian
}

install_flclash() {
  if deb_installed flclash; then
    ok "FlClash 已安装"
    return 0
  fi
  # GitHub 不通时，可用 config.env 的 FLCLASH_DEB_URL 指向本地/镜像的 deb
  if [[ -n "${FLCLASH_DEB_URL:-}" ]]; then
    local file
    file="$CACHE_DIR/$(basename "${FLCLASH_DEB_URL%%\?*}")"
    download "$FLCLASH_DEB_URL" "$file" || return 1
    install_deb_file "$file"
    return 0
  fi
  # 仓库已从 chen08209/FlClash 迁移到 concord-net/FlClash
  install_github_deb concord-net/FlClash 'linux-amd64[.]deb$' FlClash
}

install_hoppscotch() {
  if deb_installed hoppscotch; then
    ok "Hoppscotch 已安装"
    return 0
  fi
  install_github_deb hoppscotch/releases 'Hoppscotch_linux_x64[.]deb$' Hoppscotch
}

install_helium() {
  if have helium; then
    ok "Helium 已安装"
    return 0
  fi
  install_github_deb imputnet/helium-linux 'helium-bin_.*_amd64[.]deb$' Helium
}

install_steam() {
  if deb_installed steam-installer || have steam; then
    ok "Steam 已安装"
  else
    # Steam 客户端是 32 位程序，需要先打开 i386 架构（trixie 里 steam-installer 在 contrib）
    if ! dpkg --print-foreign-architectures 2>/dev/null | grep -qx i386; then
      info "启用 i386 架构"
      $SUDO dpkg --add-architecture i386
      # 新加了架构，amd64 的旧索引不再算「可用」，必须重新跑一次 update
      APT_INDEX_READY=0
      apt_update || warn "加 i386 后索引更新失败，Steam 可能装不上"
    fi
    apt_install steam-installer steam-devices || return 1
    ok "Steam 安装完成（首次启动会自行更新客户端，库目录默认 ~/.local/share/Steam）"
  fi
  setup_steam_autostart
}

# Steam 首次运行会往 ~/.config/autostart 里写 steam.desktop 并默认开启自启，
# 不用等装完再手动去「设置 - 界面」里取消：这里直接放一份 Hidden=true 的条目。
# STEAM_AUTOSTART=1 则删掉这份屏蔽项，把选择权交回 Steam 自己。
setup_steam_autostart() {
  local f="$HOME/.config/autostart/steam.desktop"
  if [[ "${STEAM_AUTOSTART:-0}" == "1" ]]; then
    if [[ -f "$f" ]] && grep -q 'Hidden=true' "$f" 2>/dev/null; then
      rm -f "$f"
      info "已移除 Steam 自启屏蔽项（STEAM_AUTOSTART=1）"
    fi
    return 0
  fi
  mkdir -p "$(dirname "$f")"
  if [[ -f "$f" ]] && grep -q 'Hidden=true' "$f" 2>/dev/null; then
    info "Steam 自启已是关闭状态，跳过"
    return 0
  fi
  cat >"$f" <<'EOF'
[Desktop Entry]
Type=Application
Name=Steam
Exec=steam -silent
Icon=steam
Terminal=false
NoDisplay=true
Hidden=true
X-GNOME-Autostart-enabled=false
EOF
  ok "已关闭 Steam 开机自启（$f，Hidden=true）"
}

install_handy() {
  if deb_installed handy || have handy; then
    ok "Handy 已安装"
    return 0
  fi
  install_github_deb cjpais/Handy 'Handy_[0-9.]+_amd64[.]deb$' Handy
}

install_obs() {
  apt_install obs-studio obs-plugins || return 1
  ok "OBS Studio 安装完成"
}

install_timeshift() {
  apt_install timeshift pkexec || return 1
  ok "Timeshift 安装完成（首次运行会引导创建快照）"
}

install_extras() {
  apt_install_optional gnome-shell-extension-appindicator
  ok "附加工具完成（AppIndicator 扩展供微信/FlClash 托盘图标）"
}

# ---------- 分组执行 ----------
FAILED=()

# 单步失败只记录，不中断整个流程；最后统一汇总
run_step() {
  local name="$1"
  shift
  section "$name"
  if "$@"; then
    return 0
  fi
  FAILED+=("$name")
  return 1
}

run_apps_group() {
  local group="$1" name fn
  local -a names=()
  read -r -a names <<<"$(apps_in_group "$group")" || true
  if (( ${#names[@]} == 0 )); then
    info "$group 组没有配置任何应用，跳过"
    return 0
  fi
  info "$group 组应用：${names[*]}"
  for name in "${names[@]}"; do
    fn="install_$name"
    if ! declare -F "$fn" >/dev/null; then
      warn "未知应用 $name（没有 $fn 函数），跳过"
      continue
    fi
    if app_is_amd64_only "$name" && [[ "$ARCH" != "amd64" ]]; then
      info "跳过 $name：官方只提供 amd64 安装包"
      continue
    fi
    if ! run_step "$name" "$fn"; then
      : # 失败已记进 FAILED，继续下一个
    fi
  done
}

apps_group_main() {
  local group="$1" title="$2"
  require_debian
  require_user
  require_cmd curl
  section "$title"
  run_apps_group "$group"

  if (( ${#FAILED[@]} > 0 )); then
    warn "以下项目没装上：${FAILED[*]}（详见日志 $LOG_FILE）"
    exit 1
  fi
  ok "$title 结束"
  info "日志：$LOG_FILE"
}
