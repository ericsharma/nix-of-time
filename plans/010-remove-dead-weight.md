# Plan 010: Remove config that no longer does anything

> **Executor instructions**: Follow this plan step by step. Run every
> verification command and confirm the expected result before moving to the
> next step. If anything in the "STOP conditions" section occurs, stop and
> report — do not improvise. When done, update the status row for this plan
> in `plans/README.md` — unless a reviewer dispatched you and told you they
> maintain the index.
>
> **Drift check (run first)**: `git diff --stat e59c897..HEAD -- flake.nix flake.lock hosts/nixos/docker-services/services/cobalt.nix hosts/nixos/optional/incus.nix hosts/nixos/trigkey/containers.nix hosts/darwin/ home/trigkey/ hosts/nixos/pangolin-node/ hosts/nixos/racknerd/ hosts/nixos/racknerd-pangolin/ docs/adding-a-machine.md docs/services/pangolin.md`
> Plan 006 changes `flake.nix` `outputs`; that is expected. For any other
> change, compare the "Current state" excerpts against the live files; on a
> mismatch, treat it as a STOP condition for that part only.

## Status

- **Priority**: P2
- **Effort**: S (about 1 hour)
- **Risk**: LOW — each part removes something unused; parts are independent.
- **Depends on**: plans/006-flake-inputs-mknixos.md (after 006, `dub-rip` is named only in the `inputs` block; before it, it is also in `outputs` and `specialArgs`)
- **Category**: tech-debt
- **Planned at**: commit `e59c897`, 2026-12-15

## Why this matters

Six things in the repo run, fetch or sit there with no use: a flake input no
module reads, a libvirt daemon with no VMs, an empty Alpine container that
has run since March, two placeholder `.gitkeep` files, a one-line wrapper
module, and (operator decision, Part F) the old Pangolin Community Edition
module that the cluster replaced. Each costs a little: a fetch on every
`nix flake update`, a daemon and a container on trigkey, a file a reader has
to open to learn it does nothing. Removing them makes the repo say only what
the machines do.

Do the parts in order, one commit each. Skip a part if its STOP condition
fires and continue with the next.

## Current state, per part

**A. `dub-rip` flake input** — `flake.nix:93-99` (inside `inputs`):
```nix
    # jzstern's hardened YouTube PO token sidecar for Cobalt. We build only
    # services/yt-token/ via Dockerfile.yt-token (see hosts/docker-services/
    # services/cobalt.nix). Update with: nix flake update dub-rip
    dub-rip = {
      url = "github:jzstern/dub-rip";
      flake = false;
    };
```
No module takes `dub-rip` as an argument (`grep -rn "dub-rip" hosts home pkgs`
finds only comments in `hosts/nixos/docker-services/services/cobalt.nix`).
The sidecar it built has been disabled since 2026-05-09 (cobalt.nix:26-57).
cobalt.nix:56-57 says:
```
# Issue tracking: filed against jzstern/dub-rip (see flake input). Check
# `services/yt-token/package.json` for the dep change before re-enabling.
```

**B. libvirtd** — `hosts/nixos/optional/incus.nix:15-16`:
```nix
  # KVM support for VMs (kvm-amd already loaded in hardware-configuration.nix)
  virtualisation.libvirtd.enable = true;
```
Measured on trigkey 2026-12-15: `sudo virsh list --all` lists no domain;
the only libvirt network, `default`, is inactive; no `virbr0` link exists;
`/var/lib/libvirt` is 188 KB. Incus runs its own VMs (QEMU) without
libvirt. No other file mentions libvirt (the `libvirtualhid` hits in
`hosts/nixos/gmktec/` are an unrelated Sunshine input device).

**C. `alpine` Incus container** — `hosts/nixos/trigkey/containers.nix:91-95`:
```nix
  systemd.services = lib.mkMerge [
    (mkInstance {
      name = "alpine";
      image = "images:alpine/edge";
    })
```
Added in the first Incus commit (`0e5e9ed`, 2026-03-06) as a test. Live:
running, empty `/root` and `/home`, only init, syslogd, crond, udhcpc,
getty. `mkInstance` only launches/starts; its unit has no stop action, so
removing the block leaves the container running. Deleting the container is
a separate command.

