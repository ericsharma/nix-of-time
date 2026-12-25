{ ... }:

{
  imports = [
    ../common
    ../optional/claude-adhd.nix
    ../optional/claude-skills.nix
    ../optional/manymux.nix
    ../optional/etd.nix
    # Board task agents build etd here, and / also holds /data.
    (import ../optional/cargo-target-cap.nix {
      limitGB = 10;
      onCalendar = "hourly";
    })
  ];

  # Host-specific overrides can go here
}
