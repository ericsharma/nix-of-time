# Fleet agent

A Grafana alert, or the daily sweep at 07:30, starts Claude on trigkey with read-only tools. Claude finds the cause and proposes one fix. You get a push in E.T. Its first line is the cause and the fix. Tap it to open a manymux session that resumes the same conversation. To apply the fix, ask there; Claude then asks before each action, as usual.

Module: `home/trigkey/fleet-agent.nix` (user services of `eric`), script `home/trigkey/fleet-agent.py`. Grafana posts to `127.0.0.1:4260` (`optional/monitoring.nix`, contact point `home-assistant`, next to the Home Assistant webhook).

| | |
|---|---|
| Reports | `~/.local/state/fleet-agent/reports/` (one Markdown file per run, with the session id) |
| Log | `~/.local/state/fleet-agent/log` (time, cost and first line of each run) |
| Sessions | `fleet-<alert>-<id>` in `mm ls`; closed after 3 days. Reopen an old one: `cd ~/nixos-config && claude --resume <id>` |
| Limits | 8 runs per 24 h; an alert runs again only after it resolved, or after 7 days of firing; 20 min per run |

## What the headless run can do

Only this (`--permission-mode dontAsk` refuses everything else without asking, and no MCP servers load):

- `fleet-ro <host> <command>`: read-only commands on trigkey, gmktec, docker-services, racknerd-pangolin and racknerd (hosts from `inventory.deployTargets`). The list of commands and arguments is in the script; anything else exits 3 with `fleet-ro: refused`. Arguments are quoted before they reach a remote shell.
- `fleet-prom`: queries to trigkey's Prometheus.
- `pangolin/check.sh`, and `git log`/`show`/`diff`.
- Read, Grep, Glob inside `~/nixos-config`.

`fleet-ro` and `fleet-prom` are the security boundary. Keep them read-only: a command added there is one any alert can run.

## Use

- Test it: `curl -X POST http://127.0.0.1:4260/grafana -d '{"alerts":[{"status":"firing","fingerprint":"test-1","labels":{"alertname":"test"},"annotations":{"summary":"..."}}]}'`. A new fingerprint each time, or it is skipped as already seen.
- Run the sweep now: `systemctl --user start fleet-agent-sweep`. It pushes only if something needs you; "All clear" goes to the report only.
- See what runs: `journalctl --user -u fleet-agent -u fleet-agent-hook`.

## Fix

| Symptom | Check |
|---|---|
| No push after an alert | `tail ~/.local/state/fleet-agent/log`: "queued" missing means Grafana did not post (contact point); "skipped" means the daily cap. Push lines: `~/.local/state/et-notify/log`. No push while E.T. is open. |
| Runs fail with an auth error | The Claude login expired: run `claude`, then `/login`. |
| The diagnosis says a command was refused | Expected for anything outside the list. Add a read-only command to `fleet-ro` only if it cannot change anything. |
