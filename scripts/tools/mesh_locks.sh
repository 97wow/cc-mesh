#!/usr/bin/env bash
# mesh_locks — 列出所有文件锁
# 用法: mesh_locks.sh
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
. "$SCRIPT_DIR/_sql.sh"

NOW=$(mesh_now)
# 清过期锁 + 孤儿锁
mesh_db_exec "DELETE FROM locks WHERE expires_at < $NOW OR holder_agent NOT IN (SELECT id FROM agents);" >/dev/null 2>&1

echo "=== File Locks ==="
ROWS=$(mesh_db_query "SELECT holder_name, file_path, expires_at FROM locks ORDER BY acquired_at DESC;")

if [ -z "$ROWS" ]; then
  echo "  (no locks)"
  echo "=== 0 locks ==="
  exit 0
fi

COUNT=0
while IFS=$'\t' read -r holder fpath expires; do
  [ -z "$holder" ] && continue
  COUNT=$((COUNT + 1))
  REMAIN=$((expires - NOW))
  printf '  %s -> %s (in %ds)\n' "$holder" "$(basename "$fpath")" "$REMAIN"
done <<< "$ROWS"

echo "=== $COUNT locks ==="
