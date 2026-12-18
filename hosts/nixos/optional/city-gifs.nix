{ ... }:

{
  # ── City-Gifs (timelapse GIF gallery) ──────────────────────────────────────
  # Port: 127.0.0.1:3070 (Podman). Public: libertygifs.xyz through Pangolin
  # (pangolin/blueprints/libertygifs.yaml).
  # No persistent data — static nginx site

  virtualisation.oci-containers.containers.city-gifs = {
    image = "docker.io/blindjoe/city-gifs:1.2.0";
    ports = [ "127.0.0.1:3070:80" ];
    extraOptions = [
      "--read-only"
      "--tmpfs=/run:uid=101,gid=101"
      "--tmpfs=/var/cache/nginx:uid=101,gid=101"
      "--tmpfs=/tmp:uid=101,gid=101"
      "--user=101:101"
      "--security-opt=no-new-privileges:true"
      "--cap-drop=ALL"
      "--memory=512m"
      "--cpus=1"
    ];
  };
}
