# Plan 006: Every flake input reaches every module by name; one helper builds each NixOS host

> **Executor instructions**: Follow this plan step by step. Run every
> verification command and confirm the expected result before moving to the
> next step. If anything in the "STOP conditions" section occurs, stop and
> report — do not improvise. When done, update the status row for this plan
> in `plans/README.md` — unless a reviewer dispatched you and told you they
> maintain the index.
>
> **Drift check (run first)**: `git diff --stat e59c897..HEAD -- flake.nix`
> If `flake.nix` changed since this plan was written, compare the "Current
> state" excerpts against the live file before you continue; on a mismatch,
> treat it as a STOP condition. (A new input added to the `inputs` block is
> fine — see Step 2.)

## Status

- **Priority**: P1
- **Effort**: S (about 1 hour)
- **Risk**: LOW — a pure refactor. Every host must build the exact same system path before and after; Step 1 and Step 3 prove it.
- **Depends on**: none
- **Category**: tech-debt
- **Planned at**: commit `e59c897`, 2026-12-15

## Why this matters

`flake.nix` is the file that changes most in this repo (35 commits since
2026-08-01). Most of those commits add a flake input, and each new input
needs three edits: the `inputs` block, the argument list of `outputs`, and the
`specialArgs` of the host that uses it (example: commit `02786ad`, which added
`polygon-dynamics`). The home-manager wiring block is also copied three times,
and the `checks` list names every host by hand. After this plan, a new input
is one edit, each NixOS host is one short `mkNixos { ... }` call, and
`checks` follows `nixosConfigurations` automatically. No module file changes:
every module keeps asking for inputs by name (`{ eternatv, synths, ... }:`).

The advisor tested this exact change on a copy of the repo at `e59c897`: all
five NixOS hosts gave identical `toplevel.outPath` values and m1-mini an
identical `drvPath`.

## Current state

- `flake.nix` — lines 1–141 are the `inputs` block (unchanged by this plan).
  Lines 143–365 are `outputs`. Problems in `outputs`:
  - Lines 143–165: `outputs` destructures all 21 inputs by name.
  - Lines 210–228 (`pangolinNode`), 232–257 (`trigkey`), 263–268
    (`docker-services`), 274–290 (`gmktec`): each host hand-picks a subset of
    inputs for `specialArgs`, and three of them repeat this block:
    ```nix
    home-manager.nixosModules.home-manager
    {
      home-manager.useGlobalPkgs = true;
      home-manager.useUserPackages = true;
      home-manager.backupFileExtension = "backup";
      home-manager.extraSpecialArgs = { inherit i-have-adhd inventory etd; };
      home-manager.users.eric = import ./home/trigkey;
    }
    ```
  - Lines 304–326: `darwinConfigurations.m1-mini` repeats the overlay list and
    passes `specialArgs = { inherit inventory i-have-adhd etd; };`.
  - Lines 353–359: `checks.${system}` lists the five hosts by hand.
  - Comments that say "Apply with: sudo nixos-rebuild switch --flake .#gmktec"
    (line 273) are wrong: gmktec is deployed from trigkey with
    `--target-host`. The README `## Deploy` table is the one home for deploy
    commands.
- Module order today, per host (keep it — list-type options such as
  `environment.systemPackages` merge in import order, and a different order
  gives a different system path):
  - trigkey, gmktec, racknerd, racknerd-pangolin:
    `sops-nix module`, `{ nixpkgs.overlays = [...]; }`, `home-manager module`,
    `{ home-manager.* settings }`, [gmktec only: `vpn-confinement` module],
    host directory.
  - docker-services: `sops-nix module`, `{ nixpkgs.overlays }`, host directory.
- No module in `hosts/` or `home/` uses `_module.args`, `specialArgs`,
  `extraSpecialArgs` or an argument named `inputs` (checked with grep).
  No input is named like a built-in module argument (`config`, `lib`, `pkgs`,
  `options`, `modulesPath`, `utils`, `name`).

Repo conventions that apply:

- Comments explain *why*. Keep the existing comments on the unstable overlay
  (the `prev.stdenv.hostPlatform` note) word for word.
- Format with `nix fmt`; CI runs `nix fmt -- --check .`.
- Conventional commits, lowercase prefix (`refactor:` here).

