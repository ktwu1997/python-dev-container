# syntax=docker/dockerfile:1.7
#
# 映像瘦身重點（相對舊版 python:3.11 full）：
#   - base 改 python:3.11-slim-bookworm，只補實際需要的編譯 header（-dev 套件）。
#   - 移除 root 專用的 rustup（~1.3GB）與 root 專用的原生 Claude Code：SSH 使用者
#     讀不到 /root，這兩份從來沒被用到；使用者的 rust / claude 在持久化家目錄裡。
#   - uv 直接從官方 image 複製單一執行檔（全系統可用）。
#   - apt / npm 用 BuildKit cache mount：重建時不重新下載，也不留在映像層裡。
FROM python:3.11-slim-bookworm

ARG DEBIAN_FRONTEND=noninteractive
# 1 = 安裝 Mesa Vulkan（Apple GPU / Podman libkrun 路線，見 docker-compose.apple-gpu.yml）
ARG INSTALL_VULKAN=0

RUN rm -f /etc/apt/apt.conf.d/docker-clean
RUN --mount=type=cache,target=/var/cache/apt,sharing=locked \
    --mount=type=cache,target=/var/lib/apt,sharing=locked \
    apt-get update && apt-get install -y --no-install-recommends \
    # Essential build tools
    curl \
    build-essential \
    pkg-config \
    libssl-dev \
    ca-certificates \
    gnupg \
    lsb-release \
    wget \
    unzip \
    xz-utils \
    # 常見 Python 套件編譯需要的 header（full image 內建，slim 要自己補）
    libffi-dev zlib1g-dev libbz2-dev liblzma-dev libreadline-dev libsqlite3-dev \
    libpq-dev libxml2-dev libxslt1-dev libjpeg-dev libyaml-dev \
    # Development tools
    git \
    openssh-client \
    zsh \
    vim \
    less \
    file \
    procps \
    net-tools \
    # ss（tools/devfwd 用它列出容器內 LISTEN port）
    iproute2 \
    # 容器搬遷（tools/migrate-to.sh）
    rsync \
    jq \
    btop \
    ncdu \
    lftp \
    moreutils \
    tmux \
    mosh \
    # 好用的 CLI：模糊搜尋、快速 find、智慧 cd
    fzf \
    fd-find \
    zoxide \
    # SSH server and sudo
    openssh-server \
    sudo \
    # Timezone data for Asia/Taipei (used by p10k time segment via TZ in .zshenv)
    tzdata \
    # Locale data（mosh-server 需要可用的 UTF-8 native locale，如 en_US.UTF-8）
    locales \
    && ln -sf /usr/bin/fdfind /usr/local/bin/fd \
    && if [ "$INSTALL_VULKAN" = "1" ]; then \
         apt-get install -y --no-install-recommends mesa-vulkan-drivers libvulkan1 vulkan-tools; \
       fi

# 產生 en_US.UTF-8 語系。
# mosh-server 需要一個「可用的」UTF-8 native locale 才會啟動；
# mosh 客戶端會把本機 LANG=en_US.UTF-8 帶進來，容器若沒產生此語系就會啟動失敗。
RUN sed -i '/^# *en_US.UTF-8 UTF-8/s/^# *//' /etc/locale.gen && locale-gen

