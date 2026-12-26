{ pkgs, ... }:

# Codex CLI on every host. Imported by hosts/nixos/common and
# hosts/darwin/common: both have these two options.
{
  environment.systemPackages = [ pkgs.codex ];

  # System layer. ~/.codex/config.toml stays Codex's own file (it writes the
  # model and trusted folders there) and wins over this one.
  environment.etc."codex/config.toml".text = ''
    # Nix sets the version.
    check_for_update_on_startup = false

    [features]
    # OpenAI's plugin catalog passed 128 MiB, the most the TUI accepts in one
    # message from its daemon. The TUI asks for it at startup, drops the
    # connection, and every new chat says "This conversation is unavailable"
    # (2026-12-26, 0.166 on trigkey). Remove both lines once this is fixed:
    # https://github.com/openai/codex/issues/69145
    remote_plugin = false
    plugin_discovery_prefetch = false
  '';
}
