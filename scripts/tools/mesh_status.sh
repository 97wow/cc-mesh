#!/usr/bin/env bash
# mesh_status — 更新自己的状态文本（不递增 turn，turn 只由 mesh_check.sh 管）
# 用法: mesh_status.sh <status_text>
set -euo pipefail

STATUS_TXT="${1:?用法: mesh_status.sh <status_text>}"

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
. "$SCRIPT_DIR/_sql.sh"

CC_ID="${MESH_CC_ID:?MESH_CC_ID 未设置}"
NOW=$(mesh_now)
ESC_ID=$(mesh_sql_escape "$CC_ID")
ESC_STATUS=$(mesh_sql_escape "$STATUS_TXT")

# 必须先注册
EXISTS=$(mesh_db_query "SELECT 1 FROM agents WHERE id='$ESC_ID' LIMIT 1;")
if [ -z "$EXISTS" ]; then
  echo "[mesh] ERROR: agent 未注册，先调用 mesh_init.sh" >&2
  exit 1
fi

mesh_db_exec "UPDATE agents SET status='$ESC_STATUS', updated_at=$NOW WHERE id='$ESC_ID';"
echo "[mesh] 状态已更新: $STATUS_TXT"
