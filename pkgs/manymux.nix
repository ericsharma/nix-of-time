{
  lib,
  rustPlatform,
  src,
}:

# manymux (https://github.com/rayfish/manymux): persistent terminal sessions on
# every machine, from the `manymux` flake input (one pinned release). The E.T.
# iOS app reaches these sessions through etd on trigkey; see
# home/optional/manymux.nix and ~/et-ios/docs/PLAN-manymux.md.
#
# A bump changes trigkey, gmktec and m1-mini, and et-link in the etd repo must
# move to the same commit. A new binary only takes effect after a node restart,
# which ends every session: docs/services/manymux.md.
rustPlatform.buildRustPackage {
  pname = "manymux";
  version = (lib.importTOML "${src}/Cargo.toml").package.version;
  inherit src;
  # Not upstream yet (Board #103). A node passed on every event it heard from a
  # peer, so 3+ machines that watch each other sent one event round forever.
  # Now a passed-on event is marked `relayed` and a peer drops it. A node only
  # drops what a patched peer marked: the loop is gone once every machine in
  # the network runs a build with this (or the upstream fix). Drop the patch
  # when the `manymux` input moves to a release that has it.
  #
  # Not upstream either (Board #114, #130). `mm checkpoint restore` ran an
  # agent with its first prompt again, so it did finished work again. Now a
  # checkpoint leaves the prompt out for claude, codex, gemini, grok and agy,
  # and asks each to continue its last conversation in that directory.
  # `mm checkpoint save` decides this, so no node restart is needed.
  patches = [
    ./manymux-relayed-events.patch
    ./manymux-restore-without-prompt.patch
  ];
  cargoLock.lockFile = "${src}/Cargo.lock";
  # build.rs reads the commit from git, which the Nix sandbox does not have.
  env.MM_COMMIT = builtins.substring 0 8 src.rev;
  cargoBuildFlags = [
    "--bin"
    "mm"
  ];
  # The end-to-end tests drive a stub ssh and real PTYs; upstream CI runs them.
  doCheck = false;
  meta = {
    description = "Persistent terminal sessions across SSH hosts";
    homepage = "https://github.com/rayfish/manymux";
    license = lib.licenses.mpl20;
    mainProgram = "mm";
  };
}
