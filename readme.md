# Python Development Environment

A clean Python development container with ZSH, Powerlevel10k, and essential development tools.

> [!CAUTION]
> **一次性提醒（tidc30 換新版 container 前必讀，搬完後可刪掉這段）**
>
> - 新版 compose 會把整個家目錄和 `/tmp` 掛到主機上。舊 container 的家目錄（對話紀錄、
>   affstack 資料庫 `~/personal/data`）**只存在 container 裡，沒有掛到主機**。
> - **不要**在舊資料夾 `/home/tsung/dev-container` 直接 `git pull` 後跑
>   `docker compose up --build`：`OWNER_NAME` 沒改，container 名稱相同，compose 會砍掉舊
>   container 用新版重建，裡面的資料會一起消失。
> - 安全做法：
>   1. 在**另一個資料夾** clone 新版，`.env` 設**不同的** `OWNER_NAME` 和 `SSH_PORT`，起新 container。
>   2. 在舊 container 跑 `tools/migrate-to.sh` 把資料搬過去（先 dry-run，再 `--go`）。
>   3. 在新 container 確認對話、資料庫都正常後，才停掉或刪除舊 container。

## ✨ Features

- **Python 3.11** with uv package manager
- **ZSH** with Oh My Zsh and Powerlevel10k theme
- **Development Tools**: ripgrep, bat, btop, yq, jq
- **Enhanced Terminal**: Auto-suggestions, syntax highlighting, smart directory jumping

## 🚀 Quick Start

```bash
# Copy environment configuration
cp .env.example .env

# Customize your configuration in .env file
# Edit DEVBOX_ROOT, SSH_PORT, SSH_USER, SSH_PASSWORD as needed

# Build and start
docker compose up -d --build

# Enter development environment
docker compose exec python-dev zsh

# Configure Powerlevel10k theme (first time setup)
p10k configure

# Check environment health
docker compose exec python-dev env-check
```

## 🔐 SSH Access

The container automatically starts SSH service with configurable credentials:

### Configuration

First, copy the example environment file and customize it:

```bash
cp .env.example .env
```

Edit `.env` file to configure your environment:

```bash
# Host paths - one root, fixed sub-directories (see「兩台機器的目錄規劃」)
DEVBOX_ROOT=~/devbox

# SSH Configuration
SSH_PORT=2222           # External SSH port
SSH_USER=developer      # SSH username  
SSH_PASSWORD=dev123456  # SSH password (change this!)
```

### Connect via SSH

```bash
# Connect to container via SSH
ssh -p 2222 developer@localhost

# Test SSH connection
docker compose exec python-dev test-ssh
```

The SSH user has full sudo privileges within the container.

## 🛠️ Available Tools & Enhanced Aliases

### Enhanced Command Aliases

- `cat` → `bat` - Syntax highlighting & line numbers
- `grep` → `rg` - Faster search with better output
- `top` → `btop` - Modern system monitor
- `pip` → `uv pip` - Faster package manager
- `pip3` → `uv pip` - Faster package manager

### Additional Tools

- `vim` - Text editor
- `yq` - YAML/JSON processor
- `jq` - JSON processor
- Standard `ls` aliases: `ll`, `la`, `l`

### Accessing Original Commands

If you need the original command behavior:

```bash
command cat file.txt    # Use original cat
command grep pattern    # Use original grep
command top            # Use original top
```

## ⚡ Powerlevel10k Configuration

### First Time Setup

When you first enter the container, run the configuration wizard:

```bash
p10k configure
```

This interactive wizard will help you:

- Choose your preferred prompt style
- Configure icons and symbols
- Set up Git integration
- Customize colors and layout

### Reconfigure Anytime

You can reconfigure your prompt at any time:

```bash
p10k configure    # Run configuration wizard again
```

### Manual Configuration

The configuration is stored in `~/.p10k.zsh`. You can:

- Edit this file directly for advanced customization
- Backup your configuration for reuse
- Share configurations between containers

## 🤖 AI Tooling & Persistence

`claude`、`codex`、`agy` are **not part of the image**. Install the official native builds
yourself; they go into `~/.local/bin`, persist with the home directory, and self-update:

