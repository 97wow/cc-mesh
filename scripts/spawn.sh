#!/usr/bin/env bash
# spawn.sh — 自动开新 CC 窗口（交互模式常驻），零人工
# 用法: spawn.sh <role> <cwd> <prompt>
#
# v2: 杀旧实例 + 清理状态 + CC 身份环境变量 + 自动 /loop 轮询 inbox
set -euo pipefail

ROLE="${1:?用法: spawn.sh <role> <cwd> <prompt>}"
CWD="${2:?缺少工作目录}"
PROMPT="${3:?缺少启动 prompt}"

CLAUDE_BIN="${CLAUDE_BIN:-$(which claude 2>/dev/null || echo "$HOME/.local/bin/claude")}"
SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"

# mesh DB 路径：默认全局；仅 MESH_USE_PROJECT_DB=1 时才项目级
# PROJECT_ROOT 仍然记录项目路径（用于 spawn 出来的 CC 设 MESH_PROJECT_ROOT）
PROJECT_ROOT=""
_search="${CWD}"
while [ "$_search" != "/" ]; do
  if [ -f "$_search/.mesh/project.json" ]; then
    PROJECT_ROOT="$_search"
    break
  fi
  _search=$(dirname "$_search")
done
unset _search
[ -z "$PROJECT_ROOT" ] && PROJECT_ROOT="${CWD}"

if [ "${MESH_USE_PROJECT_DB:-0}" = "1" ] && [ -f "${PROJECT_ROOT}/.mesh/project.json" ]; then
  MESH_DIR="${PROJECT_ROOT}/.mesh/state"
else
  MESH_DIR="${MESH_DIR:-$HOME/.claude/mesh}"
fi

if [ ! -x "$CLAUDE_BIN" ]; then
  echo "[spawn] ERROR: claude CLI not found" >&2
  exit 1
fi

# ── 1. 杀旧实例 + 清理状态（SQLite 中同 role 的旧 agent + 锁 + 消息）─
pkill -f "CC-${ROLE}" 2>/dev/null || true
sleep 1

# 清 DB 里同 role 的旧 agent + 关联锁 + 未读消息
_SQLITE="${SQLITE_BIN:-$(command -v sqlite3)}"
if [ -n "$_SQLITE" ] && [ -f "$MESH_DIR/mesh.db" ]; then
  _ESC_ROLE=$(printf '%s' "$ROLE" | perl -pe "s/'/''/g")
  "$_SQLITE" "$MESH_DIR/mesh.db" <<SQL 2>/dev/null
PRAGMA busy_timeout=5000;
DELETE FROM locks WHERE holder_agent IN (SELECT id FROM agents WHERE role='$_ESC_ROLE');
DELETE FROM messages WHERE from_agent IN (SELECT id FROM agents WHERE role='$_ESC_ROLE')
   OR to_agent IN (SELECT id FROM agents WHERE role='$_ESC_ROLE');
DELETE FROM agents WHERE role='$_ESC_ROLE';
SQL
fi

# 顺手清旧文件系统残留（迁移期幂等，未来可以删）
rm -f "$MESH_DIR/status/${ROLE}".json "$MESH_DIR/status/${ROLE}"-*.json 2>/dev/null || true
rm -rf "$MESH_DIR/inbox/${ROLE}"-* 2>/dev/null || true
rm -f "$MESH_DIR/status/spawn_${ROLE}.pending" 2>/dev/null

# ── 2. 生成唯一 CC ID ─────────────────────────────────────────────────
CC_ID="${ROLE}-$$"

# ── 3. 写 prompt 文件（追加 /loop 轮询指令）──────────────────────────
PROMPT_DIR="$HOME/.claude/mesh/spawn_prompts"
mkdir -p "$PROMPT_DIR"
PROMPT_FILE="${PROMPT_DIR}/${ROLE}.md"

printf '%s' "$PROMPT" > "$PROMPT_FILE"
# heredoc 用 quoted，保留 $MESH_TOOLS 等运行时变量原样；__ROLE__ 占位符稍后 sed 替换
cat >> "$PROMPT_FILE" <<'MESH_INSTRUCTION'


## ⚠️ 铁律：完成主任务后必须立即执行 /loop（不执行 = 与团队断联）

完成你的主要任务后，**立即**执行下面这条 /loop（整段复制，含说明）：

```
/loop 120s 你是 CC-__ROLE__。每个周期：1) 运行 `bash $MESH_TOOLS/mesh_check.sh` 拉收件箱。2) 如果有新消息，理解消息内容并按指示干活（读文件 / 改代码 / 跑测试 / commit 都可以），不要只复述消息。3) 干完用 `bash $MESH_TOOLS/mesh_status.sh "<刚做了什么>"` 报状态；如果需要把结果回传给发起方，用 `bash $MESH_TOOLS/mesh_send.sh "<对方>" "<结果>"`。4) 如果 inbox 为空就保持待命，不要主动找活。
```

这是强制要求，不是可选项。不执行 /loop 的 CC 会被 Hub 自动判定为失联并 respawn 替换。

**Hub/PM 在派单时一句话讲清"做什么 + 做到什么程度 + 回报给谁"，例如：**
> "请在 wallpaper-backend 里加 GET /v3/feed?limit=20 端点，跑 go build 通过后 git commit，完成回报给 PM-XXXX"
而不是只发"feed 接口"三个字。

## Mesh 通讯工具

你的 CC ID 是环境变量 $MESH_CC_ID，mesh 工具在 $MESH_TOOLS 目录下。

