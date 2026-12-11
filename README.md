# debian-init — Debian 13 桌面 / WSL 初始化脚本

一套给 **Debian 13（trixie）amd64** 用的初始化脚本：装完系统后按顺序跑一遍，把「基础工具、中文桌面、常用应用、Docker、配置导入、加密密库」配成能直接干活的状态。同一套脚本既能配真机桌面，也能只跑无桌面部分给 WSL 用。

特点：

- **幂等**：重复执行不会重复装包、不会重复写配置；已经满足的步骤会打印「跳过」。
- **失败不中断**：单个应用装不上只记一条警告，最后汇总；`run-all` 有失败项才以非 0 退出。
- **全部有中文日志**：每跑一次在仓库的 `logs/` 下写一份 `<脚本>-<日期>-<时间>-<pid>.log`。
- **不留备份、不留 `.bak`**：脚本直接改目标文件；重跑时按文件覆盖或整体改写，不生成任何副本。
- **自动处理用户与 sudo、不写死用户名**：root 运行时自动判断用户、配好 sudo 组后以该用户重跑；普通用户缺 sudo 组时自动补。

---

## 一、前提

1. **有一个普通用户**（脚本不创建用户；用户名不用写死在配置里，会自动判断）。
2. 网络能到 Debian 镜像（默认会自动探测阿里 / 中科大 / 官方源）。
3. amd64。少数只发 amd64 包的应用（VS Code、微信、Obsidian、FlClash、DBX、Hoppscotch、Helium、Steam、Handy）在别的架构上会被跳过而不是报错。

### sudo 权限：脚本会自动处理，不写死用户名

每个脚本启动时都会先解决「用谁跑、有没有 sudo」：

- **以 root 跑**（WSL 默认就是这样）：自动判断目标用户 —— `TARGET_USER` 环境变量 → `$SUDO_USER` → 第一个 `uid>=1000` 且能登录的用户；然后补 `sudo` 包、`sudo` 组，把该用户加进 `sudo` 组（Debian 默认 `/etc/sudoers` 已有 `%sudo ALL=(ALL:ALL) ALL`，只有在缺失时才写一个 `/etc/sudoers.d/90-debian-init-sudo`），最后**以该用户重跑整个脚本**。所以 `sudo bash run-all.sh` 或 WSL 里直接 `bash run-wsl-all.sh` 都不会把文件写进 `/root`。
- **以普通用户跑**：检查自己在不在 `sudo` 组；不在但 `sudo` 恰好可用就 `usermod -aG sudo "$USER"` 补上（重新登录后长期生效），完全用不了 `sudo` 才报错并给出用 root 执行的命令。

判断逻辑只用 `$USER`／`id`／`getent`，与用户名无关；机器上有多个普通用户、想指定其中一个时，设 `TARGET_USER=<用户名>` 即可。

```bash
# 只想确认当前状态（不改任何东西）
id -nG "$USER"        # 输出里应有 sudo
getent group sudo     # 例如 sudo:x:27:hope
```

先探一次 `sudo -n true`（免密就能过就直接用，适合 CI / `wsl -- ...` 这类非交互执行）；免密不通且当前是交互终端时，才 `sudo -v` 让你输一次密码，之后脚本在长任务期间自动保活票据；非交互终端又需要密码则直接报错，不会卡住等待输入。

WSL 里如果不想每次都是 root，可以在 `/etc/wsl.conf` 写 `[user] default=<用户名>` 后 `wsl --terminate Debian`；不写也没关系，root 启动时脚本会自己切到那个普通用户。

---

## 二、快速开始

真机桌面（全新 Debian 13，装完重启进过一次系统即可）：

```bash
cd ~/debian-init            # 或在任意路径 clone/拷贝本仓库后 cd 进来
./run-all.sh                # 逐段询问；加 --yes 全自动（不会自动建密库）
```

WSL / 无桌面环境：

```bash
./run-wsl-all.sh            # 只跑 01 / 03(base) / 04 / 05 / 06
./run-all.sh --no-desktop   # 同上，不需要桌面时用这个参数即可
```

只想补某一节（都可单独跑、可重复跑）：

```bash
./01-base.sh
./03-apps.sh                # 基础应用（VS Code / DBX / debs/）
./03-apps-plus.sh           # 桌面增强应用，WSL 里会被拒绝
./06-vault.sh               # 加密密库
```

`run-all.sh` 在 WSL 里会自动跳过 02 和 03-apps-plus；`02-desktop.sh` 自己在 WSL 里也会直接 `die`，防止误装 gdm3。

---

## 三、脚本一览

