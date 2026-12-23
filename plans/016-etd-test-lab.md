# Plan 016: A test lab on Incus: throwaway machines and networks for etd and E.T.

Approved by the owner on 2026-12-22 (Board #92): L1, L2, then L6. L3, L4 and L5
stay `proposed`: change one to `todo` and run `etd task import` when it is wanted.

## Why

etd's tests run several etds in one process, on loopback, with an in-memory
address book (`etd/crates/etd/tests/network.rs`). They cannot show:

- `install.sh` and `etd install` on a clean machine of another distribution
- systemd user services, `enable-linger`, a reboot, an upgrade from the last release
- machines behind different NATs, UDP blocked, a slow or lossy link, a dead relay

Today the only place to see these is the owner's real machines.

## Goal

On trigkey, one command makes a set of machines in a known network, and one
command removes it:

```sh
lab up two-homes     # make the machines, install etd, join them into one network
lab check two-homes  # run the checks, print pass or fail for each
lab sh a1            # a shell in one machine
lab down             # delete everything in the lab
```

## What is there now (checked 2026-12-22)

- trigkey: Incus 7.0.2 with the `lxc` and `qemu` drivers, `/dev/kvm`, 16
  threads, 18 GB memory available, 202 GB disk free. gmktec has no Incus and
  its disk is 92 % full, so the lab goes on trigkey.
- The `images:` server has VM images for Ubuntu 26.04 and 26.10, Debian 13,
  Fedora 43–45, Arch, Alpine, NixOS, openSUSE, Rocky 10 and AlmaLinux 10.
- The lab has its own btrfs pool `lab` (60 GB sparse file), so snapshots and copies
  are cheap. Pool `alpine-tes` holds only the old LXC and the default profile.
- L1 is live (2026-12-22): project `lab`, bridge `labbr0` (`10.0.101.0/24`). A
  container and a VM reached each other (TCP, UDP) and the internet; gmktec and
  trigkey's SSH, Postgres, Garage, Valkey, AdGuard and Podman DNS were blocked.
  An image already on the machine starts in seconds.
- L2 is live: `lab up` (about 20 s), `lab check` (about 30 s), `lab sh a1`,
  `lab down`, on trigkey as `eric`. It found an etd bug on its first run: an
  invite made right after install has no address in it.
- In scripts, `incus launch` and `incus exec` read stdin, so give them
  `</dev/null`. 8 GB and 1 GB per machine means at most 8 machines at once.

## Machines

| System | How | What it tests |
|---|---|---|
| Ubuntu 26.04, Debian 13, Fedora 45, Arch | Incus on trigkey | `install.sh`, systemd user services, glibc versions |
| NixOS | Incus on trigkey | the Home Manager module |
| Alpine (musl, OpenRC) | Incus on trigkey | that `install.sh` fails with a clear message: the releases are glibc builds and `etd install` needs systemd |
| Ubuntu desktop | Incus VM on trigkey | a graphical login session, no linger |
| macOS | not Incus: a VM on a Mac (Tart, on mac-mini) | E.T. for Mac, launchd, a clean first start |
| iPhone, iPad | not possible in Incus: the real device, or the simulator on mac-mini | the app |
| Windows | later: etd has no Windows build | |

Containers for most scenarios (they start fast and use little memory). VMs
where the kernel, the boot or the desktop is part of the test.

## Networks

| Scenario | Shape | What it shows |
|---|---|---|
| `one-lan` | 3 machines, one bridge | join, sync, revoke, `etd send`, `mm attach`; direct connections |
| `two-homes` | 2 + 2 machines, each pair behind its own NAT router, a fake internet between | hole punching, or the relay when it fails |
| `strict-nat` | as `two-homes`, routers with random source ports | the relay path |
| `no-udp` | one home drops all UDP except DNS | relay over HTTPS only |
| `bad-link` | `one-lan` with delay and loss (`tc netem`) | sessions stay alive, reconnect |

Later: `relay-down` (stop the lab's own iroh relay, check the failover) and
`roaming` (move a machine from one home to the other while a session is open).

The routers are small containers with nftables. The fake internet is one more
bridge. An iroh relay in the lab makes the runs independent of the real relays
on the Pangolin nodes.

## Safety rules

1. **The lab never joins the real network.** A member can do everything on
   every machine. Lab machines start their own network; never run
   `etd invite` on a real machine for one of them.
2. Lab bridges reach the internet and each other, never the LAN, the tailnet,
   wg-pangolin, Podman or trigkey's own ports (except DNS and DHCP).
   `incus-isolation` stays as it is for `incusbr0`; the lab gets its own rules.
3. Own Incus project `lab` with limits: 8 GB memory, 8 CPUs, 60 GB disk.
   trigkey also runs the real services.
4. `lab down` deletes only in the project `lab`. No secrets in the lab, no backup.

## Phases

| # | What | Done when | Size | Status |
|---|---|---|---|---|
| L1 | `hosts/nixos/optional/incus-lab.nix`: project, limits, bridges, firewall rules | two lab machines reach each other and the internet; `192.168.0.51` and trigkey's Postgres are blocked | S | DONE 2026-12-22 (Board #93) |
| L2 | `lab up/check/sh/down` with `one-lan` on Ubuntu, Debian and Fedora: `install.sh`, join, revoke, reboot | `lab check one-lan` passes twice in a row from nothing | M | DONE 2026-12-22 (Board #94) |
| L3 | A build from a checkout in place of a release (`lab up --etd <path>`), and an upgrade from the last release | an unreleased etd runs in the lab | S | proposed |
| L4 | The other network scenarios, with routers and the lab's own relay | `etd status` in each scenario shows direct or relay as expected | M | proposed |
| L5 | NixOS, Arch, Alpine and the Ubuntu desktop | each row of the machine table has a result | S | proposed |
| L6 | After L2: a clean macOS VM on mac-mini gets E.T. for Mac from the public release and joins the L2 network (details: "L6" below) | every check in "L6" passes with no terminal command on the Mac (except `install.sh` in its own column) | M | DONE 2026-12-22 (Board #95): E.T. `mac-202612230101` with etd 0.0.39 |

Order: L1, L2, L6 (the owner's order). L3 to L5 later, if wanted.

## L6: E.T. for Mac works out of the box

**Why it matters most:** on 2026-12-21 the owner installed E.T. on a new M6 Mac.
It reached the other machines, but no session opened on the Mac itself, and it
took three terminal commands to fix. Two causes:

| Cause | State on 2026-12-22 |
|---|---|
| The account's login shell is bash with no `~/.bash_profile`, so `~/.local/bin` was not on the PATH and etd did not find `mm` | Fixed in etd 0.0.35 (`57d71a9`). In E.T. for Mac since `mac-202612221422`. Works on a clean Mac (2026-12-22) |
| `install.sh` was run too, so the app's etd and a second etd service ran at once; the second failed and restarted about every 10 s | Fixed in etd 0.0.39 (`902b0ae`, Board #96) |

**The test:** start from a clean copy of the VM each time. Download the release
zip from GitHub in Safari, as a new user does. Click only what the app asks for.
Join with a link from `etd invite --machine` on an L2 machine.

### Results, 2026-12-22 (macOS 26.6.2 guest, release `mac-202612221422`)

**Not passed with this release: on a clean Mac the app often cannot start etd
(Board #104).** After a restart of the Mac the rest works. Fixed in
`mac-202612230101`: see "Results with the fixed release".

| Check | zsh account | bash account, no `~/.bash_profile` | `install.sh` run after the app |
|---|---|---|---|
| The app opens with no Gatekeeper warning | pass (only the normal "downloaded from the Internet" question) | pass | pass |
| etd starts at the first open | **FAIL**, works after a restart of the Mac | pass | not a fresh start |
| `etd members` on the L2 machine lists the Mac | pass | pass | joined before |
| A session opens **on the Mac itself**, from the app | pass | pass | not run |
| A session on the Mac opens from an L2 machine (`mm attach`) | pass | pass | not run |
| Exactly one etd runs, and still does after a reboot | one after a restart; not repeated after the join | pass | **FAIL**: the second etd retries for ever (#96) |

`mm attach` was tested with the manymux nodes on a2 and a3 stopped, in both columns.

**The test is proven:** with the old release `mac-202612192119` the bash account
joins, but its sessions fail with `start mm agent on this machine: No such file or
directory`, as on the M6. The current release passes there.

Faults it found:

| Board | Fault |
|---|---|
| #104 | "etd didn't start" on 3 of 4 fresh Macs (old release 2 of 2, current 1 of 2). macOS registers the login item without its app. Try Again and reopening do not help, a restart does |
| #103 | manymux: with 3 or more machines, one session start sends events round for ever. It fills a relay link: `etd-ssh` took 9 to 18 s, `mm ls` gave up after 5 s |
| #105 | Right after joining, the app shows every other machine as "isn't paired" for 30 s |
| #96 | `install.sh` after the app starts a second etd (reproduced) |

### The fix for #104, tested 2026-12-22 (build `202612230025`, not published)

| Check | Result |
|---|---|
| 4 fresh Macs (2 bash, 2 zsh) | etd runs on all. 3 had the fault, E.T. repaired it in about 4 s; 1 did not have it |
| Restart of a repaired Mac, and of the normal one | exactly one etd |
| Repaired Mac (bash): join, then a session on the Mac itself | pass |
| `scripts/mac-onboarding-test` | PASS |

The cause: `backgroundtaskmanagementd` loses the app's location when E.T. moves
from Downloads to Applications. Registering the login item again did not help;
restarting that service or the Mac did. E.T. now has a second login item with
etd's full path and switches to it.

### Results with the fixed release, 2026-12-22 (`mac-202612230101`, from GitHub in Safari)

| Check | zsh account | bash account, no `~/.bash_profile` |
|---|---|---|
| etd starts at the first open | pass (2 of 2, none had the fault) | pass (3 of 3; 2 had the fault, E.T. repaired it) |
| `etd members` on the L2 machine lists the Mac | pass | pass, also on a repaired Mac |
| A session opens on the Mac itself, from the app | pass | pass, also on a repaired Mac |
| `mm attach` from an L2 machine (a2 and a3's nodes stopped) | pass | pass, also on a repaired Mac |
| Exactly one etd after a restart | pass | pass, also on a repaired Mac |

A sixth run did not count: the script missed Safari's Allow button (fixed).
On the repaired Mac the first typed line did not reach the first session; the
next session took it. Seen once in 4 joins, cause not known.

New fault: a new session with the name of one that just ended shows the old
screen until you click another session and back.

Not tested: an update from an older E.T.

### The fix for #96, tested 2026-12-22 (a build of etd `main`, not published)

| Check | Result |
|---|---|
| E.T., then the public `install.sh` (etd 0.0.38) | the fault: a second etd service, 3 failed starts in 22 s |
| `etd install` with the fix on that Mac | removes the second service, says E.T. runs etd, no new failed start in 22 s |
| Restart, then join, a session from the app, `mm attach` from a1 | exactly one etd, all pass |
| A Mac without E.T. | installs and starts etd as before, also a second time |

The build was copied over the one from `install.sh`, which then runs the same
`etd install`. That E.T.'s second login item (`….etd.path`) counts too is checked
by the unit test only.

### L6 passed, 2026-12-22 (E.T. `mac-202612230101`, then the public `install.sh` with etd 0.0.39)

One bash and one zsh Mac, both of them with the fault of #104, so E.T. used its
second login item. On both: `install.sh` says that E.T. runs etd and adds no
service; join, a session from the app and `mm attach` from a1 pass; exactly one
etd, also after a restart.

Fixed later that night in et-ios `main`, tested on clean Macs, not in a release yet:

| Board | Commit | Result |
|---|---|---|
| #110 | `97d12c6` | a session with the name of one that just ended shows at once (after `exit`, `exit 1`, and from `mm new`) |
| #105 | `f4fad5a`, `572c3e0` | after a join all machines connect in about 2 s with no red error; a machine that is off keeps its error while the app asks again |

### How to run it

The scripts are in `scripts/mac-lab/`. They write screenshots to the current
folder, so run them from a temporary copy. About 4 minutes per fresh Mac, and one
VM at a time (6 GB of mac-mini's 16 GB).

```sh
bash full.sh t1 tbash 555 202612221422 none  # fresh Mac, release from Safari, first open
bash fresh.sh t1 tbash 555 <zip>              # the same; <zip>: a path on mac-mini (not published) or https://…
bash batch.sh t <zip>                        # four fresh Macs in a row, results in fresh-t1.log to t4
bash boot.sh t1 tbash                        # start a stopped VM, log in, wait for etd
bash joincheck.sh t1 tbash                   # join a1, session from the app, attach from a1
bash reboot.sh t1 tbash                      # restart, log in, wait for etd
VM=et-t1 bash g.sh tbash 'etd status'        # a command in the VM
bash s.sh t1 move 814 450 click 1 pause 2    # click, then the screen is in lab-t1.jpg
bash a1.sh a1 'mm ls'                        # a command on an L2 machine
```

`555` is the height of "Test bash" on the first login screen, `503` is "Test zsh".
The join form was clicked by hand: its height changes with the steps shown above it.

- On mac-mini: Tart 2.42 and the clean VM `et-golden` in `~/.local/state/lab` and
  `~/.tart` (Cirrus Labs' `macos-tahoe-vanilla:26.6.2`, about 28 GB, plus accounts
  `tzsh` and `tbash`). A macOS 26 guest runs on the 15.5 host.
- The ready-made image has Gatekeeper off. `spctl --global-enable` sets "App Store"
  only, which rejects every notarized app. `et-golden` has the normal setting, made
  in System Settings: "App Store & Known Developers".
- The VM reaches the L2 machines only through the public relay, as both sit behind
  the same router. It was **not** isolated from the LAN (Tart's default network).
- `etd-ssh` ends a command after 120 s: long work runs in a manymux session.

## Open questions

- Can E.T. on a phone or a Mac pair with the lab's network without losing the
  real one? etd keeps one network per machine (PLAN-network D4); the app was
  not checked. Until then, test with `etd-probe` and not with the owner's phone.
- Does iroh use the fake internet's addresses (for example `203.0.113.0/24`)
  as normal public addresses? L4 starts with this check.
