#!/usr/bin/env bash
# mesh_unlock — 解锁文件
# 用法: mesh_unlock.sh <file_path>
set -euo pipefail

FILE_PATH="${1:?用法: mesh_unlock.sh <file_path>}"

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
. "$SCRIPT_DIR/_sql.sh"

CC_ID="${MESH_CC_ID:?MESH_CC_ID 未设置}"
ESC_ID=$(mesh_sql_escape "$CC_ID")
ESC_PATH=$(mesh_sql_escape "$FILE_PATH")

EXISTING=$(mesh_db_query "SELECT holder_agent FROM locks WHERE file_path='$ESC_PATH' LIMIT 1;")
if [ -z "$EXISTING" ]; then
  echo "[mesh] 文件未锁定: $(basename "$FILE_PATH")"
  exit 0
fi

if [ "$EXISTING" != "$CC_ID" ]; then
  echo "[mesh] ERROR: 该锁属于 $EXISTING，不能解锁" >&2
  exit 1
fi

mesh_db_exec "DELETE FROM locks WHERE file_path='$ESC_PATH' AND holder_agent='$ESC_ID';"
echo "[mesh] 已解锁: $(basename "$FILE_PATH")"