| 脚本 | 做什么 | WSL | 关键产物 |
| --- | --- | --- | --- |
| `00-preseed.sh` | 从 config.env 读密码，生成 Debian 自动安装应答文件 preseed.cfg（不在 run-all 序列里，装系统前用） | — | `preseed.cfg`（600） |
| `01-base.sh` | 换 APT 源、装命令行基础包、Git 身份、nvm+Node LTS、SDKMAN+JDK 8/17/21+Maven、Rust、Python | 跑 | `~/.nvm`、`~/.sdkman`、`~/.cargo`、`~/.bashrc` |
| `02-desktop.sh` | KDE Plasma 6 + SDDM（默认走 X11 会话，Wayland 会话也装了）、显卡/无线固件、中文字体、locale/时区、fcitx5 拼音 | 跳过 | 可登录的图形桌面 |
| `03-apps.sh` | base 组应用：VS Code、opencode CLI、`debs/` 里的本地包（桌面和 WSL 都跑） | 跑 | 开发工具 |
| `03-apps-plus.sh` | plus 组应用：Firefox、微信、DBX、Obsidian、FlClash、Hoppscotch、Helium、Steam、Handy、OBS、Timeshift、Zed、视频、LibreOffice | 跳过 | 日常桌面软件 |
| `04-docker.sh` | docker.io + compose v2 + 镜像加速 + 拉 RuoYi 中间件镜像 | 跑 | `/etc/docker/daemon.json`、4 个镜像 |
| `05-imports.sh` | 把 `imports/home`（家目录快照）按相对路径拷回 `~`；`--export` 反向导出当前配置进快照 | 跑 | 应用配置基线 |
| `06-vault.sh` | 装 gocryptfs、建 `~/vault` 密库、安装 `hide` 命令 | 跑 | `~/.local/bin/hide` |
| `07-steam.sh` | 完成 Steam 客户端 bootstrap（Debian 的 steam-installer 只是引导器，图标 "Install Steam" 就是没跑这一步） | 跑（需图形会话） | `~/.local/share/Steam/ubuntu12_32/steam` |
| `08-kde-settings.sh` | 套用/导出 KDE 偏好（字体、图标主题、配色、单击/双击、窗口按钮位置）；默认值和 `--export` 都写进 `desktop/kde-settings.env` | 跳过（无 Plasma 会话） | `desktop/kde-settings.env` |
| `09-kvm.sh` | 装 KVM/QEMU + libvirt + virt-manager + OVMF + swtpm，加 libvirt 组、启 default NAT 网络，检查 `/dev/kvm` 并给出嵌套虚拟化的修法 | 跳过 | `virt-manager` 可用 |
| `run-all.sh` | 串 01→02→03→03-plus→04→05→06→07→08→09；`--no-desktop` 或 WSL 里自动跳 02/plus/07/08/09；用 `flock` 加锁，同一台机器只允许一个实例（两个实例抢 dpkg 锁会装出一堆假失败） | — | 全流程 |
| `run-wsl-all.sh` | 等价于 `run-all.sh --no-desktop`：01→03→04→05→06 | — | 精简全流程 |
| `lib/common.sh` | 用户/sudo 自动配置、日志、sudo 保活、apt 封装、下载缓存、GitHub 资源解析、源探测 | — | 公共函数 |
| `lib/apps.sh` | 13 个 `install_*` 函数 + 分组执行 + 失败汇总 | — | 应用安装库 |
| `lib/kvm.sh` | KVM 安装、libvirt 组/单元/default 网络、`/dev/kvm` 体检 | — | 虚拟化配置 |
| `lib/hide.sh` | `hide` 命令的源码，被 06 复制到 `~/.local/bin` | — | 密库命令行 |

---

## 四、每个脚本具体做了什么

### 01-base.sh — 基础环境

1. **补 curl**：系统里没有 curl 时先用现有源装 `ca-certificates curl wget`（不切镜像，先保证能下载）。
2. **选源**：`APT_MIRROR=auto` 时依次探测候选镜像的 `dists/<codename>/Release`，第一个通的写进 `/etc/apt/sources.list.d/debian.sources`（deb822 格式，带 `main contrib non-free non-free-firmware`）。`apt update` 失败会按候选列表逐个回退。
3. **基础包**：`git unzip zip tar xz-utils jq tree less vim nano bash-completion man-db locales tzdata rsync build-essential pkg-config libssl-dev`（全部 `--no-install-recommends`）。
4. **Git**：写 `user.name` / `user.email` / `init.defaultBranch=main`。
5. **Node**：下载 nvm 到 `~/.nvm`（GitHub 不通时退 gitee 镜像脚本），装 LTS、`nvm alias default lts/*`、npm 换 npmmirror。
6. **Java**：SDKMAN 用官方 zip 解压到 `~/.sdkman`（不走安装脚本、不请求 `api.sdkman.io` 的候选列表），然后 `sdk install java <Temurin 8/17/21>` + `sdk install maven`。下载大包偶发 SSL 中断时会自动重试 3 次。**SDKMAN 或 api 不可达时只警告、不兜底**——这是有意为之，避免装出半套 JDK。`SET_DEFAULT_JAVA=1` 时把默认 JDK 拉到 8。
   官方链路 `api.adoptium.net` 会 302 到 GitHub，国内常见几十 KB/s（一个 JDK 要下一小时）。这时可以设 `JDK_MIRROR`（如 `https://mirrors.tuna.tsinghua.edu.cn/Adoptium` 或 `auto`）：脚本会按 Adoptium 的目录结构挑最新 tar.gz，直接解压到 `~/.sdkman/candidates/java/<版本>-tem`，不再经过 api；`MAVEN_MIRROR` 对 Maven 同理（TUNA 的 Apache 镜像）。两个开关默认都是 off，不改变原来的下载地址。三个 JDK 和 Maven 都在本地时，连 `api.sdkman.io` 都不会请求。
7. **Rust**：直接下 `rustup-init` 二进制（static.rust-lang.org，失败换中科大），带 `rustfmt`/`clippy`；写 `~/.cargo/config.toml` 把 crates.io 指向 rsproxy（不通则中科大）。
8. **Python**：`python3 python3-pip python3-venv python3-dev pipx`，pip 全局 index 换阿里，`pipx ensurepath`。
9. **shell 配置**：向 `~/.bashrc` 追加 nvm / SDKMAN / cargo 的 source 行（用 `ensure_line`，已有就不重复写）。

### 02-desktop.sh — 桌面环境（KDE Plasma）

