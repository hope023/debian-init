#!/usr/bin/env bash
# =============================================================
# 05-imports.sh — 用「家目录快照」做软件初始化
#
#   仓库里 imports/home/ 就是一份 ~ 的镜像，目录结构和家目录一一对应：
#     imports/home/.local/share/com.dbx.app/dbx.db
#     imports/home/.config/zed/settings.json
#   导入 = 把镜像里的路径按原样拷回 ~；导出 = 反过来把 ~ 里的路径收回仓库。
#   数据只来自 Debian 这台机器自己，不碰 Windows 侧的格式差异。
#
#   用法：
#     ./05-imports.sh                      按 IMPORT_PATHS（或自动识别）导入
#     ./05-imports.sh --export <路径...>    把 ~/<路径> 收回 imports/home/<路径>
#     ./05-imports.sh --list               看看镜像里有什么、目标有没有
#     ./05-imports.sh .config/zed          只导入指定路径
# =============================================================

set -Eeuo pipefail
# shellcheck disable=SC1091
source "$(cd "$(dirname "$0")" && pwd)/lib/common.sh"

# 源：家目录快照的根，可写多个（按顺序找第一个命中）
IMPORT_SOURCES="${IMPORT_SOURCES:-$SCRIPT_DIR/imports/home}"
# 要导入/导出的路径（相对家目录，空格分隔）；留空则从 imports/home 自动识别 .config/<app>、.local/share/<app>
IMPORT_PATHS="${IMPORT_PATHS:-}"
# 复制时跳过的东西（通配符）；默认挡缓存、日志、锁
IMPORT_SKIP="${IMPORT_SKIP:-*cache* *Cache* logs *.log *.tmp *.lock *.pid}"

FAILED=()
MODE="import"
PATHS=()

# ---------- 通用 ----------
rel_valid() {
  [[ -n "$1" && "$1" != /* && "/$1/" != *"/../"* ]]
}

find_source() {
  local rel="$1" d
  local -a dirs=()
  read -r -a dirs <<<"$IMPORT_SOURCES" || true
  for d in "${dirs[@]}"; do
    [[ -d "$d/$rel" ]] && { printf '%s\n' "$d/$rel"; return 0; }
  done
  return 1
}

prune_skipped() {
  local target="$1" p
  local -a pats=()
  read -r -a pats <<<"$IMPORT_SKIP" || true
  (( ${#pats[@]} > 0 )) || return 0
  for p in "${pats[@]}"; do
    if [[ "$p" == */* ]]; then
      find "$target" -path "$target/$p" -prune -exec rm -rf {} + 2>/dev/null || true
    else
      find "$target" -name "$p" -prune -exec rm -rf {} + 2>/dev/null || true
    fi
  done
}

tidy_target() {
  local target="$1"
  find "$target" \( -name 'desktop.ini' -o -name 'Thumbs.db' \) -type f -delete 2>/dev/null || true
  find "$target" -name '*:Zone.Identifier' -type f -delete 2>/dev/null || true
  chmod -R u+rwX,go-rwx "$target" 2>/dev/null || true
}

report_leftovers() {
  local target="$1" n
  n=$(find "$target" -maxdepth 4 \( -name '*.exe' -o -name '*.dll' \) 2>/dev/null | wc -l)
  (( n > 0 )) && warn "里面有 $n 个 Windows 可执行文件，Linux 上用不到（建议从快照里删掉）"
  return 0
}

backup_target() {
  local target="$1" name="$2" dir ts
  dir="$HOME/.local/state/debian-init/imports-backup"
  ts="$(date +%Y%m%d-%H%M%S)"
  command -v tar >/dev/null 2>&1 || return 0
  mkdir -p "$dir"
  if tar -czf "$dir/$name-$ts.tar.gz" -C "$(dirname "$target")" "$(basename "$target")" 2>/dev/null; then
    info "$name 原有配置已备份：$dir/$name-$ts.tar.gz"
    # 同一应用只留最近 10 份，免得反复跑 05 把磁盘堆满
    ls -1t "$dir/$name"-*.tar.gz 2>/dev/null | tail -n +11 | xargs -r rm -f
  else
    warn "$name 备份失败，继续导入（$target）"
  fi
}

name_of() { printf '%s\n' "$(basename "$1")"; }

