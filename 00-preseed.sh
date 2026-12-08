#!/usr/bin/env bash
# =============================================================
# 00-preseed.sh — 从 config.env 读取密码，生成 Debian 自动安装应答文件
# 用法：./00-preseed.sh [输出文件]   默认输出 ./preseed.cfg
# 说明：本脚本不在 run-all.sh 的启动序列里。它给「制作安装介质」用：
#   在一台已有 Linux 上跑本脚本拿到 preseed.cfg，塞进 netinst ISO 后即可无人值守安装。
#   密码只在 config.env 里维护一处，安装和后期的 run-all.sh 自动 sudo 都读它。
# =============================================================

set -Eeuo pipefail
SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
cd "$SCRIPT_DIR"

# config.env 里的 ${VAR:-default} 写法依赖 SCRIPT_DIR，这里先给它赋值再 source
SCRIPT_DIR="$SCRIPT_DIR"
# shellcheck disable=SC1091
source ./config.env

for v in ROOT_PASSWORD USER_PASSWORD TARGET_USER; do
  if [[ -z "${!v:-}" ]]; then
    printf '[错误] config.env 里的 %s 为空\n' "$v" >&2
    exit 1
  fi
done

OUT="${1:-$SCRIPT_DIR/preseed.cfg}"

cat >"$OUT" <<EOF
# 由 00-preseed.sh 从 config.env 生成，请勿手工编辑。
# root: $ROOT_PASSWORD    user: $TARGET_USER / $USER_PASSWORD

### 本地化
d-i debian-installer/locale string en_US.UTF-8
d-i keyboard-configuration/xkb-keymap select us

### 网络（DHCP）
d-i netcfg/choose_interface select auto
d-i netcfg/get_hostname string debian
d-i netcfg/get_domain string localdomain
d-i netcfg/dhcp_timeout string 90
d-i netcfg/dhcpv6_timeout string 15

### 镜像
d-i mirror/country string manual
d-i mirror/http/hostname string deb.debian.org
d-i mirror/http/directory string /debian
d-i mirror/http/proxy string

### 账户（密码来自 config.env）
d-i passwd/root-login boolean true
d-i passwd/root-password password $ROOT_PASSWORD
d-i passwd/root-password-again password $ROOT_PASSWORD
d-i passwd/make-user boolean true
d-i passwd/user-fullname string $TARGET_USER
d-i passwd/username string $TARGET_USER
d-i passwd/user-password password $USER_PASSWORD
d-i passwd/user-password-again password $USER_PASSWORD
d-i user-setup/allow-password-weak boolean true
d-i user-setup/encrypt-home boolean false

### 时钟
d-i clock-setup/utc boolean true
d-i time/zone string Asia/Shanghai
d-i clock-setup/ntp boolean true

### 分区：整盘单个 ext4 根分区，无 swap/LVM
d-i partman-auto/disk string /dev/sda
d-i partman-auto/method string regular
d-i partman-auto/choose_recipe select atomic
d-i partman-lvm/device_remove_lvm boolean true
d-i partman-md/device_remove_md boolean true
d-i partman-partitioning/confirm_write_new_label boolean true
d-i partman/choose_partition select finish
d-i partman/confirm boolean true
d-i partman/confirm_nooverwrite boolean true

### 基础系统
d-i base-installer/install-recommends boolean false
d-i base-installer/kernel/image string linux-image-amd64

### 包：最简系统 + SSH + sudo（sudo 用于 run-all.sh 自动提权）
tasksel tasksel/first multiselect
d-i pkgsel/include string openssh-server sudo
d-i pkgsel/upgrade select none
d-i pkgsel/install-language-support boolean false
d-i pkgsel/update-policy select none

### 引导
d-i grub-installer/only_debian boolean true
d-i grub-installer/with_other_os boolean false
d-i grub-installer/bootdev string /dev/sda

### 把目标用户加进 sudo 组（Debian 安装器默认不加），否则脚本的 sudo -S 会失败
d-i preseed/late_command string in-target usermod -aG sudo $TARGET_USER

### 完成
d-i finish-install/reboot_in_progress note
d-i debian-installer/exit/reboot boolean true
EOF

chmod 600 "$OUT"
printf '[完成] 已生成 %s（权限 600）\n' "$OUT"