1. **Plasma**：`kde-plasma-desktop sddm konsole dolphin plasma-nm plasma-pa kde-config-gtk-style`，再点名补 `network-manager wpasupplicant iw modemmanager dnsmasq-base libgl1-mesa-dri libegl-mesa0 libglx-mesa0 xdg-user-dirs desktop-base at-spi2-core zenity x11-xkb-utils`（脚本统一 `--no-install-recommends`，这些 Recommends 不补就会没 WiFi、没 GL、Plasma 界面起不来）。`kwin-x11`、`kde-spectacle`、`systemsettings`、`kde-cli-tools`、`breeze-gtk-theme`、`plasma-widgets-addons` 用 `apt_install_optional`——包名随 Plasma 版本有出入，缺了只警告。另装 `firmware-linux`（non-free-firmware 里的显卡/无线固件）。装之前 `debconf-set-selections` 预选 sddm，避免弹「默认显示管理器」对话框。
2. **字体**：`fonts-noto-cjk`、`-extra`、`fonts-noto-color-emoji`、`fonts-jetbrains-mono`、`fonts-liberation2`。
3. **locale / 时区**：打开 `/etc/locale.gen` 里 `zh_CN.UTF-8`、`locale-gen`、`update-locale LANG=...`、`timedatectl set-timezone Asia/Shanghai`。
4. **fcitx5**：`fcitx5 fcitx5-chinese-addons im-config`（拼音引擎在 addons 里），前端包（gtk3/gtk4/qt5/qt6/config-qt/kde-config-fcitx5）单独 `apt_install_optional`——这些包名在版本间有出入，缺了只警告。`im-config -n fcitx5`，并在 `/etc/environment` 写 `GTK_IM_MODULE=fcitx`、`QT_IM_MODULE=fcitx`、`XMODIFIERS=@im=fcitx`、`SDL_IM_MODULE=fcitx`。
5. **任务栏**：Plasma 开箱就是「底部任务栏 + Kickoff 启动器 + 任务栏窗口按钮」，和 Windows 手习惯最近，所以不再像 GNOME 那样装 Dash to Panel 改布局；这里只固化字体/点击/按钮位置这类跨机器稳定的键（见 08）。**桌面图标**默认不开（Plasma 6 的文件夹视图要点「添加桌面图标」才出来），需要的话在桌面右键「配置桌面」里切换。
6. **输入法默认项**：写 `~/.config/fcitx5/profile`（拼音为 `DefaultIM`）和 `~/.config/autostart/fcitx5.desktop`——fcitx5 包不自带 autostart，Wayland 下 im-config 的钩子也不够。
7. **外观**：用 `kwriteconfig6` 写 `~/.config/kdeglobals`（中文字体、等宽字体、菜单/工具栏/任务栏字体、`SingleClick=false`）、`~/.config/kwinrc`（窗口按钮全放右边 `ButtonsOnRight=IAX`）、`~/.config/kwalletrc`（关掉 KWallet，省掉每次登录弹「创建钱包」）。`KDE_DARK_MODE=1` 时用 `plasma-apply-colorscheme BreezeDark` 切深色。
8. **自动登录与默认会话**：写 `/etc/sddm.conf.d/10-debian-init.conf`，`User=TARGET_USER`、`Session=plasmax11`（有 X11 会话文件就用它，VM 里对 virtio-gpu / Hyper-V 视频驱动更稳；没有则退回 `plasma` 即 Wayland），`ENABLE_AUTOLOGIN=0` 可关掉。同时把 `display-manager.service` 指向 `sddm.service`、`x-session-manager` 指向 `startplasma-x11`、默认 target 设为 `graphical.target`，保证开机直接进桌面。

### 03-apps.sh / 03-apps-plus.sh — 应用

两个脚本都是薄入口，逻辑全在 `lib/apps.sh`，分组清单在 `config.env`：

- `APPS_BASE` 默认 `vscode opencode local_debs` —— 桌面和 WSL 都装（opencode 是终端程序，两边都要；配 `opencode-vault` 在密库里跑）。
- `APPS_PLUS` 默认 `firefox wechat dbx obsidian flclash hoppscotch helium steam handy obs timeshift extras zed video libreoffice` —— 要图形界面或与宿主机重复，只在真机装（DBX 是 Tauri GUI 程序，放这里，WSL 里不装）。

名字就是 `install_<名字>` 函数名，写错只会警告跳过。想换边（比如把 `helium` 弄进 WSL），改这两行字就行。

| 名字 | 装什么 | 来源 |
| --- | --- | --- |
| `vscode` | VS Code | 先看 `debs/` 里有没有 `code_*.deb`，再试 `VSCODE_DEB_URL`，再试微软 APT 源 |
| `dbx` | DBX | GitHub `t8y2/dbx` 最新 amd64 deb（没有稳定版则退 beta） |
| `local_debs` | `debs/*.deb` 全装 | 本地，跳过已装的同版本 |
| `firefox` | Firefox ESR + 中文语言包 | Debian 仓库 |
| `wechat` | 微信 Linux 版 | 腾讯 `dldir1.qq.com` |
| `obsidian` | Obsidian | GitHub 最新 deb |
| `flclash` | FlClash | GitHub 最新 deb |
| `hoppscotch` | Hoppscotch Desktop | GitHub 最新 deb |
| `helium` | Helium 浏览器 | GitHub 最新 deb |
| `steam` | Steam | `contrib` 里的 `steam-installer` + `steam-devices`，先 `dpkg --add-architecture i386` |
| `handy` | Handy 语音输入 | GitHub 最新 deb（模型由 Handy 首次启动时自行下载） |
| `obs` | OBS Studio | Debian 仓库 |
| `timeshift` | Timeshift + `pkexec` | Debian 仓库（图形化提权要用 pkexec） |
| `extras` | `breeze-gtk-theme` + `kde-config-gtk-style` + `breeze-icon-theme`（让微信、Obsidian 这类 GTK 应用在 Plasma 下也用 Breeze 外观；KDE 自带托盘，不需要 AppIndicator 扩展） | Debian 仓库 |
| `zed` | Zed 编辑器 | `zed.dev` 官方 tar.gz → `~/.local/zed.app`，命令 `zed`；慢/不通时可用 `ZED_TARBALL_URL` 换镜像。依赖 Vulkan 渲染：只有 `/usr/share/vulkan/icd.d` 下一个驱动都没有时（Hyper-V 这类无 GPU 虚拟机）才补 `mesa-vulkan-drivers`，真机有 Intel/AMD/NVIDIA 的 ICD 就跳过 |
| `opencode` | opencode CLI（v2） | GitHub `anomalyco/opencode` 的 `latest/download` 直链；直链不通自动退到 npm 镜像的 `@opencode/cli-linux-x64` |
| `video` | Totem 播放器（GTK 应用，Plasma 下照常能用）+ 常用解码插件 | Debian 仓库（`gstreamer1.0-libav/plugins-*`） |
| `libreoffice` | LibreOffice 完整套件 + 中文语言包 | Debian 仓库（`libreoffice libreoffice-l10n-zh-cn`） |

