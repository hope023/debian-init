#!/usr/bin/env bash
# =============================================================
# 01-base.sh — 基础环境
#   软件源 / 基础命令行工具 / Git / nvm + Node LTS
#   SDKMAN + JDK 8·17·21 + Maven（装不上只报错，不做兜底）
#   Rust（rustup 双源 + crates 镜像）/ Python（阿里 PyPI）
# 用法：./01-base.sh
# =============================================================

set -Eeuo pipefail
# shellcheck disable=SC1091
source "$(cd "$(dirname "$0")" && pwd)/lib/common.sh"

configure_git() {
  if [[ -n "$GIT_USER_NAME" ]]; then
    git config --global user.name "$GIT_USER_NAME"
  fi
  if [[ -n "$GIT_USER_EMAIL" ]]; then
    git config --global user.email "$GIT_USER_EMAIL"
  fi
  git config --global init.defaultBranch main
  ok "Git 配置完成（身份：${GIT_USER_NAME:-未设置}）"
}

# 切源、下载、探针都要用 curl；极简安装可能没带，先用现有源补上
ensure_net_tools() {
  if have curl; then
    # 有 curl 但没 CA 证书时，https 镜像探测会全部失败；先用当前源补上
    if ! deb_installed ca-certificates; then
      info "补装 ca-certificates（https 源探测需要）"
      $SUDO env DEBIAN_FRONTEND=noninteractive apt-get update -q >/dev/null 2>&1 || warn "apt update 失败"
      $SUDO env DEBIAN_FRONTEND=noninteractive apt-get install -y -q ca-certificates || warn "ca-certificates 安装失败，https 镜像探测可能不可用"
    fi
    return 0
  fi

  if have wget; then
    # 没有 curl 但有 wget：先用 wget 探测候选镜像并切源，
    # 避免官方源不可达时卡在“装 curl”这一步
    info "没有 curl，先用 wget 选源，再补装 curl"
    setup_apt_sources
  else
    warn "既没有 curl 也没有 wget：直接按当前软件源尝试"
    if $SUDO env DEBIAN_FRONTEND=noninteractive apt-get update -q; then
      APT_INDEX_READY=1
      touch "$APT_STAMP" 2>/dev/null || true
    else
      warn "apt update 失败，仍然尝试安装"
    fi
  fi

  if ! apt_install ca-certificates curl wget; then
    die "curl 装不上：先手动执行 sudo apt install -y curl ca-certificates wget，再重跑本脚本"
  fi
  ok "已补装 curl / wget / ca-certificates"
}

# 自动选源 + 更新索引，失败时按候选列表逐个回退
setup_apt_sources() {
  local m
  select_apt_mirror
  configure_apt_sources "$CODENAME"
  if apt_update; then
    return 0
  fi
  for m in $APT_MIRROR_CANDIDATES; do
    [[ "$m" == "$APT_MIRROR" ]] && continue
    warn "回退到镜像 $m 重试"
    APT_MIRROR="$m"
    configure_apt_sources "$CODENAME"
    apt_update && return 0
  done
  die "所有候选镜像都无法更新索引，请在 config.env 手动指定 APT_MIRROR"
}

install_nvm_node() {
  export NVM_DIR="$HOME/.nvm"
  if [[ ! -s "$NVM_DIR/nvm.sh" ]]; then
    local ver="$NVM_VERSION" tmp src
    tmp="$(mktemp -d)"
    info "下载 nvm $ver"
    if curl -fL --retry 3 --connect-timeout 15 -o "$tmp/nvm.tar.gz" \
        "https://codeload.github.com/nvm-sh/nvm/tar.gz/refs/tags/$ver"; then
      tar -xzf "$tmp/nvm.tar.gz" -C "$tmp"
      src="$(find "$tmp" -maxdepth 1 -mindepth 1 -type d -name 'nvm-*' -print -quit)"
      [[ -n "$src" ]] || die "nvm 解压目录异常"
      mkdir -p "$NVM_DIR"
      cp -a "$src"/. "$NVM_DIR"/
    else
      warn "codeload.github.com 不可达，改用 gitee 镜像安装脚本"
      curl -fsSL --connect-timeout 15 -o "$tmp/install.sh" \
        https://gitee.com/mirrors/nvm/raw/master/install.sh || die "nvm 下载失败"
      bash "$tmp/install.sh"
    fi
    rm -rf "$tmp"
  fi

  set +u
  # shellcheck disable=SC1091
  source "$NVM_DIR/nvm.sh"
  export NVM_NODEJS_ORG_MIRROR="$NODE_MIRROR"
  # 已经装过 LTS 且默认别名指向 lts/* 时不再联网重下：nvm install --lts 每次都会
  # 请求 nodejs.org 的索引，重跑一遍纯属白等
  if have node && nvm alias default 2>/dev/null | grep -q 'lts'; then
    nvm use default >/dev/null 2>&1 || true
    info "Node 已是 LTS（$(node -v)），跳过下载"
  else
    info "安装 Node.js LTS（nodejs.org 走镜像 $NODE_MIRROR）"
    nvm install --lts
    nvm alias default 'lts/*'
    nvm use default >/dev/null 2>&1 || true
  fi
  npm config set registry "$NPM_REGISTRY"
  set -u
  ok "Node $(node -v) / npm $(npm -v)"
}

