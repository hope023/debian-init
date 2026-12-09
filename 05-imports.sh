#!/usr/bin/env bash
# =============================================================
# 05-imports.sh — 导入软件配置
#   把 Windows 侧（或另一台机器）的 App 配置目录拷回 Linux 家目录，
#   例如 D:\hope\AppData\Roaming\com.dbx.app → ~/.config/com.dbx.app
#
#   只做“复制 + 清理”，不解析配置内容：
#     目标目录不存在就直接建；已存在则按文件合并覆盖（不做整目录替换、不留备份）
#     从 NTFS 带过来的 desktop.ini / Thumbs.db / :Zone.Identifier 会被清掉，
#     并把权限收回成 u+rwX、group/other 无权限（drvfs 下一律 0777，不修等于把配置摊给别人读）
# 用法：./05-imports.sh          把仓库 imports/ 里的配置导入当前机器
#       ./05-imports.sh --export 反过来：把当前机器的配置收回 imports/（剔除缓存/日志后提交）
# 说明：源目录与要导入的目录见 config.env 的 IMPORT_SOURCES / IMPORT_ITEMS
# =============================================================

set -Eeuo pipefail
# shellcheck disable=SC1091
source "$(cd "$(dirname "$0")" && pwd)/lib/common.sh"

# 源：从哪里找配置；可多个，按顺序找第一个命中的
IMPORT_SOURCES="${IMPORT_SOURCES:-$SCRIPT_DIR/imports}"
# 要导入哪些目录，空格分隔；"名字" 或 "名字=相对家目录的路径"
IMPORT_ITEMS="${IMPORT_ITEMS:-}"
# 复制时跳过的东西（通配符）；用来挡 Windows 的二进制缓存、日志、JVM、WAL 文件
IMPORT_SKIP="${IMPORT_SKIP:-*cache* *Cache* logs *.log *.tmp *.lock *.pid}"

FAILED=()

# 在 IMPORT_SOURCES 里按文件夹名找源目录；找到就输出绝对路径
find_source() {
  local name="$1" d
  local -a dirs=()
  read -r -a dirs <<<"$IMPORT_SOURCES" || true
  for d in "${dirs[@]}"; do
    [[ -d "$d/$name" ]] && { printf '%s\n' "$d/$name"; return 0; }
  done
  return 1
}

# 按 IMPORT_SKIP 删掉不需要跟着走的东西
#   带 / 的模式按相对路径匹配（如 */plugins/.runtime/*），
#   不带的按文件名匹配（如 *.zip、jre-*），改完目录结构也能命中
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

# 清掉 Windows 特有的垃圾文件，并修权限
tidy_target() {
  local target="$1"
  find "$target" \( -name 'desktop.ini' -o -name 'Thumbs.db' \) -type f -delete 2>/dev/null || true
  find "$target" -name '*:Zone.Identifier' -type f -delete 2>/dev/null || true
  # drvfs 下拷来的文件常是 0777；只保留属主的读写执行，group/other 全部收回
  chmod -R u+rwX,go-rwx "$target" 2>/dev/null || true
}

# 提醒：源里混进了 Windows 二进制/缓存，这类东西拷到 Linux 基本没用
# （只提示，不擅自删；要排除就在 IMPORT_SKIP 里配）
report_leftovers() {
  local target="$1" n_exe n_zip n_jre n_wal n_cache
  n_exe=$(find "$target" -maxdepth 4 \( -name '*.exe' -o -name '*.dll' \) 2>/dev/null | wc -l)
  n_zip=$(find "$target" -maxdepth 4 -name '*.zip' 2>/dev/null | wc -l)
  n_jre=$(find "$target" -maxdepth 2 -name 'jre-*' 2>/dev/null | wc -l)
  n_wal=$(find "$target" -maxdepth 2 -name '*-wal' 2>/dev/null | wc -l)
  n_cache=$(find "$target" -maxdepth 2 -type d \( -name 'cache' -o -name 'temp' -o -name '.runtime' \) 2>/dev/null | wc -l)
  (( n_exe + n_zip + n_jre + n_wal + n_cache == 0 )) && return 0
  warn "里面有 Windows 专用的东西（exe/dll $n_exe 个、zip $n_zip 个、jre 目录 $n_jre 个、-wal 文件 $n_wal 个、缓存目录 $n_cache 个）"
  warn "这些在 Linux 上多半没用，建议在 config.env 的 IMPORT_SKIP 里排除后重跑"
}

