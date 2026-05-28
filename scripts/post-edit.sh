#!/usr/bin/env bash
# PostToolUse hook: auto-claim file lock after Edit/Write.
# No output — purely side-effect (update lock + status).
set -u

{
  SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
  . "$SCRIPT_DIR/common.sh" 2>/dev/null || exit 0

  input="$(cat)"
  [ -z "$input" ] && exit 0

  tool_name=$(printf '%s' "$input" | json_get tool_name)
  case "$tool_name" in
    Edit|Write) ;;
    *) exit 0 ;;
  esac

  file_path=$(printf '%s' "$input" | json_deep_get tool_input.file_path)
  [ -z "$file_path" ] && exit 0

  cc_id=$(mesh_cc_id)
  [ -z "$cc_id" ] && exit 0

  # Read CC name from DB — 如果 agent 不在表里（这个 CC 没注册到 mesh），跳过
  esc_id=$(mesh_sql_escape "$cc_id")
  cc_name=$(mesh_db_query "SELECT name FROM agents WHERE id='$esc_id' LIMIT 1;")
  [ -z "$cc_name" ] && exit 0

  # Create/refresh advisory lock (10 min TTL)
  mesh_set_lock "$file_path" "$cc_id" "$cc_name"

  # Update status file with this file in the active files list
  mesh_update_status_files "$cc_id" "$file_path"

} 2>/dev/null || exit 0
