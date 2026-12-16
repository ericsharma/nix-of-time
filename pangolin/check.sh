#!/usr/bin/env bash
# Compares the Pangolin cluster with pangolin/blueprints/ and tests every
# target. Run it on trigkey: it needs the sops key for the Integration API,
# root ssh to a Pangolin node, the LXC bridge, and ssh to gmktec.
#
#   MISSING FILE  a route in Pangolin that has no blueprint file
#   NO ROUTE      a blueprint file whose route is not in Pangolin
#   DEAD          a target that does not answer HTTP (the service is gone or down)
#
# A file with the line `# check: may-be-down` (a dev server started by hand)
# reports "down (allowed)" instead of DEAD and does not fail the check.
#
# Exit 1 if it finds anything. Nothing here writes to Pangolin.
# Usage: pangolin/check.sh          (PANGOLIN_NODE=198.46.199.125 if node 1 is down)
set -euo pipefail

if ! command -v yq >/dev/null || ! command -v jq >/dev/null; then
  exec nix shell nixpkgs#jq nixpkgs#yq-go -c "$0" "$@"
fi

cd "$(dirname "$0")/.."
node=${PANGOLIN_NODE:-172.245.86.223}
# Site niceIds as Pangolin names them: `papi GET /org/homelab/sites`.
declare -A ssh_of_site=(
  [zany-damaraland-mole-rat]="" # trigkey: test from here
  [lustrous-trinidad-worm-snake]="eric@192.168.0.51" # gmktec
)
problems=0

# The API key goes to curl on stdin, never on a command line (see the
# pangolin-expose skill).
live=$(
  printf 'Authorization: Bearer %s\n' \
    "$(sops -d --extract '["pangolin-api"]["key"]' secrets/pangolin.yaml)" |
    ssh root@"$node" "podman exec -i pangolin curl -sS -H @- 'http://localhost:3003/v1/org/homelab/resources?pageSize=200'" |
    jq -r '.data.resources[].fullDomain' | sort
)
files=$(for f in pangolin/blueprints/*.yaml; do yq -r '.public-resources[]."full-domain"' "$f"; done | sort)

while read -r d; do
  [ -n "$d" ] && { echo "MISSING FILE  $d"; problems=1; }
done < <(comm -23 <(echo "$live") <(echo "$files"))
while read -r d; do
  [ -n "$d" ] && { echo "NO ROUTE      $d"; problems=1; }
done < <(comm -13 <(echo "$live") <(echo "$files"))

for f in pangolin/blueprints/*.yaml; do
  domain=$(yq -r '.public-resources[]."full-domain"' "$f")
  while read -r site host port method; do
    case $host in localhost | 0.0.0.0) host=127.0.0.1 ;; esac
    url="$method://$host:$port/"
    if [[ ! -v ssh_of_site[$site] ]]; then
      echo "UNKNOWN SITE  $domain ($site): add it to ssh_of_site"
      problems=1
      continue
    fi
    probe="curl -s -k -o /dev/null -m 5 -w '%{http_code}' '$url' || true"
    if [ -n "${ssh_of_site[$site]}" ]; then
      code=$(ssh -o BatchMode=yes -o ConnectTimeout=5 "${ssh_of_site[$site]}" "$probe" 2>/dev/null || true)
    else
      code=$(sh -c "$probe")
    fi
    # Any HTTP status means a service answered; 000 means nothing did.
    if [ -z "$code" ] || [ "$code" = 000 ]; then
      if grep -q '^# check: may-be-down' "$f"; then
        echo "down (allowed) $domain -> $url"
      else
        echo "DEAD          $domain -> $url"
        problems=1
      fi
    fi
  done < <(yq -r '.public-resources[].targets[] | [.site, .hostname, .port, .method] | join(" ")' "$f")
done

if [ "$problems" = 0 ]; then
  echo "ok: $(echo "$live" | wc -l) routes, every one has a file and a live target"
fi
exit "$problems"
