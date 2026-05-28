#!/usr/bin/env bash
# Shared helpers for mesh hook scripts.
# v2: 数据底层从文件系统切到 SQLite，函数签名/返回值保持不变（hook 不动）
set -u

# ── 定位 mesh 目录 / DB 路径 ─────────────────────────────────────────
_mesh_find_project_root() {
  local dir="${MESH_PROJECT_ROOT:-${PWD}}"
  while [ "$dir" != "/" ]; do
    [ -f "$dir/.mesh/project.json" ] && echo "$dir" && return 0
    dir=$(dirname "$dir")
  done
  echo ""
}

# 默认全局；只有 MESH_USE_PROJECT_DB=1 才用项目级 DB
if [ "${MESH_USE_PROJECT_DB:-0}" = "1" ]; then
  _PROJECT_ROOT=$(_mesh_find_project_root)
  if [ -n "$_PROJECT_ROOT" ]; then
    MESH_DIR="$_PROJECT_ROOT/.mesh/state"
  else
    MESH_DIR="${MESH_DIR:-$HOME/.claude/mesh}"
  fi
else
  MESH_DIR="${MESH_DIR:-$HOME/.claude/mesh}"
fi

MESH_DB="$MESH_DIR/mesh.db"
# 兼容旧引用（虽然内容已迁移到 DB，但 .pending_context 等还用 MESH_DIR）
MESH_STATUS_DIR="$MESH_DIR/status"
MESH_INBOX_DIR="$MESH_DIR/inbox"
MESH_LOCKS_DIR="$MESH_DIR/locks"
MESH_TURNS_DIR="$MESH_DIR/turns"

mkdir -p "$MESH_DIR" 2>/dev/null || true

# ── SQLite 包装 ─────────────────────────────────────────────────────
SQLITE_BIN="${SQLITE_BIN:-$(command -v sqlite3 2>/dev/null)}"

mesh_db_exec() {
  [ -z "$SQLITE_BIN" ] && return 1
  printf '%s' "$1" | "$SQLITE_BIN" "$MESH_DB" 2>/dev/null
}
mesh_db_query() {
  [ -z "$SQLITE_BIN" ] && return 1
  printf '%s' "$1" | "$SQLITE_BIN" -separator $'\t' "$MESH_DB" 2>/dev/null
}
mesh_sql_escape() { printf '%s' "$1" | perl -pe "s/'/''/g" 2>/dev/null; }
mesh_now() { date +%s; }

# 确保 schema 在（hook 启动时 DB 可能不存在）
_mesh_ensure_db() {
  [ -z "$SQLITE_BIN" ] && return 1
  [ -f "$MESH_DB" ] && return 0
  "$SQLITE_BIN" "$MESH_DB" <<'SQL' 2>/dev/null
PRAGMA journal_mode=WAL;
CREATE TABLE IF NOT EXISTS agents (
  id TEXT PRIMARY KEY, role TEXT NOT NULL, name TEXT NOT NULL,
  status TEXT NOT NULL DEFAULT '', turn INTEGER NOT NULL DEFAULT 0,
  files TEXT NOT NULL DEFAULT '[]', project_root TEXT,
  created_at INTEGER NOT NULL, updated_at INTEGER NOT NULL
);
CREATE TABLE IF NOT EXISTS messages (
  id INTEGER PRIMARY KEY AUTOINCREMENT,
  from_agent TEXT NOT NULL, from_name TEXT NOT NULL DEFAULT '',
  to_agent TEXT, body TEXT NOT NULL,
  urgent INTEGER NOT NULL DEFAULT 0, read INTEGER NOT NULL DEFAULT 0,
  read_at INTEGER, created_at INTEGER NOT NULL
);
CREATE INDEX IF NOT EXISTS idx_msg_to_unread ON messages(to_agent, read, created_at);
CREATE TABLE IF NOT EXISTS locks (
  file_path TEXT PRIMARY KEY,
  holder_agent TEXT NOT NULL, holder_name TEXT NOT NULL DEFAULT '',
  acquired_at INTEGER NOT NULL, expires_at INTEGER NOT NULL
);
SQL
}
_mesh_ensure_db

