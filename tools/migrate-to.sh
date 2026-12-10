#!/usr/bin/env bash
# migrate-to.sh — 在「舊容器」內執行：把家目錄、/persistent、/tmp（選擇性含 /workspace）
# 完整搬到新容器，路徑完全相同，讓 Claude Code / Codex 的對話紀錄、--resume、
# scratchpad、hc 狀態、工具與設定在新容器原樣可用。
#
# 用法：
#   tools/migrate-to.sh [選項] <user@host>
#     -p <port>          新容器的 ssh port（預設 22）
#     -i <identity>      ssh 私鑰（預設用 ~/.ssh/config / ssh-agent）
#     --with-workspace   一併搬 /workspace（新容器在「另一台主機」時才需要；
#                        同主機共用同一個 HOST_WORK_DIR 就不必）
#     --skip-caches      不搬可重建的快取（~/.cache、~/.npm/_cacache、~/.cargo/registry 等）
#     --no-tmp           不搬 /tmp（舊 /tmp 很大、多是可丟的暫存時，改為逐項手動搬）
#     --go               真的開始搬。沒有 --go 時只做 dry-run，列出會搬多少東西。
#
# 建議流程（資料一致性）：
#   1. 先 dry-run：tools/migrate-to.sh -p 2223 tsung@newhost
#   2. 第一次 --go（服務照跑，先搬大部分資料，可能要很久）
#   3. 停掉會寫資料的長駐服務（資料庫、備份、錄製、agent session），再跑一次 --go：
#      只傳差異，幾分鐘內完成，資料一致。
#   4. 新容器重新登入，啟動服務。
#
# 安全性：
#   - 只複製、不刪除來源任何東西；目的端不加 --delete，不會刪掉新容器已有的檔案。
#   - 不搬 /persistent/ssh_host_keys（新容器保留自己的 host key）與 authorized_keys
#     （新容器以自己掛載的公鑰清單為準）。

set -euo pipefail

PORT=22; IDENTITY=""; WITH_WS=0; SKIP_CACHES=0; NO_TMP=0; GO=0; TARGET=""
while [ $# -gt 0 ]; do
  case "$1" in
    -p) PORT="$2"; shift 2 ;;
    -i) IDENTITY="$2"; shift 2 ;;
    --with-workspace) WITH_WS=1; shift ;;
    --skip-caches) SKIP_CACHES=1; shift ;;
    --no-tmp) NO_TMP=1; shift ;;
    --go) GO=1; shift ;;
    -h|--help) sed -n '2,28p' "$0" | sed 's/^# \{0,1\}//'; exit 0 ;;
    -*) echo "unknown option: $1" >&2; exit 2 ;;
    *) TARGET="$1"; shift ;;
  esac
done
[ -n "$TARGET" ] || { echo "用法：$0 [-p port] [--go] <user@host>" >&2; exit 2; }

ME="$(id -un)"; MY_HOME="/home/$ME"
SSH_CMD="ssh -p $PORT -o ServerAliveInterval=15${IDENTITY:+ -i $IDENTITY}"
remote() { $SSH_CMD "$TARGET" "$@"; }

echo "== 預檢 =="
command -v rsync >/dev/null || { echo "本機缺 rsync：sudo apt-get update && sudo apt-get install -y rsync" >&2; exit 1; }
remote 'command -v rsync >/dev/null' || { echo "新容器缺 rsync（新版映像已內建；舊映像請在新容器 sudo apt-get install -y rsync）" >&2; exit 1; }
REMOTE_USER="$(remote 'id -un')"
[ "$REMOTE_USER" = "$ME" ] || { echo "新容器登入帳號是 $REMOTE_USER，必須和這裡的 $ME 相同（路徑才會一致）" >&2; exit 1; }
remote 'sudo -n true' || { echo "新容器的 $ME 需要免密碼 sudo（用來保留檔案擁有者與寫入 /persistent）" >&2; exit 1; }
# 新容器的家目錄與 /tmp 必須是主機掛載，否則搬過去的東西在容器重建時會消失
for d in "$MY_HOME" /tmp; do
  if ! remote "awk '\$5==\"$d\"' /proc/self/mountinfo | grep -q ."; then
    echo "警告：新容器的 $d 不是主機掛載（compose 沒設 HOST_HOME_DIR / HOST_TMP_DIR?）。" >&2
    echo "      搬過去可以用，但容器重建時會遺失。確定要繼續請設 MIGRATE_ALLOW_EPHEMERAL=1。" >&2
    [ "${MIGRATE_ALLOW_EPHEMERAL:-0}" = 1 ] || exit 1
  fi
