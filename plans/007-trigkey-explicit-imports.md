# Plan 007: trigkey lists its modules by hand, like gmktec

> **Executor instructions**: Follow this plan step by step. Run every
> verification command and confirm the expected result before moving to the
> next step. If anything in the "STOP conditions" section occurs, stop and
> report — do not improvise. When done, update the status row for this plan
> in `plans/README.md` — unless a reviewer dispatched you and told you they
> maintain the index.
>
> **Drift check (run first)**: `git diff --stat e59c897..HEAD -- hosts/nixos/trigkey/default.nix hosts/nixos/optional/ CLAUDE.md docs/architecture.md docs/adding-a-service.md`
> If any in-scope file changed since this plan was written, compare the
> "Current state" excerpts against the live code before you continue; on a
> mismatch, treat it as a STOP condition. A module added to or removed from
> `hosts/nixos/optional/` is not a mismatch: Step 1 generates the list from
> the live tree.

## Status

- **Priority**: P1
- **Effort**: S (about 1 hour)
- **Risk**: LOW — trigkey must build the exact same system path before and after; Steps 1 and 3 prove it.
- **Depends on**: none (independent of plan 006; either order works)
- **Category**: tech-debt
- **Planned at**: commit `e59c897`, 2026-12-15

## Why this matters

trigkey imports every `.nix` file under `hosts/nixos/optional/` with a glob.
Those modules have no enable flags, so on trigkey every "optional" module is
on, and a new file in that folder starts a service on trigkey without any
other edit. You cannot read trigkey's service list in one place, and the
glob is why `CLAUDE.md` needs the rule "**Never** copy trigkey's
`listFilesRecursive` import of `optional/` to another host". gmktec already
lists its modules by hand with a one-line comment each. After this plan both
hosts use the same mechanism, and the CLAUDE.md warning goes away.

The advisor tested this exact list on a copy of the repo at `e59c897`:
trigkey's `toplevel.outPath` stayed identical.

## Current state

- `hosts/nixos/trigkey/default.nix:9-35` — the glob and the host's own imports:
  ```nix
  let
    # Pull in every *.nix under hosts/optional/. trigkey opts into the entire
    # shared library; future hosts can import a subset by listing files manually.
    optionalModules = lib.filter (p: lib.hasSuffix ".nix" (toString p)) (
      lib.filesystem.listFilesRecursive ../optional
    );
  in
  {
    imports = optionalModules ++ [
      ./hardware-configuration.nix
      ../common
      ./containers.nix
      ...
      ./nuclei.nix # weekly Nuclei scan + hourly SSO check of public Pangolin resources

      # Deliberately NOT imported:
      #   ./nxbt.nix — Bluetooth Switch controller, off since 2026-10-08. ...
    ];
  ```
- `hosts/nixos/gmktec/default.nix:9-14` — the exemplar to match:
  ```nix
  # Unlike trigkey, this host does NOT glob all of ../optional. Those modules
  # carry no enable flags — each one turns its service on unconditionally, and
  # ...
  imports = [
    ./hardware-configuration.nix
    ../common
    ../optional/monitoring/exporters.nix # node_exporter :9100, cAdvisor :9101
  ```
- Import order matters for a byte-identical result: list-type options
  (`environment.systemPackages`, `networking.firewall.extraInputRules`, ...)
  merge in import order. The glob yields files in `lib.filesystem.listFilesRecursive`
  order (alphabetical, a folder's files at the folder's place:
  `monitoring/exporters.nix` comes before `monitoring.nix`), and the glob's
  list comes *before* the host's own imports. Keep both facts.
- `hosts/nixos/optional/dashboards/*.json` are not modules; the glob skipped
  them (`.nix` filter). Do not list them.
