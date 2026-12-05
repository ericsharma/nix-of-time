# Media

Media is split across both machines by one rule. If losing a file means re-ripping a disc, it lives on trigkey and is backed up. If it means downloading again, it lives on gmktec and is not.

| Machine | Holds | Storage |
|---------|-------|---------|
| trigkey | Curated: ripped discs, photos, the radio and video streams | Garage S3 buckets |
| gmktec | Re-downloadable: the `/data` TV and film library | ext4 at `/data` |

## Pipelines

1. **Disc → Garage → Jellyfin.** A DVD becomes per-chapter MKVs in the `guitar` bucket. Run `/dvd-rip`. See [the guitar library](guitar-library.md).
2. **Garage → Icecast and HLS → the internet.** Liquidsoap streams audio, and an HLS video channel runs beside it. See [EternaTV](eternatv.md).
3. **URL → Cobalt → Garage.** Cobalt downloads from YouTube, Instagram, and similar sites into `general-media`. Run `/cobalt-dl`. See [Claude Code skills](../claude-skills.md).
4. **Title → Chaptarr → Kavita.** In `chaptarr.local`, add a book by its title with Monitor **Only This Book**. Adding an author monitors nothing. Chaptarr on gmktec copies each import over NFS into Kavita's `books/chaptarr/` on trigkey. Or run `/add-book`, which skips Chaptarr.
5. **Request → Seerr → Radarr/Sonarr → SABnzbd → Jellyfin.** In `seerr.local`, sign in with your Jellyfin account and request a film or series. Radarr or Sonarr searches Prowlarr's indexers with the HD-1080p profile, SABnzbd downloads through [Proton VPN](../services/proton-vpn.md), and the import is renamed and hardlinked into `/data/media`. Seerr marks the title available after its next Jellyfin scan. The Sonarr and Radarr links are set by `seerr-reconcile.service`; the first Jellyfin admin sign-in is a one-time manual step.
   AI picks arrive every Sunday morning from `seerr-recs.service`. They go on "Your Watchlist" plus a few "For you: ..." rows on Discover, and nothing is requested. To give feedback in Seerr, Blocklist a title (eye-slash button) for "not for me", or remove a pick from the watchlist for "already seen". The next run reads both. Steer it with `tasteNotes` in `hosts/nixos/gmktec/seerr-recs.nix`. Rerun it with `sudo systemctl start seerr-recs` on gmktec, and read the picks and their reasons in `journalctl -u seerr-recs`.
6. **Website → `wget` → `~/site-mirrors/` on trigkey.** Make an offline copy of a site that can go away. Run `cd ~/site-mirrors && wget --mirror --page-requisites --adjust-extension --convert-links --no-parent <url>`, then open `<host>/index.html`. Run it again to get only the changed pages. Do not add `--wait`: on a site with thousands of pages it adds an hour. If the log shows an `ERROR` line, get that page again by itself. Client-side search (Pagefind) does not work offline. No backup job holds this directory. Mirrors: `arm.jonpalmisc.com` (ARM A64 instructions and system registers, 3,741 files, 60 MB, 2026-11-24).

## Pages

- [Garage object storage](garage.md): buckets, keys, rclone mounts
- [The guitar library](guitar-library.md): from disc to Jellyfin
- [Jellyfin](jellyfin.md): why there are two servers
- [EternaTV](eternatv.md): radio, video, captures

## Public endpoints

| URL | Serves |
|-----|--------|
| `https://radio.ericsharma.xyz/stream` | Icecast audio stream |
| `https://video.ericsharma.xyz` | EternaTV player |

Both go through Newt to Pangolin; no port is open. See [Networking](../networking.md).

The `guitar` bucket also has Garage website access on, so it can be served at `guitar.ericsharma.xyz` through `127.0.0.1:3902`. Confirm that route in the Pangolin dashboard before relying on it.
