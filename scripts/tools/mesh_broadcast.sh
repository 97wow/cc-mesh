#!/usr/bin/env bash
# mesh_broadcast — 一条消息广播给所有 CC（to_agent IS NULL）
# 用法: mesh_broadcast.sh <body> [urgent]
set -euo pipefail

BODY="${1:?用法: mesh_broadcast.sh <body> [urgent]}"
URGENT_RAW="${2:-false}"

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
. "$SCRIPT_DIR/_sql.sh"

CC_ID="${MESH_CC_ID:-unknown}"

URGENT=0
case "$URGENT_RAW" in true|1|TRUE|True) URGENT=1 ;; esac

ESC_FROM_ID=$(mesh_sql_escape "$CC_ID")
FROM_NAME=$(mesh_db_query "SELECT name FROM agents WHERE id='$ESC_FROM_ID' LIMIT 1;")
[ -z "$FROM_NAME" ] && FROM_NAME="$CC_ID"

NOW=$(mesh_now)
ESC_BODY=$(mesh_sql_escape "$BODY")
ESC_FROM_NAME=$(mesh_sql_escape "$FROM_NAME")

# to_agent = NULL 表示广播；mesh_check.sh 会拉到
mesh_db_exec "INSERT INTO messages (from_agent, from_name, to_agent, body, urgent, read, created_at)
VALUES ('$ESC_FROM_ID', '$ESC_FROM_NAME', NULL, '$ESC_BODY', $URGENT, 0, $NOW);"

# 估算覆盖人数（排除自己）
RECIPIENTS=$(mesh_db_query "SELECT COUNT(*) FROM agents WHERE id != '$ESC_FROM_ID';")
echo "[mesh] 广播完成（覆盖 ${RECIPIENTS} 个 CC）"