```bash
curl -fsSL https://claude.ai/install.sh | bash                    # Claude Code
npm install -g --prefix ~/.local @openai/codex                    # Codex CLI
curl -fsSL https://antigravity.google/cli/install.sh | bash       # Antigravity (agy)
```

Claude plugins and skills are installed by `agent-charter/install.sh` from its manifests,
not by this image.

State survives container rebuilds/recreates through **one** host directory bind-mounted at
`/persistent` (host path `$DEVBOX_ROOT/persist`, or `PERSIST_HOME_DIR` in `.env` to override).
每次啟動時，`ssh-setup.sh` 會把下列資料還原到 SSH 使用者的家目錄：

| 持久項目 | 機制 | 內容 |
|---|---|---|
| SSH host keys    | `/persistent/ssh_host_keys` | 容器重建後 host key 不變（不再每次跳指紋警告） |
| SSH private keys | 從 `/persistent/.ssh` 複製 | 家目錄的 `~/.ssh` 私鑰 |
| Claude 對話/resume | symlink → `/persistent` | `~/.claude/projects`、`todos`、`history.jsonl`、`~/.claude.json`（`claude --resume` 讀這裡） |
| Codex CLI        | symlink → `/persistent` | 整個 `~/.codex`（sessions、history、config、auth） |

SSH 登入為**僅金鑰**（不開密碼、不開 root）：你在 `config/authorized_keys` 維護的用戶端
公鑰清單會掛載到 `/tmp/authorized_keys`，並套用到 `~/.ssh/authorized_keys`。

> **首次設定**：設好 `DEVBOX_ROOT` 即可（空目錄會在首次啟動時自動建立內容）。
> 若要沿用既有容器的資料，在第一次 `docker compose up` 前，把 `~/.ssh`、`~/.claude/projects`、
> `~/.claude.json`、`~/.codex` 複製進那個目錄。

## 🗂 兩台機器的目錄規劃（本機 Mac + server）

兩台機器用同一份 compose，`.env` 只差 `DEVBOX_ROOT`（和 `OWNER_NAME`、`SSH_PORT`、資源上限）。
主機上的目錄結構固定，容器內路徑兩邊完全相同：

```
$DEVBOX_ROOT/            Mac: ~/devbox        server: /srv/devbox
├── workspace/   -> /workspace          專案，各自 git clone，靠 git push/pull 同步
├── home/        -> /home/$SSH_USER     家目錄：Claude/Codex 對話、工具、cache（每台各一份）
├── tmp/         -> /tmp                session scratchpad（每台各一份）
├── persist/     -> /persistent         SSH 私鑰、host keys
└── obsidian/    -> /workspace/obsidian Mac 可用 OBSIDIAN_VAULT_DIR 改指 iCloud
```

規則：

- **程式碼只用 git 同步**，不要用 rsync/iCloud/Syncthing 同步整個 `workspace/`：`.venv`、
  `node_modules`、`target/` 是各平台各自建的（Mac 是 arm64，server 多半是 amd64）。
- **資料庫等持久資料不放在 `target/`、`build/` 這類可重建目錄底下**，放 `workspace/<專案>-data/`，
  並各自設定備份。
- **家目錄每台各一份**，不要即時雙向同步（Claude/Codex 會同時寫，會衝突）。要把某台的對話搬到
  另一台，用 `tools/migrate-to.sh`。
- 專案內的路徑一律寫容器內路徑（`/workspace/...`、`~/...`），不要寫主機路徑。
- Mac 的 APFS 預設不分大小寫；遇到只差大小寫的檔名的 repo 會出問題。需要時把 `DEVBOX_ROOT`
  放在分大小寫的 APFS volume。

## 🏠 家目錄與 /tmp 持久化、搬到新容器

`$DEVBOX_ROOT/home`（整個 `/home/$SSH_USER`）與 `$DEVBOX_ROOT/tmp`（`/tmp`）都掛在主機上，
容器重建後專案、Claude/Codex 對話與 `--resume`、scratchpad、hc 狀態、工具全部原樣保留。
`ssh-setup` 偵測到既有家目錄（有 `.devcontainer-initialized` 或 `.zshrc`）時只建帳號、沿用原 UID，不覆寫任何檔案。

