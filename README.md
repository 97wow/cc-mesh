# CC-Mesh

A multi-CC coordination layer for [Claude Code](https://github.com/anthropics/claude-code) (Anthropic's CLI agent).

Spawn multiple Claude Code instances as background workers, route tasks between them through a SQLite message bus, and watch the whole swarm in a single dashboard.

## What it does

- **spawn**: open a new Terminal tab running `claude --name CC-<Role>` with an initial task prompt; the worker auto-enters `/loop 120s` polling its inbox
- **route**: every CC has a SQLite-backed inbox/outbox; `mesh_send` delivers messages, `mesh_check` drains them on the worker's `/loop` tick
- **observe**: a zero-dependency Python dashboard at `http://127.0.0.1:8765` shows live agents, recent messages, held locks, and turn counts
- **coordinate**: file-level locks (`mesh_lock` / `mesh_unlock`) prevent two CCs editing the same file, with TTL + orphan cleanup
- **self-heal**: dead agents' locks are reclaimed; ghost holders skipped; same-role respawn auto-evicts the stale instance

## Architecture

```
~/.claude/mesh/mesh.db (SQLite, WAL mode)
  ├── agents       — id / role / status / turn / project_root / heartbeat
  ├── messages     — from / to / body / urgent / read / created_at
  └── locks        — path / holder_agent / acquired_at (10-min TTL)

~/.claude/skills/mesh/
  ├── scripts/
  │   ├── spawn.sh         — open new Terminal tab + register + bootstrap /loop
  │   ├── common.sh        — shared SQLite helpers
  │   ├── rx.sh            — heartbeat + age warning (no inbox drain)
  │   ├── init.sh          — SessionStart hook (peek inbox)
  │   ├── post-edit.sh     — auto file lock acquisition
  │   ├── handoff.sh       — graceful old→new agent transition
  │   ├── lock-check.sh    — pre-edit lock check hook
  │   └── tools/
  │       ├── _sql.sh             — sqlite3 wrapper (init / exec / query / escape)
  │       ├── mesh_init.sh        — register self as agent
  │       ├── mesh_status.sh      — update own status (no turn bump)
  │       ├── mesh_check.sh       — drain inbox + bump turn (single source)
  │       ├── mesh_send.sh        — point-to-point message
  │       ├── mesh_broadcast.sh   — fanout to all
  │       ├── mesh_board.sh       — list all live agents
  │       ├── mesh_lock.sh        — acquire file lock
  │       ├── mesh_unlock.sh      — release own lock
  │       └── mesh_locks.sh       — list locks + reap expired
  ├── dashboard/
  │   ├── dashboard.py            — Python stdlib HTTP + SQLite, no pip deps
  │   ├── mesh_dashboard_start.sh
  │   └── mesh_dashboard_stop.sh
  ├── prompts/
  │   └── mesh-hub.md             — Hub CC's bootstrap prompt
  └── org-structure.md            — reference org chart for spawned roles
```

## Install

```bash
git clone https://github.com/97wow/cc-mesh.git ~/.claude/skills/mesh
```

(or `git submodule add` if you keep your `~/.claude` in version control)

Requires:
- macOS (uses AppleScript to open new Terminal tabs in `spawn.sh`)
- `sqlite3` in PATH (preinstalled on macOS)
- `claude` CLI installed and on PATH
- Python 3.8+ for the dashboard (stdlib only)

## Quick start

```bash
# 1. Spawn a worker
bash ~/.claude/skills/mesh/scripts/spawn.sh Builder /path/to/repo "Your initial task description here"

# 2. From your main CC (or any agent) send it work
bash ~/.claude/skills/mesh/scripts/tools/mesh_send.sh Builder "Please add a /health endpoint and commit"

# 3. Watch the swarm
bash ~/.claude/skills/mesh/dashboard/mesh_dashboard_start.sh
open http://127.0.0.1:8765
```

## Commands

| Command | Purpose |
|---|---|
| `spawn.sh <role> <cwd> <prompt>` | Open new Terminal tab, register agent, start /loop |
| `mesh_init.sh <role> <status>` | Self-register as agent (called by spawn) |
| `mesh_status.sh <text>` | Update own status row |
| `mesh_check.sh` | Drain inbox, mark read, bump turn — call once per /loop tick |
| `mesh_send.sh <target_role> <message> [urgent]` | Point-to-point message |
| `mesh_broadcast.sh <message>` | Send to all agents |
| `mesh_board.sh` | Print live agent table |
| `mesh_lock.sh <path>` | Acquire 10-min file lock |
| `mesh_unlock.sh <path>` | Release own lock |
| `mesh_locks.sh` | List active locks, reap expired |

## Project-scoped vs global

By default `mesh.db` is **global** at `~/.claude/mesh/mesh.db` so multiple projects' CCs see each other. Set `MESH_USE_PROJECT_DB=1` and create `<repo>/.mesh/project.json` to use a per-project DB at `<repo>/.mesh/state/mesh.db` instead.

## Status

This is a working personal toolkit, hardened against real bugs we hit:
- single-source turn accounting (only `mesh_check.sh` bumps `turn`)
- WAL + 5s busy_timeout for safe parallel SQLite writes
- lock orphan reaping when holder agent disappears
- `/loop` prompt that actually instructs the CC to *act* on messages, not just call `mesh_check`
- spawn cleanup of same-role stale agents + locks + messages
- UTF-8 clean message paths (no double-encoding)

It is not (yet):
- packaged as a Claude Code marketplace skill
- portable to Linux/Windows (AppleScript dependency in `spawn.sh`)
- documented beyond this README

## License

All rights reserved. Open an issue if you'd like to discuss reuse.
