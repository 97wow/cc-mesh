#!/usr/bin/env python3
# Mesh v2 Web 仪表盘 — 只读视图
# 用 stdlib 启 http.server + sqlite3，零依赖，单文件
# 启动: python3 dashboard.py [--port 8765] [--db ~/.claude/mesh/mesh.db]
import argparse
import http.server
import json
import os
import sqlite3
import sys
import time
from urllib.parse import urlparse, parse_qs

DEFAULT_DB = os.path.expanduser("~/.claude/mesh/mesh.db")
DEFAULT_PORT = 8765

INDEX_HTML = r"""<!DOCTYPE html>
<html lang="zh-CN"><head>
<meta charset="utf-8">
<title>Mesh v2 Dashboard</title>
<style>
:root{--bg:#0f1419;--panel:#1a1f29;--border:#252b36;--text:#e3e8ef;--mute:#8a95a8;--accent:#5eb3ff;--ok:#34d399;--warn:#fbbf24;--urg:#f87171}
*{box-sizing:border-box;margin:0;padding:0}
body{font:14px/1.5 -apple-system,BlinkMacSystemFont,"Helvetica Neue",sans-serif;background:var(--bg);color:var(--text);padding:16px}
header{display:flex;justify-content:space-between;align-items:baseline;margin-bottom:16px}
h1{font-size:20px;font-weight:600}
.meta{color:var(--mute);font-size:12px}
.grid{display:grid;grid-template-columns:1fr 1.4fr 1fr;gap:16px}
.panel{background:var(--panel);border:1px solid var(--border);border-radius:8px;padding:14px;min-height:200px}
.panel h2{font-size:13px;text-transform:uppercase;letter-spacing:.05em;color:var(--mute);margin-bottom:12px;font-weight:600}
.row{display:flex;justify-content:space-between;align-items:center;padding:8px 0;border-bottom:1px solid var(--border)}
.row:last-child{border-bottom:none}
.dot{display:inline-block;width:8px;height:8px;border-radius:50%;background:var(--ok);margin-right:8px;vertical-align:middle}
.dot.idle{background:var(--mute)}
.dot.stale{background:var(--warn)}
.name{font-weight:500}
.role{color:var(--mute);font-size:12px;margin-left:4px}
.status{color:var(--mute);font-size:12px;margin-top:2px}
.turn{font-variant-numeric:tabular-nums;color:var(--accent);font-size:12px;font-weight:500}
.msg-row{padding:8px 0;border-bottom:1px solid var(--border);font-size:13px}
.msg-row:last-child{border-bottom:none}
.msg-head{display:flex;justify-content:space-between;color:var(--mute);font-size:11px;margin-bottom:3px}
.msg-from{color:var(--accent);font-weight:500}
.msg-to{color:var(--mute)}
.msg-body{font-family:"SF Mono",Menlo,monospace;font-size:12px;color:var(--text);white-space:pre-wrap;word-break:break-all;max-height:60px;overflow:hidden}
.tag{display:inline-block;padding:1px 6px;border-radius:3px;font-size:10px;text-transform:uppercase;letter-spacing:.05em;margin-left:4px}
.tag.urgent{background:var(--urg);color:#fff}
.tag.unread{background:var(--accent);color:#fff}
.tag.broadcast{background:var(--mute);color:#fff}
.empty{color:var(--mute);font-style:italic;padding:20px 0;text-align:center}
.lock-row{padding:6px 0;border-bottom:1px solid var(--border);font-size:12px}
.lock-row:last-child{border-bottom:none}
.lock-file{font-family:"SF Mono",Menlo,monospace;word-break:break-all}
.lock-meta{color:var(--mute);font-size:11px;margin-top:2px}
footer{margin-top:20px;color:var(--mute);font-size:11px;text-align:center}
@media (max-width:1000px){.grid{grid-template-columns:1fr}}
</style></head>
<body>
<header>
  <h1>Mesh v2 Dashboard</h1>
  <span class="meta" id="meta">loading...</span>
</header>
<div class="grid">
  <div class="panel"><h2>Agents</h2><div id="agents"></div></div>
  <div class="panel"><h2>Messages (latest 50)</h2><div id="messages"></div></div>
  <div class="panel"><h2>File Locks</h2><div id="locks"></div></div>
</div>
<footer>read-only · refresh every 3s · DB: <span id="dbpath"></span></footer>
<script>
const fmt = ts => {
  if (!ts) return "-";
  const d = new Date(ts*1000), now = Date.now()/1000, age = now - ts;
  if (age < 60) return Math.floor(age)+"s ago";
  if (age < 3600) return Math.floor(age/60)+"m ago";
  if (age < 86400) return Math.floor(age/3600)+"h ago";
  return d.toLocaleString();
};
const esc = s => { const d=document.createElement('div'); d.textContent=s; return d.innerHTML; };
const truncate = (s,n) => s && s.length > n ? s.substring(0,n)+"..." : s;

async function refresh(){
  try {
    const [a, m, l, s] = await Promise.all([
      fetch("/api/agents").then(r=>r.json()),
      fetch("/api/messages?limit=50").then(r=>r.json()),
      fetch("/api/locks").then(r=>r.json()),
      fetch("/api/stats").then(r=>r.json()),
    ]);

    // agents
    const aEl = document.getElementById("agents");
    if (a.length === 0) aEl.innerHTML = '<div class="empty">no agents online</div>';
    else aEl.innerHTML = a.map(x => {
      const age = Date.now()/1000 - x.updated_at;
      const cls = age < 30 ? '' : age < 300 ? 'idle' : 'stale';
      return `<div class="row"><div>
        <span class="dot ${cls}"></span><span class="name">${esc(x.name)}</span><span class="role">${esc(x.role)}</span>
        <div class="status">${esc(x.status || "—")}</div>
      </div><div style="text-align:right">
        <div class="turn">t${x.turn}</div>
        <div class="status">${fmt(x.updated_at)}</div>
      </div></div>`;
    }).join("");

    // messages
    const mEl = document.getElementById("messages");
    if (m.length === 0) mEl.innerHTML = '<div class="empty">no messages</div>';
    else mEl.innerHTML = m.map(x => {
      const tags = [];
      if (x.urgent) tags.push('<span class="tag urgent">urgent</span>');
      if (!x.read) tags.push('<span class="tag unread">unread</span>');
      if (!x.to_agent) tags.push('<span class="tag broadcast">broadcast</span>');
      const to = x.to_agent || "ALL";
      return `<div class="msg-row">
        <div class="msg-head">
          <span><span class="msg-from">${esc(x.from_name||x.from_agent)}</span> → <span class="msg-to">${esc(to)}</span>${tags.join("")}</span>
          <span>${fmt(x.created_at)}</span>
        </div>
        <div class="msg-body">${esc(truncate(x.body, 240))}</div>
      </div>`;
    }).join("");

    // locks
    const lEl = document.getElementById("locks");
    if (l.length === 0) lEl.innerHTML = '<div class="empty">no locks</div>';
    else lEl.innerHTML = l.map(x => {
      const remain = x.expires_at - Date.now()/1000;
      const status = remain < 0 ? "expired" : `expires in ${Math.floor(remain)}s`;
      return `<div class="lock-row">
        <div class="lock-file">${esc(x.file_path)}</div>
        <div class="lock-meta">${esc(x.holder_name)} (${esc(x.holder_agent)}) · ${status}</div>
      </div>`;
    }).join("");

    document.getElementById("meta").textContent =
      `${s.agents} agents · ${s.messages_unread} unread / ${s.messages_total} msgs · ${s.locks} locks · updated ${new Date().toLocaleTimeString()}`;
    document.getElementById("dbpath").textContent = s.db_path;
  } catch(e) {
    document.getElementById("meta").textContent = "error: " + e.message;
  }
}
refresh();
setInterval(refresh, 3000);
</script></body></html>
"""


