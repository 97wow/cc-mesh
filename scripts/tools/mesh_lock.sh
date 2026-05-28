#!/usr/bin/env bash
# mesh_lock — 锁定文件（写 locks 表，10 分钟自动过期）
# 用法: mesh_lock.sh <file_path>
set -euo pipefail

FILE_PATH="${1:?用法: mesh_lock.sh <file_path>}"

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
. "$SCRIPT_DIR/_sql.sh"

CC_ID="${MESH_CC_ID:?MESH_CC_ID 未设置}"
NOW=$(mesh_now)
EXPIRES=$((NOW + 600))

ESC_ID=$(mesh_sql_escape "$CC_ID")
ESC_PATH=$(mesh_sql_escape "$FILE_PATH")

# 读 holder 角色名
HOLDER_NAME=$(mesh_db_query "SELECT name FROM agents WHERE id='$ESC_ID' LIMIT 1;")
[ -z "$HOLDER_NAME" ] && HOLDER_NAME="$CC_ID"
ESC_HNAME=$(mesh_sql_escape "$HOLDER_NAME")

# 先清过期锁 + 孤儿锁（holder 已不在 agents 表）
mesh_db_exec "DELETE FROM locks WHERE expires_at < $NOW OR holder_agent NOT IN (SELECT id FROM agents);"

# 检查是否被他人占用
EXISTING=$(mesh_db_query "SELECT holder_agent, holder_name FROM locks WHERE file_path='$ESC_PATH' LIMIT 1;")
if [ -n "$EXISTING" ]; then
  EX_AGENT=$(printf '%s' "$EXISTING" | cut -f1)
  EX_NAME=$(printf '%s' "$EXISTING" | cut -f2)
  if [ "$EX_AGENT" != "$CC_ID" ]; then
    echo "[mesh] BLOCKED: $FILE_PATH 被 $EX_NAME ($EX_AGENT) 锁定" >&2
    exit 1
  fi
fi

# 抢锁 / 续期
mesh_db_exec "INSERT INTO locks (file_path, holder_agent, holder_name, acquired_at, expires_at)
VALUES ('$ESC_PATH', '$ESC_ID', '$ESC_HNAME', $NOW, $EXPIRES)
ON CONFLICT(file_path) DO UPDATE SET
  holder_agent=excluded.holder_agent, holder_name=excluded.holder_name,
  acquired_at=excluded.acquired_at, expires_at=excluded.expires_at;"

echo "[mesh] 已锁定: $(basename "$FILE_PATH")"
