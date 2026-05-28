#!/usr/bin/env bash
# 停止 mesh dashboard
set -euo pipefail

PID_FILE="$HOME/.claude/mesh/dashboard.pid"

if [ ! -f "$PID_FILE" ]; then
  echo "[dashboard] 未在运行"
  exit 0
fi

PID=$(cat "$PID_FILE" 2>/dev/null || true)
if [ -n "$PID" ] && kill -0 "$PID" 2>/dev/null; then
  kill "$PID" 2>/dev/null
  sleep 0.3
  kill -0 "$PID" 2>/dev/null && kill -9 "$PID" 2>/dev/null || true
  echo "[dashboard] 已停止 (PID $PID)"
fi
rm -f "$PID_FILE"
