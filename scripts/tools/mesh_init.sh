#!/usr/bin/env bash
# mesh_init — 注册 CC 身份到 agents 表（SQLite）
# 用法: mesh_init.sh <role> <status>
# 依赖: MESH_CC_ID 环境变量（由 spawn.sh 注入）
set -euo pipefail

ROLE="${1:?用法: mesh_init.sh <role> <status>}"
STATUS_TXT="${2:-在线}"

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
. "$SCRIPT_DIR/_sql.sh"

CC_ID="${MESH_CC_ID:?MESH_CC_ID 未设置}"
NOW=$(mesh_now)
ESC_ID=$(mesh_sql_escape "$CC_ID")
ESC_ROLE=$(mesh_sql_escape "$ROLE")
ESC_STATUS=$(mesh_sql_escape "$STATUS_TXT")
ESC_PROJ=$(mesh_sql_escape "${MESH_PROJECT_ROOT:-${PWD}}")

mesh_db_exec "INSERT INTO agents (id, role, name, status, turn, files, project_root, created_at, updated_at)
VALUES ('$ESC_ID', '$ESC_ROLE', '$ESC_ROLE', '$ESC_STATUS', 0, '[]', '$ESC_PROJ', $NOW, $NOW)
ON CONFLICT(id) DO UPDATE SET
  role=excluded.role, name=excluded.name, status=excluded.status,
  project_root=excluded.project_root, updated_at=excluded.updated_at;"

echo "[mesh] ${ROLE} (${CC_ID}) 已注册。状态: ${STATUS_TXT}"
