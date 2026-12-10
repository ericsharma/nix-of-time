{
  description = "Eric's NixOS configuration";

  inputs = {
    nixpkgs.url = "github:NixOS/nixpkgs/nixos-26.11";

    # Escape hatch for individual fast-moving packages (Immich, Karakeep,
    # Dawarich, etc.). Reference as `pkgs.unstable.<name>`.
    nixpkgs-unstable.url = "github:NixOS/nixpkgs/nixos-unstable";

    sops-nix = {
      url = "github:Mic92/sops-nix";
      inputs.nixpkgs.follows = "nixpkgs";
    };

    home-manager = {
      url = "github:nix-community/home-manager/release-26.11";
      inputs.nixpkgs.follows = "nixpkgs";
    };

    # nix-darwin manages macOS hosts (m1-mini) the same way NixOS manages the
    # Linux boxes here. Bootstrap once on a new mini with LnL7's installer,
    # then `darwin-rebuild switch --flake .#m1-mini` on every subsequent change.
    nix-darwin = {
      url = "github:nix-darwin/nix-darwin/nix-darwin-26.11";
      inputs.nixpkgs.follows = "nixpkgs";
    };

    pirousync = {
      url = "git+ssh://git@github.com/ericsharma/PiroueSync";
      flake = false;
    };

    # p2poker (iOS/macOS): the dealer, the room directory. Its branch until
    # the native rewrite (plan 017) merges to main.
    p2poker-native = {
      url = "git+ssh://git@github.com/ericsharma/p2poker?ref=m4-iroh";
      flake = false;
    };

    # Types FR/LG ACE box codes. Built once as pkgs.ace-typer (pkgs/ace-typer.nix)
    # for hosts/nixos/gmktec/ace-typer.nix (wired board) and the ACE panel in
    # hosts/nixos/trigkey/nxbt.nix. A bump changes gmktec, and trigkey while
    # nxbt.nix is imported.
    ace-typer = {
      url = "github:ericsharma/ace-typer";
      flake = false;
    };

    belle-watson-studios = {
      url = "git+ssh://git@github.com/ericsharma/Belle-Watson-Studios";
      flake = false;
    };

    # git+ssh, not github:, because the repo is private. The `github:` scheme
    # fetches through the GitHub tarball API over HTTPS and never uses SSH, so
    # it 404s in CI no matter what deploy keys are loaded. Private inputs here
    # go over git+ssh and get a deploy key in .github/workflows/check.yml.
    ericsharma-xyz = {
      url = "git+ssh://git@github.com/ericsharma/ericsharma.xyz";
      flake = false;
    };

    options-ledger = {
      url = "git+ssh://git@github.com/ericsharma/options-ledger";
      flake = false;
    };

    # Outer billiards WebGL renderer. Static files, no build step — nginx
    # serves the store path directly (hosts/nixos/optional/polygon-dynamics.nix).
    polygon-dynamics = {
      url = "git+ssh://git@github.com/ericsharma/polygon-dynamics";
      flake = false;
    };

    # EternaTV (LoC video stream orchestrator + HLS player). Real flake — the
    # NixOS module in hosts/nixos/optional/radio-video.nix consumes
    # `eternatv.packages.<system>.{eternatv,eternatv-player}` and writes a JSON
    # config that the orchestrator reads at startup.
    eternatv = {
      url = "git+ssh://git@github.com/ericsharma/eternatv";
      inputs.nixpkgs.follows = "nixpkgs";
    };

    # Synth hub: browser synth engines built from source, one static site
    # (hosts/nixos/optional/synths.nix). EternaTV reads `synths.engines` to
    # list them as audio sources. Update with: nix flake update synths
    synths = {
      url = "github:ericsharma/synths";
      inputs.nixpkgs.follows = "nixpkgs";
    };

    # jzstern's hardened YouTube PO token sidecar for Cobalt. We build only
    # services/yt-token/ via Dockerfile.yt-token (see hosts/docker-services/
    # services/cobalt.nix). Update with: nix flake update dub-rip
    dub-rip = {
      url = "github:jzstern/dub-rip";
      flake = false;
    };

    # ADHD-friendly output rules for Claude Code. Not a flake — we read one
    # markdown file out of it (skills/i-have-adhd/SKILL.md) and load it into
    # ~/.claude/CLAUDE.md on every host. See pkgs/claude-adhd.nix.
    # Update with: nix flake update i-have-adhd
    i-have-adhd = {
      url = "github:ayghri/i-have-adhd";
      flake = false;
    };

    # Nous Research's Hermes Agent. Exposes nixosModules.default which the
    # trigkey config consumes via hosts/nixos/optional/hermes-agent.nix.
    # We intentionally do NOT set inputs.nixpkgs.follows: hermes-agent is
    # built with uv2nix against nixos-unstable and pinning it to 25.11 has
    # historically broken the Python venv build. Pay the extra nixpkgs in
    # the closure rather than risk eval breakage on every flake update.
    hermes-agent.url = "github:NousResearch/hermes-agent";

    # etd: lets the E.T. iOS app reach tmux on trigkey over iroh (no VPN).
    # Exposes homeManagerModules.default, used by home/trigkey/etd.nix.
    # Follows nixpkgs-unstable: its Rust deps (iroh 1.4) want a recent rustc.
    # Update with: nix flake update etd
    etd = {
      url = "github:ericsharma/etd";
      inputs.nixpkgs.follows = "nixpkgs-unstable";
    };

    # manymux: persistent terminal sessions on trigkey, gmktec and m1-mini, for
    # the E.T. app (through etd). Built as pkgs.manymux (pkgs/manymux.nix).
    # Pinned to a release tag; et-link in the etd repo must use the same commit.
    manymux = {
      url = "github:rayfish/manymux/v0.2.2";
      flake = false;
    };

    # Runs one systemd service inside a WireGuard network namespace with a kill
    # switch. gmktec uses it to send SABnzbd through Proton VPN
    # (hosts/nixos/gmktec/proton-vpn.nix). No releases upstream; flake.lock pins
    # the commit. Update with: nix flake update vpn-confinement
    vpn-confinement.url = "github:Maroka-chan/VPN-Confinement";

  };

  outputs =
    {
      self,
      nixpkgs,
      nixpkgs-unstable,
      sops-nix,
      home-manager,
      nix-darwin,
      pirousync,
      p2poker-native,
      ace-typer,
      belle-watson-studios,
      ericsharma-xyz,
      options-ledger,
      polygon-dynamics,
      dub-rip,
      eternatv,
      synths,
      hermes-agent,
      i-have-adhd,
      etd,
      manymux,
      vpn-confinement,
    }:
    let
      system = "x86_64-linux";
      pkgs = nixpkgs.legacyPackages.${system};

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

      commonModules = [
        sops-nix.nixosModules.sops
        {
          nixpkgs.overlays = [
            unstableOverlay
            localPackagesOverlay
          ];
        }
      ];

      inventory = import ./inventory.nix;

      # A Pangolin node: lean on purpose, home = etd only (home/pangolin-node).
      pangolinNode =
        hostModule:
        nixpkgs.lib.nixosSystem {
          inherit system;
          specialArgs = { inherit etd; };
          modules = commonModules ++ [
            home-manager.nixosModules.home-manager
            {
              home-manager.useGlobalPkgs = true;
              home-manager.useUserPackages = true;
              home-manager.backupFileExtension = "backup";
              home-manager.extraSpecialArgs = { inherit etd; };
              home-manager.users.eric = import ./home/pangolin-node;
            }
            hostModule
          ];
        };
    in
    {
      nixosConfigurations = {
        # Apply with: sudo nixos-rebuild switch --flake .#trigkey
        trigkey = nixpkgs.lib.nixosSystem {
          inherit system;
          specialArgs = {
            inherit
              pirousync
              p2poker-native
              belle-watson-studios
              ericsharma-xyz
              options-ledger
              polygon-dynamics
              eternatv
              synths
              hermes-agent
              inventory
              ;
          };
          modules = commonModules ++ [
            home-manager.nixosModules.home-manager
            {
              home-manager.useGlobalPkgs = true;
              home-manager.useUserPackages = true;
              home-manager.backupFileExtension = "backup";
              home-manager.extraSpecialArgs = { inherit i-have-adhd inventory etd; };
              home-manager.users.eric = import ./home/trigkey;
            }
            ./hosts/nixos/trigkey
          ];
        };

        # docker-services Incus LXC container running on trigkey
        # Deploy: nixos-rebuild switch --flake .#docker-services --target-host root@10.0.100.10 --build-host localhost
        docker-services = nixpkgs.lib.nixosSystem {
          inherit system;
          specialArgs = { inherit dub-rip inventory; };
          modules = commonModules ++ [
            ./hosts/nixos/docker-services
          ];
        };

        # GMKtec mini PC (Ryzen 7 5825U, 32 GB, 1 TB). Imports an explicit
        # subset of hosts/nixos/optional/ — see hosts/nixos/gmktec/default.nix.
        # Apply with: sudo nixos-rebuild switch --flake .#gmktec
        gmktec = nixpkgs.lib.nixosSystem {
          inherit system;
          specialArgs = { inherit inventory; };
          modules = commonModules ++ [
            home-manager.nixosModules.home-manager
            {
              home-manager.useGlobalPkgs = true;
              home-manager.useUserPackages = true;
              home-manager.backupFileExtension = "backup";
              home-manager.extraSpecialArgs = { inherit i-have-adhd etd; };
              home-manager.users.eric = import ./home/gmktec;
            }
            vpn-confinement.nixosModules.default
            ./hosts/nixos/gmktec
          ];
        };

        # RackNerd VPSs (1 vCPU, 1 GB, 20 GB, BIOS): the Pangolin nodes. Not on
        # the LAN; they read only secrets/pangolin.yaml. Installed in place over
        # Ubuntu (docs/fleet/pangolin-nodes.md#reinstall).
        # Apply with: nixos-rebuild switch --flake .#<host> --target-host root@<ip>
        #   racknerd-pangolin  172.245.86.223  node 1, runs the stack
        #   racknerd           198.46.199.125  node 2, spare until the cluster
        racknerd-pangolin = pangolinNode ./hosts/nixos/racknerd-pangolin;
        racknerd = pangolinNode ./hosts/nixos/racknerd;

        # GCP e2-micro (Always Free, us-east1-b, project aptos-glass-door):
        # checks the homelab from outside. Reads only secrets/watchdog.yaml.
        # Image: nix build .#nixosConfigurations.gcp-watchdog.config.system.build.googleComputeImage
        # Apply with: nixos-rebuild switch --flake .#gcp-watchdog --target-host root@<ip>
        gcp-watchdog = nixpkgs.lib.nixosSystem {
          inherit system;
          modules = commonModules ++ [ ./hosts/nixos/gcp-watchdog ];
        };

        # Future hosts:
        # laptop = nixpkgs.lib.nixosSystem { ... modules = [ ./hosts/laptop ]; };
      };

      # Apple Silicon hosts, built by nix-darwin. Same flake, same repo, same
      # unstable overlay — but the module system is nix-darwin's, not NixOS's,
      # so commonModules (which pulls in sops-nix.nixosModules.sops) is not
      # reused here. Only the unstable overlay carries over.
      # Apply with: darwin-rebuild switch --flake .#m1-mini
      darwinConfigurations = {
        m1-mini = nix-darwin.lib.darwinSystem {
          system = "aarch64-darwin";
          specialArgs = { inherit inventory i-have-adhd etd; };
          modules = [
            # nix-darwin's own sops module — *not* sops-nix.nixosModules.sops,
            # which is what commonModules carries and which will not evaluate
            # under this module system.
            sops-nix.darwinModules.sops
            {
              nixpkgs.overlays = [
                unstableOverlay
                localPackagesOverlay
              ];
            }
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
      # in any module before you `rebuild` against the live system.
      checks.${system} = {
        trigkey = self.nixosConfigurations.trigkey.config.system.build.toplevel;
        docker-services = self.nixosConfigurations.docker-services.config.system.build.toplevel;
        gmktec = self.nixosConfigurations.gmktec.config.system.build.toplevel;
        racknerd = self.nixosConfigurations.racknerd.config.system.build.toplevel;
        racknerd-pangolin = self.nixosConfigurations.racknerd-pangolin.config.system.build.toplevel;
        gcp-watchdog = self.nixosConfigurations.gcp-watchdog.config.system.build.toplevel;
      };

      # Only fires when `nix flake check` runs on aarch64-darwin (i.e. on the
      # mini itself). CI is Linux-only and skips this key.
      checks.aarch64-darwin.m1-mini = self.darwinConfigurations.m1-mini.config.system.build.toplevel;
    };
}
