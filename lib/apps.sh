#!/usr/bin/env bash
# =============================================================
# lib/apps.sh — 应用安装库（03-apps.sh / 03-apps-plus.sh 共用）
#   base 组：桌面与 WSL 都装（默认 vscode / opencode / 本地 debs）
#   plus 组：只在有图形桌面的真机上装（WSL 里没意义或与宿主机重复，DBX 等 GUI 程序放这里）
#   分组清单在 config.env 的 APPS_BASE / APPS_PLUS 里，改清单不用改代码
# =============================================================

# ---------- 应用清单 ----------
# 允许的名字：firefox vscode wechat obsidian flclash dbx hoppscotch
#            helium steam handy obs timeshift extras local_debs
#            zed opencode video libreoffice（video=GNOME 自带「视频」Totem）
apps_in_group() {
  case "$1" in
    base) printf '%s\n' "${APPS_BASE:-vscode opencode local_debs}" ;;
    plus) printf '%s\n' "${APPS_PLUS:-firefox wechat dbx obsidian flclash hoppscotch helium steam handy obs timeshift extras zed video libreoffice}" ;;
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

install_code_vault() {
  local src="$SCRIPT_DIR/wrappers/code-vault.sh" dst="$HOME/.local/bin/code-vault"
  if [[ ! -f "$src" ]]; then
    warn "缺 $src，跳过 code-vault 封装"
    return 0
  fi
  mkdir -p "$HOME/.local/bin"
  install -m 755 "$src" "$dst"
  info "已装 $dst：VS Code 数据/扩展全在密库（先 hide 挂载再跑）"
}

install_vscode() {
  # 不管 VS Code 是否已装，都把「密库启动器」补上
  install_code_vault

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
  # KDE 自带 StatusNotifier 托盘，不再需要 GNOME 的 AppIndicator 扩展；
  # 这两个是让 GTK 应用（微信、Obsidian）在 Plasma 下也用 Breeze 外观
  apt_install_optional breeze-gtk-theme kde-config-gtk-style breeze-icon-theme
  ok "附加工具完成（Breeze GTK 主题供微信/FlClash 等 GTK 应用用）"
}

# ---------- 办公 / 视频 / zed / opencode ----------
install_libreoffice() {
  # 完整套件（Writer/Calc/Impress/Draw）+ 中文语言包；headless 转换、宏都能用
  ensure_apt_index libreoffice || { warn "APT 索引不可用，LibreOffice 跳过"; return 1; }
  apt_install libreoffice libreoffice-l10n-zh-cn || return 1
  ok "LibreOffice 已安装（含中文语言包）"
  info "中文文档建议：另装 fonts-noto-cjk（02-desktop 已装），打开公文类 .docx 若字体错乱，把 Windows 的宋体/仿宋/黑体拷进 ~/.local/share/fonts 再 fc-cache -f"
}

install_video() {
  # GNOME 自带的「视频」= Totem；缺解码器时 MKV/HEVC 放不出来，顺便补常用 GStreamer 插件
  if ! have totem; then
    ensure_apt_index totem || { warn "APT 索引不可用，视频跳过"; return 1; }
    apt_install totem || return 1
  fi
  apt_install_optional gstreamer1.0-libav gstreamer1.0-plugins-good \
    gstreamer1.0-plugins-bad gstreamer1.0-plugins-ugly

  install_video_vault
  ok "视频（Totem）可用，常用解码插件已补"
}