# ── JSON helpers（hook 解析 stdin JSON 用）─────────────────────────
json_get() {
  local key="$1"
  perl -MJSON::PP -e '
    binmode STDIN, ":raw"; binmode STDOUT, ":raw";
    my $k = shift; my $in = do { local $/; <STDIN> };
    my $d = eval { decode_json($in) }; exit 0 unless ref $d eq "HASH";
    my $v = $d->{$k}; print defined $v ? $v : "";
  ' "$key" 2>/dev/null
}
json_deep_get() {
  local path="$1"
  perl -MJSON::PP -e '
    binmode STDIN, ":raw"; binmode STDOUT, ":raw";
    my $path = shift; my $in = do { local $/; <STDIN> };
    my $d = eval { decode_json($in) }; exit 0 unless ref $d;
    my @keys = split /\./, $path; my $v = $d;
    for my $k (@keys) { last unless ref $v eq "HASH"; $v = $v->{$k}; }
    print defined $v && !ref $v ? $v : "";
  ' "$path" 2>/dev/null
}

# Emit hook JSON. Claude Code only accepts { additionalContext, decision? }.
mesh_emit() {
  local event="$1"; local ctx="$2"; local extra="${3:-\{\}}"
  printf '%s\n%s' "$ctx" "$extra" | perl -MJSON::PP -e '
    binmode STDIN, ":raw"; binmode STDOUT, ":raw";
    my $ctx = ""; my $extra_raw = "";
    { local $/; my $rest = <STDIN>;
      my $idx = rindex($rest, "\n");
      if ($idx >= 0) { $ctx = substr($rest, 0, $idx); $extra_raw = substr($rest, $idx + 1); }
      else { $ctx = $rest; }
    }
    my $extra = eval { decode_json($extra_raw) } || {};
    my $out = { additionalContext => $ctx, %$extra };
    print encode_json($out);
  ' 2>/dev/null
}

# ── Mesh identity ────────────────────────────────────────────────────
mesh_cc_id() {
  if [ -n "${MESH_CC_ID:-}" ]; then echo "$MESH_CC_ID"; return; fi
  for f in "$MESH_DIR"/.active_*; do
    [ -f "$f" ] && cat "$f" 2>/dev/null && return
  done
  cat "$MESH_DIR/.active" 2>/dev/null
}

# ── Status board ─────────────────────────────────────────────────────
mesh_format_board() {
  local my_id="${1:-}"
  local rows
  rows=$(mesh_db_query "SELECT id, name, turn, status FROM agents ORDER BY updated_at DESC;")
  if [ -z "$rows" ]; then printf '  (no CCs online)\n'; return; fi
  local id name turn status marker
  while IFS=$'\t' read -r id name turn status; do
    [ -z "$id" ] && continue
    marker=""
    [ "$id" = "$my_id" ] && marker=" ← you"
    printf '  %s [t%s]: %s%s\n' "${name:-?}" "${turn:-?}" "${status:-?}" "$marker"
  done <<< "$rows"
}

