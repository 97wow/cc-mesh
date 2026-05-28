#!/usr/bin/env bash
# mesh_board — 显示所有在线 CC 面板
# 用法: mesh_board.sh
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
. "$SCRIPT_DIR/_sql.sh"

CC_ID="${MESH_CC_ID:-}"

echo "=== CC Mesh Board ==="
ROWS=$(mesh_db_query "SELECT id, name, turn, status FROM agents ORDER BY updated_at DESC;")

if [ -z "$ROWS" ]; then
  echo "  (no CCs online)"
  echo "=== 0 CCs online ==="
  exit 0
fi

COUNT=0
while IFS=$'\t' read -r id name turn status; do
  [ -z "$id" ] && continue
  COUNT=$((COUNT + 1))
  MARKER=""
  [ "$id" = "$CC_ID" ] && MARKER=" <- you"
  printf '  %s [t%s]: %s%s\n' "${name:-?}" "${turn:-?}" "${status:-?}" "$MARKER"
done <<< "$ROWS"

echo "=== $COUNT CCs online ==="
