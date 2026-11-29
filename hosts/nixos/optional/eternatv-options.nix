# Values that more than one radio/EternaTV module reads. Each has its one home
# here, so the modules cannot drift apart.
{ lib, ... }:

{
  options.eternatv = {
    captureRetentionDays = lib.mkOption {
      type = lib.types.ints.positive;
      default = 7;
      description = ''
        Days a capture lives. radio-video.nix prunes the bucket files and
        eternatv-sidecar.nix prunes the database rows on it: if the two
        differed, "Your Captures" would list files that 404.
      '';
    };

    radioBurstSeconds = lib.mkOption {
      type = lib.types.ints.positive;
      default = 4;
      description = ''
        Seconds of audio Icecast sends a new listener at once (radio.nix).
        A browser plays the trigkey radio that far behind the live edge, so
        radio-video.nix shifts capture audio by it.
      '';
    };
  };
}