## Commands you will need

| Purpose | Command | Expected on success |
|---|---|---|
| System path of a NixOS host | `nix eval --raw .#nixosConfigurations.<host>.config.system.build.toplevel.outPath` | one `/nix/store/...-nixos-system-<host>-...` path |
| m1-mini derivation (works on Linux, eval only) | `nix eval --raw .#darwinConfigurations.m1-mini.config.system.build.toplevel.drvPath` | one `/nix/store/...-darwin-system-....drv` path |
| Format | `nix fmt -- flake.nix` then `nix fmt -- --check .` | exit 0 |
| Flake check (eval only) | `nix flake check --no-build` | exit 0 |

Each eval takes 20–60 seconds. Private inputs are fetched over git+ssh; on
trigkey the keys are already in place.

## Scope

**In scope** (the only file you modify):
- `flake.nix`, the `outputs = ...` part only (line 143 to the end).

**Out of scope** (do NOT touch):
- The `inputs` block (lines 1–141). Plan 010 removes the dead `dub-rip`
  input; do not do it here.
- Any file under `hosts/`, `home/`, `pkgs/`. Modules keep their argument
  lists exactly as they are.
- `flake.lock`. This plan must not change it. If `git status` shows it
  modified, run `git checkout flake.lock` and continue.
- `.github/workflows/check.yml` (it builds hosts by name; that still works).

## Git workflow

Commit on `main`, then push. One commit:
`refactor: pass every flake input to every module, build hosts with mkNixos`.

## Steps

### Step 1: Record the baseline

From the repo root, before any edit:

```bash
for h in trigkey docker-services gmktec racknerd racknerd-pangolin; do
  printf "%s %s\n" "$h" "$(nix eval --raw .#nixosConfigurations.$h.config.system.build.toplevel.outPath)"
done > /tmp/plan006-before.txt
printf "m1-mini %s\n" "$(nix eval --raw .#darwinConfigurations.m1-mini.config.system.build.toplevel.drvPath)" >> /tmp/plan006-before.txt
cat /tmp/plan006-before.txt
```

**Verify**: six lines, each with a `/nix/store/` path. At `e59c897` the
trigkey line was
`trigkey /nix/store/x5fzg22aysv1mb13j8c7pl8gkn5v4cii-nixos-system-trigkey-26.11.20261202.ddb397f`
(it differs if HEAD moved; that is fine — the baseline is whatever HEAD
builds now).

### Step 2: Replace `outputs`

Replace everything from the line `  outputs =` (line 143) to the end of the
file with the block below. If the drift check showed new inputs that a
module needs only by name, nothing else is needed. If a new input is used
*inside* `flake.nix` itself (like `ace-typer`, `manymux` and
`vpn-confinement` below), add its name to the destructured argument list.

