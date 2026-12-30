# Rust build caches must not fill a disk: keeps only the newest build of each
# repo, in one target/ folder of at most limitGB.
#
# Why: agents build etd in more than one checkout, with a full target/ of 12 to
# 31 GB each. A limit per folder did not see that: on 2026-12-26 nine etd
# checkouts held 158 GB on trigkey, all under the 40 GB limit of then, and /
# was 90% full.
#
# etd's checkout slots (~/etd-slot-<n>, since 2026-12-26) do not replace this.
# etd empties a slot over 20 GB only when the next agent takes it, and never
# empties the main checkout ~/etd. In the first 4 days with slots, this script
# emptied five builds of 21 to 27 GB on trigkey. One grew to 24 GB in 6 hours.
#
# Each run looks at every ~/<project>/target next to a Cargo.toml:
#   1. Checkouts with the same origin URL are one repo. The target/ written
#      last stays, the others are emptied.
#   2. A target/ that stays but is over limitGB is emptied too: cargo never
#      removes old artifacts, so one folder grows without end.
# Never touched: release/ (services run from it: optional/iroh-cam.nix), and a
# target/ written in the last 30 minutes, which a build may still use.
# The next build makes the rest again (about 2 minutes for etd on trigkey).
#
# `cargo-target-cap -n` only prints what it would remove.
#
# Consumed by home/optional/cargo-target-cap.nix (NixOS hosts) and
# hosts/darwin/optional/cargo-target-cap.nix (m1-mini).
{
  writeShellApplication,
  coreutils,
  findutils,
  git,
  limitGB ? 20,
}:

writeShellApplication {
  name = "cargo-target-cap";
  runtimeInputs = [
    coreutils
    findutils
    git
  ];
  text = ''
    dry=
    if [ "''${1:-}" = -n ]; then dry=1; fi
    now=$(date +%s)

    # empty TARGET REASON: remove everything in it but release/.
    empty() {
      local gb
      # du fails when etd removes a task's checkout meanwhile.
      gb=$(du -s --block-size=1G --exclude=release "$1" 2>/dev/null | cut -f1) || return 0
      echo "$1: $gb GB, $2: ''${dry:+would be }removed"
      if [ -z "$dry" ]; then
        find "$1" -mindepth 1 -maxdepth 1 ! -name release -exec rm -rf {} + || true
      fi
    }

    # "<last write> <repo> <target>" for each project, newest first. A build
    # adds files to <profile>/deps, so the folders' own times are enough.
    list=$(
      for toml in "$HOME"/*/Cargo.toml; do
        dir=$(dirname "$toml")
        [ -d "$dir/target" ] || continue
        # Emptied before: only release/ is left, or nothing.
        [ -n "$(find "$dir/target" -mindepth 1 -maxdepth 1 -type d ! -name release -print -quit)" ] || continue
        last=$(find "$dir/target" -mindepth 1 -maxdepth 3 -type d -printf '%Ts\n' 2>/dev/null | sort -n | tail -n 1) || continue
        repo=$(git -C "$dir" config --get remote.origin.url 2>/dev/null) || repo=$dir
        printf '%s\t%s\t%s\n' "$last" "''${repo%.git}" "$dir/target"
      done | sort -rn
    )
    [ -n "$list" ] || exit 0

    declare -A newest=()
    while IFS=$'\t' read -r last repo target; do
      first=''${newest[$repo]:-}
      [ -n "$first" ] || newest[$repo]=$target
      if [ $((now - last)) -lt 1800 ]; then
        echo "$target: written in the last 30 minutes, skipped"
      elif [ -n "$first" ]; then
        empty "$target" "$first is newer"
      else
        gb=$(du -s --block-size=1G --exclude=release "$target" 2>/dev/null | cut -f1) || continue
        if [ "$gb" -gt ${toString limitGB} ]; then
          empty "$target" "over ${toString limitGB} GB"
        else
          echo "$target: $gb GB, newest build, kept"
        fi
      fi
    done <<<"$list"
  '';
}
