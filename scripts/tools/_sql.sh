#!/usr/bin/env bash
# SQLite backend helpers — 取代 inbox/status/locks 文件系统
# 由所有 mesh_*.sh 工具 source 使用
#
# 用法（source 之后）:
#   mesh_db_init     # 确保 DB 存在 + schema 已建
#   mesh_db_exec "INSERT ..."             # 写入
#   mesh_db_query "SELECT ..."            # 查询，TAB 分隔输出
#   mesh_sql_escape "string"              # 把 ' 转义成 ''
#
# DB 路径解析：默认全局 ~/.claude/mesh/mesh.db；仅 MESH_USE_PROJECT_DB=1 才项目级
set -u

# ── 定位 DB 路径 ────────────────────────────────────────────────────
# 默认走全局 DB（跨项目共享 hub/workers）；只有 MESH_USE_PROJECT_DB=1 时才用项目级
_mesh_resolve_db() {
  if [ "${MESH_USE_PROJECT_DB:-0}" = "1" ]; then
    local dir="${MESH_PROJECT_ROOT:-${PWD}}"
    while [ "$dir" != "/" ]; do
      if [ -f "$dir/.mesh/project.json" ]; then
        MESH_DIR="$dir/.mesh/state"
        MESH_DB="$MESH_DIR/mesh.db"
        return 0
      fi
      dir=$(dirname "$dir")
    done
  fi
  MESH_DIR="${MESH_DIR:-$HOME/.claude/mesh}"
  MESH_DB="$MESH_DIR/mesh.db"
}
_mesh_resolve_db

# ── sqlite3 CLI 包装 ─────────────────────────────────────────────────
SQLITE_BIN="${SQLITE_BIN:-$(command -v sqlite3 2>/dev/null)}"

mesh_db_init() {
  mkdir -p "$MESH_DIR" 2>/dev/null
  [ -z "$SQLITE_BIN" ] && { echo "[mesh] ERROR: sqlite3 CLI 不可用" >&2; return 1; }
  "$SQLITE_BIN" "$MESH_DB" <<'SQL'
PRAGMA journal_mode=WAL;
PRAGMA busy_timeout=5000;
PRAGMA foreign_keys=ON;
CREATE TABLE IF NOT EXISTS agents (
  id           TEXT PRIMARY KEY,
  role         TEXT NOT NULL,
  name         TEXT NOT NULL,
  status       TEXT NOT NULL DEFAULT '',
  turn         INTEGER NOT NULL DEFAULT 0,
  files        TEXT NOT NULL DEFAULT '[]',
  project_root TEXT,
  created_at   INTEGER NOT NULL,
  updated_at   INTEGER NOT NULL
);
CREATE TABLE IF NOT EXISTS messages (
  id          INTEGER PRIMARY KEY AUTOINCREMENT,
  from_agent  TEXT NOT NULL,
  from_name   TEXT NOT NULL DEFAULT '',
  to_agent    TEXT,
  body        TEXT NOT NULL,
  urgent      INTEGER NOT NULL DEFAULT 0,
  read        INTEGER NOT NULL DEFAULT 0,
  read_at     INTEGER,
  created_at  INTEGER NOT NULL
);
CREATE INDEX IF NOT EXISTS idx_msg_to_unread ON messages(to_agent, read, created_at);
CREATE INDEX IF NOT EXISTS idx_msg_broadcast ON messages(to_agent, read) WHERE to_agent IS NULL;
CREATE TABLE IF NOT EXISTS locks (
  file_path     TEXT PRIMARY KEY,
  holder_agent  TEXT NOT NULL,
  holder_name   TEXT NOT NULL DEFAULT '',
  acquired_at   INTEGER NOT NULL,
  expires_at    INTEGER NOT NULL
);
CREATE INDEX IF NOT EXISTS idx_locks_holder ON locks(holder_agent);
SQL
}

# 执行 SQL（写入），失败返回非零
mesh_db_exec() {
  [ -z "$SQLITE_BIN" ] && return 1
  printf '%s' "$1" | "$SQLITE_BIN" "$MESH_DB"
}

# 查询 SQL（读取），TAB 分隔输出
mesh_db_query() {
  [ -z "$SQLITE_BIN" ] && return 1
  printf '%s' "$1" | "$SQLITE_BIN" -separator $'\t' "$MESH_DB"
}

# 把字符串中的 ' 转义成 ''（用于 SQL 字面量）
mesh_sql_escape() {
  printf '%s' "$1" | perl -pe "s/'/''/g" 2>/dev/null
}

# 自动 init（首次 source 时建库）
mesh_db_init >/dev/null 2>&1 || true

# 当前 UNIX 时间戳（秒）
mesh_now() { date +%s; }
