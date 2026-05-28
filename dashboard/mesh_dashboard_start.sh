#!/usr/bin/env bash
# 后台启动 mesh dashboard
# 用法: mesh_dashboard_start.sh [port]
set -euo pipefail

PORT="${1:-8765}"
DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
PID_FILE="$HOME/.claude/mesh/dashboard.pid"
LOG_FILE="$HOME/.claude/mesh/dashboard.log"

mkdir -p "$HOME/.claude/mesh"

# 已在跑就不重启
if [ -f "$PID_FILE" ]; then
  OLD_PID=$(cat "$PID_FILE" 2>/dev/null || true)
  if [ -n "$OLD_PID" ] && kill -0 "$OLD_PID" 2>/dev/null; then
    echo "[dashboard] 已在运行 (PID $OLD_PID, http://127.0.0.1:$PORT)"
    exit 0
  fi
  rm -f "$PID_FILE"
fi

# 端口占用检查
if lsof -nP -iTCP:"$PORT" -sTCP:LISTEN >/dev/null 2>&1; then
  echo "[dashboard] ERROR: port $PORT 已被占用" >&2
  exit 1
fi

nohup python3 "$DIR/dashboard.py" --port "$PORT" >"$LOG_FILE" 2>&1 &
echo $! > "$PID_FILE"

sleep 0.5
NEW_PID=$(cat "$PID_FILE")
if kill -0 "$NEW_PID" 2>/dev/null; then
  echo "[dashboard] 已启动 (PID $NEW_PID) → http://127.0.0.1:$PORT"
  echo "[dashboard] 日志: $LOG_FILE"
else
  echo "[dashboard] ERROR: 启动失败，看日志 $LOG_FILE" >&2
  tail -10 "$LOG_FILE" >&2
  exit 1
fi