done
echo "目標 $TARGET:$PORT  帳號 $ME  ✓"

# 正在寫資料的程序（資料庫等）提醒：第一次可照跑，最後一次同步前要停
LIVE="$(ps -eo comm= | grep -E '^(postgres|mysqld|mongod|redis-server|clickhouse)' | sort | uniq -c || true)"
if [ -n "$LIVE" ]; then
  echo "注意：以下資料庫程序正在執行，最後一次 --go 前請先停掉，否則資料檔可能不一致："
  echo "$LIVE" | sed 's/^/   /'
fi

RSYNC=(rsync -aHX --no-specials --no-devices --partial --info=progress2,stats2
       --rsync-path="sudo rsync" -e "$SSH_CMD")
[ "$GO" = 1 ] || RSYNC+=(--dry-run)

HOME_EXCLUDES=(--exclude=/.ssh/authorized_keys)
if [ "$SKIP_CACHES" = 1 ]; then
  HOME_EXCLUDES+=(--exclude=/.cache/ --exclude=/.npm/_cacache/ --exclude=/.cargo/registry/
                  --exclude=/.cargo/git/ --exclude=/.local/share/pnpm/store/ --exclude=/.bun/install/cache/
                  --exclude=/.local/share/Trash/)
fi

PARTIAL=0
run_seg() {  # 名稱 來源 目的 [rsync 參數...]
  local name="$1" src="$2" dst="$3"; shift 3
  echo; echo "== $name：$src → $TARGET:$dst =="
  local rc=0
  "${RSYNC[@]}" "$@" "$src" "$TARGET:$dst" || rc=$?
  case $rc in
    0) echo "✓ $name 完成" ;;
    23|24) echo "△ $name 完成，但有檔案讀不到或搬移中消失（rc=$rc，見上方訊息）"; PARTIAL=1 ;;
    *) echo "✗ $name 失敗（rc=$rc）"; exit "$rc" ;;
  esac
}

run_seg "家目錄" "$MY_HOME/" "$MY_HOME/" "${HOME_EXCLUDES[@]}"
if [ -d /persistent ]; then
  run_seg "/persistent" "/persistent/" "/persistent/" --exclude=/ssh_host_keys/
fi
[ "$NO_TMP" = 1 ] || run_seg "/tmp" "/tmp/" "/tmp/" \
        --exclude=/authorized_keys --exclude=/host_ssh_key.pub --exclude=/.X11-unix/ --exclude=/cc-socks/
if [ "$WITH_WS" = 1 ]; then
  run_seg "/workspace" "/workspace/" "/workspace/" --exclude=/obsidian/
fi

echo
if [ "$GO" = 1 ]; then
  [ "$PARTIAL" = 1 ] && echo "部分檔案略過，見上方 △ 訊息。"
  echo "搬移完成。下一步："
  echo "  1. 在新容器重新登入（ssh -p $PORT $TARGET），確認 claude --resume 看得到舊對話"
  echo "  2. 重新啟動長駐服務（hc run … 的資料庫、備份、錄製等）"
else
  echo "以上是 dry-run（沒有真的傳輸）。確認無誤後加 --go 執行。"
fi
