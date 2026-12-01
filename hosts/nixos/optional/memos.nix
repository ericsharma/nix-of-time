{ ... }:

{
  # ── Memos (lightweight note-taking) ──────────────────────────────────────────
  # Data dir: /srv/memos
  # Port: 5230

  virtualisation.oci-containers.containers.memos = {
    image = "neosmemo/memos:26.11.0";
    ports = [ "127.0.0.1:5230:5230" ];
    volumes = [
      "/srv/memos:/var/opt/memos"
    ];
  };

  # The image entrypoint chowns the data dir to 10001 and drops to that UID.
  # Keep tmpfiles on the same owner, or every rebuild resets the dir to root
  # and uploads fail with "permission denied".
  systemd.tmpfiles.rules = [
    "d /srv/memos 0755 10001 10001 -"
  ];
}