| 操作 | 命令 |
|---|---|
| 注册身份 | `bash $MESH_TOOLS/mesh_init.sh "角色名" "当前状态"` |
| 更新状态 | `bash $MESH_TOOLS/mesh_status.sh "新状态文本"` |
| 发消息 | `bash $MESH_TOOLS/mesh_send.sh "目标CC名" "消息内容" [true=紧急]` |
| 广播 | `bash $MESH_TOOLS/mesh_broadcast.sh "消息内容"` |
| 查收件箱 | `bash $MESH_TOOLS/mesh_check.sh` |
| 看面板 | `bash $MESH_TOOLS/mesh_board.sh` |
| 锁文件 | `bash $MESH_TOOLS/mesh_lock.sh "文件路径"` |
| 解锁 | `bash $MESH_TOOLS/mesh_unlock.sh "文件路径"` |
| 看所有锁 | `bash $MESH_TOOLS/mesh_locks.sh` |

### 启动后立即做（按顺序）
1. `bash $MESH_TOOLS/mesh_init.sh "角色名" "启动中"`
2. `bash $MESH_TOOLS/mesh_board.sh`
3. `bash $MESH_TOOLS/mesh_check.sh`

### 工作中
- 每完成一步 → `mesh_status.sh` 更新
- 通知别人 → `mesh_send.sh`
- 编辑文件 → 先 `mesh_lock.sh`，完后 `mesh_unlock.sh`

### 完成后（重复：这是铁律）
立即把本文档顶部那条完整 `/loop 120s 你是 CC-__ROLE__…` 粘贴执行，不要简化成 `bash mesh_check.sh`。
MESH_INSTRUCTION

# 把 __ROLE__ 占位符替换成实际角色名（heredoc 是 quoted，不能在里面写 $ROLE）
perl -i -pe "s/__ROLE__/${ROLE}/g" "$PROMPT_FILE"

# ── 4. 写启动脚本（注入 MESH_CC_ID 环境变量）────────────────────────
LAUNCH_SCRIPT="${PROMPT_DIR}/launch_${ROLE}.sh"
cat > "$LAUNCH_SCRIPT" <<LAUNCHER
#!/usr/bin/env bash
cd '${CWD}'
export MESH_CC_ID='${CC_ID}'
export MESH_PROJECT_ROOT='${PROJECT_ROOT}'
export MESH_TOOLS='${HOME}/.claude/skills/mesh/scripts/tools'
exec '${CLAUDE_BIN}' --dangerously-skip-permissions --name 'CC-${ROLE}' "\$(cat '${PROMPT_FILE}')"
LAUNCHER
chmod +x "$LAUNCH_SCRIPT"

# ── 5. 预创建 agent 行（SQLite），让 board 立即能看到 ────────────────
mkdir -p "$MESH_DIR" 2>/dev/null
MESH_DB="$MESH_DIR/mesh.db"
SQLITE_BIN="${SQLITE_BIN:-$(command -v sqlite3)}"
if [ -n "$SQLITE_BIN" ]; then
  NOW_TS=$(date +%s)
  ESC_ID=$(printf '%s' "$CC_ID" | perl -pe "s/'/''/g")
  ESC_ROLE=$(printf '%s' "$ROLE" | perl -pe "s/'/''/g")
  ESC_PROJ=$(printf '%s' "$PROJECT_ROOT" | perl -pe "s/'/''/g")
  "$SQLITE_BIN" "$MESH_DB" <<SQL 2>/dev/null
PRAGMA busy_timeout=5000;
CREATE TABLE IF NOT EXISTS agents (
  id TEXT PRIMARY KEY, role TEXT NOT NULL, name TEXT NOT NULL,
  status TEXT NOT NULL DEFAULT '', turn INTEGER NOT NULL DEFAULT 0,
  files TEXT NOT NULL DEFAULT '[]', project_root TEXT,
  created_at INTEGER NOT NULL, updated_at INTEGER NOT NULL
);
INSERT INTO agents (id, role, name, status, turn, files, project_root, created_at, updated_at)
VALUES ('$ESC_ID', '$ESC_ROLE', '$ESC_ROLE', '初始化中', 0, '[]', '$ESC_PROJ', $NOW_TS, $NOW_TS)
ON CONFLICT(id) DO UPDATE SET status='初始化中', updated_at=$NOW_TS;
SQL
fi

# ── 6. 在终端中启动 ──────────────────────────────────────────────────
if [[ "$(uname)" == "Darwin" ]]; then
  TERM_APP="Terminal"
  if pgrep -q iTerm2 2>/dev/null; then
    TERM_APP="iTerm"
  fi

  if [ "$TERM_APP" = "iTerm" ]; then
    osascript <<APPLESCRIPT
tell application "iTerm"
  activate
  tell current window
    create tab with default profile
    tell current session
      write text "bash '${LAUNCH_SCRIPT}'"
    end tell
  end tell
end tell
APPLESCRIPT
  else
    osascript <<APPLESCRIPT
tell application "Terminal"
  activate
  do script "bash '${LAUNCH_SCRIPT}'"
end tell
APPLESCRIPT
  fi

  echo "[spawn] CC-${ROLE} (id=${CC_ID}) 已在 ${TERM_APP} 启动，工作目录: ${CWD}"

  # 记录 spawn 事件供 Mesh-Hub 验证
  printf '{"role":"%s","cc_id":"%s","cwd":"%s","ts":"%s","verified":false}' \
    "$ROLE" "$CC_ID" "$CWD" "$(date -u +%Y-%m-%dT%H:%M:%SZ)" \
    > "$MESH_DIR/status/spawn_${ROLE}.pending"
else
  # Linux: screen
  SCREEN_NAME="cc-${ROLE}"
  screen -dmS "$SCREEN_NAME" bash "$LAUNCH_SCRIPT"
  echo "[spawn] CC-${ROLE} (id=${CC_ID}) 已在 screen '${SCREEN_NAME}' 启动"
fi
