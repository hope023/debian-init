# imports — 待导入的软件配置

把 Windows（或另一台机器）上的 App 配置目录放进这里，再由 `05-imports.sh` 拷进 Linux 家目录。

## 目录约定

目录名要和 App 在 Linux 上的配置目录名一致，默认落到 `~/.config/<目录名>`：

```
imports/
├── com.dbx.app/
├── ai.l0ng.openidea/
└── io.hoppscotch.desktop/
```

要导入哪几个，在 `config.env` 的 `IMPORT_ITEMS` 里写；目标不在 `~/.config` 时用 `名字=相对家目录的路径`（不能写绝对路径、不能带 `..`），例如 `Steam=.local/share/Steam`。

WSL 里更省事：项目本身在 `/mnt/d`，直接在资源管理器把 `D:\hope\AppData\Roaming\<目录>` 拖进来即可；也可以把 `IMPORT_SOURCES` 直接指向 `/mnt/d/hope/AppData/Roaming`，不复制。

## 行为

- 目标已存在**默认跳过**（App 跑过一次就会自己建配置，覆盖会丢 Linux 侧改动）；要强覆盖设 `IMPORT_OVERWRITE=1`，直接删掉旧目录再复制，不留备份。
- 复制完清掉 `desktop.ini`、`Thumbs.db`、`*:Zone.Identifier`，权限修回 `u+rwX`（drvfs 下一律 0777，不修等于把配置摊给全机读）。
- `IMPORT_SKIP` 里的通配符会被删掉：带 `/` 的按相对路径匹配（`*/plugins/.runtime/*`），不带的按文件名匹配（`*.zip`、`jre-*`）。残留的 `*.exe`/`*.dll`/`*.zip`/`jre-*`/`*-wal`/缓存目录会收到一条提醒。

## 什么值得导入、什么别带

整目录搬通常弊大于利：Windows 的二进制、缓存、日志、锁文件、凭据会一起进来，还可能让 App 认为配置损坏。逐项建议：

### com.dbx.app

| 值得带 | 别带 |
| --- | --- |
| `dbx.db`（连接、插件数据，SQLite） | `agent/jre-21`（Windows JRE）、`plugins/.runtime`、`plugins/.install.lock`、`*.log`、`database-backups/*.lease` |
| | `*-wal`、`*-shm`（运行时事务文件） |
| | `secret.key.bak-*`、`mcp-http-token`（凭据/备份） |

WAL/SHM 要和 `dbx.db` 一起、且**Windows 端退出 DBX 后**拷才一致；只拷 `dbx.db` 通常也能开，丢掉的是最后几条未合并事务。`secret.key` 是加密连接密码用的，若 Linux 端解不开已保存的密码，再把 `secret.key` 单独带过去试。

推荐配置：

```bash
IMPORT_ITEMS="com.dbx.app"
IMPORT_SKIP="*-wal *-shm agent/jre-* plugins/.runtime/* *.log *secret.key.bak-* mcp-http-token"
```

### ai.l0ng.openidea

| 值得带 | 别带 |
| --- | --- |
| `settings.toml`（827B，编辑器/界面设置） | `recent.json`、`.window-state.json`、`last-display.json`、`window-groups.json`（Windows 盘符路径与窗口坐标） |
| | `plugins/market-index.json`（1MB 缓存）、`plugins/grants.json` |
| | `git-credentials.json`（凭据）、`automations/*.lock`、`consoles/`、`scratches/` |

最稳的是只拷 `settings.toml`：

```bash
mkdir -p ~/.config/ai.l0ng.openidea
cp imports/ai.l0ng.openidea/settings.toml ~/.config/ai.l0ng.openidea/
```

### io.hoppscotch.desktop

基本没有可直接复用的文件：`bundles/hoppscotch.zip`（35M Windows 包）、`cache/`、`temp/`、`backup/` 都是缓存或安装物；请求集合存在浏览器存储（IndexedDB）里，跨平台不一定能读。建议用 App 自带的备份导出/账号同步，不要整目录搬。

## 更稳的流程

1. 先在 Linux 上把 App 跑一次，让它生成原生配置目录。
2. 退出 App。
3. 只把需要的数据文件覆盖进去（例如 `dbx.db` → `~/.config/com.dbx.app/dbx.db`）。
4. 或者用 `05-imports.sh`，但把 `IMPORT_SKIP` 配好，挡掉二进制与缓存。

整目录替换只适合「Linux 端还没跑过、想直接继承 Windows 配置」且你确认里面没有 Windows 专属文件的情况。