另外 `vscode`、`opencode`、`video` 各带一个密库启动器：`~/.local/bin/code-vault`、`~/.local/bin/opencode-vault`、`~/.local/bin/video-vault`。它们会先确认 `~/vault` 已用 `hide` 挂载，再把数据/配置目录指进密库（VS Code 用 `--user-data-dir`/`--extensions-dir`，opencode 用全套 `XDG_*`，视频用 `XDG_DATA_HOME`/`XDG_CACHE_HOME`/`XDG_STATE_HOME`），没挂载就直接报错退出，不会在家目录留下明文。

### 04-docker.sh — Docker 与 RuoYi 中间件

1. 装 `docker.io docker-cli docker-compose docker-buildx`（用 Debian 自带包，不引入 docker-ce 源；trixie 的 `docker-compose` 已是 v2）。**`docker-cli` 必须显式写**：trixie 把 CLI 拆出去了，`docker.io` 里只有 Recommends，脚本用 `--no-install-recommends` 不会带进来，漏了就只剩 `dockerd` 没有 `docker` 命令。如果机器上只剩 docker-ce 的 `docker-buildx-plugin`/`docker-compose-plugin` 残留，脚本会跳过 Debian 的 `docker-buildx`/`docker-compose`，沿用现有插件，避免 dpkg 同路径冲突。
2. 启动服务：有 systemd（`/proc/1/comm` 就是 `systemd`）就 `systemctl enable --now docker`，没有（WSL 未开 systemd）时退到 `service docker start`。把当前用户加进 `docker` 组（要重新登录才免 sudo；脚本内部拉镜像一律走 `sudo docker`，不受影响）。
3. 写/合并 `/etc/docker/daemon.json`：`registry-mirrors=[DOCKER_MIRROR]`（默认 `https://docker.m.daocloud.io`），日志 `json-file`、50m×3。已有文件用 jq 合并，保留其它键和已有镜像源；内容与现有文件相同就不重启 Docker。
4. 拉 `mysql:5.7`、`redis`、`nacos/nacos-server:v3.0.2`、`nginx`（标签和 RuoYi-Cloud 的 compose 对齐，要钉版本请先改 compose）。
5. 打印后续步骤：建库 `ry-cloud`/`ry-config`、导入 3 个 sql、`docker compose up -d`。并提醒**别把项目放 `/mnt/d` 上跑 MySQL**（NTFS 权限会让数据目录启动失败）。

### 05-imports.sh — 软件配置导入

见下面第六节。

### 06-vault.sh — 加密密库

见下面第七节。

### 07-steam.sh — 完成 Steam 安装

Debian 仓库的 `steam-installer` 只装引导器，菜单图标显示 "Install Steam"，必须完成 bootstrap 才会下载真正的客户端。直接跑 `steam` 会弹 zenity 确认框（"Steam 是专有软件…"），SSH/无图形环境下没人点就卡死。`07-steam.sh` 复刻引导脚本的逻辑：从 `/usr/games/steam` 读取官方 URL/版本/SHA256，下载 `steam_<ver>.tar.gz` 并校验，解出 bootstrap 到 `~/.local/share/Steam/`，全程无人值守、不需要图形会话；已装过则跳过。它还会把 `/usr/share/applications/steam.desktop` 的 `Name=Install Steam` 改成 `Name=Steam`，并清掉 GNOME 软件的 appstream 缓存（否则「软件」里一直显示旧名字）。客户端的第一次自更新（约 500MB）仍是 Steam 自己下的。日志写 `logs/`。

### 08-kde-settings.sh — KDE 桌面偏好

为什么不像 GNOME 那样「整套拖好布局再导出」：Plasma 的面板和图标位置记在 `~/.config/plasma-org.kde.plasma.desktop-appletsrc`，每个 applet 都带一个容器 id，换机器、换分辨率会错位，硬抄过去反而更乱。所以只固化跨机器稳定、Windows 用户最在意的那些键：

| 键 | 文件 / 组 | 默认值 |
| --- | --- | --- |
| 界面/菜单/工具栏/任务栏字体 | `kdeglobals` `[General]` | `Noto Sans CJK SC,11` |
| 等宽字体 | `kdeglobals` `[General] fixed` | `JetBrains Mono,11` |
| 图标主题 | `kdeglobals` `[Icons] Theme` | `breeze` |
| 配色 | `kdeglobals` `[General] ColorScheme` | `BreezeLight` |
| 单击还是双击打开文件 | `kdeglobals` `[KDE] SingleClick` | `false`（Windows 习惯） |
| 窗口按钮位置 | `kwinrc` `[org.kde.kdecoration2]` | 左空、右 `IAX`（最小化/最大化/关闭） |

