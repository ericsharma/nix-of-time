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
| L6 | After L2: a clean macOS VM on mac-mini gets E.T. for Mac from the public release and joins the L2 network (details: "L6" below) | every check in "L6" passes with no terminal command on the Mac (except `install.sh` in its own column) | M | todo |

Order: L1, L2, L6 (the owner's order). L3 to L5 later, if wanted.

## L6: E.T. for Mac works out of the box

**Why it matters most:** on 2026-12-21 the owner installed E.T. on a new M6 Mac.
It reached the other machines, but no session opened on the Mac itself, and it
took three terminal commands to fix. Two causes:

| Cause | State on 2026-12-22 |
|---|---|
| The account's login shell is bash with no `~/.bash_profile`, so `~/.local/bin` was not on the PATH and etd did not find `mm` | Fixed in etd 0.0.35 (`57d71a9`). In E.T. for Mac since `mac-202612221422`. Not yet seen working on a clean Mac |
| `install.sh` was run too, so the app's etd and a second etd service ran at once; the second failed and restarted about every 10 s | Open: `etd install` does not check for the app's etd. Its own Board task in etd |

**The test:** start from a clean copy of the VM each time. Download the release
zip from GitHub, as a new user does. Click only what the app asks for. Join with
a link from `etd invite --machine` on an L2 machine.

| Check | zsh account | bash account, no `~/.bash_profile` | `install.sh` run after the app |
|---|---|---|---|
| The app opens with no Gatekeeper warning | x | x | x |
| `etd members` on the L2 machine lists the Mac | x | x | x |
| A session opens **on the Mac itself**, from the app | x | x | x |
| A session on the Mac opens from an L2 machine (`mm attach`) | x | x | x |
| Exactly one etd runs, and still does after a reboot | x | x | x |

**First prove the test:** the bash column must fail with a Mac release from
before the fix (`mac-202612192119`) and pass with the current one.

**Before it starts:**

- mac-mini has 27 GB free (98 % full, 2026-12-22). A macOS VM needs more:
  estimate 60 GB for the clean image and one copy. Free the space, or use an
  external disk.
- mac-mini runs macOS 15.5. Check which macOS versions it can run as a guest;
  the M6's version may be newer than it can.
- The VM is on mac-mini and the L2 machines are on trigkey, each blocked from the
  LAN, so they meet over the internet or a relay, as two real homes do. The VM's
  network must be isolated too (check Tart's Softnet).
- The Login Items approval is a click in System Settings. The first run is by
  hand over the VM's screen; automate the clicks only after it passes once.

## Open questions

- Can E.T. on a phone or a Mac pair with the lab's network without losing the
  real one? etd keeps one network per machine (PLAN-network D4); the app was
  not checked. Until then, test with `etd-probe` and not with the owner's phone.
- Does iroh use the fake internet's addresses (for example `203.0.113.0/24`)
  as normal public addresses? L4 starts with this check.