install_sdkman_bin() {
  local zip="$CACHE_DIR/sdkman-cli.zip" url tmp src ver
  if ! url=$(github_asset sdkman/sdkman-cli 'sdkman-cli-[0-9.]+[.]zip$'); then
    warn "无法获取 SDKMAN 发行包（github.com/sdkman/sdkman-cli）"
    return 1
  fi
  if ! download "$url" "$zip"; then
    warn "SDKMAN 下载失败：$url"
    return 1
  fi
  ver="$(basename "$url" .zip | sed 's/^sdkman-cli-//')"
  tmp="$(mktemp -d)"
  if ! unzip -q "$zip" -d "$tmp"; then
    rm -rf "$tmp"
    warn "SDKMAN 解压失败"
    return 1
  fi
  src="$(find "$tmp" -maxdepth 1 -mindepth 1 -type d -print -quit)"
  if [[ -z "$src" ]]; then
    rm -rf "$tmp"
    warn "SDKMAN 解压目录异常"
    return 1
  fi
  mkdir -p "$HOME/.sdkman"
  cp -a "$src"/. "$HOME/.sdkman"/
  mkdir -p "$HOME/.sdkman"/{archives,candidates,tmp,var,etc,ext}
  case "$(uname -m)" in
    x86_64)        echo linuxx64   >"$HOME/.sdkman/var/platform" ;;
    aarch64|arm64) echo linuxarm64 >"$HOME/.sdkman/var/platform" ;;
    *)             rm -rf "$tmp"; warn "不支持的 CPU 架构：$(uname -m)"; return 1 ;;
  esac
  echo "$ver" >"$HOME/.sdkman/var/version"
  # 官方安装器会从 api.sdkman.io 拉取候选列表，这里写死一份常用清单，省一次请求
  echo 'java,maven,gradle,kotlin,scala,sbt,ant,tomcat,springboot,quarkus,micronaut,visualvm,jmeter,spark,flink,hadoop' \
    >"$HOME/.sdkman/var/candidates"
  cat >"$HOME/.sdkman/etc/config" <<'EOF'
sdkman_auto_answer=true
sdkman_selfupdate_feature=false
sdkman_healthcheck_enable=false
EOF
  rm -rf "$tmp"
  ok "SDKMAN $ver 已解压到 ~/.sdkman"
}

sdkman_online() {
  curl -fsS --connect-timeout 8 --max-time 15 -o /dev/null \
    "https://api.sdkman.io/2/candidates/java/${SDKMAN_PLATFORM:-linuxx64}/versions/list?installed="
}

