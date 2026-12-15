# Plan 009: cargo-target-cap sees every cargo target folder, not only `~/*/target`

> **Executor instructions**: Follow this plan step by step. Run every
> verification command and confirm the expected result before moving to the
> next step. If anything in the "STOP conditions" section occurs, stop and
> report — do not improvise. When done, update the status row for this plan
> in `plans/README.md` — unless a reviewer dispatched you and told you they
> maintain the index.
>
> **Drift check (run first)**: `git diff --stat e59c897..HEAD -- home/trigkey/cargo-target-cap.nix`
> If the file changed since this plan was written, compare the "Current
> state" excerpt against the live code before you continue; on a mismatch,
> treat it as a STOP condition.

## Status

- **Priority**: P1
- **Effort**: S (about 30 minutes)
- **Risk**: LOW — the script only deletes `debug/` folders inside cargo `target/` folders, which it already does today; cargo rebuilds them.
- **Depends on**: none
- **Category**: bug
- **Planned at**: commit `e59c897`, 2026-12-15

## Why this matters

trigkey's root disk is 82% full (83 GB free of 468 GB). A daily user timer,
`cargo-target-cap`, exists to stop Rust build output from filling it: when a
project's `target/` folder passes 40 GB, it deletes `target/debug/`. The
script only looks at `~/<project>/target` next to `~/<project>/Cargo.toml`.
`~/p2poker` has no top-level `Cargo.toml`; it has seven crates under
`~/p2poker/crates/*/`, each with its own `target/`. Together they hold about
64 GB (about 58 GB of it in `debug/`), and the cap has never seen them. Its
journal on 2026-12-15 lists only etd (35 GB), iroh-cam (2 GB) and mediashare
(12 GB). After this plan, the cap finds every cargo `target/` folder and
applies the 40 GB limit per project (the sum of all target folders under one
`~/<project>`).

## Current state

- `home/trigkey/cargo-target-cap.nix` — the whole feature: a
  `writeShellApplication` script, a user service and a user timer (05:00
  daily). Imported by `home/trigkey/default.nix` (home-manager for user
  `eric` on trigkey). No other file refers to it.

Lines 13–31 today:

```nix
let
  limitGB = 40;
  cap = pkgs.writeShellApplication {
    name = "cargo-target-cap";
    runtimeInputs = [ pkgs.coreutils ];
    text = ''
      for toml in "$HOME"/*/Cargo.toml; do
        target=$(dirname "$toml")/target
        [ -d "$target/debug" ] || continue
        gb=$(du -s --block-size=1G "$target" | cut -f1)
        if [ "$gb" -gt ${toString limitGB} ]; then
          echo "$target: $gb GB, over ${toString limitGB} GB: removing debug/"
          rm -rf "$target/debug"
        else
          echo "$target: $gb GB"
        fi
      done
    '';
  };
in
```

The header comment (lines 1–12) says: "each ~/<project>/target next to a
Cargo.toml that is over the limit loses its debug/ folder. release/ stays".

Facts measured on trigkey on 2026-12-15 (re-measure in Step 1):

- Cargo writes a `CACHEDIR.TAG` file into every `target/` folder it creates.
  All ten target folders under `$HOME` have one:
  `~/etd/target`, `~/iroh-cam/target`, `~/mediashare/target` and
  `~/p2poker/crates/{p2poker-cards,p2poker-client,p2poker-core,p2poker-ffi,p2poker-link,p2poker-peer,p2poker-sequencer}/target`.
- The deepest one is at depth 5 below `$HOME`
  (`p2poker/crates/p2poker-ffi/target/CACHEDIR.TAG`).
- `debug/` holds almost all of each folder's size. `release/` and
  `wasm32-unknown-unknown/` are small; they stay.

Repo conventions that apply:

- Comments explain *why* a line exists; keep the header comment true.
- `writeShellApplication` runs shellcheck at build time. A shellcheck warning
  fails the build.
