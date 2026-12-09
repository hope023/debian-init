# imports — 家目录快照（初始化基线）

这里的 `home/` 是 **`~` 的镜像**：目录结构和家目录一一对应，不再靠「名字=路径」去猜。
数据只从 Debian 这台机器自己导出，不搬 Windows 侧的目录。

```
imports/
├── home/                              # ← 家目录快照，路径与 ~ 完全对应
│   ├── .local/share/com.dbx.app/      #   → ~/.local/share/com.dbx.app
│   │   └── dbx.db
│   └── .config/zed/                   #   → ~/.config/zed
│       └── settings.json
└── manifest.txt                       # 每次 --export 追加一行：路径、主机、时间、文件数、体积
```

## 放数据：两步

1. 从虚拟机/旧机把**整个目录**拷到对应的相对路径下，比如：

```bash
# 在 Debian 里执行（或从主机 scp 到仓库的 imports/home 下）
cp -a ~/.local/share/com.dbx.app  ~/projects/linux/debian-init/imports/home/.local/share/
cp -a ~/.config/zed               ~/projects/linux/debian-init/imports/home/.config/
```

2. 让脚本知道要导哪几个路径，二选一：

- 在 `config.env` 写 `IMPORT_PATHS=".local/share/com.dbx.app .config/zed"`；
- 不写也行：脚本会自动认出 `imports/home/.config/<app>` 和 `imports/home/.local/share/<app>` 这两类。

## 反向导出（推荐这样生成快照）

```bash
./05-imports.sh --export .local/share/com.dbx.app .config/zed
```

- 从 `~` 收回仓库，自动删缓存/日志/锁/socket，`-wal`/`-shm` 保留（SQLite 里可能有没落盘的数据，会提醒先退出应用）；
- 出现 `*token*`/`*secret*`/`*.pem` 会提示「会进 git」；
- 每个路径追加一行到 `imports/manifest.txt`。

## 导入

```bash
./05-imports.sh                      # 按 IMPORT_PATHS 或自动识别
./05-imports.sh .config/zed          # 只导一个
./05-imports.sh --list               # 看快照里有什么、本机有没有
```

导入前目标已有文件时，先打 tar 备份到 `~/.local/state/debian-init/imports-backup/`，再按文件合并覆盖；复制后统一 `chmod -R u+rwX,go-rwx`。

## 各应用的路径（Debian 实测）

| 应用 | 家目录相对路径 | 值得进快照 | 别进 |
| --- | --- | --- | --- |
| DBX | `.local/share/com.dbx.app` | `dbx.db`（+ `-wal`/`-shm`，退出应用后再导） | `WebKitCache`、`localstorage`、`databases/indexeddb`、`database-backups/*.lease`、`mcp-*-port`、`hsts-storage.sqlite` |
| Zed | `.config/zed` | `settings.json`、`AGENTS.md`、`themes/` | （本来就很小，其它都是缓存） |
| VS Code（`code-vault`） | `vault/.vscode/user-data/User` | `settings.json`、`keybindings.json`、`snippets/` | `workspaceStorage`、`globalStorage`、`Cache` |
| opencode（`opencode-vault`） | `vault/.opencode` | 不建议进快照 | 会话/登录态和密钥绑定，重登更省事 |

`vault/` 开头的路径要先 `hide` 挂载，否则导出会提示「不存在」。

## 什么时候不该用快照

- 应用第一次运行会自己生成原生配置，先让它跑一次、退出，再 `--export`，快照才是干净的；
- 密库里的数据是明文导出的：确认 `imports/home/vault/...` 里没有密码/token 再提交。