```nix
  outputs =
    inputs@{
      self,
      nixpkgs,
      nixpkgs-unstable,
      sops-nix,
      home-manager,
      nix-darwin,
      ace-typer,
      manymux,
      vpn-confinement,
      ...
    }:
    let
      system = "x86_64-linux";
      pkgs = nixpkgs.legacyPackages.${system};
      inherit (nixpkgs) lib;

      inventory = import ./inventory.nix;

      # Every module (NixOS, nix-darwin, home-manager) gets each flake input as
      # an argument under its own name — `{ eternatv, synths, ... }:` — plus
      # `inventory`. A new input is one edit: add it to `inputs` above.
      specialArgs = inputs // {
        inherit inventory;
      };

      # Inject `pkgs.unstable.*` into every module's pkgs argument so any
      # service can reach into nixos-unstable for a single package without
      # bumping the whole channel.
      # `system` here must follow the host the overlay is applied to, not the
      # `system` let-binding above (which is x86_64-linux, for the Linux boxes).
      # Taking the outer binding silently handed aarch64-darwin hosts
      # x86_64-linux packages out of `pkgs.unstable.*` — an evaluation that
      # succeeds and produces binaries the machine cannot run. prev.stdenv
      # rather than final.stdenv to keep this out of the stdenv fixpoint.
      unstableOverlay = final: prev: {
        unstable = import nixpkgs-unstable {
          inherit (prev.stdenv.hostPlatform) system;
          config = final.config;
        };
      };

      localPackagesOverlay = final: _prev: {
        antigravity-cli = final.callPackage ./pkgs/antigravity-cli.nix { };
        grok-build = final.callPackage ./pkgs/grok-build.nix { };
        pai-sho = final.callPackage ./pkgs/pai-sho.nix { };
        media-to-ascii = final.callPackage ./pkgs/media-to-ascii.nix { };
        mesh-llm = final.callPackage ./pkgs/mesh-llm.nix { };
        portless = final.callPackage ./pkgs/portless.nix { };
        ace-typer = final.python3Packages.callPackage ./pkgs/ace-typer.nix { src = ace-typer; };
        manymux = final.callPackage ./pkgs/manymux.nix { src = manymux; };
      };

      # Shared by NixOS and nix-darwin hosts.
      overlays = {
        nixpkgs.overlays = [
          unstableOverlay
          localPackagesOverlay
        ];
      };

      # One NixOS host. `home` is the home-manager entry for user eric, or null
      # for a host without home-manager. `modules` go between the common
      # modules and the host's own directory.
      mkNixos =
        {
          host,
          home ? null,
          modules ? [ ],
        }:
        lib.nixosSystem {
          inherit system specialArgs;
          modules = [
            sops-nix.nixosModules.sops
            overlays
          ]
          ++ lib.optionals (home != null) [
            home-manager.nixosModules.home-manager
            {
              home-manager.useGlobalPkgs = true;
              home-manager.useUserPackages = true;
              home-manager.backupFileExtension = "backup";
              home-manager.extraSpecialArgs = specialArgs;
              home-manager.users.eric = import home;
            }
          ]
          ++ modules
          ++ [ host ];
        };
    in
    {
      # Deploy commands: README.md#deploy.
      nixosConfigurations = {
        trigkey = mkNixos {
          host = ./hosts/nixos/trigkey;
          home = ./home/trigkey;
        };

        # The Incus LXC on trigkey that runs the Docker stacks.
        docker-services = mkNixos { host = ./hosts/nixos/docker-services; };

        # GMKtec mini PC (Ryzen 7 5825U, 32 GB, 1 TB). Imports an explicit
        # subset of hosts/nixos/optional/ — see hosts/nixos/gmktec/default.nix.
        gmktec = mkNixos {
          host = ./hosts/nixos/gmktec;
          home = ./home/gmktec;
          modules = [ vpn-confinement.nixosModules.default ];
        };

        # RackNerd VPSs (1 vCPU, 1 GB, 20 GB, BIOS): the Pangolin nodes. Not on
        # the LAN; they read only secrets/pangolin.yaml. Installed in place over
        # Ubuntu (docs/fleet/pangolin-nodes.md#reinstall). home = etd only.
        racknerd-pangolin = mkNixos {
          host = ./hosts/nixos/racknerd-pangolin;
          home = ./home/pangolin-node;
        };
        racknerd = mkNixos {
          host = ./hosts/nixos/racknerd;
          home = ./home/pangolin-node;
        };
      };

      # Apple Silicon hosts, built by nix-darwin. Same specialArgs and overlays
      # as the NixOS hosts, but nix-darwin's own sops module: the NixOS one
      # (sops-nix.nixosModules.sops) does not evaluate under nix-darwin.
      # Apply on the mini: darwin-rebuild switch --flake .#m1-mini
      darwinConfigurations = {
        m1-mini = nix-darwin.lib.darwinSystem {
          system = "aarch64-darwin";
          inherit specialArgs;
          modules = [
            sops-nix.darwinModules.sops
            overlays
            ./hosts/darwin/m1-mini
          ];
        };
      };

      # `nix run .#pai-sho -- daemon -a <ticket>` connects from a Linux laptop.
      # macOS: use `brew install cablehead/tap/pai-sho` instead.
      packages.${system}.pai-sho = pkgs.callPackage ./pkgs/pai-sho.nix { };

      # `nix fmt` formats every .nix file in the repo.
      formatter.${system} = pkgs.nixfmt;

      # `nix develop` drops you into a shell with the tools needed to operate
      # the repo: edit secrets, derive age keys, format Nix. Pre-commit is
      # configured out-of-band via .pre-commit-config.yaml; run
      # `pre-commit install` once per clone.
      devShells.${system}.default = pkgs.mkShellNoCC {
        packages = with pkgs; [
          sops
          age
          ssh-to-age
          nixfmt
          nh
          pre-commit
        ];
      };

      # `nix flake check` evaluates each host's toplevel — catches eval errors
      # in any module before you deploy. Every NixOS host is a check.
      checks.${system} = lib.mapAttrs (
        _: host: host.config.system.build.toplevel
      ) self.nixosConfigurations;

      # Only fires when `nix flake check` runs on aarch64-darwin (i.e. on the
      # mini itself). CI is Linux-only and skips this key.
      checks.aarch64-darwin.m1-mini = self.darwinConfigurations.m1-mini.config.system.build.toplevel;
    };
}
```

Key points (so you can check your result, not new instructions):

- `inputs@{ ..., ... }:` keeps every input reachable as `inputs.<name>`; only
  the names used inside `flake.nix` are destructured.
- `specialArgs = inputs // { inherit inventory; }` gives every NixOS,
  nix-darwin and home-manager module all inputs by name.
