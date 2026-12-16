"""Fleet agent: an alert or the daily sweep -> a Claude diagnosis -> E.T.

    serve  Grafana's webhook on 127.0.0.1:4260. Queues one job per newly
           firing alert; a resolved alert may queue again when it fires again.
    run    Drains the queue. Per job: `claude -p` with read-only tools, a
           report file, a manymux session that resumes the conversation, and
           a push to E.T. that opens that session.
    sweep  Queues the daily health sweep.

Wiring and limits: fleet-agent.nix. Use and fix: docs/services/fleet-agent.md.
"""

import json
import os
import re
import subprocess
import sys
import time
import uuid
from http.server import BaseHTTPRequestHandler, HTTPServer
from pathlib import Path

STATE = Path(os.environ["FLEET_AGENT_STATE"])
QUEUE = STATE / "queue"
REPORTS = STATE / "reports"
SEEN = STATE / "seen.json"  # alert fingerprint -> time it was queued
RUNS = STATE / "runs.json"  # times of past runs, for the daily cap
SESSIONS = STATE / "sessions.json"  # manymux session -> time it was opened
LOG = STATE / "log"

REPO = Path.home() / "nixos-config"
CLAUDE = str(Path.home() / ".local/bin/claude")
ET_NOTIFY = "/etc/profiles/per-user/eric/bin/et-notify"
PORT = 4260
MAX_RUNS_PER_DAY = 8  # a burst of alerts must not become a burst of runs
SEEN_TTL = 7 * 86400  # a still-firing alert is diagnosed once a week at most
SESSION_TTL = 3 * 86400  # then its manymux session is closed
RUN_TIMEOUT = 20 * 60

# The headless run may do this and nothing else (dontAsk refuses the rest
# without asking). fleet-ro and fleet-prom carry their own read-only lists.
SETTINGS = {
    "permissions": {
        "defaultMode": "dontAsk",
        "allow": [
            "Bash(fleet-ro:*)",
            "Bash(fleet-prom:*)",
            "Bash(pangolin/check.sh)",
            f"Bash({REPO}/pangolin/check.sh)",
            "Bash(git log:*)",
            "Bash(git show:*)",
            "Bash(git diff:*)",
            f"Read(/{REPO}/**)",
        ],
    }
}

TOOLS = """Your tools (nothing else is allowed, so do not try other commands):
- `fleet-ro <host> <command> [args]`: one read-only command on a host.
  Hosts: trigkey (this machine), gmktec (media, backups target, Switch),
  docker-services (the Incus LXC on trigkey that runs the Docker stacks),
  racknerd-pangolin and racknerd (the two public Pangolin nodes).
  Commands: journalctl, systemctl (status show cat list-units list-timers
  list-unit-files is-active is-failed is-enabled, or --failed), df, free,
  uptime, findmnt, lsblk, uname, ss, ip (show forms), docker|podman (ps logs
  inspect images top port, stats --no-stream), wg show, nft list.
  No pipes: filter with journalctl's own -n, -p, --since and --grep.
  On trigkey, `fleet-ro trigkey systemctl --user ...` shows eric's user units.
- `fleet-prom '<PromQL>'` or `fleet-prom --range 6h '<PromQL>'`: trigkey's
  Prometheus (jobs: node with instances trigkey gmktec docker-services
  racknerd-pangolin racknerd; cadvisor; blackbox; portless).
- `pangolin/check.sh`: Pangolin routes vs pangolin/blueprints/, dead targets.
- Read, Grep, Glob inside ~/nixos-config (the working directory): every
  host's NixOS config. CLAUDE.md has the conventions, docs/ explains each
  service. `git log`, `git show`, `git diff` there: a recent change is often
  the cause.
You are read-only. You cannot change anything; propose the fix instead."""

ANSWER = """Answer in this shape. The owner reads it on a phone.
Line 1: one sentence under 120 characters, the cause and then the fix. For
example: "podman-kavita exits: Docker Hub 429 on pull -> pin the image by
digest and redeploy". If you could not find the cause, say so and what to
check next.
Then three short sections:
**What happened**: 2 to 4 bullets, each with its evidence (the command and the
line of output that proves it).
**Fix**: numbered steps with the exact commands or file edits. Deploys use
`deploy` (this host), `deploy <host>`, see CLAUDE.md.
**Confidence**: high, medium or low, and why.
After your answer the owner may continue this conversation to apply the fix."""


def log(msg):
    STATE.mkdir(parents=True, exist_ok=True)
    if LOG.exists() and LOG.stat().st_size > 500_000:
        LOG.rename(STATE / "log.1")
    with LOG.open("a") as f:
        f.write(f"{time.strftime('%F %T')} {msg}\n")


def load(path, default):
    try:
        return json.loads(path.read_text())
    except (OSError, ValueError):
        return default


def save(path, data):
    tmp = path.with_suffix(".tmp")
    tmp.write_text(json.dumps(data))
    tmp.replace(path)


def enqueue(job):
    QUEUE.mkdir(parents=True, exist_ok=True)
    name = f"{time.time_ns()}-{job['kind']}.json"
    tmp = STATE / f".{name}"
    tmp.write_text(json.dumps(job))
    tmp.replace(QUEUE / name)  # the path unit sees only finished files
    log(f"queued {name}: {job.get('title', '')}")


# ── serve ──────────────────────────────────────────────────────────────────


class Hook(BaseHTTPRequestHandler):
    def do_POST(self):
        try:
            body = json.loads(self.rfile.read(int(self.headers.get("Content-Length", 0))))
            handle_grafana(body)
            self.send_response(204)
        except Exception as error:  # never make Grafana retry forever
            log(f"hook error: {error!r}")
            self.send_response(400)
        self.end_headers()

    def log_message(self, *args):
        pass


