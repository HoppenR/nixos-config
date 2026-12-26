{
  lib,
  config,
  ...
}:
let
  cfg = config.lab.endpoints;
  hostnamesOf = pred: lib.mapAttrsToList (_: s: s.hostname) (lib.filterAttrs (_: pred) cfg.sites);
in
{
  imports = [
    ./caddy.nix
    ./router.nix
  ];
  options.lab.endpoints = {
    enable = lib.mkEnableOption "caddy-internal and caddy-public for lab.endpoints.sites";
    public = {
      namespace = lib.mkOption {
        type = lib.types.nullOr lib.types.str;
        default = null;
        example = "guest";
        description = "lab.namespaces entry (direct uplink) caddy-public runs in; it listens on that VLAN";
      };
      accessLog = lib.mkOption {
        type = lib.types.str;
        readOnly = true;
        default = "/var/log/caddy-public/access.log";
        description = "caddy-public's JSON access log; readable by the group caddy-public";
      };
      allowedCountries = lib.mkOption {
        type = lib.types.listOf lib.types.str;
        default = [ ];
        example = [ "SE" ];
        description = ''
          Port-forwarded HTTPS only from these countries (ISO codes in the RIPE NCC
          region), enforced at the router; empty: from anywhere. Port 80 stays open
          to all: Let's Encrypt validates from several countries.
        '';
      };
    };
    sites = lib.mkOption {
      default = { };
      type = lib.types.attrsOf (
        lib.types.submodule (
          { name, ... }@site:
          {
            options = {
              hostname = lib.mkOption {
                type = lib.types.str;
                default = if name == "@" then config.networking.domain else "${name}.${config.networking.domain}";
                readOnly = true;
              };
              exposure = lib.mkOption {
                type = lib.types.enum [
                  "public"
                  "internal"
                ];
                description = "public: caddy-public, reachable from the internet; internal: caddy-internal, mgmt only";
              };
              title = lib.mkOption {
                type = lib.types.str;
                default = if name == "@" then config.networking.domain else lib.toSentenceCase name;
                defaultText = lib.literalExpression "lib.toSentenceCase name";
                description = "Label on the front page";
              };
              listed = lib.mkOption {
                type = lib.types.bool;
                default = true;
                description = "Show on the front page (internal sites only to mgmt clients)";
              };
              backendGroup = lib.mkOption {
                type = lib.types.str;
                readOnly = true;
                default = "caddy-${site.config.exposure}-backends";
                description = "Group for the site's backend unix socket (mode 0660); only the Caddy serving the site is a member";
              };
              caddyConfig = lib.mkOption {
                type = lib.types.str;
                description = "The Caddy site block's body";
              };
            };
          }
        )
      );
    };
    publicHostnames = lib.mkOption {
      type = lib.types.listOf lib.types.str;
      readOnly = true;
      default = hostnamesOf (s: s.exposure == "public");
    };
    internalHostnames = lib.mkOption {
      type = lib.types.listOf lib.types.str;
      readOnly = true;
      default = hostnamesOf (s: s.exposure == "internal");
    };
  };
}
