#!/usr/bin/env bash
# Run from a checkout with the personal SOPS identity available. Private
# keys travel through pipes only. No plaintext keys are written to disk.
set -euo pipefail
cd "$(dirname "$0")/.."
host=${1:-}
case "$host" in
  trigkey|gmktec) ;;
  *) echo "usage: $0 trigkey|gmktec" >&2; exit 2 ;;
esac

ca=certs/portless/ca.crt
key="secrets/$host/portless.yaml"
tmp=$(mktemp -d)
trap 'rm -f "$tmp/key.yaml" "$tmp/server.crt"; rmdir "$tmp"' EXIT
sans=$(nix-instantiate --eval --strict --json inventory.nix | jq -er --arg host "$host" '
  .hosts[$host].portlessAliases | keys | select(length > 0)
  | map(if test("^[a-z0-9-]+(\\.[a-z0-9-]+)*$") then "DNS:" + . + ".local"
        else error("invalid alias") end) | join(",")')

openssl genpkey -algorithm EC -pkeyopt ec_paramgen_curve:prime256v1 \
  | jq -Rs '{key: .}' \
  | sops encrypt --filename-override "$key" --input-type json --output-type yaml > "$tmp/key.yaml"

sops decrypt --extract '["key"]' "$tmp/key.yaml" \
  | openssl req -new -key /dev/stdin -subj "/CN=$host Portless" \
  | openssl x509 -req -sha256 -days 365 -CA "$ca" \
      -CAkey <(sops decrypt --extract '["key"]' secrets/portless-ca.yaml) \
      -set_serial "0x$(openssl rand -hex 16)" \
      -extfile <(printf '%s\n' 'basicConstraints=critical,CA:FALSE' \
        'keyUsage=critical,digitalSignature' 'extendedKeyUsage=serverAuth' \
        "subjectAltName=$sans") -out "$tmp/server.crt"
openssl verify -purpose sslserver -CAfile "$ca" "$tmp/server.crt"
mv "$tmp/key.yaml" "$key"
mv "$tmp/server.crt" "certs/portless/$host.crt"