- Docs that describe the glob (update in Step 4):
  - `CLAUDE.md`, section "Where a service goes", the paragraph starting
    "**Never** copy trigkey's `listFilesRecursive`".
  - `hosts/nixos/gmktec/default.nix:9-13`, the comment starting
    "Unlike trigkey, this host does NOT glob".
  - Any line in `docs/` found by
    `grep -rn "listFilesRecursive\|imports every\|glob" docs/ README.md CLAUDE.md`.

Repo conventions: one import per line, a short `#` comment saying what the
module runs (as gmktec does). Format with `nix fmt`.

## Commands you will need

| Purpose | Command | Expected on success |
|---|---|---|
| trigkey system path | `nix eval --raw .#nixosConfigurations.trigkey.config.system.build.toplevel.outPath` | one `/nix/store/...-nixos-system-trigkey-...` path |
| Glob order | see Step 1 | a JSON list of file names |
| Format | `nix fmt -- hosts/nixos/trigkey/default.nix` then `nix fmt -- --check .` | exit 0 |

## Scope

**In scope**:
- `hosts/nixos/trigkey/default.nix`
- `hosts/nixos/gmktec/default.nix` (the comment at lines 9–13 only)
- `CLAUDE.md` (the "**Never** copy" paragraph only)
- Lines in `docs/` that describe the glob (Step 4 lists how to find them)

**Out of scope** (do NOT touch):
- Any file in `hosts/nixos/optional/`. Do not add enable flags; do not move
  or rename modules.
- `hosts/nixos/docker-services/default.nix` — it globs its own `./services`
  folder. Every file there is for that one host, so the glob has no trap.
- The "Deliberately NOT imported" note for `./nxbt.nix`. Keep it.

## Git workflow

Commit on `main`, then push. One commit:
`refactor(trigkey): list optional modules by hand instead of globbing`.

## Steps

### Step 1: Record the baseline and the glob order

```bash
nix eval --raw .#nixosConfigurations.trigkey.config.system.build.toplevel.outPath > /tmp/plan007-before.txt
cat /tmp/plan007-before.txt
nix eval --impure --json --expr 'let lib = (import <nixpkgs> {}).lib; in map (p: lib.removePrefix (toString ./hosts/nixos/optional + "/") (toString p)) (lib.filter (p: lib.hasSuffix ".nix" (toString p)) (lib.filesystem.listFilesRecursive ./hosts/nixos/optional))'
```

**Verify**: the first command prints one store path. The second prints a
JSON list. At `e59c897` it had 46 entries, starting `"adguardhome.nix"`,
`"belle-watson-studios.nix"`, and ending `"whisper-transcription.nix"`,
`"zram.nix"`. If your list differs from the 46 in Step 2, use *your* list
and its order, and write a comment for each extra module from its header.

### Step 2: Replace the glob with the list

In `hosts/nixos/trigkey/default.nix`, delete the whole `let ... in` block
(the `optionalModules` binding and its comment) and replace the start of the
attribute set through the closing `];` of `imports` with:

```nix
{
  # Every module this host runs, listed by hand, the same way gmktec does it.
  # The modules in ../optional have no enable flags: importing one turns its
  # service on. A new file there does nothing until a host lists it here.
  imports = [
    # ── Shared modules (../optional), alphabetical ──
    ../optional/adguardhome.nix # primary DNS ad blocker (gmktec runs the secondary)
    ../optional/belle-watson-studios.nix # bellewatsonstudio.com, static (nginx)
    ../optional/dawarich.nix # LAN proxy to the Dawarich stack in the LXC
    ../optional/docs-site.nix # docs.ericsharma.xyz, built from docs/ (nginx)
    ../optional/dreeve.nix # Dreeve activity analytics (Podman)
    ../optional/ericsharma-xyz.nix # ericsharma.xyz, static (nginx); GitHub token for private inputs
    ../optional/et-push.nix # APNs key for E.T. push notifications
    ../optional/et-summary.nix # E.T. read-aloud summaries through the m1-mini models
    ../optional/eternatv-options.nix # options the radio and EternaTV modules share
    ../optional/eternatv-sidecar.nix # EternaTV sidecar API and its Postgres database
    ../optional/flaresolverr.nix # FlareSolverr (Podman)
    ../optional/hermes-agent.nix # Nous Research Hermes Agent
    ../optional/homeassistant.nix # Home Assistant
    ../optional/incus.nix # Incus, its bridge, and the LXC forward isolation
    ../optional/iroh-cam.nix # ESP32-CAM viewer over iroh (cam.local)
    ../optional/jellyfin.nix # Jellyfin with Garage-backed libraries
    ../optional/kavita-epub-fix.nix # timer that repairs EPUBs for Kavita
    ../optional/kavita.nix # Kavita reader (Podman)
    ../optional/ladder.nix # Ladder web proxy (Podman)
    ../optional/memos.nix # Memos notes (Podman)
    ../optional/monitoring/exporters.nix # node_exporter and cAdvisor
    ../optional/monitoring.nix # Prometheus, Grafana, alerts, AirGradient store
    ../optional/nam-shub.nix # nam-shub wisdom index
    ../optional/networking-tools.nix # Networking Toolbox (Podman)
    ../optional/options-ledger.nix # Options Ledger SPA and its API proxy
    ../optional/p2poker-relay.nix # iroh relay for the p2poker clients
    ../optional/p2poker-sequencer.nix # p2poker always-on dealer
    ../optional/p2poker.nix # p2poker room directory
    ../optional/pgweb.nix # pgweb Postgres browser
    ../optional/pirousync-dev.nix # PiroueSync dev database
    ../optional/pirousync.nix # PiroueSync server and database
    ../optional/podman.nix # Podman as the oci-containers backend
    ../optional/polygon-dynamics.nix # polygons.ericsharma.xyz, static (nginx)
    ../optional/portless.nix # *.local names on the LAN (aliases in inventory.nix)
    ../optional/radio-video.nix # EternaTV HLS video channels
    ../optional/radio.nix # Icecast and Liquidsoap radio
    ../optional/scrobbler.nix # Multi-Scrobbler (Podman)
    ../optional/syncthing.nix # Syncthing
    ../optional/synths.nix # synths.ericsharma.xyz, static (nginx)
    ../optional/tailscale.nix # Tailscale
    ../optional/tapmap.nix # TapMap connection visualizer
    ../optional/termix.nix # Termix browser terminal (Podman)
    ../optional/vaultwarden.nix # Vaultwarden
    ../optional/wg-pangolin.nix # WireGuard to the Pangolin nodes
    ../optional/whisper-transcription.nix # WhisperX transcription
    ../optional/zram.nix # zram swap and zram-tuned vm sysctls

    # ── This host only ──
    ./hardware-configuration.nix
    ../common
    ./containers.nix
    ./newt.nix
    ./backup.nix
    ./immich.nix
    ./garage.nix
    ./garage-webui.nix
    ./eric-portfolio-backfill.nix
    ./kavita-nfs.nix
    ./pangolin-db.nix # PostgreSQL db + Valkey for the Pangolin cluster, on wg-pangolin
    ./nuclei.nix # weekly Nuclei scan + hourly SSO check of public Pangolin resources

    # Deliberately NOT imported:
    #   ./nxbt.nix — Bluetooth Switch controller, off since 2026-10-08. The
    #     wired board on gmktec replaced it, and its kernel patch makes trigkey
    #     build its own kernel. To turn it on: docs/services/nxbt.md.
  ];
```

The line before this block stays the argument list
(`{ config, lib, pkgs, inventory, ... }:`). Leave the argument list as it is,
even if `lib` is now unused there.

**Verify**: `nix fmt -- hosts/nixos/trigkey/default.nix && nix fmt -- --check .`
→ exit 0, and `grep -c "listFilesRecursive" hosts/nixos/trigkey/default.nix`
→ `0`, and `grep -c '^    ../optional/' hosts/nixos/trigkey/default.nix`
→ the entry count from Step 1 (46 at `e59c897`).