- Format with `nix fmt` (nixfmt, RFC style). CI fails on unformatted files.

## Commands you will need

| Purpose | Command | Expected on success |
|---|---|---|
| Format check | `nix fmt -- --check home/trigkey/cargo-target-cap.nix` | exit 0 |
| Build trigkey | `nix build .#nixosConfigurations.trigkey.config.system.build.toplevel --no-link` | exit 0 |
| Deploy trigkey | `nh os switch` (run from `~/nixos-config` on trigkey; sudo is passwordless) | ends with activation output, exit 0 |
| Run the cap now | `systemctl --user start cargo-target-cap.service` | exit 0 |
| Read its output | `journalctl --user -u cargo-target-cap --since -10min --no-pager -o cat` | lines described in Step 4 |

Note: the `rebuild` shell alias does not work in a non-interactive shell. Use
`nh os switch` directly.

## Scope

**In scope** (the only file you modify):
- `home/trigkey/cargo-target-cap.nix`

**Out of scope** (do NOT touch):
- The 40 GB limit (`limitGB`). Keep it.
- The timer schedule (05:00, after the 01:30–04:30 backups).
- Any `target/` folder by hand. Only the script deletes, and only `debug/`.
- Other projects' build settings (`CARGO_TARGET_DIR`, workspace layout of
  `~/p2poker`). They are other repos.

## Git workflow

Commit on `main`, then push. One commit:
`fix: cargo-target-cap finds nested cargo target folders` — the repo uses
conventional commits with a lowercase prefix (e.g.
`fix: let nam-shub-kindle open the kindle usb device`).

## Steps

### Step 1: Record the current target folders (read-only)

Run:

```bash
find "$HOME" -maxdepth 5 \( -name '.*' -o -name node_modules \) -prune -o -path '*/target/CACHEDIR.TAG' -print | sort
```

**Verify**: the output lists at least the seven
`/home/eric/p2poker/crates/*/target/CACHEDIR.TAG` paths plus
`/home/eric/etd/target/CACHEDIR.TAG`. If no `p2poker` path appears, the
problem is gone: STOP and report.

### Step 2: Replace the script

In `home/trigkey/cargo-target-cap.nix`, replace the `cap` binding with this
shape (keep `limitGB = 40;` above it):

```nix
  cap = pkgs.writeShellApplication {
    name = "cargo-target-cap";
    runtimeInputs = [
      pkgs.coreutils
      pkgs.findutils
    ];
    text = ''
      limit=${toString limitGB}
      # Cargo marks every target folder with CACHEDIR.TAG. Depth 5 reaches
      # ~/p2poker/crates/<crate>/target. Hidden folders (~/.cargo, ~/.local)
      # and node_modules are skipped.
      declare -A targets=()
      while IFS= read -r tag; do
        target=''${tag%/CACHEDIR.TAG}
        rel=''${target#"$HOME"/}
        project=$HOME/''${rel%%/*}
        targets[$project]+="$target"$'\n'
      done < <(find "$HOME" -maxdepth 5 \( -name '.*' -o -name node_modules \) -prune -o -path '*/target/CACHEDIR.TAG' -print)

      for project in "''${!targets[@]}"; do
        mapfile -t dirs < <(printf '%s' "''${targets[$project]}")
        gb=$(du -sc --block-size=1G "''${dirs[@]}" | tail -n 1 | cut -f1)
        if [ "$gb" -gt "$limit" ]; then
          echo "$project: $gb GB in ''${#dirs[@]} target folders, over $limit GB: removing debug/"
          for dir in "''${dirs[@]}"; do
            rm -rf "$dir/debug"
          done
        else
          echo "$project: $gb GB in ''${#dirs[@]} target folders"
        fi
      done
    '';
  };
```

Notes for this step:

