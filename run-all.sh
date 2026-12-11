#!/usr/bin/env bash
# =============================================================
# run-all.sh — 依次执行 01/02/03/03-plus/04/05/06/07/08/09
# 用法：./run-all.sh [--yes] [--no-desktop] [--dry-run]
#   --yes         不逐段询问（06 只装 hide，不初始化密库）
#   --no-desktop  跳过 02-desktop、03-apps-plus、07-steam、08-kde-settings、09-kvm（WSL / 无图形界面）
#   --dry-run     只打印将要执行的脚本清单，不执行
# 说明：WSL 里自动按 --no-desktop 处理；run-wsl-all.sh 是本脚本的简写入口
# =============================================================

set -Eeuo pipefail
cd "$(dirname "$0")"

# 同一台机器上只允许一个 run-all 在跑：两个实例会抢 dpkg 前端锁，
# 表现是「apt 安装失败」但日志里全是莫名其妙的 lock 报错
LOCK_FILE="${TMPDIR:-/tmp}/debian-init-run-all.lock"
exec 9>"$LOCK_FILE"
if ! flock -n 9; then
  echo "已有 run-all.sh 正在运行（锁：$LOCK_FILE），本次退出" >&2
  exit 3
fi

AUTO=0
NO_DESKTOP=0
DRY=0
for arg in "$@"; do
  case "$arg" in
    -h|--help)
      sed -n '2,9p' "$0"
      exit 0
      ;;
    --yes|-y) AUTO=1 ;;
    --no-desktop|--wsl) NO_DESKTOP=1 ;;
    --dry-run|-n) DRY=1 ;;
    *) echo "未知参数：$arg（可用 -h / --yes / --no-desktop / --dry-run）" >&2; exit 2 ;;
  esac
done

# stdin 不是终端（管道、重定向、CI）时没法逐段询问，必须直接全跑
if [[ ! -t 0 ]]; then
  AUTO=1
fi

# WSL 里没有显示管理器，桌面两步直接跳过
if grep -qi microsoft /proc/version 2>/dev/null; then
  NO_DESKTOP=1
fi

SCRIPTS=(01-base.sh)
if [[ "$NO_DESKTOP" -eq 0 ]]; then
  SCRIPTS+=(02-desktop.sh 03-apps.sh 03-apps-plus.sh)
else
  SCRIPTS+=(03-apps.sh)
fi
SCRIPTS+=(04-docker.sh 05-imports.sh 06-vault.sh)
# 07 只把 Steam 引导器之后的客户端本体补齐（无人值守，不需要图形会话），
# 08 套用 desktop/kde-settings.env 里记的 KDE 偏好（字体/图标/窗口按钮）；有桌面的机器才跑
if [[ "$NO_DESKTOP" -eq 0 ]]; then
  SCRIPTS+=(07-steam.sh 08-kde-settings.sh 09-kvm.sh)
fi

FAILED_SCRIPTS=()

if (( DRY == 1 )); then
  echo "将要执行：${SCRIPTS[*]}"
  echo "（AUTO=$AUTO NO_DESKTOP=$NO_DESKTOP；未执行任何步骤）"
  exit 0
fi

for script in "${SCRIPTS[@]}"; do
  if [[ ! -f "$script" ]]; then
    echo "缺少 $script" >&2
    exit 1
  fi
  if [[ "$AUTO" -ne 1 ]]; then
    answer=""
    # read 在 EOF（Ctrl-D / 输入结束）时返回非 0，set -e 下会直接退脚本；这里按默认 Y 处理
    read -r -p "运行 $script ？[Y/n] " answer || true
    if [[ "$answer" =~ ^[Nn] ]]; then
      continue
    fi
  fi
  echo "========== $script =========="
  rc=0
  if [[ "$script" == "06-vault.sh" && "$AUTO" -eq 1 ]]; then
    # 没配 VAULT_PASSWORD 时，全自动模式没人守着抄 Masterkey，不能顺手建库；
    # 配了密码则由 06 自己判断（VAULT_PASSWORD 优先，不受 VAULT_INIT 影响）
    echo "（全自动模式：06 只有配了 VAULT_PASSWORD 才会建库，否则只装 hide）"
    VAULT_INIT=0 bash "$script" || rc=$?
  else
    bash "$script" || rc=$?
  fi
  if (( rc != 0 )); then
    echo "$script 有失败项，继续后面的脚本" >&2
    FAILED_SCRIPTS+=("$script")
  fi
done

if (( ${#FAILED_SCRIPTS[@]} > 0 )); then
  echo "以下脚本存在失败项：${FAILED_SCRIPTS[*]}（详见各自日志）" >&2
  exit 1
fi

echo "全部脚本执行完毕。"