**D. Placeholder files** — `hosts/darwin/m1-air/.gitkeep` (no m1-air host
exists anywhere in `flake.nix`) and `hosts/darwin/optional/.gitkeep` (that
folder already holds four `.nix` files). `docs/adding-a-machine.md:173`
ends with the sentence "`hosts/darwin/m1-air/` is empty."

**E. One-import wrapper** — `home/trigkey/etd.nix`, the whole file:
```nix
{ ... }:

# etd on trigkey: the first machine of the etd network (it made the network
# key), and the one that sends pushes: et-notify.nix sets ETD_NOTIFY_COMMAND.
# The module itself: ../optional/etd.nix.
{
  imports = [ ../optional/etd.nix ];
}
```
`home/trigkey/default.nix:12` imports it as `./etd.nix`.

**F. (operator decision) Pangolin CE module** —
`hosts/nixos/pangolin-node/pangolin.nix` (348 lines). No host imports it;
both Pangolin nodes import `../pangolin-node/cluster.nix` (Enterprise
cluster) since 2026-10-27. The owner's own plan lists this removal:
`docs/plans/pangolin-cluster.md`, "Phase D — clean up", item 2: "Remove
`pangolin.nix` (CE) and SQLite notes". Files that name it:
- `hosts/nixos/racknerd-pangolin/default.nix:3-5` — "the CE data it ran on
  until then is kept in /var/lib/pangolin (rollback: import
  ../pangolin-node/pangolin.nix again)."
- `hosts/nixos/pangolin-node/default.nix:8` — "The stack itself is
  ./pangolin.nix, imported by the host that runs it."
- `hosts/nixos/pangolin-node/cluster.nix:366` — "# Same stale-UDP problem as
  the CE node (pangolin.nix)."
- `hosts/nixos/racknerd/default.nix:3-6` — says node 1 "keeps the CE stack
  and all public DNS" (stale: node 1 runs the cluster too).
- `docs/services/pangolin.md:7-11` — the table rows `Host`, `Module`
  (`hosts/nixos/pangolin-node/pangolin.nix`), `Edition` (Community),
  `Data` (`/var/lib/pangolin`, SQLite) describe the CE stack.
Facts for the new doc rows, from `cluster.nix:1-4` and
`racknerd/default.nix`: Enterprise Edition, one cluster node per VPS (Pangolin,
Gerbil, Traefik each), shared state in PostgreSQL + Valkey on trigkey over
wg-pangolin (`hosts/nixos/trigkey/pangolin-db.nix`), node data in
`/var/lib/pangolin-cluster`.

**Not in this plan, on purpose**: `hosts/nixos/trigkey/nxbt.nix` and its
patches. It is off, but `docs/services/nxbt.md` documents a 15-minute way to
turn it back on that needs the file in place.

## Commands you will need

| Purpose | Command | Expected on success |
|---|---|---|
| System path of a host | `nix eval --raw .#nixosConfigurations.<host>.config.system.build.toplevel.outPath` | one store path |
| Prune the lock | `nix flake lock` | exit 0 |
| Format | `nix fmt -- --check .` | exit 0 |
| Deploy trigkey | `deploy` if plan 008 landed, else `nh os switch` (in `~/nixos-config`) | exit 0 |

## Scope

**In scope**: `flake.nix` (inputs block, Part A only), `flake.lock`,
`hosts/nixos/docker-services/services/cobalt.nix` (comments),
`hosts/nixos/optional/incus.nix`, `hosts/nixos/trigkey/containers.nix`,
`hosts/darwin/m1-air/.gitkeep`, `hosts/darwin/optional/.gitkeep`,
`docs/adding-a-machine.md` (one sentence), `home/trigkey/etd.nix`,
`home/trigkey/default.nix`, and for Part F: `hosts/nixos/pangolin-node/pangolin.nix`,
`hosts/nixos/pangolin-node/default.nix`, `hosts/nixos/pangolin-node/cluster.nix`
(one comment), `hosts/nixos/racknerd/default.nix`,
`hosts/nixos/racknerd-pangolin/default.nix`, `docs/services/pangolin.md`
(table rows only).

**Out of scope** (do NOT touch):
- `hosts/nixos/trigkey/nxbt.nix`, `nxbt-agent.py`, the two `.patch` files.
- Data on the Pangolin nodes (`/var/lib/pangolin` on racknerd-pangolin) and
  `/old-root`. Removing the module does not touch them.
