{ pkgs, ... }:

# Push notifications to the E.T. iOS app when a manymux session rings its bell.
#
# Bells mean "come back": a long shell command finished (../common/shell.nix
# rings after >= 15 s) or Claude Code wants input (Claude's
# preferredNotifChannel = terminal_bell). Each machine's etd follows its own
# manymux node and sends the bell to trigkey's etd, which runs
# `et-notify --manymux`; that sends an APNs push to every phone that
# registered a token in ~/.config/et/devices/ (the app writes it there).
# The tmux path (`et-notify <window>`) stays for E.T.'s tmux mode, but no
# tmux hook runs it here any more (the tmux workspace is gone; see `ws`).
#
# No push while E.T. is open: the app vibrates itself. "Open" means E.T.
# touched ~/.local/state/et-notify/foreground in the last minute (it does
# every 20 s while connected). An attached control client is not proof:
# when iOS kills the app, its SSH session can linger for hours.
let
  apnsKeyId = "K5P349DQTD"; # Sandbox & Production
  teamId = "9MY2559FS4";
  apnsKeyPath = "/run/secrets/et-apns-key"; # hosts/nixos/optional/et-push.nix

  et-notify =
    pkgs.writers.writePython3Bin "et-notify"
      {
        libraries = [ pkgs.python3Packages.cryptography ];
        flakeIgnore = [ "E501" ];
      }
      ''
        import base64
        import json
        import os
        import pathlib
        import re
        import subprocess
        import sys
        import time

        from cryptography.hazmat.primitives import hashes, serialization
        from cryptography.hazmat.primitives.asymmetric import ec
        from cryptography.hazmat.primitives.asymmetric.utils import decode_dss_signature

        TMUX = "${pkgs.tmux}/bin/tmux"
        CURL = "${pkgs.curl}/bin/curl"
        KEY_ID = "${apnsKeyId}"
        TEAM_ID = "${teamId}"
        KEY_PATH = "${apnsKeyPath}"
        DEVICES = pathlib.Path.home() / ".config/et/devices"
        STATE = pathlib.Path.home() / ".local/state/et-notify"
        MIN_INTERVAL = 10  # seconds between pushes for the same window
        FOREGROUND = STATE / "foreground"  # touched by E.T. while it is open
        FOREGROUND_FRESH = 60  # seconds
        JWT_CACHE = STATE / "jwt"  # the last APNs token (apns_token)
        ACTIVITIES = STATE / "activities.json"  # agent -> environment -> broadcast channel
        BUNDLE = "xyz.ericsharma.et"


        def log(msg):
            STATE.mkdir(parents=True, exist_ok=True)
            path = STATE / "log"
            if path.exists() and path.stat().st_size > 200_000:
                path.rename(STATE / "log.1")
            with path.open("a") as f:
                f.write(f"{time.strftime('%F %T')} {msg}\n")


        def tmux(*args):
            return subprocess.run([TMUX, *args], capture_output=True, text=True).stdout


        def b64(data):
            return base64.urlsafe_b64encode(data).rstrip(b"=").decode()


        def apns_jwt():
            key = serialization.load_pem_private_key(pathlib.Path(KEY_PATH).read_bytes(), password=None)
            header = b64(json.dumps({"alg": "ES256", "kid": KEY_ID}).encode())
            claims = b64(json.dumps({"iss": TEAM_ID, "iat": int(time.time())}).encode())
            signing_input = f"{header}.{claims}".encode()
            r, s = decode_dss_signature(key.sign(signing_input, ec.ECDSA(hashes.SHA256())))
            return f"{header}.{claims}.{b64(r.to_bytes(32, 'big') + s.to_bytes(32, 'big'))}"


        def apns_token():
            # One token for 50 minutes: APNs refuses a new one more often than
            # every 20 (TooManyProviderTokenUpdates), and Live Activity updates
            # come far more often than bells.
            if JWT_CACHE.exists() and time.time() - JWT_CACHE.stat().st_mtime < 3000:
                return JWT_CACHE.read_text().strip()
            token = apns_jwt()
            STATE.mkdir(parents=True, exist_ok=True)
            fd = os.open(JWT_CACHE, os.O_WRONLY | os.O_CREAT | os.O_TRUNC, 0o600)
            with os.fdopen(fd, "w") as f:
                f.write(token)
            return token


        def apns(method, url, token, headers, body=None):
            # One HTTP/2 request to APNs: (status code, response headers and body).
            args = [CURL, "--silent", "--http2", "--max-time", "10", "--request", method, "--include",
                    "--write-out", "\n%{http_code}", "-H", f"authorization: bearer {token}"]
            for header in headers:
                args += ["-H", header]
            if body is not None:
                args += ["--data", json.dumps(body)]
            out = subprocess.run([*args, url], capture_output=True, text=True).stdout
            text, _, code = out.rpartition("\n")
            return code.strip(), text


        def manage_host(environment):
            if environment == "development":
                return "api-manage-broadcast.sandbox.push.apple.com:2195"
            return "api-manage-broadcast.push.apple.com:2196"


        def create_channel(token, environment):
            code, text = apns("POST", f"https://{manage_host(environment)}/1/apps/{BUNDLE}/channels", token, [],
                              {"message-storage-policy": 1, "push-type": "LiveActivity"})
            found = re.search(r"^apns-channel-id:\s*(\S+)", text, re.I | re.M)
            if code != "201" or not found:
                log(f"activity: no channel ({environment}): {code} {text[-300:]}")
                return None
            return found.group(1)


        def activity_main():
            # Run by the Board's etd for one Live Activity push: one APNs
            # broadcast channel per agent; push-to-start subscribes the new
            # activity to it (et-ios docs/PLAN-board.md 6.1; etd
            # crates/etd/src/events.rs sets these).
            event = os.environ.get("ETD_EVENT", "")
            agent = os.environ.get("ETD_AGENT", "")
            machine, _, session = agent.partition("/")
            state = os.environ.get("ETD_STATE", "")
            task = os.environ.get("ETD_TASK", "")
            content = {"state": state, "task": task, "since": int(os.environ.get("ETD_SINCE") or 0)}
            devices = [json.loads(p.read_text()) for p in sorted(DEVICES.glob("*.json"))] if DEVICES.exists() else []
            devices = [d for d in devices if d.get("activity_token")]
            channels = json.loads(ACTIVITIES.read_text()) if ACTIVITIES.exists() else {}
            mine = channels.setdefault(agent, {})
            token = apns_token()
            now = int(time.time())
            for environment in sorted({d.get("environment", "production") for d in devices} | set(mine)):
                api = "api.sandbox.push.apple.com" if environment == "development" else "api.push.apple.com"
                if event == "start":
                    if environment not in mine:
                        channel = create_channel(token, environment)
                        if not channel:
                            continue
                        mine[environment] = channel
                    attributes = {"agent": agent, "machine": machine, "session": session,
                                  "project": os.environ.get("ETD_PROJECT", "")}
                    aps = {"timestamp": now, "event": "start", "content-state": content,
                           "attributes-type": "BoardAgentAttributes", "attributes": attributes,
                           "alert": {"title": agent, "body": f"{state}: {task}" if task else state},
                           "input-push-channel": mine[environment]}
                    for device in devices:
                        if device.get("environment", "production") != environment:
                            continue
                        start_token = device["activity_token"]
                        code, text = apns("POST", f"https://{api}/3/device/{start_token}", token, [
                            f"apns-topic: {BUNDLE}.push-type.liveactivity", "apns-push-type: liveactivity",
                            "apns-priority: 10"], {"aps": aps})
                        log(f"activity start {agent}: {device.get('name', '?')} {code} {text.split(chr(10))[-1][:200]}")
                elif environment in mine:
                    aps = {"timestamp": now, "event": event, "content-state": content}
                    if event == "end":
                        # Gone: away at once; done for a while: 15 more minutes on the Lock Screen.
                        aps["dismissal-date"] = now if state == "gone" else now + 900
                    priority = "10" if state == "needs-you" else "5"
                    code, text = apns("POST", f"https://{api}/4/broadcasts/apps/{BUNDLE}", token, [
                        f"apns-channel-id: {mine[environment]}", "apns-push-type: liveactivity",
                        "apns-expiration: 0", f"apns-priority: {priority}"], {"aps": aps})
                    log(f"activity {event} {agent} {state} ({environment}): {code} {text.split(chr(10))[-1][:200]}")
                    if event == "end":
                        channel = mine.pop(environment)
                        code, _ = apns("DELETE", f"https://{manage_host(environment)}/1/apps/{BUNDLE}/channels", token,
                                       [f"apns-channel-id: {channel}"])
                        log(f"activity: channel of {agent} deleted ({environment}): {code}")
            if not mine:
                channels.pop(agent, None)
            STATE.mkdir(parents=True, exist_ok=True)
            ACTIVITIES.write_text(json.dumps(channels, indent=1) + "\n")


        def app_open(what):
            # E.T. open: it alerts by itself.
            if FOREGROUND.exists() and time.time() - FOREGROUND.stat().st_mtime < FOREGROUND_FRESH:
                log(f"skip {what}: E.T. is open")
                return True
            return False


        def rate_limited(key, what):
            # A burst of bells is one notification.
            STATE.mkdir(parents=True, exist_ok=True)
            stamp = STATE / f"last-{key}"
            if stamp.exists() and time.time() - stamp.stat().st_mtime < MIN_INTERVAL:
                log(f"skip {what}: rate limit")
                return True
            stamp.touch()
            return False


        def tmux_main(window_id):
            # The pane is looked up here: in a hook, #{pane_id} is the client's
            # current pane, not the one in the window that rang.
            pane_id = tmux("display-message", "-p", "-t", window_id, "#{pane_id}").strip()
            if app_open(window_id):
                return
            name = tmux("display-message", "-p", "-t", window_id, "#{window_name}").strip() or window_id
            session = tmux("display-message", "-p", "-t", window_id, "#{session_name}").strip()
            if rate_limited(window_id.lstrip("@"), window_id):
                return

            lines = [x.strip() for x in tmux("capture-pane", "-p", "-t", pane_id, "-S", "-80").splitlines() if x.strip()]
            if "claude" in name.lower():
                # Claude Code starts its messages with "⏺"; quote the last one.
                said = [x.split("⏺", 1)[1].strip() for x in lines if "⏺" in x]
                body = f"Claude: {said[-1][:150]}" if said and said[-1] else "Claude is waiting for you"
            else:
                body = lines[-1][:160] if lines else "Finished"
            # server/session/window let a tap open this exact window.
            push(name, body, {"session": session, "window": name}, f"{window_id.lstrip('@')}-{name}",
                 f"{name} ({window_id} in {session})")


        def file_main():
            # A file waits on a machine for one device (`etd send <path>
            # <device>`, etd crates/etd/src/inbox.rs): ETD_TARGET is the
            # device's endpoint id, ETD_FILE the file's hash. etd has looked
            # already whether E.T. is open there; FOREGROUND is any device's.
            target = os.environ.get("ETD_TARGET", "")
            machine = os.environ.get("ETD_MACHINE", "")
            file = os.environ.get("ETD_FILE", "")
            what = f"file on {machine} for {target[:10]}"
            if not target:
                log(f"skip {what}: no ETD_TARGET")
                return
            if rate_limited(f"file-{target[:32]}", what):
                return
            body = os.environ.get("ETD_BODY") or os.environ.get("ETD_TITLE") or "A file"
            # machine/file let a tap fetch this exact file.
            extra = {"kind": "file", "machine": machine, "file": file}
            push(machine, body[:160], extra, f"file-{file[:32]}", what, target=target)


        def manymux_main():
            # Run by etd for a manymux session that wants someone while nobody
            # is attached (etd crates/etd/src/events.rs sets these).
            if os.environ.get("ETD_KIND") == "file":
                file_main()
                return
            machine = os.environ.get("ETD_MACHINE", "")
            session = os.environ.get("ETD_SESSION", "")
            name = f"{machine}/{session}"
            if app_open(name):
                return
            # A Board push (a task or message for you, from this agent): a tap
            # opens the Board in E.T. Its own rate limit and collapse id, so a
            # bell of the same session neither drops nor replaces it.
            board = os.environ.get("ETD_KIND") == "board"
            prefix = "board" if board else "mm"
            key = re.sub(r"[^A-Za-z0-9._-]", "_", f"{prefix}-{machine}-{session}")
            # Its task (ETD_TASK) and category (ETD_CATEGORY=review: Accept and
            # Revise on the notification, et-ios docs/PLAN-autopilot.md 4.1).
            # One task's pushes are not rate limited by another task's.
            task = os.environ.get("ETD_TASK", "") if board else ""
            if task.isdigit():
                key = f"board-task-{task}"
            if rate_limited(key, name):
                return
            body = os.environ.get("ETD_BODY") or os.environ.get("ETD_TITLE") or "Finished"
            if not board and "claude" in session.lower() and body in ("Finished", session):
                body = "Claude is waiting for you"
            # machine/session let a tap open this exact session.
            extra = {"manymux": {"machine": machine, "session": session}}
            if board:
                extra["kind"] = "board"
            if task.isdigit():
                extra["task"] = int(task)
            # A Confirm push (ETD_CATEGORY=confirm, Board #41): the pending
            # change's id, so Confirm and Deny on the notification answer it.
            confirm = os.environ.get("ETD_CONFIRM", "") if board else ""
            if confirm.isdigit():
                extra["confirm"] = int(confirm)
            category = os.environ.get("ETD_CATEGORY") or None
            # An agent's question (ETD_CATEGORY=ask-yes or ask; the body is the
            # question): its id, so Yes and Reply on the notification answer
            # exactly that one (et-ios docs/PLAN-focus.md 3.4).
            ask = os.environ.get("ETD_ASK", "") if not board else ""
            if ask:
                extra["ask"] = ask
            push(name, body[:160], extra, key, name, category)


        def push(name, body, extra, collapse, what, category=None, target=None):
            devices = sorted(DEVICES.glob("*.json")) if DEVICES.exists() else []
            if target is not None:
                # For one device: the record in which E.T. wrote its endpoint
                # id. A record without one is never it: nothing goes there.
                devices = [p for p in devices if json.loads(p.read_text()).get("endpoint_id") == target]
            if not devices:
                log("no registered devices" if target is None else f"skip {what}: no device record has this endpoint_id")
                return
            token = apns_token()
            for path in devices:
                device = json.loads(path.read_text())
                # The server is the phone's own ID for this machine.
                # content-available also wakes the closed app: its widget gets
                # the news (et-ios docs/PLAN-focus.md P5).
                aps = {"alert": {"title": f"🔔 {name}", "body": body}, "sound": "default", "thread-id": name, "content-available": 1}
                if category:
                    aps["category"] = category
                payload = json.dumps({"aps": aps, "server": device.get("server"), **extra})
                host = "api.sandbox.push.apple.com" if device.get("environment") == "development" else "api.push.apple.com"
                result = subprocess.run([
                    CURL, "--silent", "--http2", "--max-time", "10",
                    "--write-out", "%{http_code}", "--output", "-",
                    "-H", f"authorization: bearer {token}",
                    "-H", f"apns-topic: {device.get('bundle', 'xyz.ericsharma.et')}",
                    "-H", "apns-push-type: alert",
                    "-H", "apns-priority: 10",
                    # A newer alert from the same window replaces the older one.
                    "-H", f"apns-collapse-id: {collapse}"[:80],
                    "--data", payload,
                    f"https://{host}/3/device/{device['token']}",
                ], capture_output=True, text=True)
                log(f"{what}: {path.stem} {result.stdout.strip() or result.stderr.strip()}")


        try:
            if sys.argv[1:2] == ["--manymux"]:
                manymux_main()
            elif sys.argv[1:2] == ["--activity"]:
                activity_main()
            else:
                tmux_main(sys.argv[1])
        except Exception as error:  # never break tmux or etd; just record it
            log(f"error: {error!r}")
      '';
in
{
  home.packages = [ et-notify ];

  # manymux sessions: etd follows trigkey's manymux node (which also carries
  # the machines it watches) and runs this for a bell, notification or failed
  # exit that nobody attached saw. Quoted: the value has a space.
  systemd.user.services.etd.Service.Environment = [
    ''"ETD_NOTIFY_COMMAND=${et-notify}/bin/et-notify --manymux"''
    # Live Activities for working agents (the Board is kept here, et-ios
    # docs/PLAN-board.md 6.1): etd runs this for each start, update and end.
    ''"ETD_ACTIVITY_COMMAND=${et-notify}/bin/et-notify --activity"''
  ];
}
