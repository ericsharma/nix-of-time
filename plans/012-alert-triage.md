# Plan 012: A firing alert arrives on the phone already diagnosed, one tap from the fix

> **Executor instructions**: Follow this plan step by step. Run every
> verification command and confirm the expected result before moving to the
> next step. If anything in the "STOP conditions" section occurs, stop and
> report — do not improvise. When done, update the status row for this plan
> in `plans/README.md`.
>
> **Drift check (run first)**: `git diff --stat fe95471..HEAD -- hosts/nixos/optional/monitoring.nix home/trigkey/ docs/services/monitoring.md`
> If any of these changed (other than plan 011's `home/trigkey/fleet.nix` and
> its import line), compare the "Current state" excerpts against the live
> files; on a mismatch, treat it as a STOP condition.

## Status

- **Priority**: P2
- **Effort**: M (about one day after plan 011)
- **Risk**: MED (runs an LLM on alert content; must never run a fix unasked)
- **Depends on**: plans/011-fleet-cli-skill.md (`fleet diagnose` must exist on trigkey)
- **Category**: direction
- **Planned at**: commit `fe95471`, 2026-12-16

## Why this matters

Today a Grafana alert becomes a Home Assistant persistent notification that
says *what* fired ("systemd unit failed: X on gmktec") and nothing else. The
owner then has to open a shell, find the logs, and work out the cause: the
"starting" step that is hardest for them. After this plan, each firing alert
also starts a manymux session on trigkey that already holds the diagnosis:
`fleet diagnose` output read by Claude, giving one cause line and one fix
command. The session rings its bell, so the existing etd → `et-notify` path
pushes it to the E.T. iOS app, with the cause as the text. Tapping the push
opens that session. The fix runs only when the owner answers `y`.

No new app, no new push code, no MCP server (decided with the owner: every
client has a shell on trigkey).

## Current state

- **Alert routing** — `hosts/nixos/optional/monitoring.nix:642-669`. One
  Grafana contact point `home-assistant` with one webhook receiver:
  ```nix
  contactPoints = [
    {
      orgId = 1;
      name = "home-assistant";
      receivers = [
        {
          uid = "ha-webhook";
          type = "webhook";
          settings = {
            url = "http://127.0.0.1:8123/api/webhook/${haWebhookId}";
            httpMethod = "POST";
          };
        }
      ];
    }
  ];
  ```
  The policy sends everything to `home-assistant`, `group_by = [ "grafana_folder" "alertname" ]`,
  `repeat_interval = "24h"`. A contact point with two receivers sends to both,
  so adding a second receiver to this list needs no policy change.
- **Grafana webhook payload** (standard Grafana unified-alerting webhook):
  JSON with `status` (`firing`|`resolved`), `title`, `message`, `groupKey`,
  `commonLabels`, and `alerts[]`, each with `status`, `labels`,
  `annotations` (`summary`), `fingerprint`, `startsAt`.
- **Labels**: every Prometheus series has `instance = <host name>` (`trigkey`,
  `gmktec`, `docker-services`, …; `mkTargets`, monitoring.nix:320-330). The
  failed-unit rule (`uid = "unit-failed"`, ~line 880) also has `name = <unit>`.
  Alerts without an `instance` label (e.g. backup staleness) are about trigkey.
- **Push path, already working** — `home/trigkey/et-notify.nix`. etd (user
  service) follows trigkey's manymux node. When a manymux session rings a
  bell while **nobody is attached**, etd runs `et-notify --manymux` with
  `ETD_SESSION=<session name>` and `ETD_BODY=<the session's terminal title>`
  (`~/etd/crates/etd/src/events.rs`: `Bell => ("bell", e.title.clone())`).
  et-notify pushes to the phone; tapping opens that exact session. It skips
  the push when E.T. is in the foreground (the app vibrates itself) and rate
  limits to one push per session per 10 s. Log: `~/.local/state/et-notify/log`.
- **manymux CLI**: `mm new -d -n <name> <command...>` starts a detached session
  on this machine running `<command>`. `mm ls` lists sessions. Set a terminal
  title with `printf '\033]2;%s\007' "<text>"`; ring the bell with `printf '\a'`.
- **Claude non-interactively** — exemplar `hosts/nixos/gmktec/seerr-recs.nix`:
  runs `claude -p` as `eric` on the subscription login in `~/.claude`, with
  `HOME=/home/eric`. Here, run it with **no tools**: `claude -p --tools "" --output-format json`,
  prompt on stdin. Claude only reads the bundle and answers; it cannot act.
- **Linger** is on for eric (`hosts/nixos/common/default.nix:103`), so user services run at boot.
- Port `4250` is unused in the repo (`grep -rn 4250 --include=*.nix .` → nothing).

## Commands you will need

