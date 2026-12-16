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
#
# The daily job (hosts/nixos/trigkey/pangolin-routes.nix) runs this same file
# with three settings instead of the defaults:
#   PANGOLIN_ROUTES_FILE  route hostnames, one per line, read from the database
#                         (no API key, no ssh to the nodes)
#   PANGOLIN_BLUEPRINTS   the blueprint folder
#   PROM_OUT              write Prometheus metrics there and exit 0; remote
#                         sites are skipped (the job has no ssh keys)
set -euo pipefail

if ! command -v yq >/dev/null || ! command -v jq >/dev/null; then
  exec nix shell nixpkgs#jq nixpkgs#yq-go -c "$0" "$@"
fi

repo=$(cd "$(dirname "$0")/.." && pwd)
blueprints=${PANGOLIN_BLUEPRINTS:-$repo/pangolin/blueprints}
prom=${PROM_OUT:-}
node=${PANGOLIN_NODE:-172.245.86.223}
# Site niceIds as Pangolin names them: `papi GET /org/homelab/sites`.
declare -A ssh_of_site=(
  [zany-damaraland-mole-rat]="" # trigkey: test from here
  [lustrous-trinidad-worm-snake]="eric@192.168.0.51" # gmktec
)
problems=0
metrics=()

# report KIND HOST TEXT: one finding, as a line and (in metrics mode) a series.
report() {
  echo "$3"
  problems=1
  metrics+=("pangolin_route_problem{kind=\"$1\",host=\"$2\"} 1")
}

if [ -n "${PANGOLIN_ROUTES_FILE:-}" ]; then
  live=$(sort "$PANGOLIN_ROUTES_FILE")
else
  # The API key goes to curl on stdin, never on a command line (see the
  # pangolin-expose skill).
  live=$(
    printf 'Authorization: Bearer %s\n' \
      "$(sops -d --extract '["pangolin-api"]["key"]' "$repo/secrets/pangolin.yaml")" |
      ssh root@"$node" "podman exec -i pangolin curl -sS -H @- 'http://localhost:3003/v1/org/homelab/resources?pageSize=200'" |
      jq -r '.data.resources[].fullDomain' | sort
  )
fi
# An empty list means the lookup broke, not that nothing is public.
[ -n "$live" ] || {
  echo "check: no routes from Pangolin" >&2
  exit 2
}
files=$(for f in "$blueprints"/*.yaml; do yq -r '.public-resources[]."full-domain"' "$f"; done | sort)

while read -r d; do
  [ -n "$d" ] && report missing_file "$d" "MISSING FILE  $d"
done < <(comm -23 <(echo "$live") <(echo "$files"))
while read -r d; do
  [ -n "$d" ] && report no_route "$d" "NO ROUTE      $d"
done < <(comm -13 <(echo "$live") <(echo "$files"))

for f in "$blueprints"/*.yaml; do
  domain=$(yq -r '.public-resources[]."full-domain"' "$f")
  while read -r site host port method; do
    case $host in localhost | 0.0.0.0) host=127.0.0.1 ;; esac
    url="$method://$host:$port/"
    if [[ ! -v ssh_of_site[$site] ]]; then
      report unknown_site "$domain" "UNKNOWN SITE  $domain ($site): add it to ssh_of_site"
      continue
    fi
    probe="curl -s -k -o /dev/null -m 5 -w '%{http_code}' '$url' || true"
    if [ -n "${ssh_of_site[$site]}" ]; then
      if [ -n "$prom" ]; then
        echo "not checked   $domain -> $url (on $site)"
        continue
      fi
      code=$(ssh -o BatchMode=yes -o ConnectTimeout=5 "${ssh_of_site[$site]}" "$probe" 2>/dev/null || true)
    else
      code=$(sh -c "$probe")
    fi
    # Any HTTP status means a service answered; 000 means nothing did.
    if [ -z "$code" ] || [ "$code" = 000 ]; then
      if grep -q '^# check: may-be-down' "$f"; then
        echo "down (allowed) $domain -> $url"
      else
        report dead "$domain" "DEAD          $domain -> $url"
      fi
    fi
  done < <(yq -r '.public-resources[].targets[] | [.site, .hostname, .port, .method] | join(" ")' "$f")
done

if [ "$problems" = 0 ]; then
  echo "ok: $(echo "$live" | wc -l) routes, every one has a file and a live target"
fi

if [ -n "$prom" ]; then
  {
    echo '# HELP pangolin_route_problem 1 for each route finding: kind is missing_file, no_route, dead or unknown_site.'
    echo '# TYPE pangolin_route_problem gauge'
    for m in "${metrics[@]}"; do echo "$m"; done
    echo '# HELP pangolin_route_check_last_run_seconds Unix time the route check last finished.'
    echo '# TYPE pangolin_route_check_last_run_seconds gauge'
    echo "pangolin_route_check_last_run_seconds $(date +%s)"
  } >"$prom"
  exit 0
fi
exit "$problems"
