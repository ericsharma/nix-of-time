# Plan 016: A test lab on Incus: throwaway machines and networks for etd and E.T.

A sketch, not yet approved. After the owner's yes: change `proposed` to `todo`
in the phase table, then `etd task import plans/016-etd-test-lab.md`.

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
- Pool `alpine-tes` (btrfs, 80 GB sparse file) makes snapshots and copies
  cheap. The default profile uses it. Keep it, also after the LXC is deleted.
- `net.bridge.bridge-nf-call-iptables = 1` on trigkey, so traffic between two
  machines on one bridge probably passes the forward hook too. Then the
  `incus-isolation` rule (`incusbr0` to `10.0.0.0/8`: drop) also blocks
  machine to machine. Not tested; phase 1 tests it.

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
| L1 | `hosts/nixos/optional/incus-lab.nix`: project, limits, bridges, firewall rules | two lab machines reach each other and the internet; `192.168.0.51` and trigkey's Postgres are blocked | S | proposed |
| L2 | `lab up/check/sh/down` with `one-lan` on Ubuntu, Debian and Fedora: `install.sh`, join, revoke, reboot | `lab check one-lan` passes twice in a row from nothing | M | proposed |
| L3 | A build from a checkout in place of a release (`lab up --etd <path>`), and an upgrade from the last release | an unreleased etd runs in the lab | S | proposed |
| L4 | The other network scenarios, with routers and the lab's own relay | `etd status` in each scenario shows direct or relay as expected | M | proposed |
| L5 | NixOS, Arch, Alpine and the Ubuntu desktop | each row of the machine table has a result | S | proposed |
| L6 | A macOS VM on mac-mini for E.T. for Mac (check its memory and disk first) | E.T. for Mac starts a new network on a clean macOS | M | proposed |

L1 and L2 are useful alone. Stop there if the rest is not worth it.
Order: L1, L2, then any. L6 needs none of the others.

## Open questions

- Can E.T. on a phone or a Mac pair with the lab's network without losing the
  real one? etd keeps one network per machine (PLAN-network D4); the app was
  not checked. Until then, test with `etd-probe` and not with the owner's phone.
- Does iroh use the fake internet's addresses (for example `203.0.113.0/24`)
  as normal public addresses? L4 starts with this check.