`./08-kde-settings.sh` 把 `desktop/kde-settings.env` 套到当前用户，写完重建一次 KDE 图标缓存；`./08-kde-settings.sh --export` 反向读当前 `kwriteconfig6`/`kreadconfig6` 的值写回那个文件。文件是可读的 `变量="值"` 文本，直接改也行。注销重新登录（或 `kquitapp6 plasmashell && plasmashell &`）后全部生效。

### 09-kvm.sh — KVM / libvirt / virt-manager（跑 Windows）

Debian 上跑 Windows 虚拟机的最优免费方案：KVM 内核加速 + QEMU + libvirt 管理 + virt-manager 图形界面。

1. 装 `qemu-system-x86`、`libvirt-daemon-system`、`libvirt-clients`、`virt-manager`、`ovmf`（UEFI 固件，Win11 要 Secure Boot 变体）、`swtpm`+`swtpm-tools`（TPM 2.0，Win11 强制要求）。
2. 把 `TARGET_USER` 加进 `libvirt` 组（下次登录生效；脚本内部用 `sudo virsh`，不受影响）。
3. 启用 libvirt 的 systemd 单元：Debian 11+ 是模块化的 `virtqemud.socket`，老机器还剩 `libvirtd.socket`/`libvirtd.service`，存在哪个启哪个。
4. 把 `default` NAT 网络设成开机自启并启动（Windows 客人靠它上网）。
5. 检查 `/dev/kvm`：可用就报「硬件加速 OK」；不可用会区分三种情况给具体修法——物理机没开 VT-x/AMD-V、KVM 宿主要 `nested=1`、**Hyper-V 宿主**要在管理员 PowerShell 里执行 `Set-VMProcessor -VMName <虚机名> -ExposeVirtualizationExtensions $true`（虚机先关机）。

装完在「虚拟系统管理器」里新建虚拟机、选 Windows ISO 即可。Windows 客人要额外装 `virtio-win.iso` 里的网卡/磁盘驱动，否则装完没网、磁盘跑 IDE 模拟速度。跑游戏别指望这套在嵌套环境里的表现：要 GPU 直通得物理机 + 第二块独显。

---

## 五、配置：`config.env`

所有变量都能被同名环境变量覆盖（`APT_MIRROR=xxx ./01-base.sh` 这种写法有效）。逐项说明见文件里的注释，这里只给重点：

**密码与无人值守**：`ROOT_PASSWORD` / `TARGET_USER` / `USER_PASSWORD` 三处集中管密码。`./00-preseed.sh` 把前三者写进 `preseed.cfg`，用它定制 netinst ISO 即可无人值守装 Debian（root / 普通用户密码一次设定）；装完跑 `run-all.sh` 时，`lib/common.sh` 会用 `USER_PASSWORD` 经 `sudo -S` 自动提权，非交互 SSH 也能跑完，不必配 NOPASSWD。密码明文在 `config.env` 和 `preseed.cfg` 里，务必 `chmod 600 config.env preseed.cfg`，装完系统后改掉默认密码。

