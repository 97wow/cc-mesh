#!/usr/bin/env bash
# PreToolUse hook: advisory lock check before Edit/Write.
# Reads tool_name + tool_input from stdin JSON.
# Always allows the operation (advisory, not blocking).
# Injects a warning if file is locked by another CC.
set -u

{
  SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
  . "$SCRIPT_DIR/common.sh" 2>/dev/null || exit 0

  input="$(cat)"
  [ -z "$input" ] && exit 0

  # Only check Edit and Write tools
  tool_name=$(printf '%s' "$input" | json_get tool_name)
  case "$tool_name" in
    Edit|Write) ;;
    *) exit 0 ;;
  esac

  # Extract file_path from tool_input
  file_path=$(printf '%s' "$input" | json_deep_get tool_input.file_path)
  [ -z "$file_path" ] && exit 0

  cc_id=$(mesh_cc_id)
  [ -z "$cc_id" ] && exit 0

  # Check lock
  locker=$(mesh_is_locked_by_other "$file_path" "$cc_id")
  lock_status=$?

  if [ $lock_status -eq 0 ] && [ -n "$locker" ]; then
    # File is locked by another CC — emit advisory warning
    warning="[mesh/lock] ⚠️ 文件冲突警告: $(basename "$file_path") 正在被 ${locker} 编辑。

你的修改可能与对方冲突。建议:
1. 用 mesh_send 联系对方协调
2. 改文件的不同区域
3. 如果是紧急修复，继续编辑但留意后续 merge"

    # Emit with decision=allow (advisory, not blocking)
    mesh_emit "PreToolUse" "$warning" '{"decision":"allow"}'
  fi
  # No lock conflict → exit silently (implicit allow)

} 2>/dev/null || exit 0
