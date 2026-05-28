#!/usr/bin/env bash
# Stop / UserPromptSubmit hook
# v2: 不再 drain inbox（消息派发交给 /loop + mesh_check.sh 单一路径）
# 这里只负责：更新 updated_at（活体心跳）+ 偶尔显示 board 刷新 + 老化告警
# CRITICAL: must be FAST (<100ms) and NEVER break a session.
set -u

{
  SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
  . "$SCRIPT_DIR/common.sh" 2>/dev/null || exit 0
  . "$SCRIPT_DIR/tools/_sql.sh" 2>/dev/null || exit 0

  event="${1:-stop}"
  cc_id=$(mesh_cc_id)
  [ -z "$cc_id" ] && exit 0

  # Drain stdin (Stop hook passes JSON; we don't currently use it)
  cat >/dev/null 2>&1 || true

  output=""

  # ── 0. Deferred context pickup (从上次 Stop 留的) ──────────────────
  pending="$MESH_DIR/.pending_context_${cc_id}"
  if [ -f "$pending" ]; then
    output="$(cat "$pending" 2>/dev/null)"
    rm -f "$pending" 2>/dev/null
  fi

  esc_id=$(mesh_sql_escape "$cc_id")
  now=$(mesh_now)

  # ── 1. 活体心跳：只更新 updated_at（turn 由 mesh_check.sh 管）──────
  mesh_db_exec "UPDATE agents SET updated_at=$now WHERE id='$esc_id';" 2>/dev/null

  # ── 2. 老化告警 + 偶尔 board 刷新（基于 mesh_check.sh 维护的 turn）─
  if [ "$event" = "stop" ]; then
    turn=$(mesh_db_query "SELECT turn FROM agents WHERE id='$esc_id' LIMIT 1;" 2>/dev/null)
    turn="${turn:-0}"

    # 每 20 turn 刷一次面板
    if [ "$turn" -gt 0 ] && [ $((turn % 20)) -eq 0 ]; then
      board=$(bash "$SCRIPT_DIR/tools/mesh_board.sh" 2>/dev/null)
      output="${output}
[mesh/board] 面板刷新 (turn ${turn}):
${board}"
    fi

    # 顺手清过期锁
    mesh_db_exec "DELETE FROM locks WHERE expires_at < $now;" 2>/dev/null

    # 上下文老化提醒
    if [ "$turn" -eq 80 ]; then
      output="${output}

[mesh/aging] 💡 已 ${turn} 轮。上下文开始老化，随时可以说 '交接' 或 /next 转入新窗口保持效率。"
    elif [ "$turn" -eq 120 ]; then
      output="${output}

[mesh/aging] ⚠️ 已 ${turn} 轮。建议尽快交接到新窗口，当前窗口的上下文质量正在下降。"
    elif [ "$turn" -ge 150 ] && [ $((turn % 10)) -eq 0 ]; then
      output="${output}

[mesh/aging] 🔴 已 ${turn} 轮。上下文严重老化，请立即交接。说 '交接' 或 /next。"
    fi
  fi

  # ── 3. Emit ──────────────────────────────────────────────────────
  # Stop hook 不支持 additionalContext，只能侧效；推到下一次 UserPromptSubmit。
  if [ -n "$output" ]; then
    case "$event" in
      prompt) mesh_emit "UserPromptSubmit" "$output" ;;
      stop)
        pending="$MESH_DIR/.pending_context_${cc_id}"
        printf '%s' "$output" > "$pending" 2>/dev/null
        ;;
    esac
  fi

} 2>/dev/null || exit 0
