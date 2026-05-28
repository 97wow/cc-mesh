#!/usr/bin/env bash
# mesh_check — 查并消费自己的 inbox + 心跳 turn++
# 用法: mesh_check.sh
# 单一投递路径：只有这里读消息（rx.sh 不再 drain）
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
. "$SCRIPT_DIR/_sql.sh"

CC_ID="${MESH_CC_ID:?MESH_CC_ID 未设置}"
NOW=$(mesh_now)
ESC_ID=$(mesh_sql_escape "$CC_ID")

# ── 心跳：turn++ + updated_at ──
mesh_db_exec "UPDATE agents SET turn = turn + 1, updated_at = $NOW WHERE id = '$ESC_ID';"

# ── 拉未读消息（指给我的 + 广播）──
ROWS=$(mesh_db_query "SELECT id, from_name, body, urgent FROM messages
WHERE (to_agent = '$ESC_ID' OR to_agent IS NULL) AND read = 0
ORDER BY urgent DESC, created_at ASC;")

if [ -z "$ROWS" ]; then
  echo "[mesh] inbox 为空 (turn+1)"
  exit 0
fi

# 输出 + 收集 ID 列表
IDS=""
while IFS=$'\t' read -r msg_id from_name body urgent; do
  [ -z "$msg_id" ] && continue
  IDS="$IDS,$msg_id"
  if [ "$urgent" = "1" ]; then
    printf '[mesh] [URGENT] %s: %s\n' "$from_name" "$body"
  else
    printf '[mesh] %s: %s\n' "$from_name" "$body"
  fi
done <<< "$ROWS"

# 标记已读（不删，便于审计）
IDS="${IDS#,}"
if [ -n "$IDS" ]; then
  mesh_db_exec "UPDATE messages SET read = 1, read_at = $NOW WHERE id IN ($IDS);"
fi