install_video_vault() {
  local src="$SCRIPT_DIR/wrappers/video-vault.sh" dst="$HOME/.local/bin/video-vault"
  local desk="$HOME/.local/share/applications/video-vault.desktop"
  if [[ ! -f "$src" ]]; then
    warn "缺 $src，跳过 video-vault 封装"
    return 0
  fi
  mkdir -p "$HOME/.local/bin" "$HOME/.local/share/applications"
  install -m 755 "$src" "$dst"
  # 应用列表里单列一个「视频（密库）」，点它才落密库；原来的「视频」保持原样
  cat > "$desk" <<EOF
[Desktop Entry]
Type=Application
Name=视频（密库）
Comment=数据落在 ~/vault/.video（需先用 hide 挂载）
Exec=$dst %U
Icon=totem
Terminal=false
MimeType=video/*;
Categories=AudioVideo;
EOF
  chmod 644 "$desk"
  info "已装 $dst 与「视频（密库）」菜单项"
}

install_zed() {
  # 真机（Intel/AMD 集显、NVIDIA 专有驱动）自带 Vulkan ICD，不需要也不该再塞软件驱动；
  # 只有「一个 ICD 都没有」的无 GPU 虚拟机（Hyper-V 默认就这样）才补 lavapipe，
  # 否则 Zed 用 Vulkan 起不来，表现是启动即退出、连窗口都不出。
  if ! ls /usr/share/vulkan/icd.d/*.json >/dev/null 2>&1; then
    info "没有任何 Vulkan 驱动（多半是虚拟机），补装 mesa-vulkan-drivers（lavapipe 软件渲染）"
    apt_install_optional mesa-vulkan-drivers
  fi

  if [[ -x "$HOME/.local/bin/zed" ]] || have zed; then
    ok "Zed 已安装"
    return 0
  fi

  local arch file url
  case "${ARCH:-$(dpkg --print-architecture)}" in
    amd64|x86_64) arch="x86_64" ;;
    arm64|aarch64) arch="aarch64" ;;
    *) warn "Zed 没有 $ARCH 的官方包，跳过"; return 1 ;;
  esac

  url="${ZED_TARBALL_URL:-https://zed.dev/api/releases/stable/latest/zed-linux-$arch.tar.gz}"
  file="$CACHE_DIR/zed-linux-$arch.tar.gz"
  download "$url" "$file" || { warn "Zed 下载失败（$url）"; return 1; }

  mkdir -p "$HOME/.local/bin" "$HOME/.local/share/applications"
  rm -rf "$HOME/.local/zed.app"
  if ! tar -xzf "$file" -C "$HOME/.local"; then
    warn "Zed 解包失败"
    return 1
  fi

  ln -sf "$HOME/.local/zed.app/bin/zed" "$HOME/.local/bin/zed"

  local src dst icon
  src="$(ls -1 "$HOME/.local/zed.app/share/applications/"*.desktop 2>/dev/null | head -1 || true)"
  icon="$(ls -1 "$HOME/.local/zed.app/share/icons/hicolor/512x512/apps/"*.png 2>/dev/null | head -1 || true)"
  if [[ -n "$src" ]]; then
    dst="$HOME/.local/share/applications/$(basename "$src")"
    cp "$src" "$dst"
    sed -i "s|Icon=zed|Icon=${icon:-zed}|g" "$dst"
    sed -i "s|Exec=zed|Exec=$HOME/.local/zed.app/libexec/zed-editor|g" "$dst"
  fi
  ensure_line "$HOME/.bashrc" 'export PATH="$HOME/.local/bin:$PATH"'

  if ! "$HOME/.local/bin/zed" --version >/dev/null 2>&1; then
    warn "Zed 装好了但自检失败（多半缺运行库，图形界面下再试；日志 $LOG_FILE）"
  fi
  ok "Zed 安装完成（~/.local/zed.app，命令 zed）"
}

# SSH 非登录 shell 里没有 nvm 的 PATH，显式找一下 npm
find_npm_cmd() {
  local p
  p="$(command -v npm 2>/dev/null || true)"
  if [[ -z "$p" ]]; then
    p="$(ls -d "$HOME"/.nvm/versions/node/*/bin/npm 2>/dev/null | tail -1 || true)"
  fi
  [[ -n "$p" && -x "$p" ]] || return 1
  printf '%s\n' "$p"
}

install_opencode_wrapper() {
  local src="$SCRIPT_DIR/wrappers/opencode-vault.sh" dst="$HOME/.local/bin/opencode-vault"
  if [[ ! -f "$src" ]]; then
    warn "缺 $src，跳过 opencode-vault 封装"
    return 0
  fi
  mkdir -p "$HOME/.local/bin"
  install -m 755 "$src" "$dst"
  info "已装 $dst：opencode 配置/会话/缓存全在密库（先 hide 挂载再跑）"
}