- `mkNixos` keeps the module order listed in "Current state".
- The `pangolinNode` helper and every "Apply with:" comment for NixOS hosts
  are gone; the README `## Deploy` table holds the commands.

**Verify**: `nix fmt -- flake.nix && nix fmt -- --check .` → exit 0, and
`grep -c "useGlobalPkgs" flake.nix` → `1`.

### Step 3: Prove nothing changed

```bash
for h in trigkey docker-services gmktec racknerd racknerd-pangolin; do
  printf "%s %s\n" "$h" "$(nix eval --raw .#nixosConfigurations.$h.config.system.build.toplevel.outPath)"
done > /tmp/plan006-after.txt
printf "m1-mini %s\n" "$(nix eval --raw .#darwinConfigurations.m1-mini.config.system.build.toplevel.drvPath)" >> /tmp/plan006-after.txt
diff /tmp/plan006-before.txt /tmp/plan006-after.txt && echo IDENTICAL
```

**Verify**: prints `IDENTICAL`. Any difference is a STOP condition.

### Step 4: Flake check, commit

Run `nix flake check --no-build`, then commit and push.

**Verify**: `nix flake check --no-build` exits 0;
`nix eval --json .#checks.x86_64-linux --apply builtins.attrNames` prints
`["docker-services","gmktec","racknerd","racknerd-pangolin","trigkey"]`.

No deploy is needed: the system paths did not change.

## Test plan

The test is the before/after comparison of all six system paths (Steps 1
and 3). An identical path means an identical system, byte for byte. There
is no other test layer for `flake.nix`.

## Done criteria

- [ ] `diff /tmp/plan006-before.txt /tmp/plan006-after.txt` prints nothing
- [ ] `nix fmt -- --check .` exits 0
- [ ] `nix flake check --no-build` exits 0
- [ ] `grep -c "useGlobalPkgs" flake.nix` prints `1`
- [ ] `grep -n "pangolinNode\|Apply with: sudo nixos-rebuild" flake.nix` prints nothing
- [ ] `git status --short` shows only `flake.nix` and `plans/README.md`
- [ ] `plans/README.md` status row for 006 updated

## STOP conditions

Stop and report back (do not improvise) if:

- Step 3 shows any difference. Do not try to "fix" it by reordering modules
  by trial; report which host changed.
- An eval fails with `called with unexpected argument` or `attribute '...'
  missing` — that means a module relies on something this plan assumed
  absent.
- `nix eval` of m1-mini fails in Step 1 already (then skip m1-mini in both
  steps and say so in the report; do not change darwin code to make it eval).
- The drift check shows `outputs` was restructured since `e59c897`.

## Maintenance notes

- New input: add it to `inputs`. A module asks for it by name. Nothing else.
- New NixOS host: one `mkNixos { host = ...; home = ...; }` line. It becomes
  a `checks` entry automatically; add a build step to
  `.github/workflows/check.yml` only if CI should build it.
- Every module now *can* see every input. That is a wider surface, but the
  module still has to name the input to use it, so `grep -rn "<input>,"`
  still finds all users.
- Plan 008 (deploy command) relies on home-manager modules receiving
  `inventory` on every host; this plan provides that (gmktec's home-manager
  did not get `inventory` before).