# ── Inbox（SQLite 版）────────────────────────────────────────────────
mesh_drain_inbox() {
  local cc_id="$1"
  [ -z "$cc_id" ] && return 1
  local esc_id; esc_id=$(mesh_sql_escape "$cc_id")
  local rows
  rows=$(mesh_db_query "SELECT id, from_name, body, urgent FROM messages
    WHERE (to_agent='$esc_id' OR to_agent IS NULL) AND read=0
    ORDER BY urgent DESC, created_at ASC;")
  [ -z "$rows" ] && return 1
  local ids="" mid fname body urgent
  while IFS=$'\t' read -r mid fname body urgent; do
    [ -z "$mid" ] && continue
    ids="$ids,$mid"
    if [ "$urgent" = "1" ]; then
      printf '  ⚠️ URGENT %s: %s\n' "$fname" "$body"
    else
      printf '  %s: %s\n' "$fname" "$body"
    fi
  done <<< "$rows"
  ids="${ids#,}"
  local now; now=$(mesh_now)
  [ -n "$ids" ] && mesh_db_exec "UPDATE messages SET read=1, read_at=$now WHERE id IN ($ids);"
  return 0
}

mesh_has_inbox() {
  local cc_id="$1"
  [ -z "$cc_id" ] && return 1
  local esc_id; esc_id=$(mesh_sql_escape "$cc_id")
  local n
  n=$(mesh_db_query "SELECT 1 FROM messages
    WHERE (to_agent='$esc_id' OR to_agent IS NULL) AND read=0 LIMIT 1;")
  [ -n "$n" ]
}

# ── Turn counter（v2: 不再由 rx.sh 调用，仅留兼容 stub）───────────────
mesh_increment_turn() {
  local cc_id="$1"
  local esc_id; esc_id=$(mesh_sql_escape "$cc_id")
  mesh_db_exec "UPDATE agents SET turn = turn + 1 WHERE id='$esc_id';" >/dev/null 2>&1
  mesh_db_query "SELECT turn FROM agents WHERE id='$esc_id' LIMIT 1;"
}

# ── Locks（SQLite 版）───────────────────────────────────────────────
# 返回 0 = 被他人锁；1 = 未锁或自锁。打印 "name (id)" 当被他人锁时。
mesh_is_locked_by_other() {
  local file_path="$1"; local my_cc_id="$2"
  local esc_path; esc_path=$(mesh_sql_escape "$file_path")
  local now; now=$(mesh_now)
  # 顺手清过期锁 + 孤儿锁
  mesh_db_exec "DELETE FROM locks WHERE expires_at < $now OR holder_agent NOT IN (SELECT id FROM agents);"
  local row
  row=$(mesh_db_query "SELECT holder_agent, holder_name FROM locks WHERE file_path='$esc_path' LIMIT 1;")
  [ -z "$row" ] && return 1
  local holder_id holder_name
  holder_id=$(printf '%s' "$row" | cut -f1)
  holder_name=$(printf '%s' "$row" | cut -f2)
  [ "$holder_id" = "$my_cc_id" ] && return 1
  printf '%s (%s)' "$holder_name" "$holder_id"
  return 0
}

mesh_set_lock() {
  local file_path="$1"; local cc_id="$2"; local cc_name="$3"
  local now; now=$(mesh_now); local expires=$((now + 600))
  local ep en eid
  ep=$(mesh_sql_escape "$file_path")
  en=$(mesh_sql_escape "$cc_name")
  eid=$(mesh_sql_escape "$cc_id")
  mesh_db_exec "INSERT INTO locks (file_path, holder_agent, holder_name, acquired_at, expires_at)
    VALUES ('$ep', '$eid', '$en', $now, $expires)
    ON CONFLICT(file_path) DO UPDATE SET
      holder_agent=excluded.holder_agent, holder_name=excluded.holder_name,
      acquired_at=excluded.acquired_at, expires_at=excluded.expires_at;"
}

# 把文件 path 加入 agent.files JSON 列表（最多 10 条），并更新 updated_at
mesh_update_status_files() {
  local cc_id="$1"; local file_path="$2"
  local esc_id; esc_id=$(mesh_sql_escape "$cc_id")
  local current
  current=$(mesh_db_query "SELECT files FROM agents WHERE id='$esc_id' LIMIT 1;")
  [ -z "$current" ] && current="[]"
  local new_json
  new_json=$(printf '%s\n%s' "$current" "$file_path" | perl -MJSON::PP -e '
    binmode STDIN, ":raw"; binmode STDOUT, ":raw";
    my @lines = <STDIN>;
    chomp @lines;
    my $cur = shift @lines;
    my $fp = join("\n", @lines);
    my $arr = eval { decode_json($cur) } || [];
    @$arr = grep { $_ ne $fp } @$arr;
    unshift @$arr, $fp;
    @$arr = @$arr[0 .. ($#$arr > 9 ? 9 : $#$arr)];
    print encode_json($arr);
  ' 2>/dev/null)
  [ -z "$new_json" ] && return
  local esc_json; esc_json=$(mesh_sql_escape "$new_json")
  local now; now=$(mesh_now)
  mesh_db_exec "UPDATE agents SET files='$esc_json', updated_at=$now WHERE id='$esc_id';"
}

mesh_file_hash() {
  printf '%s' "$1" | perl -MDigest::MD5 -e '
    my $p = do{local $/;<STDIN>};
    print substr(Digest::MD5::md5_hex($p), 0, 16)
  ' 2>/dev/null
}
