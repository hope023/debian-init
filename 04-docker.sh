#!/usr/bin/env bash
# =============================================================
# 04-docker.sh — Docker 与 RuoYi-Cloud 中间件镜像
#   Debian 自带 docker.io + compose v2，配国内 registry 镜像
#   拉取 mysql:5.7 / redis / nacos-server:v3.0.2 / nginx
# 用法：./04-docker.sh
# =============================================================

set -Eeuo pipefail
# shellcheck disable=SC1091
source "$(cd "$(dirname "$0")" && pwd)/lib/common.sh"

DOCKER_MIRROR="${DOCKER_MIRROR:-https://docker.m.daocloud.io}"
RUOYI_DIR="${RUOYI_DIR:-$HOME/projects/RuoYi-Cloud}"
# 兼容还在 WSL 上用的情况（/mnt/d 下存在就用它）
if [[ ! -d "$RUOYI_DIR" && -d /mnt/d/projects/RuoYi-Cloud ]]; then
  RUOYI_DIR=/mnt/d/projects/RuoYi-Cloud
fi
# 与 RuoYi-Cloud/docker/docker-compose.yml 保持一致的镜像标签；
# compose 里 redis / nginx 用的是裸标签，这里单独钉版本会和 compose 实际要拉的对不上，
# 要钉版本请先改 compose，再同步这里
RUOYI_IMAGES=(mysql:5.7 redis nacos/nacos-server:v3.0.2 nginx)

# 直接读 /proc/1/comm，不依赖 procps（极简镜像里可能没有 ps）
has_systemd() { [[ "$(cat /proc/1/comm 2>/dev/null)" == "systemd" ]]; }

install_docker() {
  ensure_apt_index docker.io
  # trixie 把 CLI 单独放进了 docker-cli 包，docker.io 里只有 Recommends；
  # 脚本用 --no-install-recommends，不显式写上就不会有 docker 命令
  apt_install docker.io docker-cli docker-compose docker-buildx
  have docker || die "docker 命令缺失：docker-cli 没装上，看上面的 apt 输出"
  if has_systemd; then
    $SUDO systemctl enable --now docker || warn "docker 服务启动失败，检查 systemd"
  else
    $SUDO service docker start || warn "docker 服务启动失败：WSL 需在 /etc/wsl.conf 里启用 systemd"
  fi

  if ! id -nG "$USER" | grep -qw docker; then
    $SUDO usermod -aG docker "$USER"
    warn "已把 $USER 加入 docker 组，执行 newgrp docker 或重新登录后可不敲 sudo"
  fi
  ok "Docker：$(docker --version)"
  if ! docker compose version >/dev/null 2>&1; then
    warn "docker compose 插件不可用，检查 docker-compose 包是否装上"
  fi
}

restart_docker() {
  if has_systemd; then
    $SUDO systemctl restart docker
  else
    $SUDO service docker restart
  fi
}

configure_daemon() {
  local f=/etc/docker/daemon.json
  $SUDO mkdir -p /etc/docker
  # 直接写一份新的：全新机器没有已有的 daemon.json 需要合并
  $SUDO tee "$f.new" >/dev/null <<EOF
{
  "registry-mirrors": ["$DOCKER_MIRROR"],
  "log-driver": "json-file",
  "log-opts": { "max-size": "50m", "max-file": "3" }
}
EOF
  # 内容没变就不重启，避免重跑时打断正在跑的容器
  if $SUDO cmp -s "$f.new" "$f" 2>/dev/null; then
    $SUDO rm -f "$f.new"
    info "daemon.json 已是目标内容，跳过重启"
    return 0
  fi
  $SUDO mv "$f.new" "$f"
  restart_docker || warn "docker 重启失败"
  ok "Docker 镜像加速：$DOCKER_MIRROR"
}

pull_images() {
  local img failed=0
  for img in "${RUOYI_IMAGES[@]}"; do
    info "拉取 $img"
    if ! $SUDO docker pull "$img"; then
      warn "拉取失败：$img"
      failed=1
    fi
  done
  if [[ "$failed" -eq 1 ]]; then
    warn "有镜像没拉下来：可改 config.env 的 DOCKER_MIRROR，或给 Docker 配代理"
    return 1
  fi
  ok "RuoYi 中间件镜像已就绪"
}

main() {
  if [[ "${1:-}" == "-h" || "${1:-}" == "--help" ]]; then
    sed -n '2,8p' "$0"
    exit 0
  fi

  require_debian
  require_user
  section "04 Docker 与 RuoYi-Cloud 中间件"

  section "安装 Docker"
  install_docker

  section "配置镜像加速"
  configure_daemon

  section "拉取中间件镜像"
  pull_images || true

  section "后续步骤"
  cat <<EOF
镜像已拉取。启动 RuoYi-Cloud 中间件前：
  1) MySQL 建库 ry-cloud、ry-config，导入 sql/ry_20260417.sql、sql/ry_config_20260611.sql、sql/quartz.sql
  2) cd $RUOYI_DIR/docker
     docker compose up -d ruoyi-mysql ruoyi-redis ruoyi-nacos
项目不在本机时先克隆：
  git clone https://github.com/hope023/RuoYi-Cloud.git ~/projects/RuoYi-Cloud
注意：项目不要放在 /mnt/d（NTFS）上跑 MySQL，数据目录会因权限启动失败，先复制到 ext4 家目录。
EOF
  info "日志：$LOG_FILE"
}

main "$@"
