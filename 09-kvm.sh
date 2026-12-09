#!/usr/bin/env bash
# =============================================================
# 09-kvm.sh — KVM/QEMU + libvirt + virt-manager（跑 Windows 虚拟机的方案 1）
#   装：qemu-system-x86、libvirt（含 default NAT 网络）、virt-manager、
#       ovmf（UEFI 固件，Win11 要 Secure Boot）与 swtpm（TPM 2.0）
#   配：把 TARGET_USER 加入 libvirt 组，启用 libvirt 单元，default 网络自启
#   查：报告 /dev/kvm 是否可用；在 Hyper-V 里没开嵌套虚拟化时给出宿主机命令
#   用法：./09-kvm.sh      （普通用户运行，需要 sudo 密码；有图形会话才用得着 virt-manager）
# =============================================================

set -Eeuo pipefail
# shellcheck disable=SC1091
source "$(cd "$(dirname "$0")" && pwd)/lib/common.sh"
# shellcheck disable=SC1091
source "$SCRIPT_DIR/lib/kvm.sh"

main() {
  if [[ "${1:-}" == "-h" || "${1:-}" == "--help" ]]; then
    sed -n '2,9p' "$0"
    exit 0
  fi

  require_debian
  require_user
  section "09 KVM / libvirt / virt-manager"

  install_kvm
  kvm_report

  ok "09 完成：virt-manager 里「新建虚拟机」选 Windows ISO 即可"
}

main "$@"