| 变量 | 默认 | 说明 |
| --- | --- | --- |
| `APT_MIRROR` | `auto` | 写死某个镜像（如 `https://mirrors.ustc.edu.cn`）或自动探测 |
| `APT_MIRROR_CANDIDATES` | 阿里 中科大 官方 | 自动探测顺序，`apt update` 失败也按这个回退 |
| `APT_COMPONENTS` | main contrib non-free non-free-firmware | `contrib` 是 Steam 所在区 |
| `TARGET_USER` | `hope` | 空 = 自动判断（`$SUDO_USER` → 第一个 uid>=1000 用户）；这里固定为 hope |
| `USER_PASSWORD` | `666` | 非交互（SSH/CI）时 `sudo -S` 自动提权用；留空则退回交互式 `sudo -v`，非交互会报错 |
| `ROOT_PASSWORD` | `555` | `00-preseed.sh` 生成 preseed.cfg 时写入；装完系统后建议改掉 |
| `GIT_USER_NAME` / `GIT_USER_EMAIL` | hope02 / 邮箱 | 留空则不动已有 git 配置 |
| `SYSTEM_LANG` / `SYSTEM_TIMEZONE` | zh_CN.UTF-8 / Asia/Shanghai | 02 用 |
| `NPM_REGISTRY` / `NODE_MIRROR` / `PYPI_INDEX` / `RUSTUP_DIST_SERVER` | 国内镜像 | 换网络时优先改这几个 |
| `NVM_VERSION` | `v0.40.3` | nvm 版本；GitHub 不通时脚本会退到 gitee 镜像脚本 |
| `KDE_DARK_MODE` | 0 | 1 = 用 `plasma-apply-colorscheme BreezeDark` 切深色 |
| `ENABLE_AUTOLOGIN` | 1 | 1 = 开机自动登录 TARGET_USER 直接进桌面；多用户机器设 0 |
| `CACHE_DIR` | 仓库下的 `cache/` | 下载缓存（deb、SDKMAN zip、rustup-init 等）；删掉就等于重下 |
| `TMP_DIR` | 仓库下的 `tmp/` | 每次运行的临时目录；退出自动清理 |
| `LOG_DIR` | 仓库下的 `logs/` | 日志目录 |
| `FORCE_DOWNLOAD` | 0 | 1 = 忽略缓存重下 |
| `GITHUB_TOKEN` | 空 | 匿名 API 只有 60 次/小时，装一圈容易撞限流 |
| `GITHUB_PROXY` | 空 | GitHub 加速前缀，可写多个（空格分隔，快的排前面）；某个前缀低于 100KB/s 持续 20 秒自动换下一个。例 `"https://ghfast.top https://gh-proxy.com"` |
| `SET_DEFAULT_JAVA` | 1 | 1 = SDKMAN 默认 JDK 设成 8；0 = 不动 |
| `JDK_MIRROR` | off | JDK 下载源：off = SDKMAN 官方链路；auto = 清华 TUNA 的 Adoptium 镜像；也可填镜像根地址。官方链路会 302 到 GitHub，国内常只有几十 KB/s |
| `MAVEN_MIRROR` | off | Maven 下载源：off = SDKMAN；auto = 清华 TUNA 的 Apache 镜像（`api.sdkman.io` 不通时很有用） |
| `DOCKER_MIRROR` | daocloud | Docker Hub 直连不通时的加速器 |
| `RUOYI_DIR` | `~/projects/RuoYi-Cloud` | 04 只用来打印提示；WSL 下自动找 `/mnt/d/projects/RuoYi-Cloud` |
| `VSCODE_DEB_URL` / `WECHAT_DEB_URL` / `FLCLASH_DEB_URL` | 空 | 覆盖默认下载地址；GitHub 不通时给 FlClash 指个本地/镜像 deb |
| `ZED_TARBALL_URL` / `OPENCODE_TARBALL_URL` | 空 | 覆盖 Zed / opencode 的默认安装包地址（Zed 默认 `zed.dev`，opencode 默认 GitHub latest 直链，直链失败会自动走 npm 镜像） |
| `APPS_BASE` / `APPS_PLUS` | 见上表 | 应用分组 |
| `STEAM_AUTOSTART` | 0 | 0 = 脚本写一份 `Hidden=true` 屏蔽 Steam 自启；1 = 不干预 |
| `IMPORT_SOURCES` | `$SCRIPT_DIR/imports/home` | 家目录快照的根，可写多个（按顺序找） |
| `IMPORT_PATHS` | 空 | 要导入/导出的相对家目录路径，空格分隔；留空则自动识别 `.config/<app>`、`.local/share/<app>` |
| `IMPORT_SKIP` | `*cache* *Cache* logs *.log *.tmp *.lock *.pid` | 复制时排除的通配符（见第六节） |
| `VAULT_ENABLE` | 1 | 0 = 不装密库 |
| `VAULT_CIPHER` / `VAULT_MOUNT` | `~/.local/share/hide/cipher` / `~/vault` | 见第七节 |
| `VAULT_INIT` | 1 | 交互终端里问一句要不要现在建库；`run-all --yes` 时强制为 0（除非配了 `VAULT_PASSWORD`） |
| `VAULT_PASSWORD` | `777` | 建库密码。留空 = 交互输入（不落盘）；填了 = 无人值守建库，忽略 `VAULT_INIT` |
| `VAULT_MASTERKEY_FILE` | `~/.config/hide/masterkey.txt` | 无人值守建库时 Masterkey 存这里（600）；留空 = 不落盘，只打日志 |

---

## 六、软件配置初始化（05）

### 目录规划：`imports/home` 就是 `~` 的镜像

不再用「目录名 → 猜路径」的映射，直接按家目录结构存：

```
imports/
├── home/                              # ← 家目录快照
│   ├── .local/share/com.dbx.app/      #   → ~/.local/share/com.dbx.app
│   │   └── dbx.db
│   └── .config/zed/                   #   → ~/.config/zed
│       └── settings.json
└── manifest.txt                       # --export 每次追加：路径、主机、时间、文件数、体积
```

**放数据就一步**：把整个目录按同样的相对路径拷进 `imports/home/`，例如

```bash
cp -a ~/.local/share/com.dbx.app  ~/projects/linux/debian-init/imports/home/.local/share/
cp -a ~/.config/zed               ~/projects/linux/debian-init/imports/home/.config/
```

路径清单可以写在 `config.env` 的 `IMPORT_PATHS`（相对家目录，空格分隔）；不写也行，脚本会自动识别 `imports/home/.config/<app>` 和 `imports/home/.local/share/<app>` 这两类。

### 导入（新机初始化）

```bash
./05-imports.sh                    # 按 IMPORT_PATHS 或自动识别
./05-imports.sh .config/zed        # 只导一个路径
./05-imports.sh --list             # 看快照里有什么、本机有没有
```

- 已与快照一致则跳过；不一致**以快照为准直接覆盖**，不备份、不留副本（要保留现场就先自己 `--export` 回快照）；
- 复制后清 `desktop.ini` / `Thumbs.db` / `*:Zone.Identifier`，并 `chmod -R u+rwX,go-rwx`；
- `IMPORT_SKIP`（默认 `*cache* *Cache* logs *.log *.tmp *.lock *.pid`）会剔除缓存、日志、锁；**别把 `*-wal`/`*-shm` 加进去**，SQLite 未 checkpoint 的数据在里面。

### 反向导出（生成快照）

```bash
./05-imports.sh --export .local/share/com.dbx.app .config/zed
```

从 `~` 收回仓库，自动删缓存/日志/锁/socket，`-wal`/`-shm` 保留并提醒「先退出应用再导一次」；出现 `*token*`/`*secret*`/`*.pem` 会提示「会进 git」。每个路径追加一行到 `imports/manifest.txt`。

流程固定为：**配好的 Debian 机器上 `--export` → 提交 `imports/home` → 新机跑 `05-imports.sh`**，全程不碰 Windows 侧的目录。

### 各应用的路径（Debian 实测）