# ---------- 路径来源 ----------
# 没配 IMPORT_PATHS 时，从 imports/home 的结构自动认出常见的两类应用目录
discover_paths() {
  local root="$SCRIPT_DIR/imports/home" base d
  for base in ".config" ".local/share" ".local/state"; do
    [[ -d "$root/$base" ]] || continue
    for d in "$root/$base"/*; do
      [[ -d "$d" ]] || continue
      printf '%s\n' "${d#"$root"/}"
    done
  done
}

# ---------- 导入 ----------
import_rel() {
  local rel="$1" src target files
  if ! rel_valid "$rel"; then
    warn "路径不合法：$rel（只能是相对家目录、不能带 ..）"
    return 1
  fi
  if ! src="$(find_source "$rel")"; then
    info "$rel：快照里没有这个路径，跳过"
    return 0
  fi

  target="$HOME/$rel"
  # 已经和快照一模一样：不重复覆盖、也不重复备份（重复执行 05 就是无害的）
  if [[ -d "$target" ]] && diff -rq "$src" "$target" >/dev/null 2>&1; then
    ok "$rel 已与快照一致，跳过"
    return 0
  fi

  if [[ -d "$target" ]] && [[ -n "$(find "$target" -type f -print -quit 2>/dev/null)" ]]; then
    backup_target "$target" "$(name_of "$rel")"
  fi
  mkdir -p "$target"
  if ! cp -a "$src"/. "$target"/; then
    warn "复制失败：$src → $target"
    return 1
  fi

  tidy_target "$target"
  prune_skipped "$target"
  report_leftovers "$target"
  files="$(find "$target" -type f 2>/dev/null | wc -l)"
  ok "$rel 已导入（$files 个文件）"
}

# ---------- 导出 ----------
export_rel() {
  local rel="$1" src dst files
  if ! rel_valid "$rel"; then
    warn "路径不合法：$rel"
    return 1
  fi
  src="$HOME/$rel"
  if [[ ! -d "$src" ]]; then
    warn "$rel：$src 不存在（应用还没运行过？密库里的路径还要先 hide 挂载）"
    return 0
  fi

  dst="$SCRIPT_DIR/imports/home/$rel"
  mkdir -p "$dst"
  # 用 rsync --delete 让快照跟着源目录"同步"：源里删掉的文件，快照里也消失，避免旧缓存一直躺在快照里
  if command -v rsync >/dev/null 2>&1; then
    if ! rsync -a --delete --exclude='.export-meta' "$src"/ "$dst"/; then
      warn "导出失败：$src → $dst"
      return 1
    fi
  elif ! cp -a "$src"/. "$dst"/; then
    warn "导出失败：$src → $dst"
    return 1
  fi

  tidy_target "$dst"
  # 只删运行态：缓存、日志、锁、socket；-wal/-shm 保留（SQLite 里可能有没落盘的数据）
  find "$dst" -type d \( -name '*Cache*' -o -name '*cache*' -o -name 'logs' -o -name 'log' \) \
    -prune -exec rm -rf {} + 2>/dev/null || true
  find "$dst" -type f \( -name '*.log' -o -name '*.lock' -o -name '*.pid' \
    -o -name 'Singleton*' -o -name '*.sock' -o -name '*.tmp' -o -name '.export-meta' \) -delete 2>/dev/null || true
  prune_skipped "$dst"

  if find "$dst" -type f \( -name '*-wal' -o -name '*-shm' \) -print -quit 2>/dev/null | grep -q .; then
    warn "$rel 里有 -wal/-shm：应用多半没完全退出，最好关掉再导一次（这次先原样保留）"
  fi
  if find "$dst" -maxdepth 4 \( -iname '*token*' -o -iname '*secret*' -o -iname '*.pem' \) -print -quit 2>/dev/null | grep -q .; then
    warn "$rel 里可能有 token/secret：会进 git，确认后再提交"
  fi

  files="$(find "$dst" -type f 2>/dev/null | wc -l)"
  mkdir -p "$SCRIPT_DIR/imports"
  printf '%s\t%s\t%s\t%s\t%s\n' "$rel" "$(hostname)" "$(date -Iseconds)" "$files" "$(du -sh "$dst" | cut -f1)" \
    >>"$SCRIPT_DIR/imports/manifest.txt"
  ok "$rel 已导出到 imports/home/$rel（$files 个文件，$(du -sh "$dst" | cut -f1)）"
}

# ---------- 列表 ----------
list_paths() {
  local rel src
  printf '%-42s %s\n' "路径" "状态"
  for rel in "${PATHS[@]}"; do
    if src="$(find_source "$rel")"; then
      printf '%-42s 快照有（%s）\n' "$rel" "$(du -sh "$src" | cut -f1)"
    elif [[ -d "$HOME/$rel" ]]; then
      printf '%-42s 快照无，本机有\n' "$rel"
    else
      printf '%-42s 两边都没有\n' "$rel"
    fi
  done
}

main() {
  local arg
  for arg in "$@"; do
    case "$arg" in
      -h|--help) sed -n '2,14p' "$0"; exit 0 ;;
      --export) MODE="export" ;;
      --list)   MODE="list" ;;
      -*)       warn "未知参数 $arg"; exit 2 ;;
      *)        PATHS+=("$arg") ;;
    esac
  done
  if (( ${#PATHS[@]} == 0 )) && [[ -n "${IMPORT_PATHS//[[:space:]]/}" ]]; then
    read -r -a PATHS <<<"${IMPORT_PATHS}" || true
  fi
  if (( ${#PATHS[@]} == 0 )) && [[ "$MODE" != "export" ]]; then
    local -a discovered=()
    if [[ -d "$SCRIPT_DIR/imports/home" ]]; then
      read -r -a discovered <<<"$(discover_paths | tr '\n' ' ')" || true
    fi
    PATHS=("${discovered[@]}")
  fi

  require_debian
  case "$MODE" in
    import) section "05 导入软件配置（imports/home → ~）" ;;
    export) section "05 导出软件配置（~ → imports/home）" ;;
    list)   section "05 配置快照清单" ;;
  esac

  if (( ${#PATHS[@]} == 0 )); then
    warn "没有任何路径：在 config.env 配 IMPORT_PATHS，或先 ./05-imports.sh --export <路径>"
    return 1
  fi
  info "路径：${PATHS[*]}"
  [[ "$MODE" == "import" ]] && info "快照根：$IMPORT_SOURCES"

  case "$MODE" in
    list) list_paths ;;
    import)
      local rel
      for rel in "${PATHS[@]}"; do import_rel "$rel" || FAILED+=("$rel"); done ;;
    export)
      local rel
      for rel in "${PATHS[@]}"; do export_rel "$rel" || FAILED+=("$rel"); done ;;
  esac

  if (( ${#FAILED[@]} > 0 )); then
    warn "以下路径没处理成功：${FAILED[*]}"
    exit 1
  fi
  case "$MODE" in
    import) ok "05 导入结束" ;;
    export) ok "05 导出结束：提交 imports/home 后就是新机的初始化基线" ;;
    list)   : ;;
  esac
  info "日志：$LOG_FILE"
}

main "$@"
