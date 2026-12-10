{ pkgs, ... }:

# RunPod (rented GPUs) from gmktec: the API key for scripts and runpodctl.
# Used for one-off GPU jobs such as DVD restoration (~/saravah-restore).
# Readable by eric only: /run/secrets/runpod/api-key.
{
  sops.secrets."runpod/api-key".owner = "eric";

  environment.systemPackages = [ pkgs.runpodctl ];
}