install_opencode() {
  install_opencode_wrapper

  if [[ "${OPENCODE_FORCE:-0}" != "1" ]]; then
    if [[ -x "$HOME/.opencode/bin/opencode" ]] || have opencode; then
      ok "opencode 已安装"
      return 0
    fi
  else
    info "OPENCODE_FORCE=1：忽略系统里已有的 opencode，重装官方 v2 包"
  fi

  local url file tmp arch
  case "${ARCH:-$(dpkg --print-architecture)}" in
    amd64|x86_64) arch="x64" ;;
    arm64|aarch64) arch="arm64" ;;
    *) warn "opencode 没有 ${ARCH:-未知} 的官方包，跳过"; return 1 ;;
  esac

  # 直接走 latest/download 的重定向地址，不需要 GitHub API（国内 API 常被限流/超时）
  # 仓库已从 sst/opencode 迁到 anomalyco/opencode，v2 发的是 tar.gz
  url="${OPENCODE_TARBALL_URL:-https://github.com/anomalyco/opencode/releases/latest/download/opencode-linux-$arch.tar.gz}"
  file="$CACHE_DIR/opencode-linux-$arch.tar.gz"
  tmp=""
  bin=""
  info "下载 opencode（linux-$arch）…"
  if download "$url" "$file"; then
    tmp="$(mktemp -d)"
    if tar -xzf "$file" -C "$tmp"; then
      bin="$(find "$tmp" -maxdepth 2 -type f -name 'opencode*' -print -quit || true)"
    fi
  else
    warn "GitHub 直链下载失败（$url），改用 npm 镜像上的平台包"
  fi

  # GitHub Release 完全不通时，用 npm 包 @opencode/cli-linux-<arch>（npmmirror 上一般很快）
  local npm_cmd pkg dir node_dir
  if [[ -z "$bin" ]]; then
    rm -rf "$tmp"
    npm_cmd="$(find_npm_cmd)"
    pkg="@opencode/cli-linux-$arch"
    if [[ -n "$npm_cmd" ]]; then
      dir="$TMP_DIR/opencode-npm-$arch"
      rm -rf "$dir"; mkdir -p "$dir"
      info "npm pack $pkg（源 $NPM_REGISTRY）"
      # npm 是个 node 脚本，必须把同目录的 node 塞进 PATH（SSH 非登录 shell 里没有 nvm）
      node_dir="$(dirname "$npm_cmd")"
      if ( cd "$dir" && PATH="$node_dir:$PATH" "$npm_cmd" pack "$pkg" --registry "$NPM_REGISTRY" --silent >/dev/null 2>&1 ); then
        file="$(ls -1 "$dir"/*.tgz 2>/dev/null | head -1)"
        if [[ -n "$file" ]]; then
          cp -f "$file" "$CACHE_DIR/opencode-cli-linux-$arch.tgz"
          tmp="$(mktemp -d)"
          if tar -xzf "$file" -C "$tmp"; then
            bin="$(find "$tmp" -path '*/bin/*' -type f -name 'opencode' -print -quit || true)"
          fi
        fi
      fi
    else
      warn "找不到 npm，无法走镜像兜底"
    fi
  fi

  if [[ -z "$bin" ]]; then
    rm -rf "$tmp"
    warn "opencode 没装上：GitHub 直链和 npm 镜像都失败；可把 OPENCODE_TARBALL_URL 指向镜像/本地包"
    return 1
  fi
  mkdir -p "$HOME/.opencode/bin"
  install -m 755 "$bin" "$HOME/.opencode/bin/opencode"
  rm -rf "$tmp"

  ensure_line "$HOME/.bashrc" 'export PATH="$HOME/.opencode/bin:$PATH"'
  ok "opencode 安装完成（~/.opencode/bin/opencode，密库启动用 opencode-vault）"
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