從舊容器搬到新容器（新容器先用新版 compose 起好、能 ssh 進去）：

```bash
# 在舊容器內
tools/migrate-to.sh -p <新容器ssh port> tsung@<新主機>          # dry-run，看會搬多少
tools/migrate-to.sh -p <port> tsung@<新主機> --go               # 第一次：服務照跑
# 停掉資料庫/備份/錄製等長駐服務後
tools/migrate-to.sh -p <port> tsung@<新主機> --go               # 第二次：只傳差異，資料一致
# 新容器在另一台主機時加 --with-workspace；不想搬可重建快取加 --skip-caches
```

**/tmp 清理**：/tmp 不再因重建清空，定期清掉舊的驗證暫存，例如
`find /tmp -maxdepth 1 -mtime +14 -name '*verify*' -exec rm -rf {} +`（刪除前先確認內容）。

## 🔌 從本機連到容器內任何服務（tools/devfwd）

容器內服務常只綁 `127.0.0.1`，compose 的 `ports:` 連不到，也不可能預先列出所有 port。
在**你的本機**執行（macOS / Linux 皆可）：

```bash
# ~/.ssh/config
Host devbox
  HostName <主機IP或名稱>
  Port 2222
  User tsung

tools/devfwd devbox
#   + http://localhost:5173  →  容器 127.0.0.1:5173  (node)
#   + http://localhost:8000  →  容器 127.0.0.1:8000  (python3)
```

容器內新開的服務 2 秒內自動出現在本機 `localhost`，停掉就自動移除；本機 port 被佔用時改用 port+10000。
轉發只綁本機 127.0.0.1，不會開放給區網其他人。Linux 主機也可疊 `docker-compose.hostnet.yml`
讓綁 `0.0.0.0` 的服務直接出現在主機上。

## 🎮 GPU

| 主機 | 指令 | 容器內可用 |
|---|---|---|
| Linux + NVIDIA | `docker compose -f docker-compose.yml -f docker-compose.gpu.yml up -d --build` | CUDA（PyTorch、TensorFlow、nvidia-smi） |
| tidc（NVIDIA + HDD） | `.env` 設 `COMPOSE_FILE` 與 `HDD_DIR` 後 `docker compose up -d --build` | CUDA，另有 HDD 掛在 `/hdd` |
| Mac / 無 GPU | `docker compose up -d --build` | CPU |

Linux 容器無法使用 Apple GPU（Metal）。

tidc 版本的 `.env` 設定見 `.env.example` 的「tidc 主機」段。`/hdd` 放資料集、模型權重、備份等大檔；
DB 與 venv 留在 `/workspace`（SSD），HDD 隨機讀寫太慢。

## 🧰 映像內附的 CLI

`rg`、`fd`、`fzf`（Ctrl-R 模糊搜尋歷史）、`z 專案名`（zsh-z，跳常用目錄）、`bat`、`btop`、`ncdu`（找大檔）、
`jq`/`yq`、`tmux`、`mosh`、`uv`、`rsync`。

## 📁 Project Structure

```
├── Dockerfile              # Container definition
├── docker-compose.yml      # Service configuration (base, no GPU)
├── docker-compose.gpu.yml  # GPU override (NVIDIA Linux hosts only)
├── docker-compose.hostnet.yml    # Host network override（Linux 主機）
├── docker-compose.tidc.yml # tidc 主機：疊在 GPU 上，多掛 HDD 到 /hdd
├── tools/
│   ├── devfwd              # 本機執行：自動轉發容器內所有 LISTEN port
│   └── migrate-to.sh       # 舊容器執行：家目錄、/persistent、/tmp 搬到新容器
├── config/
│   ├── zsh/                # ZSH configuration
│   ├── tmux/               # tmux configuration
│   ├── authorized_keys.example  # 公鑰清單範本（複製成 authorized_keys 使用）
│   └── scripts/            # Utility scripts
└── README.md
```

## 📋 Utility Commands

- `env-check` - Environment health check
- `fallback-shell` - Basic shell if ZSH fails
- `test-ssh` - Test SSH connection configuration
- `ssh-setup` - Initialize SSH service (runs automatically)