| Purpose | Command | Expected on success |
|---|---|---|
| Build trigkey | `nix build .#nixosConfigurations.trigkey.config.system.build.toplevel --no-link` | exit 0 |
| Deploy | `deploy` (on trigkey) | switch succeeds |
| Service state | `systemctl --user status alert-triage` | active (running) |
| Logs | `journalctl --user -u alert-triage -n 50` | — |
| Flake check | `nix flake check -L` | exit 0 |

`git add` new files before building.

## Scope

**In scope**
- `home/trigkey/alert-triage.nix` (create): the listener, the session script, the user service
- `home/trigkey/default.nix` (one import line)
- `hosts/nixos/optional/monitoring.nix`: add ONE receiver to the existing `home-assistant` contact point. Nothing else in that file.
- `docs/services/alert-triage.md` (create); a one-line row in `docs/services/README.md` ("trigkey — native"); a one-line link from `docs/services/monitoring.md` where alerts are described

**Out of scope**
- The Home Assistant automation (`homeassistant.nix`) — it keeps working as is.
- `et-notify.nix` and etd — reuse them, don't change them.
- Any change to alert rules, thresholds, or the notification policy.
- Running any fix without an explicit `y` from the owner in the session.

## Git workflow

Commit on `main`, conventional commits, `git pull --rebase` before each commit, push after:
`feat(trigkey): alert-triage diagnoses firing alerts into a manymux session`,
`docs: alert triage`.

## Steps

### Step 1: Write the listener (`alert-triage`)

In `home/trigkey/alert-triage.nix`, a Python program
(`pkgs.writers.writePython3Bin`, pattern from `et-notify.nix`), stdlib only:

- `http.server` on `127.0.0.1:4250`, `POST /alert`. Reply `200` immediately,
  then handle the payload in a background thread (Grafana times out slow
  webhooks).
- For each `alerts[]` item with `status == "firing"`:
  - Dedupe: state file `~/.local/state/alert-triage/seen.json` maps
    `fingerprint → last handled epoch`. Skip if handled in the last 6 h.
  - Global cap: at most 3 triages per hour; over the cap, log and skip.
  - `host = labels.get("instance", "trigkey")`; `unit = labels.get("name")`
    (may be absent).
  - Slug: `alert-<host>-<unit or alertname>`, lowercased, characters outside
    `[a-z0-9-]` → `-`, max 40 chars. This is the manymux session name.
  - If a session with that name already exists (`mm ls` output contains it),
    skip.
  - Start the session: `mm new -d -n <slug> alert-triage-session <host> <unit-or-"-"> <summary>`
    (argument list, never a shell string).
- `resolved` alerts: log only.
- Log every decision to stderr (journald).

**Verify**: build passes (after Step 3 wires it up).

### Step 2: Write the session program (`alert-triage-session`)

Second program in the same file, bash (`pkgs.writeShellApplication`,
pattern from `home/common/deploy.nix`), runtime inputs `coreutils`, `jq`.
Arguments: `<host> <unit|-> <summary>`. It runs inside the manymux session:

1. Set the title `printf '\033]2;%s\007' "diagnosing: <summary>"`.
2. `fleet diagnose <host> [unit] > "$report"` (in `$XDG_STATE_HOME/alert-triage/`), print it.
3. Build the prompt: the alert summary, the report, and these instructions —
   *"Reply ONLY with JSON: {\"cause\": one sentence under 100 chars,
   \"fix\": one shell command to run on trigkey (may use ssh/deploy/systemctl),
   or \"\" if unsure, \"confidence\": \"high\"|\"medium\"|\"low\"}. Do not
   invent units or hosts that are not in the report."*
   Run `timeout 300 claude -p --tools "" --output-format json < prompt` with
   `HOME=/home/eric`. Take `.result`, parse the inner JSON with `jq`. On any
   failure (timeout, non-JSON), cause = `triage failed: read the report above`, fix = "".
4. Print a clear block: `CAUSE: …`, `CONFIDENCE: …`, `FIX: …`.
5. Set the title to `<host>: <cause>` (this becomes the push text), then `printf '\a'`.
6. If fix is non-empty: `read -r -p "Run the fix? [y/N] " a`; only on `y`
   or `Y`, run it with `bash -c "$fix"` and print its exit code. Anything
   else: print `not run`.
7. `exec bash -l` — the session stays open as a normal shell to keep
   working in.

