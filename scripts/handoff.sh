#!/usr/bin/env bash
# handoff.sh — 上下文交接：保护未提交代码 + mesh 传状态 + spawn 继任
# 用法: handoff.sh <cc_id> <role> <cwd> <context_summary>
# v2: 通知旧 CC 改走 SQLite messages 表，而非文件系统 inbox
set -euo pipefail

CC_ID="${1:?缺少 cc_id}"
ROLE="${2:?缺少 role}"
CWD="${3:?缺少 cwd}"
CONTEXT="${4:?缺少 context summary}"

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
. "$SCRIPT_DIR/tools/_sql.sh"

SPAWN="$SCRIPT_DIR/spawn.sh"

# ── 1. 保护未提交的代码 ──────────────────────────────────────────────
GIT_STATE=""
if [ -d "${CWD}/.git" ]; then
  cd "$CWD"
  if ! git diff --quiet 2>/dev/null || ! git diff --cached --quiet 2>/dev/null; then
    git add -u 2>/dev/null
    git commit -m "WIP: handoff from CC-${ROLE} (auto-saved before context transfer)

Co-Authored-By: Claude Opus 4.7 (1M context) <noreply@anthropic.com>" 2>/dev/null && \
    GIT_STATE="WIP commit created: $(git rev-parse --short HEAD 2>/dev/null)"
  else
    GIT_STATE="working tree clean, HEAD: $(git rev-parse --short HEAD 2>/dev/null)"
  fi
fi

# ── 2. 生成继任 prompt ───────────────────────────────────────────────
INHERIT_PROMPT="你是 CC-${ROLE} 的继任者。前任因上下文老化退出。

--- 交接上下文 ---
${CONTEXT}

Git 状态: ${GIT_STATE}
--- 交接结束 ---

执行 mesh_init(\"${ROLE}\", \"继任 — 继续前任未完成的工作\") 注册自己。
用 mesh_board 查看团队状态。如果有 WIP commit，用 git log -1 查看内容，继续未完成的工作。"

# ── 3. 通过 SQLite 通知旧 CC 退出 ───────────────────────────────────
NOW=$(mesh_now)
ESC_CC_ID=$(mesh_sql_escape "$CC_ID")
HANDOFF_MSG="你的继任者即将上线。请确认所有变更已保存，然后可以安全退出。Git: ${GIT_STATE}"
ESC_BODY=$(mesh_sql_escape "$HANDOFF_MSG")
mesh_db_exec "INSERT INTO messages (from_agent, from_name, to_agent, body, urgent, read, created_at)
VALUES ('Mesh-Hub', 'Mesh-Hub', '$ESC_CC_ID', '$ESC_BODY', 1, 0, $NOW);" 2>/dev/null || true

# ── 4. Spawn 继任 ────────────────────────────────────────────────────
"$SPAWN" "$ROLE" "$CWD" "$INHERIT_PROMPT"

echo "[handoff] CC-${ROLE} 交接完成。${GIT_STATE}"