# Install special tools (ripgrep, bat, yq) from GitHub releases.
# - ripgrep & bat .deb names embed the version, so query the GitHub API
#   (with retries; `jq -er` fails the build LOUDLY if rate-limited instead of
#   silently producing a "download/null/..." URL like the old version did).
# - yq asset name has no version, so use the redirect-style
#   releases/latest/download URL — no API call, immune to version surprises.
# - btop is installed via apt (see the apt-get list above) to avoid the
#   GitHub 404 that hit its renamed release assets.
RUN set -eu; \
    DPKG_ARCH="$(dpkg --print-architecture)"; \
    echo "Arch: $DPKG_ARCH"; \
    RG_TAG="$(curl -sfL --retry 3 --retry-delay 2 https://api.github.com/repos/BurntSushi/ripgrep/releases/latest | jq -er .tag_name)"; \
    BAT_TAG="$(curl -sfL --retry 3 --retry-delay 2 https://api.github.com/repos/sharkdp/bat/releases/latest | jq -er .tag_name)"; \
    RG_VER="${RG_TAG#v}"; BAT_VER="${BAT_TAG#v}"; \
    echo "ripgrep ${RG_TAG} / bat ${BAT_TAG}"; \
    # ripgrep
    if [ "$DPKG_ARCH" = "arm64" ]; then \
      wget -nv -O /tmp/rg.tar.gz "https://github.com/BurntSushi/ripgrep/releases/download/${RG_TAG}/ripgrep-${RG_VER}-aarch64-unknown-linux-gnu.tar.gz"; \
      tar -xzf /tmp/rg.tar.gz -C /tmp; \
      install -m755 "/tmp/ripgrep-${RG_VER}-aarch64-unknown-linux-gnu/rg" /usr/local/bin/rg; \
      rm -rf /tmp/rg.tar.gz "/tmp/ripgrep-${RG_VER}-aarch64-unknown-linux-gnu"; \
    else \
      wget -nv -O /tmp/rg.deb "https://github.com/BurntSushi/ripgrep/releases/download/${RG_TAG}/ripgrep_${RG_VER}-1_amd64.deb"; \
      dpkg -i /tmp/rg.deb; rm /tmp/rg.deb; \
    fi; \
    # bat (.deb name = bat_<ver>_<dpkg-arch>.deb)
    wget -nv -O /tmp/bat.deb "https://github.com/sharkdp/bat/releases/download/${BAT_TAG}/bat_${BAT_VER}_${DPKG_ARCH}.deb"; \
    dpkg -i /tmp/bat.deb; rm /tmp/bat.deb; \
    # yq (single static binary)
    wget -nv -O /usr/local/bin/yq "https://github.com/mikefarah/yq/releases/latest/download/yq_linux_${DPKG_ARCH}"; \
    chmod 755 /usr/local/bin/yq

# uv：官方 image 內的單一執行檔，全系統可用（取代 root 專用的安裝腳本）
COPY --from=ghcr.io/astral-sh/uv:latest /uv /uvx /usr/local/bin/

# Copy and run tool verification script
COPY config/scripts/verify-tools.sh /tmp/verify-tools.sh
RUN chmod +x /tmp/verify-tools.sh && \
    /tmp/verify-tools.sh && \
    rm /tmp/verify-tools.sh

# Copy essential utility scripts
COPY config/scripts/env-check.sh /usr/local/bin/env-check
COPY config/scripts/fallback-shell.sh /usr/local/bin/fallback-shell
COPY config/scripts/docker-zsh-setup.sh /usr/local/bin/docker-zsh-setup
COPY config/scripts/test-terminal-output.sh /usr/local/bin/test-terminal
COPY config/scripts/ssh-setup.sh /usr/local/bin/ssh-setup
COPY config/scripts/test-ssh.sh /usr/local/bin/test-ssh
COPY config/scripts/test-python-env.sh /usr/local/bin/test-python-env
COPY config/scripts/safe-zsh-init.sh /usr/local/bin/safe-zsh-init
RUN chmod +x /usr/local/bin/env-check /usr/local/bin/fallback-shell /usr/local/bin/docker-zsh-setup /usr/local/bin/test-terminal /usr/local/bin/ssh-setup /usr/local/bin/test-ssh /usr/local/bin/test-python-env /usr/local/bin/safe-zsh-init

# Set ZSH as default shell
RUN chsh -s $(which zsh)
ENV SHELL=/bin/zsh

# Install Oh My Zsh (unattended mode) + Powerlevel10k + plugins for root
# （SSH 使用者在 ssh-setup 首次建立帳號時另裝一份到自己的家目錄）
RUN sh -c "$(curl -fsSL https://raw.github.com/ohmyzsh/ohmyzsh/master/tools/install.sh)" "" --unattended && \
    git clone --depth=1 https://github.com/romkatv/powerlevel10k.git ${ZSH_CUSTOM:-$HOME/.oh-my-zsh/custom}/themes/powerlevel10k && \
    git clone --depth=1 https://github.com/zsh-users/zsh-autosuggestions ${ZSH_CUSTOM:-~/.oh-my-zsh/custom}/plugins/zsh-autosuggestions && \
    git clone --depth=1 https://github.com/zsh-users/zsh-syntax-highlighting.git ${ZSH_CUSTOM:-~/.oh-my-zsh/custom}/plugins/zsh-syntax-highlighting && \
    git clone --depth=1 https://github.com/agkozak/zsh-z ${ZSH_CUSTOM:-~/.oh-my-zsh/custom}/plugins/zsh-z

# Copy ZSH configuration
COPY config/zsh/.zshrc /root/.zshrc
COPY config/zsh/.zshenv /root/.zshenv
COPY config/zsh/.p10k.zsh /root/.p10k.zsh

