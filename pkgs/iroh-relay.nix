{
  rustPlatform,
  fetchFromGitHub,
  lld,
}:

# n0's iroh relay server, built from the upstream tag. nixpkgs has 1.3.0
# (unstable); our clients (etd, the p2poker apps) use iroh 1.4, so the relay
# matches them. Used by optional/p2poker-relay.nix (trigkey) and
# pangolin-node/iroh-relay.nix (the etd relays). First build with a new
# version: set cargoHash = lib.fakeHash, then copy the "got:" hash.
rustPlatform.buildRustPackage rec {
  pname = "iroh-relay";
  version = "1.4.0";
  src = fetchFromGitHub {
    owner = "n0-computer";
    repo = "iroh";
    rev = "v${version}";
    hash = "sha256-m2U3jtIsBWV2zp2myudCQ3PN/tDMWTlDfhEeELHRDPc=";
  };
  cargoHash = "sha256-hlf/DNoWrxWdPccDpIGP3LY+RphJJXX94EXGhCblRn4=";
  buildFeatures = [ "server" ];
  cargoBuildFlags = [
    "--bin"
    "iroh-relay"
  ];
  nativeBuildInputs = [ lld ];
  # Tests need network access, which the build sandbox does not have.
  doCheck = false;
}