### Step 3: Prove nothing changed

```bash
nix eval --raw .#nixosConfigurations.trigkey.config.system.build.toplevel.outPath > /tmp/plan007-after.txt
diff /tmp/plan007-before.txt /tmp/plan007-after.txt && echo IDENTICAL
```

**Verify**: prints `IDENTICAL`. A difference is a STOP condition.

### Step 4: Update the docs that describe the glob

1. `CLAUDE.md`, section "Where a service goes": replace the paragraph that
   starts "**Never** copy trigkey's `listFilesRecursive` import" with:
   `Modules in \`hosts/nixos/optional/\` have no enable flags: importing one
   turns its service on. Each host lists its imports by hand (see
   \`hosts/nixos/trigkey/default.nix\`); add the new module to the host's list.`
2. `hosts/nixos/gmktec/default.nix:9-13`: replace the comment that starts
   "Unlike trigkey, this host does NOT glob all of ../optional" with:
   `# The modules in ../optional have no enable flags — each one turns its`
   `# service on — and many are bound to trigkey's hardware. List only the`
   `# ones this host runs.`
3. Run `grep -rn "listFilesRecursive\|glob" docs/ README.md CLAUDE.md hosts/nixos/gmktec/default.nix`.
   At `e59c897` the hits were:
   - `docs/architecture.md:15` — "trigkey imports every file in
     `hosts/nixos/optional/` with `lib.filesystem.listFilesRecursive`." →
     say each host, trigkey included, lists its imports by hand.
   - `docs/adding-a-machine.md:95` — "**Never copy trigkey's import block.**
     It globs all of `optional/` ..." → keep the advice to list imports, drop
     the claim that trigkey globs.
   - `docs/services/adguardhome.md:10` — "trigkey imports it through the
     `optional/` glob" → "trigkey and gmktec import it".
   - `docs/fleet/pangolin-nodes.md:30` and `docs/fleet/gmktec.md:42` — "imports
     are explicit, never glob" → still true; shorten to "Imports are explicit,
     as on every host" or leave as is.
   - `docs/adding-a-service.md:11` — the table cell "Automatic on trigkey;
     gmktec must list it" → "Add it to each host's `imports`".
   Change only those sentences.

**Verify**: the grep in item 3 prints no line that says trigkey globs;
`nix fmt -- --check .` exits 0; Step 3's eval still prints the same path
(comments do not change it).

## Test plan

The test is the before/after comparison of trigkey's system path (Steps 1
and 3). gmktec is not affected (only a comment changes); optionally confirm
with the same eval for `gmktec`.

## Done criteria

- [ ] `diff /tmp/plan007-before.txt /tmp/plan007-after.txt` prints nothing
- [ ] `grep -rn "listFilesRecursive" hosts/nixos/trigkey CLAUDE.md docs/architecture.md` prints nothing
- [ ] `nix fmt -- --check .` exits 0
- [ ] `git status --short` shows only in-scope files and `plans/README.md`
- [ ] `plans/README.md` status row for 007 updated

## STOP conditions

Stop and report back (do not improvise) if:

- Step 3 shows a difference. Do not reorder by trial; report the diff of
  `nix-store -q --references` or the two paths.
- Step 1 lists a module that is not in Step 2's block *and* whose purpose
  you cannot tell from its first 20 lines (ask instead of guessing a comment).
- A doc edit in Step 4 would need more than changing a sentence (for
  example a whole section built on the glob).

## Maintenance notes

- New shared module: create it in `hosts/nixos/optional/`, then add one line
  to each host that should run it. Nothing runs by being in the folder.
- Order no longer matters for correctness (the module system merges by
  priority); it only mattered here to prove a byte-identical result. Keep
  the list alphabetical for reading.
- Plan 010 may delete modules or the nxbt note; it edits this list if so.
