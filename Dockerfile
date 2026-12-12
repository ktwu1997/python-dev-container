# syntax=docker/dockerfile:1.7
#
# 映像瘦身重點（相對舊版 python:3.11 full）：
#   - base 改 python:3.11-slim-trixie（Debian 13，與舊版 python:3.11 full 同一代），只補實際需要的編譯 header（-dev 套件）。
#   - 移除 root 專用的 rustup（~1.3GB）與 root 專用的原生 Claude Code：SSH 使用者
#     讀不到 /root，這兩份從來沒被用到；使用者的 rust / claude 在持久化家目錄裡。
#   - uv 直接從官方 image 複製單一執行檔（全系統可用）。
#   - apt / npm 用 BuildKit cache mount：重建時不重新下載，也不留在映像層裡。
FROM python:3.11-slim-trixie

ARG DEBIAN_FRONTEND=noninteractive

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
    tmux \
    mosh \
    # 好用的 CLI：模糊搜尋（Ctrl-R）、快速 find（跳目錄用既有的 zsh-z 外掛 `z`）
    fzf \
    fd-find \
    # SSH server and sudo
    openssh-server \
    sudo \
    # Timezone data for Asia/Taipei (used by p10k time segment via TZ in .zshenv)
    tzdata \
    # Locale data（mosh-server 需要可用的 UTF-8 native locale，如 en_US.UTF-8）
    locales \
    && ln -sf /usr/bin/fdfind /usr/local/bin/fd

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
COPY config/scripts/ssh-setup.sh /usr/local/bin/ssh-setup
COPY config/scripts/test-ssh.sh /usr/local/bin/test-ssh
COPY config/scripts/test-python-env.sh /usr/local/bin/test-python-env
COPY config/scripts/safe-zsh-init.sh /usr/local/bin/safe-zsh-init
RUN chmod +x /usr/local/bin/env-check /usr/local/bin/fallback-shell /usr/local/bin/ssh-setup /usr/local/bin/test-ssh /usr/local/bin/test-python-env /usr/local/bin/safe-zsh-init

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

# Install Node.js 22（codex 以 npm 安裝、MCP server 常用 npx）
RUN --mount=type=cache,target=/var/cache/apt,sharing=locked \
    --mount=type=cache,target=/var/lib/apt,sharing=locked \
    curl -fsSL https://deb.nodesource.com/setup_22.x | bash - && \
    apt-get install -y --no-install-recommends nodejs

# 個人額外 apt 套件（預設不裝）：在 .env 設 EXTRA_APT_PACKAGES="postgresql-17 ..."，
# 有用到才加，共用映像保持精簡；寫進映像後重建容器也不會消失。
# 清單裡有 gh 時，改從 GitHub 官方 apt 來源安裝（Debian 收錄的版本落後很多）。
ARG EXTRA_APT_PACKAGES=""
RUN --mount=type=cache,target=/var/cache/apt,sharing=locked \
    --mount=type=cache,target=/var/lib/apt,sharing=locked \
    if printf ' %s ' $EXTRA_APT_PACKAGES | grep -q ' gh '; then \
      mkdir -p -m 755 /etc/apt/keyrings && \
      curl -fsSL https://cli.github.com/packages/githubcli-archive-keyring.gpg \
        -o /etc/apt/keyrings/githubcli-archive-keyring.gpg && \
      chmod go+r /etc/apt/keyrings/githubcli-archive-keyring.gpg && \
      echo "deb [arch=$(dpkg --print-architecture) signed-by=/etc/apt/keyrings/githubcli-archive-keyring.gpg] https://cli.github.com/packages stable main" \
        > /etc/apt/sources.list.d/github-cli.list; \
    fi && \
    if [ -n "$EXTRA_APT_PACKAGES" ]; then \
      apt-get update && apt-get install -y --no-install-recommends $EXTRA_APT_PACKAGES; \
    fi

# AI CLI（claude / codex / agy）不裝進映像：需要的人自行安裝官方原生版到 ~/.local/bin，
# 隨家目錄持久化、自行更新。

# Setup GitHub SSH host key & fix git credential helper for HTTPS
RUN mkdir -p /root/.ssh && \
    ssh-keyscan github.com >> /root/.ssh/known_hosts 2>/dev/null && \
    git config --global credential.helper store

# Create SSH directory and configure sudo
RUN mkdir -p /var/run/sshd && \
    echo '%sudo ALL=(ALL) NOPASSWD:ALL' >> /etc/sudoers

# Expose SSH port
EXPOSE 22

WORKDIR /workspace

# Ensure /workspace directory has proper permissions
RUN chmod 755 /workspace

# Create startup script that switches to non-root user after init
RUN cat > /usr/local/bin/docker-entrypoint.sh <<'SCRIPT'
#!/bin/bash
# 固定 machine-id：容器每次重建都會換新的 /etc/machine-id，herdr 等工具會把它當成
# 另一台機器。第一次啟動時存到 /persistent，之後每次啟動還原同一個值。
if [ -d /persistent ]; then
    if [ -s /persistent/machine-id ]; then
        cp /persistent/machine-id /etc/machine-id
    elif [ -s /etc/machine-id ]; then
        cp /etc/machine-id /persistent/machine-id
    fi
fi

# Run SSH setup as root (creates user, starts sshd)
ssh-setup

# /persistent 的頂層目錄由主機帳號建立，容器使用者無權在裡面建暫存檔，
# Claude 寫 ~/.claude.json（指向 /persistent）會失敗。只改頂層，不遞迴。
if [ -d /persistent ] && [ -n "$SSH_USER" ] && id "$SSH_USER" &>/dev/null; then
    chown "$SSH_USER:$SSH_USER" /persistent
fi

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