# 本地已装的 Temurin 版本（不联网，直接看 ~/.sdkman/candidates/java）
installed_sdk_java() {
  local major="$1" dir id
  local -a ids=()
  for dir in "$HOME/.sdkman/candidates/java/"*-tem; do
    [[ -d "$dir" ]] || continue
    id="${dir##*/}"
    [[ "$id" =~ ^${major}([.+][0-9]+)+-tem$ ]] && ids+=("$id")
  done
  (( ${#ids[@]} > 0 )) || return 1
  printf '%s\n' "${ids[@]}" | sort -V | tail -1
}

# ---------- JDK 镜像直装（可选，JDK_MIRROR 关闭时不启用） ----------
# 目录结构与 Adoptium 官方一致：<base>/<major>/jdk/x64/linux/OpenJDK*U-jdk_x64_linux_hotspot_*.tar.gz
jdk_mirror_base() {
  local base="${JDK_MIRROR:-off}"
  case "$base" in
    off|0|no|'') return 1 ;;
    auto)       base="https://mirrors.tuna.tsinghua.edu.cn/Adoptium" ;;
  esac
  printf '%s' "${base%/}"
}

# 镜像目录里该大版本最新的 tar.gz 文件名
jdk_mirror_asset() {
  local base major="$1" listing
  base="$(jdk_mirror_base)" || return 1
  listing="$(curl -fsSL --connect-timeout 10 --max-time 20 \
    "$base/$major/jdk/x64/linux/" 2>/dev/null)" || return 1
  printf '%s\n' "$listing" \
    | grep -o "OpenJDK${major}U-jdk_x64_linux_hotspot_[0-9A-Za-z._-]*\.tar\.gz" \
    | sort -uV | tail -1
}

# 由文件名推导 SDKMAN 的候选目录名：8u514b01 -> 8.0.514+1-tem，17.0.21.1_2 -> 17.0.21.1+2-tem
sdk_java_id_from_asset() {
  local major="$1" rest="$2" ver build
  rest="${rest##*hotspot_}"
  rest="${rest%.tar.gz}"
  if [[ "$major" == "8" ]]; then
    [[ "$rest" =~ ^8u([0-9]+)b([0-9]+)$ ]] || return 1
    printf '8.0.%s+%s-tem' "${BASH_REMATCH[1]}" "$((10#${BASH_REMATCH[2]}))"
  else
    ver="${rest%_*}"
    build="${rest##*_}"
    [[ "$ver" != "$rest" && "$build" =~ ^[0-9]+$ ]] || return 1
    printf '%s+%s-tem' "$ver" "$((10#$build))"
  fi
}

# 从镜像下载并解压到 ~/.sdkman/candidates/java/<id>，绕开 api.adoptium.net -> GitHub 的慢链路
install_sdk_java_mirror() {
  local major="$1" base asset id dest archive
  base="$(jdk_mirror_base)" || return 1
  asset="$(jdk_mirror_asset "$major")" || {
    warn "JDK $major：镜像里没找到 tar.gz（$base/$major/jdk/x64/linux/）"
    return 1
  }
  id="$(sdk_java_id_from_asset "$major" "$asset")" || {
    warn "JDK $major：无法从 $asset 推导版本号"
    return 1
  }
  dest="$HOME/.sdkman/candidates/java/$id"
  if [[ -x "$dest/bin/java" ]]; then
    info "JDK $major 已安装（$id），跳过"
    declare -g "SDK_JAVA_${major}=${id}"
    return 0
  fi

  archive="$CACHE_DIR/jdk-$major-$asset"
  mkdir -p "$CACHE_DIR"
  if [[ "${FORCE_DOWNLOAD:-0}" == "1" || ! -s "$archive" ]]; then
    info "从镜像下载 JDK $major：$asset"
    if ! curl -fL --retry 3 --connect-timeout 15 -o "$archive.part" \
        "$base/$major/jdk/x64/linux/$asset"; then
      rm -f "$archive.part"
      warn "JDK $major 下载失败：$base/$major/jdk/x64/linux/$asset"
      return 1
    fi
    mv -f "$archive.part" "$archive"
  else
    info "使用缓存的 JDK $major 安装包：$archive"
  fi

  mkdir -p "$dest"
  if ! tar -xzf "$archive" -C "$dest" --strip-components=1; then
    rm -rf "$dest"
    warn "JDK $major 解压失败：$archive"
    return 1
  fi
  chmod +x "$dest"/bin/* 2>/dev/null || true
  if ! "$dest/bin/java" -version >/dev/null 2>&1; then
    rm -rf "$dest"
    warn "JDK $major 解压后无法运行，已清理"
    return 1
  fi
  declare -g "SDK_JAVA_${major}=${id}"
  ok "JDK $major 已安装（$id）"
}

# Maven 镜像直装（可选，MAVEN_MIRROR 关闭时不启用），目录结构同 Apache 官方
maven_mirror_base() {
  local base="${MAVEN_MIRROR:-off}"
  case "$base" in
    off|0|no|'') return 1 ;;
    auto)       base="https://mirrors.tuna.tsinghua.edu.cn/apache/maven/maven-3" ;;
  esac
  printf '%s' "${base%/}"
}

install_maven_mirror() {
  local base ver url archive dest attempt listing
  base="$(maven_mirror_base)" || return 1
  ver=""
  # 镜像目录偶尔会抽风返回空页，重试几次再下结论
  for attempt in 1 2 3; do
    listing="$(curl -fsSL --connect-timeout 10 --max-time 20 "$base/" 2>/dev/null)" || listing=""
    ver="$(printf '%s\n' "$listing" \
      | grep -o '[0-9][0-9.]*/"' | tr -d '/"' | sort -V | tail -1)"
    [[ -n "$ver" ]] && break
    sleep 3
  done
  if [[ -z "$ver" ]]; then
    warn "Maven：镜像目录里没找到可用版本（$base/）"
    return 1
  fi
  url="$base/$ver/binaries/apache-maven-$ver-bin.tar.gz"
  archive="$CACHE_DIR/apache-maven-$ver-bin.tar.gz"
  dest="$HOME/.sdkman/candidates/maven/$ver"
  mkdir -p "$CACHE_DIR"
  if [[ "${FORCE_DOWNLOAD:-0}" == "1" || ! -s "$archive" ]]; then
    info "从镜像下载 Maven $ver"
    if ! curl -fL --retry 3 --connect-timeout 15 -o "$archive.part" "$url"; then
      rm -f "$archive.part"
      warn "Maven 下载失败：$url"
      return 1
    fi
    mv -f "$archive.part" "$archive"
  else
    info "使用缓存的 Maven 安装包：$archive"
  fi
  mkdir -p "$dest"
  if ! tar -xzf "$archive" -C "$dest" --strip-components=1; then
    rm -rf "$dest"
    warn "Maven 解压失败：$archive"
    return 1
  fi
  chmod +x "$dest"/bin/* 2>/dev/null || true
  ln -sfn "$dest" "$HOME/.sdkman/candidates/maven/current"
  ok "Maven $ver 已安装"
}

# 通过 SDKMAN 安装某个大版本的 Temurin，结果写入全局 SDK_JAVA_<major>
install_sdk_java() {
  local major="$1" out id
  # 装过就不必再拉一遍 SDKMAN 的在线版本列表（一次请求 + 可能几秒超时）
  if id="$(installed_sdk_java "$major")"; then
    info "JDK $major 已安装（$id），跳过"
    declare -g "SDK_JAVA_${major}=${id}"
    return 0
  fi
  out="$(sdk list java 2>/dev/null || true)"
  # 取表格最后一列（Identifier）。新版标识符带 +build 后缀（21.0.13.1+2-tem），
  # 不能用旧的 21.x.y-tem 形式匹配；表格里同一 vendor 由新到旧，取第一个即可
  id="$(printf '%s\n' "$out" \
    | awk -F'|' '{v=$NF; gsub(/^[ \t]+|[ \t]+$/, "", v); if (v ~ /-tem$/) print v}' \
    | grep -E "^${major}([.+][0-9]+)+-tem$" | head -1)"
  if [[ -z "$id" ]]; then
    warn "SDKMAN 中没有找到 JDK $major 的 Temurin 版本"
    return 1
  fi
  # 下载大包时偶发 SSL unexpected EOF / 连接重置，重试几次再放弃
  local attempt
  for attempt in 1 2 3; do
    info "通过 SDKMAN 安装 JDK $major（$id，第 $attempt 次）"
    if sdk install java "$id" </dev/null; then
      declare -g "SDK_JAVA_${major}=${id}"
      return 0
    fi
    warn "JDK $major 安装失败（第 $attempt 次）"
    sleep 3
  done
  return 1
}

install_java_toolchain() {
  local sdk="$HOME/.sdkman"
  SDK_JAVA_8=""
  SDK_JAVA_17=""
  SDK_JAVA_21=""

  if [[ ! -s "$sdk/bin/sdkman-init.sh" ]]; then
    if ! install_sdkman_bin; then
      warn "SDKMAN 安装失败，跳过 JDK / Maven：按配置不做任何兜底"
      return 1
    fi
  fi

  set +u
  # shellcheck disable=SC1091
  if ! source "$sdk/bin/sdkman-init.sh"; then
    warn "SDKMAN 初始化失败（缺少 sdkman-init.sh）"
    set -u
    return 1
  fi
  export sdkman_auto_answer=true
  export sdkman_selfupdate_feature=false

  # 三个 JDK 和 Maven 都已在本地时，连 api.sdkman.io 都不用碰（重跑更快，也不受网络影响）
  local major id missing=0 rc=0
  for major in 8 17 21; do
    installed_sdk_java "$major" >/dev/null 2>&1 || missing=1
  done
  if [[ "$missing" -eq 0 && -d "$HOME/.sdkman/candidates/maven/current" ]]; then
    info "JDK 8/17/21 与 Maven 已安装，跳过在线检查"
    for major in 8 17 21; do
      declare -g "SDK_JAVA_${major}=$(installed_sdk_java "$major")"
    done
  else
    local mirror
    if mirror="$(jdk_mirror_base)"; then
      info "JDK 下载走镜像：$mirror"
    else
      mirror=""
      if ! sdkman_online; then
        warn "api.sdkman.io 不可达，SDKMAN 无法安装 JDK / Maven：按配置不做任何兜底"
        warn "挂上代理、或设 JDK_MIRROR 指到 Adoptium 镜像后重新运行 01-base.sh 即可"
        set -u
        return 1
      fi
      info "SDKMAN 在线可用，安装 JDK 8 / 17 / 21 与 Maven"
    fi

    for major in 8 17 21; do
      if id="$(installed_sdk_java "$major")"; then
        info "JDK $major 已安装（$id），跳过"
        declare -g "SDK_JAVA_${major}=${id}"
        continue
      fi
      if [[ -n "$mirror" ]] && install_sdk_java_mirror "$major"; then
        continue
      fi
      if [[ -z "$mirror" ]] || sdkman_online; then
        install_sdk_java "$major" || { warn "JDK $major 安装失败"; rc=1; }
      else
        warn "JDK $major 未装上：镜像失败且 api.sdkman.io 不可达"
        rc=1
      fi
    done

    if [[ -d "$HOME/.sdkman/candidates/maven/current" ]]; then
      info "Maven 已安装，跳过"
    elif maven_mirror_base >/dev/null 2>&1 && install_maven_mirror; then
      :
    elif sdkman_online; then
      sdk install maven </dev/null || { warn "Maven 安装失败，可稍后执行 sdk install maven"; rc=1; }
    else
      warn "Maven 未安装：api.sdkman.io 不可达，且未配置 MAVEN_MIRROR"
      rc=1
    fi
  fi

  if [[ -n "${SDK_JAVA_8:-}" ]]; then
    if [[ "${SET_DEFAULT_JAVA:-1}" == "1" ]]; then
      if sdk default java "$SDK_JAVA_8"; then
        ok "默认 JDK 8：$SDK_JAVA_8"
      else
        warn "设置默认 JDK 8 失败"
      fi
    else
      info "SET_DEFAULT_JAVA=0，未改动默认 JDK"
    fi
  else
    warn "JDK 8 没有装上，未设置默认 JDK"
    rc=1
  fi
  set -u
  return "$rc"
}

rustup_arch() {
  case "$(uname -m)" in
    x86_64)        echo x86_64 ;;
    aarch64|arm64) echo aarch64 ;;
    *)             echo "" ;;
  esac
}

install_rust() {
  if ! have rustup; then
    local arch url dist ok=0 entry
    arch="$(rustup_arch)"
    if [[ -z "$arch" ]]; then
      warn "不支持的 CPU 架构，跳过 Rust"
      return 1
    fi
    # 直接下 rustup-init 二进制，比 curl|sh 稳；按配置的镜像优先，官方源兜底
    local -a sources=(
      "${RUSTUP_DIST_SERVER%/}/rustup/dist/${arch}-unknown-linux-gnu/rustup-init|${RUSTUP_DIST_SERVER}"
      "https://mirrors.ustc.edu.cn/rust-static/rustup/dist/${arch}-unknown-linux-gnu/rustup-init|https://mirrors.ustc.edu.cn/rust-static"
      "https://static.rust-lang.org/rustup/dist/${arch}-unknown-linux-gnu/rustup-init|https://static.rust-lang.org"
    )
    for entry in "${sources[@]}"; do
      url="${entry%%|*}"
      dist="${entry##*|}"
      if ! download "$url" "$CACHE_DIR/rustup-init"; then
        warn "rustup-init 下载失败：$url"
        continue
      fi
      chmod +x "$CACHE_DIR/rustup-init"
      info "安装 Rust 工具链（dist: $dist）"
      if RUSTUP_DIST_SERVER="$dist" RUSTUP_UPDATE_ROOT="$dist/rustup" \
         "$CACHE_DIR/rustup-init" -y --profile default \
         --component rustfmt --component clippy; then
        ok=1
        break
      fi
      warn "rustup-init 执行失败，换下一个源"
    done
    rm -f "$CACHE_DIR/rustup-init"
    if [[ "$ok" -eq 0 ]]; then
      warn "Rust 安装失败：可挂代理后手动执行 curl https://sh.rustup.rs | sh"
      return 1
    fi
  fi

  if [[ ! -f "$HOME/.cargo/config.toml" ]]; then
    local registry="sparse+https://rsproxy.cn/index/"
    if ! curl -fsSL --connect-timeout 8 --max-time 20 -o /dev/null \
        "https://rsproxy.cn/index/config.json"; then
      registry="sparse+https://mirrors.ustc.edu.cn/crates.io-index/"
    fi
    mkdir -p "$HOME/.cargo"
    cat >"$HOME/.cargo/config.toml" <<EOF
[source.crates-io]
replace-with = "mirror"

[source.mirror]
registry = "$registry"

[net]
git-fetch-with-cli = true
EOF
    ok "已写入 crates.io 镜像配置（$registry）"
  fi

  set +u
  if [[ -f "$HOME/.cargo/env" ]]; then
    # shellcheck disable=SC1091
    source "$HOME/.cargo/env"
  fi
  set -u
  ok "Rust：$(rustc --version 2>/dev/null || echo '重新登录后可用')"
}

install_python() {
  apt_install python3 python3-pip python3-venv python3-dev pipx
  python3 -m pip config set global.index-url "$PYPI_INDEX" || warn "pip 镜像设置失败"
  pipx ensurepath >/dev/null 2>&1 || true
  ok "Python：$(python3 -V 2>&1)"
}

configure_shell() {
  local rc="$HOME/.bashrc"
  # nvm / SDKMAN / cargo 的安装器自己会往 .bashrc 写加载语句，
  # 这里先看有没有，避免重跑后同一段被加载两遍
  grep -qF 'NVM_DIR=' "$rc" 2>/dev/null || ensure_line "$rc" 'export NVM_DIR="$HOME/.nvm"'
  grep -qF 'nvm.sh' "$rc" 2>/dev/null || ensure_line "$rc" '[ -s "$NVM_DIR/nvm.sh" ] && . "$NVM_DIR/nvm.sh"'
  grep -qF 'SDKMAN_DIR=' "$rc" 2>/dev/null || ensure_line "$rc" 'export SDKMAN_DIR="$HOME/.sdkman"'
  grep -qF 'sdkman-init.sh' "$rc" 2>/dev/null || ensure_line "$rc" '[[ -s "$SDKMAN_DIR/bin/sdkman-init.sh" ]] && source "$SDKMAN_DIR/bin/sdkman-init.sh"'
  grep -qF '.cargo/env' "$rc" 2>/dev/null || ensure_line "$rc" '[ -f "$HOME/.cargo/env" ] && . "$HOME/.cargo/env"'
  ok "已更新 ~/.bashrc"
}

main() {
  local rc=0
  if [[ "${1:-}" == "-h" || "${1:-}" == "--help" ]]; then
    sed -n '2,8p' "$0"
    exit 0
  fi

  require_debian
  require_user
  section "01 基础环境"

  section "检查前置命令（curl / wget）"
  ensure_net_tools

  section "配置 APT 软件源"
  setup_apt_sources

  section "安装基础命令行工具"
  apt_install ca-certificates curl wget gnupg git openssh-client unzip zip tar xz-utils \
    jq tree htop less vim nano bash-completion man-db locales tzdata rsync \
    build-essential pkg-config libssl-dev

  section "配置 Git"
  configure_git

  section "安装 nvm + Node.js LTS"
  install_nvm_node

  section "安装 Java 工具链（SDKMAN / JDK 8·17·21 / Maven）"
  if ! install_java_toolchain; then
    warn "Java 工具链有组件没装上（详见上面的告警），继续后面的步骤"
    rc=1
  fi

  section "安装 Rust 工具链"
  install_rust

  section "安装 Python 环境"
  install_python

  section "写入 shell 启动配置"
  configure_shell

  if [[ "$rc" -ne 0 ]]; then
    warn "01 有失败项（见上），其余步骤已完成"
    exit 1
  fi
  ok "01 基础环境完成。执行 source ~/.bashrc 或重新登录生效。"
  info "日志：$LOG_FILE"
}

main "$@"