# Copy tmux configuration
COPY config/tmux/.tmux.conf /root/.tmux.conf

# Set basic environment variables
ENV LANG=C.UTF-8
ENV LC_ALL=C.UTF-8
ENV TERM=xterm-256color
# Timezone (matches TZ in config/zsh/.zshenv so non-interactive shells agree)
ENV TZ=Asia/Taipei
# Set ZSH environment variables
ENV ZSH_CUSTOM=/root/.oh-my-zsh/custom
ENV POWERLEVEL9K_DISABLE_GITSTATUS=false
# Powerlevel10k Nerd Font mode (matches POWERLEVEL9K_MODE in .p10k.zsh — host
# terminal must use a Nerd Font like MesloLGS NF for glyphs to render)
ENV POWERLEVEL9K_MODE=nerdfont-complete

# Install Node.js 22 (required for Claude Code / npm-based tooling)
RUN --mount=type=cache,target=/var/cache/apt,sharing=locked \
    --mount=type=cache,target=/var/lib/apt,sharing=locked \
    curl -fsSL https://deb.nodesource.com/setup_22.x | bash - && \
    apt-get install -y --no-install-recommends nodejs

# Install OpenAI Codex CLI + Claude Code globally (npm -g 落在 /usr/bin，所有使用者可用)。
# 原本另外用原生安裝器裝一份到 /root/.local/bin，SSH 使用者讀不到，已移除；
# SSH 使用者自己的原生 claude 在持久化家目錄的 ~/.local/bin。
RUN --mount=type=cache,target=/root/.npm \
    npm install -g @openai/codex @anthropic-ai/claude-code
ENV PATH="/root/.local/bin:$PATH"

# Install Antigravity CLI (agy) — Gemini CLI 的接班人
# gemini-cli 個人版 2026-06-18 停用，npm 套件 @google/gemini-cli 已改為官方安裝腳本
# 安裝原生 Go binary（預設落在 ~/.local/bin/agy），這裡搬到 /usr/local/bin 讓 root 與
# SSH user 都能在 PATH 取得，對齊原本 npm -g 的全域行為。
RUN curl -fsSL https://antigravity.google/cli/install.sh | bash && \
    if [ -f /root/.local/bin/agy ]; then mv /root/.local/bin/agy /usr/local/bin/agy; fi && \
    chmod +x /usr/local/bin/agy && \
    agy --version || true

# Setup GitHub SSH host key & fix git credential helper for HTTPS
RUN mkdir -p /root/.ssh && \
    ssh-keyscan github.com >> /root/.ssh/known_hosts 2>/dev/null && \
    git config --global credential.helper store

# Install Anthropic skills marketplace
RUN mkdir -p /root/.claude && \
    claude plugins marketplace add https://github.com/anthropics/skills.git

# Enable marketplace auto-update + Gemini config
RUN python3 -c "\
import json, pathlib; \
p = pathlib.Path('/root/.claude/settings.json'); \
s = json.loads(p.read_text()) if p.exists() else {}; \
s.setdefault('extraKnownMarketplaces', {}); \
[s['extraKnownMarketplaces'].setdefault(k, {}).update({'autoUpdate': True}) for k in s['extraKnownMarketplaces']]; \
s['autoUpdaterStatus'] = 'enabled'; \
p.write_text(json.dumps(s, indent=2))" && \
    mkdir -p /root/.gemini && echo '{}' > /root/.gemini/projects.json

# Create SSH directory and configure sudo
RUN mkdir -p /var/run/sshd && \
    echo '%sudo ALL=(ALL) NOPASSWD:ALL' >> /etc/sudoers

# Expose SSH port
EXPOSE 22

WORKDIR /workspace

# Ensure /workspace directory has proper permissions
RUN chmod 755 /workspace

# Create startup script that switches to non-root user after init
RUN cat > /usr/local/bin/docker-entrypoint.sh << 'SCRIPT'
#!/bin/bash
# Run SSH setup as root (creates user, starts sshd)
ssh-setup

# Switch to SSH_USER if set, so claude --dangerously-skip-permissions works
if [ -n "$SSH_USER" ] && id "$SSH_USER" &>/dev/null; then
    exec su - "$SSH_USER" -c "exec safe-zsh-init $*"
else
    exec safe-zsh-init "$@"
fi
SCRIPT

RUN chmod +x /usr/local/bin/docker-entrypoint.sh

ENTRYPOINT ["/usr/local/bin/docker-entrypoint.sh"]
CMD []
