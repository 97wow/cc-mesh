#!/usr/bin/env bash
# mesh_send — 发送消息（写入 messages 表）
# 用法: mesh_send.sh <to_name_or_id> <body> [urgent]
# to 可以是完整 CC ID（如 CTO-10387）或角色名（如 CTO），按 role/name 前缀匹配最新
set -euo pipefail

TO_NAME="${1:?用法: mesh_send.sh <to_name> <body> [urgent]}"
BODY="${2:?缺少消息内容}"
URGENT_RAW="${3:-false}"

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
. "$SCRIPT_DIR/_sql.sh"

CC_ID="${MESH_CC_ID:-unknown}"

# urgent: 接受 true/1
URGENT=0
case "$URGENT_RAW" in true|1|TRUE|True) URGENT=1 ;; esac

# 解析 from_name（从 agents 表）
ESC_FROM_ID=$(mesh_sql_escape "$CC_ID")
FROM_NAME=$(mesh_db_query "SELECT name FROM agents WHERE id='$ESC_FROM_ID' LIMIT 1;")
[ -z "$FROM_NAME" ] && FROM_NAME="$CC_ID"

# 解析目标 agent_id：先精确匹配 id，再按 role/name 匹配最新
ESC_TO=$(mesh_sql_escape "$TO_NAME")
TARGET_ID=$(mesh_db_query "SELECT id FROM agents WHERE id='$ESC_TO' LIMIT 1;")

if [ -z "$TARGET_ID" ]; then
  # role 精确匹配，取最新 updated_at
  TARGET_ID=$(mesh_db_query "SELECT id FROM agents WHERE role='$ESC_TO' OR name='$ESC_TO' ORDER BY updated_at DESC LIMIT 1;")
fi

if [ -z "$TARGET_ID" ]; then
  # 前缀匹配（如 CTO 匹配 CTO-10387）
  TARGET_ID=$(mesh_db_query "SELECT id FROM agents WHERE id LIKE '${ESC_TO}-%' OR role LIKE '${ESC_TO}%' OR name LIKE '${ESC_TO}%' ORDER BY updated_at DESC LIMIT 1;")
fi

if [ -z "$TARGET_ID" ]; then
  echo "[mesh] ERROR: 找不到目标 CC: ${TO_NAME}" >&2
  exit 1
fi

NOW=$(mesh_now)
ESC_BODY=$(mesh_sql_escape "$BODY")
ESC_FROM_NAME=$(mesh_sql_escape "$FROM_NAME")
ESC_TARGET=$(mesh_sql_escape "$TARGET_ID")

mesh_db_exec "INSERT INTO messages (from_agent, from_name, to_agent, body, urgent, read, created_at)
VALUES ('$ESC_FROM_ID', '$ESC_FROM_NAME', '$ESC_TARGET', '$ESC_BODY', $URGENT, 0, $NOW);"

PREVIEW=$(printf '%s' "$BODY" | head -c 80)
echo "[mesh] 已发送给 ${TARGET_ID}: ${PREVIEW}..."
