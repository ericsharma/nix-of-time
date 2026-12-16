{ pkgs, ... }:

{
  imports = [
    ../common
    ../optional/claude-gstack.nix
    ../optional/claude-adhd.nix
    ../optional/claude-skills.nix
    ./workspace.nix
    ./manymux-checkpoint.nix
    ./et-notify.nix
    # trigkey is the first machine of the etd network (it made the network
    # key) and the one that sends pushes (./et-notify.nix sets
    # ETD_NOTIFY_COMMAND).
    ../optional/etd.nix
    ./cargo-target-cap.nix
    ./fleet-agent.nix # alert -> Claude diagnosis -> E.T. push
    ../optional/manymux.nix
  ];

  home.packages = [
    pkgs.astroterm
  ];
}
