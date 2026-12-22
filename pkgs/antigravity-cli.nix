{
  lib,
  stdenv,
  fetchurl,
  makeWrapper,
  patchelf,
}:

# Google's Antigravity CLI (`agy`). The Linux build needs glibc only, so it gets
# this system's dynamic linker. (The static musl build is gone: Google removed
# it from its releases, 1.4.10 too; seen 2026-12-18.) Its own updater cannot
# replace a store path: it is turned off, and a version bump goes through this
# file.
let
  # Release asset and hash for each system.
  sources = {
    x86_64-linux = {
      asset = "agy_cli_linux_x64.tar.gz";
      hash = "sha256-7QUmIx45FrbMGwJc81aGLojMA24nw8Xq5aWASV/Hl3M=";
    };
    aarch64-darwin = {
      asset = "agy_cli_mac_arm64.tar.gz";
      hash = "sha256-Baf8bdNI0gA3h/OnUP/p6bBnxEUEACxqg0QSgx/zDBU=";
    };
  };
  source =
    sources.${stdenv.hostPlatform.system}
      or (throw "antigravity-cli: no binary for ${stdenv.hostPlatform.system}");
in
stdenv.mkDerivation rec {
  pname = "antigravity-cli";
  version = "1.4.10";

  src = fetchurl {
    url = "https://github.com/google-antigravity/antigravity-cli/releases/download/${version}/${source.asset}";
    inherit (source) hash;
  };

  sourceRoot = ".";
  nativeBuildInputs = [ makeWrapper ] ++ lib.optional stdenv.hostPlatform.isLinux patchelf;
  # A changed byte breaks the macOS code signature.
  dontStrip = true;
  dontFixup = true;

  installPhase = ''
    install -Dm755 antigravity $out/libexec/agy
    ${lib.optionalString stdenv.hostPlatform.isLinux ''
      patchelf --set-interpreter "$(cat $NIX_CC/nix-support/dynamic-linker)" $out/libexec/agy
    ''}
    makeWrapper $out/libexec/agy $out/bin/agy \
      --argv0 agy \
      --set-default AGY_CLI_DISABLE_AUTO_UPDATE true
  '';

  meta = with lib; {
    description = "Google Antigravity CLI (terminal coding agent)";
    homepage = "https://github.com/google-antigravity/antigravity-cli";
    license = licenses.unfree;
    platforms = builtins.attrNames sources;
    mainProgram = "agy";
  };
}
