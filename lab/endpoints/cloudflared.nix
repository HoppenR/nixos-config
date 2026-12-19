{
  lib,
  config,
  pkgs,
  ...
}:
let
  cfg = config.lab.endpoints;
  tunnel = config.networking.domain;
  unit = "cloudflared-tunnel-${tunnel}";
  ns = cfg.public.namespace;
  # Generated here instead of by the module, which keys rules by hostname and
  # sorts them: the ACME rule must come first and match every hostname.
  configFile = pkgs.writeText "cloudflared.json" (
    builtins.toJSON {
      inherit tunnel;
      credentials-file = "/run/credentials/${unit}.service/credentials.json";
      ingress = [
        # HTTP-01 over plain HTTP: works before caddy-public has a certificate
        {
          path = "^/\\.well-known/acme-challenge/";
          service = "http://127.0.0.1:80";
        }
      ]
      ++ map (hostname: {
        inherit hostname;
        service = "https://127.0.0.1:443";
        originRequest.originServerName = hostname;
      }) cfg.publicHostnames
      ++ [ { service = "http_status:503"; } ];
    }
  );
in
{
  config = lib.mkIf (cfg.enable && cfg.public.ingress == "cloudflare-tunnel") {
    sops = {
      secrets = {
        "cloudflare-account-tag".key = "cloudflare/account-tag";
        "cloudflare-tunnel-id".key = "cloudflare/tunnel-id";
        "cloudflare-tunnel-secret".key = "cloudflare/tunnel-secret";
      };
      templates = {
        "cloudflare-tunnel-config" = {
          content = builtins.toJSON {
            AccountTag = config.sops.placeholder."cloudflare-account-tag";
            TunnelSecret = config.sops.placeholder."cloudflare-tunnel-secret";
            TunnelID = config.sops.placeholder."cloudflare-tunnel-id";
          };
        };
      };
    };
    services.cloudflared = {
      enable = true;
      tunnels = {
        ${tunnel} = {
          credentialsFile = config.sops.templates."cloudflare-tunnel-config".path;
          default = "http_status:503";
        };
      };
    };
    systemd.services.${unit} = {
      after = [
        "caddy-public.service"
        config.lab.namespaces.${ns}.setupUnit
      ];
      wants = [ "caddy-public.service" ];
      requires = [ config.lab.namespaces.${ns}.setupUnit ];
      serviceConfig = config.lab.namespaces.${ns}.serviceConfig // {
        ExecStart = lib.mkForce "${config.services.cloudflared.package}/bin/cloudflared tunnel --config=${configFile} --no-autoupdate run";
      };
    };
  };
}