def handle_grafana(body):
    seen = load(SEEN, {})
    now = time.time()
    seen = {fp: t for fp, t in seen.items() if now - t < SEEN_TTL}
    for alert in body.get("alerts", []):
        labels = alert.get("labels", {})
        fp = alert.get("fingerprint") or json.dumps(labels, sort_keys=True)
        if alert.get("status") == "resolved":
            seen.pop(fp, None)
            continue
        if fp in seen:
            continue
        seen[fp] = now
        title = labels.get("alertname", "alert")
        enqueue({
            "kind": "alert",
            "title": title,
            "alert": {k: alert.get(k) for k in ("labels", "annotations", "startsAt", "values", "valueString")},
        })
    save(SEEN, seen)


def serve():
    STATE.mkdir(parents=True, exist_ok=True)
    HTTPServer(("127.0.0.1", PORT), Hook).serve_forever()


# ── run ────────────────────────────────────────────────────────────────────


def prompt_for(job):
    if job["kind"] == "sweep":
        task = """Daily health sweep of the whole fleet. Check, in this order:
1. Failed units on every host: `fleet-ro <host> systemctl --failed`, and
   `fleet-ro trigkey systemctl --user --failed`.
2. Disks above 85% used: fleet-prom on node_filesystem_avail_bytes.
3. Backups: `fleet-prom 'time() - restic_last_success_timestamp_seconds'`.
4. Scrape targets down: `fleet-prom 'up == 0'`.
5. `pangolin/check.sh`.
6. Errors in the last 24 h worth a look: `fleet-ro <host> journalctl -p err
   --since -24h -n 50 --no-pager` on trigkey and gmktec.
(Grafana's alerts are not in Prometheus; these checks cover their causes.)
Line 1 is exactly "All clear" if nothing needs the owner. Otherwise line 1 is
the most important problem and its fix, and the sections cover every problem
found, most important first."""
    else:
        task = "Grafana fired this alert. Find the cause and propose one fix.\n\n" + json.dumps(job["alert"], indent=2)
    return f"You are the fleet agent for Eric's homelab.\n\n{task}\n\n{TOOLS}\n\n{ANSWER}"


def headline(text):
    for line in text.splitlines():
        line = line.strip().lstrip("#*> ").strip("* ")
        if line:
            return line[:160]
    return "No answer"


def slug(s):
    return re.sub(r"[^a-z0-9]+", "-", s.lower()).strip("-")[:24] or "alert"


def run_job(job):
    sid = str(uuid.uuid4())
    cmd = [
        CLAUDE, "-p", "--session-id", sid,
        "--permission-mode", "dontAsk",
        "--setting-sources", "user",
        "--strict-mcp-config",
        "--settings", json.dumps(SETTINGS),
        "--output-format", "json",
        prompt_for(job),
    ]
    started = time.time()
    proc = subprocess.run(cmd, cwd=REPO, capture_output=True, text=True, timeout=RUN_TIMEOUT)
    try:
        result = json.loads(proc.stdout)
    except ValueError:
        result = {"result": "", "is_error": True}
    text = result.get("result") or proc.stderr.strip() or "The run produced no answer."
    head = headline(text)
    cost = result.get("total_cost_usd")
    log(f"{job['title']}: {round(time.time() - started)}s, cost {cost}, error {result.get('is_error')}: {head}")

    REPORTS.mkdir(parents=True, exist_ok=True)
    name = f"{time.strftime('%Y%m%d-%H%M%S')}-{slug(job['title'])}"
    (REPORTS / f"{name}.md").write_text(
        f"# {job['title']}\n\nsession: {sid} (`cd ~/nixos-config && claude --resume {sid}`)\n\n{text}\n"
    )

    if job["kind"] == "sweep" and head.lower().startswith("all clear"):
        return
    session = f"fleet-{slug(job['title'])}-{sid[:4]}"
    # The conversation is stored per working directory, so resume it there.
    subprocess.run(
        ["mm", "new", "-d", "-n", session, "local", "sh", "-c", f"cd {REPO} && exec {CLAUDE} --resume {sid}"],
        capture_output=True, text=True, timeout=30,
    )
    sessions = load(SESSIONS, {})
    sessions[session] = time.time()
    save(SESSIONS, sessions)
    # et-notify's manymux mode: a tap on the push opens this session in E.T.
    env = dict(os.environ, ETD_MACHINE="trigkey", ETD_SESSION=session, ETD_BODY=head)
    subprocess.run([ET_NOTIFY, "--manymux"], env=env, timeout=60)


def close_old_sessions():
    # The report file keeps the diagnosis; `claude --resume <id>` reopens it.
    sessions = load(SESSIONS, {})
    for name, opened in list(sessions.items()):
        if time.time() - opened > SESSION_TTL:
            subprocess.run(["mm", "kill", name], capture_output=True, timeout=30)
            del sessions[name]
            log(f"closed {name}")
    save(SESSIONS, sessions)


def run():
    close_old_sessions()
    runs = [t for t in load(RUNS, []) if time.time() - t < 86400]
    for path in sorted(QUEUE.glob("*.json")):
        job = load(path, None)
        path.unlink()
        if not job:
            continue
        if len(runs) >= MAX_RUNS_PER_DAY:
            log(f"skipped {job.get('title')}: {MAX_RUNS_PER_DAY} runs in 24 h")
            continue
        runs.append(time.time())
        save(RUNS, runs)
        try:
            run_job(job)
        except Exception as error:
            log(f"run error for {job.get('title')}: {error!r}")


def sweep():
    enqueue({"kind": "sweep", "title": "daily sweep"})


if __name__ == "__main__":
    {"serve": serve, "run": run, "sweep": sweep}[sys.argv[1]]()