- Inside a Nix `''…''` string, a literal `${` must be written `''${`. Every
  bash `${…}` above is already escaped that way. `${toString limitGB}` is the
  only Nix interpolation; it stays unescaped.
- The project is the first folder under `$HOME`, so all seven p2poker crates
  count as one project, `/home/eric/p2poker`.

Then update the header comment (lines 7–10) so it stays true. Replace
"each ~/<project>/target next to a Cargo.toml that is over the limit loses
its debug/ folder" with words that say: every cargo target folder under
`$HOME` (found by its `CACHEDIR.TAG`, up to `~/<project>/<a>/<b>/target`) is
summed per `~/<project>`; a project over the limit loses the `debug/` folder
of each of its target folders. Add one line saying why: `~/p2poker` has one
`target/` per crate and no top-level `Cargo.toml`, so the old glob missed
about 60 GB.

**Verify**:
- `nix fmt -- home/trigkey/cargo-target-cap.nix && nix fmt -- --check home/trigkey/cargo-target-cap.nix` → exit 0
- `nix build .#nixosConfigurations.trigkey.config.system.build.toplevel --no-link` → exit 0 (this runs shellcheck on the script)

### Step 3: Deploy trigkey

Run `nh os switch` from `~/nixos-config`.

**Verify**: `systemctl --user cat cargo-target-cap.service | grep ExecStart` →
shows a store path ending in `/bin/cargo-target-cap`, and
`grep -c CACHEDIR "$(systemctl --user cat cargo-target-cap.service | sed -n 's/^ExecStart=//p')"` → a number ≥ 1.

### Step 4: Run the cap once and read its output

Run `systemctl --user start cargo-target-cap.service`, then
`journalctl --user -u cargo-target-cap --since -10min --no-pager -o cat`.

**Verify**, all of:
- A line starting `/home/eric/p2poker: ` that contains `in 7 target folders`
  (or the number Step 1 found) and, if its size was over 40 GB,
  `over 40 GB: removing debug/`.
- A line starting `/home/eric/etd: ` (it is under 40 GB today, so no removal).
- `df -h /` shows more free space than before Step 4 if p2poker was over
  the limit.

## Test plan

There is no test suite for home-manager units in this repo. The checks are:
shellcheck at build time (Step 2), the find listing (Step 1) and the live run
(Step 4). Edge cases the script must handle, all covered by the code shape:

- A project with no target folders: it never enters the map.
- A target folder with no `debug/`: `rm -rf` on a missing path is a no-op.
- A path with spaces: every expansion is quoted.

## Done criteria

- [ ] `nix fmt -- --check .` exits 0
- [ ] `nix build .#nixosConfigurations.trigkey.config.system.build.toplevel --no-link` exits 0
- [ ] `grep -n 'Cargo.toml; do' home/trigkey/cargo-target-cap.nix` returns no match (old glob gone)
- [ ] The journal after Step 4 has a `/home/eric/p2poker:` line
- [ ] `git status --short` shows only `home/trigkey/cargo-target-cap.nix` and `plans/README.md`
- [ ] `plans/README.md` status row for 009 updated

## STOP conditions

Stop and report back (do not improvise) if:

- Step 1 lists no `p2poker` target folder (someone moved or cleaned it; the
  plan's premise is gone).
- The build fails on a shellcheck warning twice after a fix attempt.
- The script would delete anything other than a path ending in
  `/target/debug`. Check the `rm -rf` line before deploying.
- `~/p2poker` gained a top-level `Cargo.toml` with a shared `target/` (then the
  old code may already cover it; report instead of changing).

## Maintenance notes

- The limit is per project, not per target folder. A project with many
  crates is judged on its total, which is the point.
- Depth 5 is enough for `~/<project>/<dir>/<crate>/target`. A deeper layout
  needs a larger `-maxdepth`.
- The cap does not bound the disk as a whole: several projects just under
  40 GB each can still fill it. If that happens, a global budget is the next
  step (deferred; not needed today).
