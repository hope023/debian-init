#!/usr/bin/env bash
# =============================================================
# lib/kvm.sh — KVM/QEMU + libvirt + virt-manager（跑 Windows 虚拟机的方案 1）
# 由 09-kvm.sh source，不单独运行
# =============================================================

KVM_PACKAGES="${KVM_PACKAGES:-qemu-system-x86 libvirt-daemon-system libvirt-clients virt-manager ovmf swtpm swtpm-tools}"
# 1 = 装并配置；0 = 整步跳过（真机不需要、或只想用 VMware）
KVM_ENABLE="${KVM_ENABLE:-1}"

kvm_dev_ok() { [[ -r /dev/kvm && -w /dev/kvm ]]; }
kvm_virt_kind() { systemd-detect-virt 2>/dev/null || echo unknown; }

enable_libvirt_units() {
  # Debian 11+ 起 libvirt 拆成模块化守护进程（virtqemud），老机器还剩 libvirtd；
  # 两个都探一遍，存在哪个启哪个，都用 socket 激活，开机不常驻
  local u found=0
  for u in virtqemud.socket libvirtd.socket libvirtd.service; do
    if systemctl list-unit-files "$u" 2>/dev/null | grep -q "^$u"; then
      found=1
      if $SUDO systemctl enable --now "$u" >/dev/null 2>&1; then
        info "已启用 $u"
      else
        warn "启用 $u 失败（多半是已被别的方式拉起）"
      fi
    fi
  done
  (( found == 1 )) || warn "没找到 libvirt 的 systemd 单元，检查 libvirt-daemon-system 是否装上"
}

ensure_libvirt_net() {
  # default 网络 = NAT，Windows 客人靠它上网；设成 autostart 免得每次开机手动 net-start
  if ! $SUDO virsh net-info default >/dev/null 2>&1; then
    warn "libvirt 还没有 default 网络，跳过（等守护进程起来后手动 virsh net-start default）"
    return 0
  fi
  $SUDO virsh net-autostart default >/dev/null 2>&1 && info "default 网络已设为开机自启"
  if ! $SUDO virsh net-list --name 2>/dev/null | grep -qx default; then
    $SUDO virsh net-start default >/dev/null 2>&1 && info "已启动 default 网络"
  fi
}

install_kvm() {
  if [[ "$KVM_ENABLE" != "1" ]]; then
    info "KVM 跳过（KVM_ENABLE=0）"
    return 0
  fi

  if have virsh && have virt-manager && have qemu-system-x86_64; then
    ok "KVM / libvirt / virt-manager 已安装"
  else
    ensure_apt_index qemu-system-x86 || { warn "APT 索引不可用，KVM 跳过"; return 1; }
    info "安装：$KVM_PACKAGES"
    apt_install $KVM_PACKAGES || { warn "KVM 相关包安装失败"; return 1; }
  fi

  if ! id -nG "$TARGET_USER" 2>/dev/null | tr ' ' '\n' | grep -qx libvirt; then
    if $SUDO usermod -aG libvirt "$TARGET_USER"; then
      info "已把 $TARGET_USER 加入 libvirt 组（下次登录生效；本次脚本内用 sudo virsh）"
    else
      warn "加入 libvirt 组失败：普通用户跑 virt-manager 会要 root 密码"
    fi
  fi

  enable_libvirt_units
  ensure_libvirt_net
}

kvm_report() {
  local virt
  virt="$(kvm_virt_kind)"
  info "当前运行环境：$virt"

  if kvm_dev_ok; then
    ok "/dev/kvm 可读写：这台机器能跑硬件加速的 Windows 虚拟机"
  else
    warn "/dev/kvm 不存在或不可读写——QEMU 只能退回 TCG 纯软件模拟，Windows 会非常卡"
    case "$virt" in
      microsoft|hyperv)
        warn "宿主是 Hyper-V：在宿主机用管理员 PowerShell 给这台虚机开嵌套虚拟化（虚机要先关机）"
        warn "  Set-VMProcessor -VMName <虚机名> -ExposeVirtualizationExtensions \$true"
        warn "开完再开机，/dev/kvm 才会出现"
        ;;
      none)
        warn "这是物理机却没 /dev/kvm：去 BIOS 打开 VT-x / AMD-V（SVM）"
        ;;
      *)
        warn "嵌套虚拟化没开放：按宿主机文档开启（KVM 宿主要 kvm_intel 的 nested=1，VMware 要勾选虚拟化引擎）"
        ;;
    esac
  fi

  if have virt-manager; then
    ok "图形前端 virt-manager（命令 virt-manager，或应用列表「虚拟系统管理器」）"
  fi
  info "Windows 客人要点：装 virtio-win.iso 里的网卡/磁盘驱动；Win11 还要 OVMF + swtpm（TPM 2.0）"
  if command -v systemctl >/dev/null 2>&1 && systemctl -q is-active libvirtd 2>/dev/null; then
    info "libvirtd 正在运行"
  fi
}