import_one() {
  local item="$1" name rel target src files
  name="${item%%=*}"
  if [[ "$item" == *=* ]]; then
    rel="${item#*=}"
  else
    # 默认约定：App 的配置目录 = ~/.config/<反向域名>
    rel=".config/$name"
  fi

  # 目标只能落在自己家目录下，防止手误写成绝对路径或路径段里带 ..
  if [[ -z "$rel" || "$rel" == /* || "/$rel/" == *"/../"* ]]; then
    warn "IMPORT_ITEMS 里的 $item 目标路径不合法（$rel），跳过"
    return 1
  fi

  if ! src="$(find_source "$name")"; then
    info "没有找到 $name 的配置源（跳过；放到 $SCRIPT_DIR/imports/ 或改 IMPORT_SOURCES）"
    return 0
  fi

  target="$HOME/$rel"
  # 目标已有内容时先打一份备份：导入是「按文件覆盖合并」，出错还能退回去
  if [[ -d "$target" ]] && [[ -n "$(find "$target" -type f -print -quit 2>/dev/null)" ]]; then
    backup_target "$target" "$name"
  fi
  mkdir -p "$target"
  # 按文件合并复制：目标不存在时等于整目录拷入；已存在时只覆盖同名文件
  if ! cp -a "$src"/. "$target"/; then
    warn "$name 复制失败：$src → $target"
    return 1
  fi

  tidy_target "$target"
  prune_skipped "$target"
  report_leftovers "$target"
  files="$(find "$target" -type f 2>/dev/null | wc -l)"
  ok "$name 配置已导入：$(basename "$src") → $rel（$files 个文件）"
}

# --export：把当前机器上的配置目录收回仓库，供新机初始化时再导入
export_one() {
  local item="$1" name rel src dst
  name="${item%%=*}"
  if [[ "$item" == *=* ]]; then
    rel="${item#*=}"
  else
    rel=".config/$name"
  fi
  if [[ -z "$rel" || "$rel" == /* || "/$rel/" == *"/../"* ]]; then
    warn "IMPORT_ITEMS 里的 $item 目标路径不合法（$rel），跳过"
    return 1
  fi

  src="$HOME/$rel"
  if [[ ! -d "$src" ]]; then
    warn "$name：$src 不存在（应用还没运行过、或这个应用不把配置放这里），跳过"
    return 0
  fi

  dst="$SCRIPT_DIR/imports/$name"
  mkdir -p "$dst"
  if ! cp -a "$src"/. "$dst"/; then
    warn "$name 导出失败：$src → $dst"
    return 1
  fi

  tidy_target "$dst"
  # 导出时比导入多删一轮运行态：缓存/日志/锁/socket/Singleton 进仓库没有意义
  find "$dst" -type d \( -name '*Cache*' -o -name '*cache*' -o -name 'logs' -o -name 'log' \) \
    -prune -exec rm -rf {} + 2>/dev/null || true
  find "$dst" -type f \( -name '*.log' -o -name '*.lock' \
    -o -name '*.pid' -o -name 'Singleton*' -o -name '*.sock' \) -delete 2>/dev/null || true
  prune_skipped "$dst"

  # SQLite 的 -wal/-shm 不能删：里面可能有还没 checkpoint 的数据，删了库就少一截
  if find "$dst" -type f \( -name '*-wal' -o -name '*-shm' \) -print -quit 2>/dev/null | grep -q .; then
    warn "$name 里有 -wal/-shm：导出时应用多半没完全退出，建议关掉应用再导一次（这次先原样保留）"
  fi

  if find "$dst" -maxdepth 4 \( -iname '*token*' -o -iname '*secret*' -o -iname '*.pem' \) -print -quit 2>/dev/null | grep -q .; then
    warn "$name 里可能有 token/secret 文件：导出内容会进 git，确认过再提交"
  fi

  printf 'source=%s\nhost=%s\ntime=%s\n' "$rel" "$(hostname)" "$(date -Iseconds)" >"$dst/.export-meta"
  files="$(find "$dst" -type f ! -name '.export-meta' 2>/dev/null | wc -l)"
  ok "$name 已导出到 imports/$name（$files 个文件，$(du -sh "$dst" | cut -f1)）"
}

backup_target() {
  local target="$1" name="$2" dir ts
  dir="$HOME/.local/state/debian-init/imports-backup"
  ts="$(date +%Y%m%d-%H%M%S)"
  command -v tar >/dev/null 2>&1 || return 0
  mkdir -p "$dir"
  if tar -czf "$dir/$name-$ts.tar.gz" -C "$(dirname "$target")" "$(basename "$target")" 2>/dev/null; then
    info "$name 原有配置已备份：$dir/$name-$ts.tar.gz"
  else
    warn "$name 备份失败，继续导入（$target）"
  fi
}

main() {
  case "${1:-}" in
    -h|--help)
      sed -n '2,14p' "$0"
      exit 0
      ;;
    --export)
      do_export
      exit $?
      ;;
  esac

  require_debian
  section "05 导入软件配置"

  if [[ -z "${IMPORT_ITEMS//[[:space:]]/}" ]]; then
    info "IMPORT_ITEMS 为空，没有要导入的配置"
    info "在 config.env 里写，例如：IMPORT_ITEMS=\"com.dbx.app\" 或 \"com.dbx.app=.config/com.dbx.app\""
    return 0
  fi

  info "配置源：$IMPORT_SOURCES"
  info "待导入：$IMPORT_ITEMS"
  [[ -n "$IMPORT_SKIP" ]] && info "跳过规则：$IMPORT_SKIP"

  local item
  local -a items=()
  read -r -a items <<<"$IMPORT_ITEMS" || true
  for item in "${items[@]}"; do
    import_one "$item" || FAILED+=("$item")
  done

  if (( ${#FAILED[@]} > 0 )); then
    warn "以下配置没导入成功：${FAILED[*]}"
    exit 1
  fi
  ok "05 配置导入结束"
  info "日志：$LOG_FILE"
}

# 把当前机器的配置目录反向收进仓库 imports/<名字>/，新机跑 05 时就是初始化基线
do_export() {
  require_debian
  section "05 导出软件配置（当前机器 → 仓库 imports/）"

  if [[ -z "${IMPORT_ITEMS//[[:space:]]/}" ]]; then
    warn "IMPORT_ITEMS 为空，没有可导出的目录"
    return 1
  fi

  info "导出清单：$IMPORT_ITEMS"
  [[ -n "$IMPORT_SKIP" ]] && info "跳过规则：$IMPORT_SKIP"

  local item
  local -a items=()
  read -r -a items <<<"$IMPORT_ITEMS" || true
  for item in "${items[@]}"; do
    export_one "$item" || FAILED+=("$item")
  done

  if (( ${#FAILED[@]} > 0 )); then
    warn "以下目录导出失败：${FAILED[*]}"
    return 1
  fi
  ok "导出完成：$SCRIPT_DIR/imports（提交后就是新机的初始化配置）"
}

main "$@"
