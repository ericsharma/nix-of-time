{
  etd,
  inventory,
  pkgs,
  ...
}:

# etd: lets the E.T. iOS app reach this machine over iroh (no VPN, no open
# port), and joins it to the etd network: one member list for every machine
# and device, kept in sync between the machines (~/et-ios/docs/PLAN-network.md).
#
# Add a phone: `etd invite`, scan the QR code. Add a machine: `etd invite
# --machine` here, then `etd join <link>` there. Remove one: `etd revoke`.
# Check: `etd status`, `etd members`, `journalctl --user -u etd`.
#
# Data: ~/.config/etd (iroh key, network document, network key);
# ~/.local/share/etd (the Logbook archive and the Board, on trigkey).
# NOT backed up — a lost key only means `etd join` / `etd invite` again.
{
  imports = [ etd.homeManagerModules.default ];

  services.etd.enable = true;
  # No test phase: it compiles 172 crates a second time (the tests need
  # iroh-relay's `server` feature), which was half of a 12 min build. etd's CI
  # runs the same tests, so bump only to a commit with green CI (CLAUDE.md).
  services.etd.package = etd.packages.${pkgs.stdenv.hostPlatform.system}.etd.overrideAttrs {
    doCheck = false;
  };
  # Our relays on the Pangolin nodes first. etd >= 0.0.27 keeps n0's address
  # lookup and falls back to n0's relays when neither of ours answers.
  services.etd.relays = inventory.etdRelays;
  # The manymux node runs from etd's module (on by default): MM_SSH=etd-ssh
  # for the node and for shells, and etd keeps manymux's hosts.toml equal to
  # the network's machines. The node unit is never restarted by a deploy (a
  # restart ends every session); a change applies at its next start.
  services.etd.manymux.enable = true;
  # This repo's build (pkgs/manymux.nix), not etd's: the same v0.2.2 plus the
  # fix for events going round 3+ machines forever (Board #103), until a
  # manymux release has it.
  services.etd.manymux.package = pkgs.manymux;
  # The Board (~/et-ios/docs/PLAN-board.md): hooks in ~/.claude/settings.json
  # (etd edits that file at each switch; other hooks there stay), so each
  # Claude Code session sees its tasks and messages. `etd board` shows all.
  services.etd.claudeHooks = true;
}
