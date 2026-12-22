{
  config,
  lib,
  ...
}:
let
  cfg = config.lab.ddns;
in
{
  options.lab.ddns = {
    enable = lib.mkEnableOption "Cloudflare DNS records following the public IPv4";
    names = lib.mkOption {
      type = lib.types.listOf lib.types.str;
      default = [ ];
      example = [ "vpn" ];
      description = "Names under networking.domain; DNS-only (unproxied) A records";
    };
  };

  config = lib.mkIf cfg.enable {
    sops.secrets."cloudflare-api-token".key = "cloudflare/api-token";

    services.cloudflare-dyndns = {
      enable = true;
      apiTokenFile = config.sops.secrets."cloudflare-api-token".path;
      domains = map (n: "${n}.${config.networking.domain}") cfg.names;
      ipv4 = true;
      ipv6 = false;
      proxied = false;
    };
  };
}