| 应用 | 家目录相对路径 | 值得进快照 | 别进 |
| --- | --- | --- | --- |
| DBX | `.local/share/com.dbx.app`（Tauri 的 XDG data，不是 `.config`） | `dbx.db`（+ `-wal`/`-shm`，退出应用后再导） | `WebKitCache`、`localstorage`、`databases/indexeddb`、`database-backups/*.lease`、`mcp-*-port`、`hsts-storage.sqlite` |
| Zed | `.config/zed` | `settings.json`、`AGENTS.md`、`themes/` | 其余都是缓存 |
| VS Code（`code-vault`） | `vault/.vscode/user-data/User` | `settings.json`、`keybindings.json`、`snippets/` | `workspaceStorage`、`globalStorage`、`Cache`、`extensions` |
| opencode（`opencode-vault`） | `vault/.opencode` | 不建议进快照 | 会话/登录态和密钥绑定，重登更省事 |

`vault/` 开头的路径要先 `hide` 挂载，否则 `--export` 会提示「不存在」。密库里的数据是**明文**导出的，`imports/home/vault/...` 提交前确认没有密码/token。

---

## 七、加密密库（06 / gocryptfs）

### 为什么放家目录

```
~/.local/share/hide/cipher   密文（700，文件名全是乱码，gocryptfs.conf 在这）
~/vault                      明文挂载点（700，卸载后是空目录）
```

数据跟着用户走：备份只拷密文目录，挂载/卸载不需要 root，也不占系统目录（系统升级、清理、快照都不会碰它）。

### 装了什么

- `gocryptfs` + `fuse3`（非 root 挂载 FUSE 靠 `fusermount3`）。
- `~/.local/bin/hide`（源码是 `lib/hide.sh`，每次跑 06 都覆盖安装，保证命令与仓库同版本）。
- `~/.config/hide/config`（600）：只存两个路径，改路径改 `config.env` 重跑 06，命令里没有写死路径。

### 怎么用

```bash
hide init        # 首次建库：设密码，打印 Masterkey —— 抄到密码管理器/纸上
hide init -n     # 只建库不挂载（脚本用的就是这个）
hide             # 挂载（前台运行，Ctrl-C / 关终端 = 卸载）
hide -u          # 卸载
hide st          # 状态 + 密文占用
hide passwd      # 改密码（先卸载）
hide check       # gocryptfs -fsck 完整性检查（先卸载）
hide path        # 打印两个路径
```

**Masterkey 不落盘、密码不落盘**，这是刻意的：所以**不做开机自动挂载**。自动挂载就得把密码或 keyfile 存在磁盘上，等于把加密的意义抹掉。要常驻就把 `hide` 挂在 tmux/screen 里；关机/重启后重新 `hide` 输密码即可。

### 让 VS Code / opencode / 视频 的数据落在密库

`~/vault` 挂载好之后，用这三个封装脚本启动，数据就不会散在家目录：

```bash
hide &            # 先在另一个终端挂载，别关
code-vault        # VS Code：user-data / 扩展 都在 ~/vault/.vscode
opencode-vault    # opencode：config/data/state/cache 都在 ~/vault/.opencode，cwd 是 ~/vault/work/opencode
video-vault       # 视频（Totem）：data/cache/state 在 ~/vault/.video
```

三个脚本都先检查 `mountpoint ~/vault`，没挂载就直接退出并提示先 `hide`——不会悄悄写到明文家目录。`code-vault` 额外把 `--user-data-dir`、`--extensions-dir` 指进密库，`opencode-vault` 则重设 `XDG_CONFIG_HOME`/`XDG_DATA_HOME`/`XDG_STATE_HOME`/`XDG_CACHE_HOME`，`video-vault` 重设 `XDG_DATA_HOME`/`XDG_CACHE_HOME`/`XDG_STATE_HOME`（媒体库索引 grilo 数据库、播放状态、着色器缓存都进密库）。密库卸载后这些数据随明文一起消失，只留在密文里。

`video-vault` 的边界要说清楚：Totem 的偏好（音量、窗口尺寸，走 `org.gnome.totem` 的 dconf 键）由 dconf 守护进程统一写 `~/.config/dconf/user`，改 `XDG_CONFIG_HOME` 拦不住，这部分仍是明文，但里面没有文件名和播放历史。另外它也会照常往全局的 `~/.local/share/recently-used.xbel` 记一条最近打开——那是 GTK 全局记录，要彻底隔离得连 `HOME` 一起重定向，不值得。

`video` 项还会在应用列表里加一个「视频（密库）」菜单项（`Exec=video-vault %U`），原来的「视频」保持原样不动。

建库有三种走法：`VAULT_PASSWORD` 留空且 `VAULT_INIT=1` 时，06 在建完目录后问一句「现在初始化？」，答 Y 就走 `hide init --no-mount`（不挂载、不阻塞），初始化前先提示「Masterkey 不要截图/录屏/保存终端输出」，打印完还会停住等你确认抄好；非交互（管道、重定向）和 `run-all --yes` 直接跳过，跑完手动 `hide init`。

`VAULT_PASSWORD` 填了值（默认就是 `777`）则走无人值守：06 把密码写进一个 600 的临时文件，用 `gocryptfs -init -passfile` 建库，用完立刻删文件，密码不打印也不进日志；Masterkey 写到 `VAULT_MASTERKEY_FILE`（默认 `~/.config/hide/masterkey.txt`，600），抄进密码管理器后建议删掉。密码明文留在 `config.env` 里，只适合测试机——真要保密就把 `VAULT_PASSWORD` 留空，装完手动 `hide init`。

### Steam 自启为什么不是「只能手动关」

Steam 的自启就是 `~/.config/autostart/steam.desktop` 这一个文件，`STEAM_AUTOSTART=0`（默认）时 03-apps-plus 会写一份：

