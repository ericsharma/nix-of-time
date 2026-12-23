# manymux

[manymux](https://github.com/rayfish/manymux) (`mm`) keeps terminal sessions alive on every machine. One node per machine (`mm daemon`) owns them. A deploy never restarts the node.

## Restart the node

A restart ends every session on that machine. The commands below save the sessions and start them again. An agent (Claude, Codex, Gemini, Grok, Antigravity) continues its last conversation in that folder; its current turn stops. Two sessions of the same agent in one folder come back on the same conversation. Do it when no agent works there.

Keep `--host`: a checkpoint file can hold sessions of other machines, also old ones. Without it, the restore starts those too.

Do not run `mm restart` or `mm stop` by hand on Linux: a clean stop is no failure, so systemd does not start the node again.

Linux, as its own unit, because a shell inside `mm` ends with the node:

```sh
systemd-run --user --collect -E PATH -E MM_SSH --unit=mm-restart sh -c 'mm checkpoint save && systemctl --user restart manymux && mm checkpoint restore --host "$(hostname)"'
```

`systemctl restart` returns when the service's own node listens (etd commit `5132297` or newer). With an older etd, a restore could start a second node.

m1-mini (launchd starts the node again; `etd node-ready` waits for it):

```sh
nohup sh -c 'mm checkpoint save && mm stop --force && until etd node-ready "$(launchctl print gui/$(id -u)/org.nixos.manymux | sed -n "s/^[[:space:]]*pid = //p")"; do sleep 1; done && mm checkpoint restore --host "$(hostname)"' > /tmp/mm-restart.log 2>&1 &
```

## "something is already listening"

Another node holds the socket: an `mm` command started it while the service was down. The service ends that node when it has no sessions, and tries again until then. To see its sessions: `mm ls`. To end it now, with its sessions, run the restart above; on Linux put `mm stop --force` before `systemctl`.

etd does not start such a node: it waits up to 10 s for the service's node when a peer connects.