- The rest of `docs/services/pangolin.md` below the table (a full rewrite is
  Phase D work in `docs/plans/pangolin-cluster.md`).
- Any other flake input.

## Git workflow

Commit on `main`, push after each part. Messages:
- A `chore: drop the unused dub-rip flake input`
- B `chore(incus): drop libvirtd, no VMs use it`
- C `chore(incus): drop the empty alpine test container`
- D `chore: drop placeholder .gitkeep files`
- E `refactor(home): import etd directly on trigkey`
- F `chore(pangolin): drop the CE module the cluster replaced`

## Steps

### Step 0: Baseline

```bash
for h in trigkey docker-services gmktec racknerd racknerd-pangolin; do
  printf "%s %s\n" "$h" "$(nix eval --raw .#nixosConfigurations.$h.config.system.build.toplevel.outPath)"
done > /tmp/plan010-before.txt; cat /tmp/plan010-before.txt
```

**Verify**: five store paths.

### Step A: Drop `dub-rip`

1. Delete the 7 lines quoted in "Current state A" from `flake.nix` (the
   comment and the `dub-rip = { ... };` block, and the blank line after it).
2. If `grep -n "dub-rip" flake.nix` still finds a line in `outputs`, plan 006
   has not landed: STOP for this part.
3. Run `nix flake lock`.
4. In `cobalt.nix:56`, change "filed against jzstern/dub-rip (see flake
   input)" to "filed against https://github.com/jzstern/dub-rip (re-add it as
   a flake input, `flake = false`, to build the sidecar again)".

**Verify**:
- `grep -c dub-rip flake.nix` → `0`; `grep -c dub-rip flake.lock` → `0`
- `git diff --stat flake.lock` → only deletions
- the Step 0 loop again, into `/tmp/plan010-a.txt`; `diff /tmp/plan010-before.txt /tmp/plan010-a.txt` → no output (nothing used the input)

### Step B: Drop libvirtd

Delete the two lines quoted in "Current state B" from `incus.nix`. Build,
then deploy trigkey.

