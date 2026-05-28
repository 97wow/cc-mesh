#!/usr/bin/env bash
# SessionStart hook: auto-join mesh, inject board state and pending messages.
# CRITICAL: must NEVER break a normal CC session. Any error → silent exit 0.
set -u

{
  SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
  . "$SCRIPT_DIR/common.sh" 2>/dev/null || exit 0

  cc_id=$(mesh_cc_id)

  # Export MESH_CC_ID so all subsequent hooks in this session use the correct identity
  # (solves the .active singleton problem for multi-CC setups)
  if [ -n "$cc_id" ]; then
    export MESH_CC_ID="$cc_id"
  fi

  # ── 1. Read status board ────────────────────────────────────────────
  board=$(mesh_format_board "$cc_id")

  # ── 2. Peek inbox（不消费，让 /loop+mesh_check 走单一投递路径）─────
  inbox_count=0
  handoff_ctx=""
  if [ -n "$cc_id" ] && [ -n "$SQLITE_BIN" ]; then
    esc_id=$(mesh_sql_escape "$cc_id")
    inbox_count=$(mesh_db_query "SELECT COUNT(*) FROM messages
      WHERE (to_agent='$esc_id' OR to_agent IS NULL) AND read=0;")
    inbox_count="${inbox_count:-0}"
    handoff_body=$(mesh_db_query "SELECT body FROM messages
      WHERE (to_agent='$esc_id' OR to_agent IS NULL) AND read=0 AND body LIKE '%交接上下文%'
      LIMIT 1;")
    [ -n "$handoff_body" ] && handoff_ctx="$handoff_body"
  fi

  # ── 3. Compose context ─────────────────────────────────────────────
  ctx="[CC Mesh] 已自动加入开发网格 (${cc_id:-pending})

Online CCs:
${board}
"
  if [ "$inbox_count" -gt 0 ] 2>/dev/null; then
    ctx="${ctx}
未读消息: ${inbox_count} 条（启动后立即跑 bash \$MESH_TOOLS/mesh_check.sh 接收）
"
  fi

  if [ -n "$handoff_ctx" ]; then
    ctx="${ctx}
检测到交接上下文，请继续前任未完成的工作。"
  else
    ctx="${ctx}
Mesh 自动行为:
- 消息派发走 /loop + mesh_check.sh（单一投递路径，SQLite 后端）
- 每 20 轮自动刷新一次面板
- 编辑文件前自动检查锁冲突
- 编辑文件后自动声明领地

Mesh 工具在 \$MESH_TOOLS 目录下，通过 bash 调用：
  bash \$MESH_TOOLS/mesh_init.sh \"角色\" \"状态\"    # 注册身份
  bash \$MESH_TOOLS/mesh_send.sh \"目标\" \"消息\"    # 发消息
  bash \$MESH_TOOLS/mesh_broadcast.sh \"消息\"        # 广播
  bash \$MESH_TOOLS/mesh_status.sh \"状态\"           # 更新状态
  bash \$MESH_TOOLS/mesh_board.sh                    # 看面板
  bash \$MESH_TOOLS/mesh_check.sh                    # 查收件箱
  bash \$MESH_TOOLS/mesh_lock.sh \"路径\"             # 锁文件
  bash \$MESH_TOOLS/mesh_unlock.sh \"路径\"           # 解锁
  bash \$MESH_TOOLS/mesh_locks.sh                    # 看所有锁
启动后建议依次调用 mesh_init → mesh_board → mesh_check。"
  fi

  # ── 5. Emit ─────────────────────────────────────────────────────────
  mesh_emit "SessionStart" "$ctx"

} 2>/dev/null || exit 0