def open_db(path):
    if not os.path.exists(path):
        return None
    conn = sqlite3.connect(f"file:{path}?mode=ro", uri=True)
    conn.row_factory = sqlite3.Row
    return conn


def make_handler(db_path):
    class Handler(http.server.BaseHTTPRequestHandler):
        def log_message(self, fmt, *args):
            # 静默访问日志（终端不刷屏）
            pass

        def _send_json(self, payload, status=200):
            body = json.dumps(payload, ensure_ascii=False).encode("utf-8")
            self.send_response(status)
            self.send_header("Content-Type", "application/json; charset=utf-8")
            self.send_header("Cache-Control", "no-store")
            self.send_header("Content-Length", str(len(body)))
            self.end_headers()
            self.wfile.write(body)

        def _send_html(self, html):
            body = html.encode("utf-8")
            self.send_response(200)
            self.send_header("Content-Type", "text/html; charset=utf-8")
            self.send_header("Content-Length", str(len(body)))
            self.end_headers()
            self.wfile.write(body)

        def _send_error(self, status, msg):
            self._send_json({"error": msg}, status=status)

        def _query(self, sql, params=()):
            conn = open_db(db_path)
            if conn is None:
                return None
            try:
                cur = conn.execute(sql, params)
                return [dict(r) for r in cur.fetchall()]
            finally:
                conn.close()

        def do_GET(self):
            parsed = urlparse(self.path)
            path = parsed.path
            qs = parse_qs(parsed.query)

            if path == "/" or path == "/index.html":
                self._send_html(INDEX_HTML)
                return

            if path == "/api/agents":
                rows = self._query(
                    "SELECT id, role, name, status, turn, files, project_root, updated_at "
                    "FROM agents ORDER BY updated_at DESC"
                )
                if rows is None:
                    self._send_error(503, "db not available")
                    return
                self._send_json(rows)
                return

            if path == "/api/messages":
                try:
                    limit = int(qs.get("limit", ["50"])[0])
                except ValueError:
                    limit = 50
                limit = max(1, min(500, limit))
                rows = self._query(
                    "SELECT id, from_agent, from_name, to_agent, body, urgent, read, "
                    "created_at, read_at FROM messages "
                    "ORDER BY created_at DESC LIMIT ?",
                    (limit,),
                )
                if rows is None:
                    self._send_error(503, "db not available")
                    return
                self._send_json(rows)
                return

            if path == "/api/locks":
                rows = self._query(
                    "SELECT file_path, holder_agent, holder_name, acquired_at, expires_at "
                    "FROM locks ORDER BY acquired_at DESC"
                )
                if rows is None:
                    self._send_error(503, "db not available")
                    return
                self._send_json(rows)
                return

            if path == "/api/stats":
                if not os.path.exists(db_path):
                    self._send_json({
                        "agents": 0, "messages_total": 0, "messages_unread": 0,
                        "locks": 0, "db_path": db_path, "db_exists": False,
                    })
                    return
                conn = open_db(db_path)
                try:
                    agents = conn.execute("SELECT COUNT(*) FROM agents").fetchone()[0]
                    msg_total = conn.execute("SELECT COUNT(*) FROM messages").fetchone()[0]
                    msg_unread = conn.execute("SELECT COUNT(*) FROM messages WHERE read=0").fetchone()[0]
                    locks = conn.execute("SELECT COUNT(*) FROM locks").fetchone()[0]
                finally:
                    conn.close()
                self._send_json({
                    "agents": agents,
                    "messages_total": msg_total,
                    "messages_unread": msg_unread,
                    "locks": locks,
                    "db_path": db_path,
                    "db_exists": True,
                })
                return

            self._send_error(404, "not found")

    return Handler


def main():
    ap = argparse.ArgumentParser(description="Mesh v2 read-only dashboard")
    ap.add_argument("--port", type=int, default=DEFAULT_PORT)
    ap.add_argument("--db", default=DEFAULT_DB)
    ap.add_argument("--bind", default="127.0.0.1", help="bind address (default: localhost only)")
    args = ap.parse_args()

    db = os.path.expanduser(args.db)
    if not os.path.exists(db):
        print(f"[dashboard] WARNING: DB not found at {db} — will show empty state until it appears",
              file=sys.stderr)

    handler = make_handler(db)
    server = http.server.ThreadingHTTPServer((args.bind, args.port), handler)
    print(f"[dashboard] http://{args.bind}:{args.port}  (db={db})", file=sys.stderr)
    try:
        server.serve_forever()
    except KeyboardInterrupt:
        print("\n[dashboard] stopped", file=sys.stderr)


if __name__ == "__main__":
    main()
