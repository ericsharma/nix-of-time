#!/usr/bin/env bash
# Every private flake input needs a deploy key in the GitHub check. Without one
# each run fails to fetch it. Runs at commit (pre-commit) and first in CI.
set -euo pipefail
cd "$(dirname "$0")/.."
wf=.github/workflows/check.yml
missing=0
for repo in $(sed -n 's|.*"url": "ssh://git@github.com/ericsharma/\([^"]*\)".*|\1|p' flake.lock | sed 's/\.git$//' | sort -u); do
  key=$(sed -n "s|^ *# key: $repo -> \([A-Z0-9_]*\)$|\1|p" "$wf")
  if [ -z "$key" ] || ! grep -qF "\${{ secrets.$key }}" "$wf"; then
    missing=1
    cat >&2 <<MSG
$repo is a private flake input, and the GitHub check has no key for it. Do this:
  D=\$(mktemp -d); ssh-keygen -q -t ed25519 -a 100 -N '' -f \$D/k -C "git@github.com:ericsharma/$repo.git"
  gh repo deploy-key add \$D/k.pub -R ericsharma/$repo --title "github-actions: nix-of-time check workflow"
  gh secret set <NAME>_DEPLOY_KEY -R ericsharma/nix-of-time < \$D/k; rm -r \$D
Then add to $wf the line "# key: $repo -> <NAME>_DEPLOY_KEY" and the secret itself.
MSG
  fi
done
exit $missing