**Verify**: `nix fmt -- --check .` → exit 0; after the deploy,
`systemctl is-active libvirtd` → `inactive` (or "Unit libvirtd.service could
not be found"); `incus list -c ns --format csv` still shows
`docker-services,RUNNING`.

### Step C: Drop the `alpine` container

1. Delete the `(mkInstance { name = "alpine"; image = "images:alpine/edge"; })`
   block from `containers.nix`. Keep the `docker-services` one.
2. Deploy trigkey.
3. Ask the operator: "Delete the empty Incus container `alpine` now with
   `sudo incus delete alpine --force`? It cannot be undone." Run it only on a
   yes. On a no, leave it and note it in the report.

**Verify**: `systemctl list-units --all 'incus-alpine*' --no-legend` → no
output; after an approved delete, `sudo incus list -c n --format csv` →
`docker-services` only.

### Step D: Drop the placeholders

`git rm hosts/darwin/m1-air/.gitkeep hosts/darwin/optional/.gitkeep`. In
`docs/adding-a-machine.md:173`, delete the sentence "`hosts/darwin/m1-air/`
is empty."

**Verify**: `ls hosts/darwin` → `common  m1-mini  optional`;
`ls hosts/darwin/optional` → four `.nix` files;
`grep -rn "m1-air" docs/ hosts/ flake.nix` → no output.

### Step E: Import etd directly on trigkey

1. `git rm home/trigkey/etd.nix`.
2. In `home/trigkey/default.nix`, replace the line `./etd.nix` with:
   ```nix
       # trigkey is the first machine of the etd network (it made the network
       # key) and the one that sends pushes (./et-notify.nix sets
       # ETD_NOTIFY_COMMAND).
       ../optional/etd.nix
   ```

**Verify**: Step 0 loop into `/tmp/plan010-e.txt`; the `trigkey` line equals
the one after Step C's deploy (`readlink /run/current-system` → same path),
i.e. Step E changes nothing; `nix fmt -- --check .` → exit 0.

### Step F (only with the operator's yes): Drop the CE module

Ask the operator: "Delete `hosts/nixos/pangolin-node/pangolin.nix`, the CE
stack the cluster replaced (your Phase D item 2)? Git history keeps it."
Skip this step on a no.

1. `git rm hosts/nixos/pangolin-node/pangolin.nix`.
2. `racknerd-pangolin/default.nix:3-5`: replace the comment with
   "Pangolin node 1 (172.245.86.223): every public DNS record points here.
   A cluster node since 2026-10-27. The CE data from before is still in
   /var/lib/pangolin; the CE module is in git history (before plan 010)."
3. `racknerd/default.nix:3-6`: replace the comment with
   "Pangolin node 2 (198.46.199.125). A cluster node, like node 1
   (docs/plans/pangolin-cluster.md); the cluster uses /var/lib/pangolin-cluster."
4. `pangolin-node/default.nix:8`: change "The stack itself is
   ./pangolin.nix, imported by the host that runs it." to "The stack itself
   is ./cluster.nix, imported by each node."
5. `cluster.nix:366`: change the comment to
   "# Stale conntrack entries for the WireGuard ports outlive a restart; drop them."
6. `docs/services/pangolin.md`, the table at lines 5–11: set
   `Host` → "racknerd-pangolin `172.245.86.223` and racknerd `198.46.199.125` ([Pangolin nodes](../fleet/pangolin-nodes.md))",
   `Module` → "`hosts/nixos/pangolin-node/cluster.nix` (both nodes)",
   `Edition` → "Enterprise, two-node cluster ([plan](../plans/pangolin-cluster.md))",
   `Data` → "PostgreSQL + Valkey on trigkey over wg-pangolin (`hosts/nixos/trigkey/pangolin-db.nix`); per node `/var/lib/pangolin-cluster`".
   Leave the `Dashboard` and `Secrets` rows and everything below the table.
7. In `docs/plans/pangolin-cluster.md`, Phase D item 2, append " — module
   removed by plans/010 (docs rewrite still open)".

**Verify**: `grep -rn "pangolin-node/pangolin.nix\|\./pangolin.nix" hosts docs README.md CLAUDE.md` → no output;
Step 0 loop into `/tmp/plan010-f.txt` → the `racknerd` and
`racknerd-pangolin` lines equal `/tmp/plan010-before.txt` (comments and an
unimported file do not change them); `nix fmt -- --check .` → exit 0.
No deploy is needed for Part F.

## Test plan

Each part has its own check above. The system-path comparisons prove that
A, D, E and F change no machine; B and C change trigkey only, and the live
checks (`systemctl is-active libvirtd`, `incus list`) prove the effect.

## Done criteria

- [ ] `grep -c dub-rip flake.nix flake.lock` → `0` for both
- [ ] `systemctl is-active libvirtd` on trigkey → not `active`
- [ ] No `incus-alpine` unit; `alpine` container deleted or the operator's "no" recorded
- [ ] `hosts/darwin/m1-air/` and both `.gitkeep` files gone
- [ ] `home/trigkey/etd.nix` gone; trigkey's home-manager still starts etd (`systemctl --user is-active etd` → `active`)
- [ ] Part F done or the operator's "no" recorded
- [ ] `nix fmt -- --check .` and `nix flake check --no-build` exit 0
- [ ] `plans/README.md` status row for 010 updated (name skipped parts)

## STOP conditions

Stop that part and report (do not improvise) if:

- Part A: `grep -rn "dub-rip" hosts home pkgs` finds a use outside a comment,
  or `/tmp/plan010-a.txt` differs from the baseline.
- Part B: `sudo virsh list --all` shows any domain, or `incus list` shows a
  VM (`TYPE` = `VIRTUAL-MACHINE`).
- Part C: the `alpine` container holds files under `/root` or `/home`
  (`sudo incus exec alpine -- ls -A /root /home` prints names).
- Part E: the trigkey system path changes.
- Part F: any host file imports `pangolin.nix`, or the racknerd paths change.

## Maintenance notes

- Re-enabling the Cobalt PoT sidecar now starts with re-adding the
  `dub-rip` input (the cobalt.nix comment says how).
- To run a VM later, use `incus launch --vm`; libvirt is not needed.
- The CE rollback path is git history (`git show <sha>:hosts/nixos/pangolin-node/pangolin.nix`).
  The CE data stays on node 1 until Phase D item 3 cleans the nodes.
- `docs/services/pangolin.md` below the table still describes CE operations;
  rewriting it is the open half of Phase D item 2.