```
[Desktop Entry]
Type=Application
Name=Steam
Exec=steam -silent
Hidden=true
X-GNOME-Autostart-enabled=false
```

桌面环境（Plasma、GNOME 都）认 `Hidden=true`，等于替你在「设置 - 界面 - Run Steam when my computer starts」里取消勾选，不需要手动点。`STEAM_AUTOSTART=1` 则删掉这份屏蔽项，把选择权交回 Steam。

注意：Steam 客户端**自己重写**这个文件时（比如你在它设置里又勾上），屏蔽会失效，重跑一次 `03-apps-plus.sh` 即可恢复。

---

## 八、装完多出来的「桌面工具」

Plasma 的组件是按模块装进来的，下面这些不用额外折腾，装完就在菜单里：

| 你看到的 | 实际是 | 从哪来 |
| --- | --- | --- |
| 系统监视器 | `plasma-systemmonitor` | 随 Plasma 一起装，替代 `htop`（进程查看用它就够） |
| 截图 | `spectacle`（新版本包名 `kde-spectacle`） | 02 里的 `apt_install_optional`，装不上只警告，可在 Discover 里补 |
| 软件中心（Discover） | `plasma-discover` | 随 `kde-plasma-desktop` 进来；只用 apt 的话可以 `sudo apt remove plasma-discover` |
| 分区管理器 | `partitionmanager`（KDE Partition Manager） | 随 Plasma 组件进来，动分区前记得先 `timeshift` 快照 |

想精简就从 02 的安装列表里去掉对应项（例如不想要 GTK 主题同步就去掉 `kde-config-gtk-style`），不影响其他步骤。

---

## 九、日志、缓存与重跑

- 日志：仓库下的 `logs/<脚本名>-<YYYYmmdd-HHMMSS>-<pid>.log`，终端输出同时进日志（`tee`）。每次运行文件名都不同，重跑不会截断上一份；`logs/` 已在 `.gitignore` 里。
- 缓存：仓库下的 `cache/`，放 GitHub 下来的 deb、`rustup-init`、SDKMAN zip 等。删掉就等于重下。
- 临时文件：仓库下的 `tmp/run-XXXXXX/`，每次运行独立一个，退出自动删；`tmp/` 也在 `.gitignore` 里。
- 重跑：所有脚本都可重复执行。已装的包 `apt` 自己跳过；`.bashrc` 用 `ensure_line` 只追加缺的行，`/etc/environment` 用 `ensure_kv` 按 key 改写；05 按文件合并覆盖；06 每次重写 `~/.config/hide/config`；密库已有 `gocryptfs.conf` 就不重建。
- 想强制重下：`FORCE_DOWNLOAD=1 ./03-apps-plus.sh`。

---

## 十、网络现状与失败处理

实测（2026-12，公司网络）：

- 可用：阿里云、中科大镜像；`dldir1.qq.com`（微信）。
- 不可用：清华源（403）、`deb.debian.org`、`packages.microsoft.com`、`api.sdkman.io`。

所以：

- APT 默认先试阿里/中科大，官方源放最后。
- VS Code 优先走 `update.code.visualstudio.com` 直链，失败才退微软 APT 源。
- SDKMAN 走官方 zip 解压，避免依赖 `api.sdkman.io`；但 `sdk install java` 仍要访问 api，不通时只警告、不装半套 JDK——挂代理后重跑 `01-base.sh` 即可。
- GitHub API 匿名 60 次/小时，装一圈应用容易撞限流，建议配 `GITHUB_TOKEN`。

单步失败不影响后续：`lib/apps.sh` 每个应用 `run_step` 包一层，失败记进汇总，脚本最后返回非 0；`run-all.sh` / `run-wsl-all.sh` 会继续跑后面的脚本，最后统一报「哪些脚本有失败项」。

---

## 十一、目录结构

```
debian-init/
├── 00-preseed.sh           从 config.env 生成自动安装应答文件
├── preseed.cfg             生成物（含密码，600；制作安装介质用）
├── 01-base.sh              基础环境
├── 02-desktop.sh           KDE Plasma + SDDM + 中文输入法
├── 03-apps.sh              base 组应用入口
├── 03-apps-plus.sh         plus 组应用入口
├── 04-docker.sh            Docker + RuoYi 中间件镜像
├── 05-imports.sh           软件配置导入
├── 06-vault.sh             gocryptfs 加密密库
├── 07-steam.sh             补完 Steam 客户端 bootstrap
├── 08-kde-settings.sh      KDE 偏好套用/导出
├── 09-kvm.sh               KVM / libvirt / virt-manager
├── run-all.sh              全流程（--no-desktop 跳 02/plus/07/08/09）
├── run-wsl-all.sh          WSL 入口 = run-all.sh --no-desktop
├── config.env              所有可调项（带注释）
├── lib/
│   ├── common.sh           日志 / sudo / apt / 下载 / GitHub
│   ├── apps.sh             应用安装函数库
│   ├── kvm.sh              KVM 安装与体检
│   └── hide.sh             hide 命令源码
├── wrappers/               密库启动器（code-vault / opencode-vault / video-vault）
├── desktop/
│   └── kde-settings.env    KDE 偏好基线（08 读它）
├── debs/                   放本地 deb，03 会顺带装
├── cache/                  脚本自动下载的 deb/zip（运行后生成）
├── tmp/                    每次运行的临时文件（运行后生成，退出自动删）
├── logs/                   运行日志（运行后生成，每次一份）
├── imports/                放要导入的 App 配置目录
│   └── README.md           什么值得导入 / 什么别带
└── README.md               本文件
```