**Verify**: `alert-triage-session trigkey - "test alert"` run by hand in a
terminal (after Step 3's deploy) → prints the report, a CAUSE line, and waits
at the prompt; answer `n` → `not run`, then a shell.

### Step 3: User service and import

In the same file: `home.packages = [ alert-triage-session ]` (so `mm` finds it
on PATH) and

```nix
systemd.user.services.alert-triage = {
  Unit.Description = "Diagnose firing Grafana alerts into manymux sessions";
  Service = {
    ExecStart = "${alert-triage}/bin/alert-triage";
    Restart = "on-failure";
    Environment = [ "PATH=/etc/profiles/per-user/eric/bin:/run/current-system/sw/bin" ];
  };
  Install.WantedBy = [ "default.target" ];
};
```

The PATH gives it `mm`, `fleet`, `claude` and `alert-triage-session` the
same way an interactive shell has them. Add `./alert-triage.nix` to
`home/trigkey/default.nix` imports, after `./fleet.nix`.

**Verify**: `deploy` → then `systemctl --user is-active alert-triage` → `active`;
`ss -ltn | grep 127.0.0.1:4250` → one line.

### Step 4: End-to-end test before wiring Grafana

With E.T. closed on the phone (otherwise the push is skipped on purpose):

```bash
curl -s -X POST localhost:4250/alert -H 'content-type: application/json' -d '{
 "status":"firing","alerts":[{"status":"firing","fingerprint":"test1",
 "labels":{"alertname":"systemd unit failed","instance":"trigkey","name":"alert-triage-test.service"},
 "annotations":{"summary":"alert-triage-test.service is failed on trigkey"}}]}'
```

**Verify**:
- `mm ls` → a session `alert-trigkey-alert-triage-test-service` (or similar slug).
- Within ~5 min: `tail ~/.local/state/et-notify/log` → a line for that session with an APNs `200`.
- Phone shows a push whose text starts `trigkey:`; tapping it opens the session at the `Run the fix?` prompt.
- Sending the same curl again → journal says skipped (dedupe); no second session.
- Clean up: `mm kill <session>`, delete `test1` from `seen.json`.

If no push arrives: check the et-notify log first (`skip … E.T. is open` is
expected while the app is open).

### Step 5: Add the Grafana receiver

In `hosts/nixos/optional/monitoring.nix`, inside the existing `home-assistant`
contact point's `receivers` list, after `ha-webhook`, add:

```nix
# Also start a diagnosed manymux session for each firing alert;
# its bell pushes to E.T. See home/trigkey/alert-triage.nix.
{
  uid = "alert-triage";
  type = "webhook";
  settings = {
    url = "http://127.0.0.1:4250/alert";
    httpMethod = "POST";
  };
}
```

**Verify**: `deploy`; then
`curl -s -u admin:<grafana admin password from sops, do not print it> localhost:3000/api/v1/provisioning/contact-points | jq '.[].uid'`
→ includes `"ha-webhook"` and `"alert-triage"`. (If the admin credential is
not easy to get, verify instead via the Grafana UI: Alerting → Contact points
→ home-assistant shows 2 integrations.) Then in the Grafana UI, use the
contact point's **Test** button → a session appears in `mm ls`.

### Step 6: Docs

`docs/services/alert-triage.md`: what happens on an alert, where sessions
appear (`mm ls`, names `alert-<host>-…`), the safety rules (Claude has no
tools; fix runs only on `y`; 6 h dedupe; 3 per hour cap), how to turn it off
(remove the receiver), logs (`journalctl --user -u alert-triage`). Index row
in `docs/services/README.md`, a link from `docs/services/monitoring.md`.

**Verify**: `nix flake check -L` → exit 0.

## Test plan

No test harness exists for these scripts; Step 4 is the end-to-end test.
Also check:
- Malformed POST (`-d 'nope'`) → `200`, journal logs a parse error, service still active.
- Claude failure: run Step 2 with `PATH` lacking `claude` → `triage failed` cause, still a shell.
- Alert without `instance`/`name` labels → host `trigkey`, slug from `alertname`.

## Done criteria

- [ ] `nix flake check -L` exits 0
- [ ] `systemctl --user is-active alert-triage` → `active` on trigkey
- [ ] Step 4 test produced a push on the phone that opened the session
- [ ] Repeat POST of the same fingerprint creates no second session
- [ ] `grep -n 'tools ""' home/trigkey/alert-triage.nix` → one match (Claude has no tools)
- [ ] `grep -n "shell=True" home/trigkey/alert-triage.nix` → no matches
- [ ] Grafana contact point `home-assistant` has both receivers; the HA notification still appears for a test alert
- [ ] `plans/README.md` row 012 updated

## STOP conditions

- `fleet diagnose` does not exist (plan 011 not done).
- `claude -p --tools ""` is rejected by the installed Claude Code version — report the version; do NOT give Claude tools instead.
- etd does not push for a bell in a detached session that was never attached (Step 4 has no et-notify log line after the bell). Report; do not call `et-notify` directly as a workaround without asking.
- Grafana rejects a second receiver in the contact point.
- Anything would make a fix run without the owner typing `y`.

## Maintenance notes

- The push text is the terminal title set in Step 2.5. If etd changes what it sends for a bell (`events.rs`), the text changes.
- Claude login expiry breaks triage quietly (the session says `triage failed`); same fix as seerr-recs: `claude` then `/login`.
- New alert rules need nothing: every firing alert flows through the same receiver. Add an `instance` label to rules about other hosts so triage diagnoses the right host.
- Reviewer: check that alert text never reaches a shell unquoted (it goes to `mm new` as an argv item and to Claude via stdin only), and that the fix runs only after `y`.
