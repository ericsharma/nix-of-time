{ ... }:

{
  sops = {
    defaultSopsFile = ../../../secrets/secrets.yaml;

    # Decrypt using this container's SSH host key
    age.sshKeyPaths = [ "/etc/ssh/ssh_host_ed25519_key" ];

    secrets = {
      "docker-services/rybbit/env" = { };

    };
  };
}
