{
  lib,
  config,
  ...
}:
let
  cfg = config.lab.endpoints;
  hostnamesOf =
    exposure:
    lib.mapAttrsToList (_: s: s.hostname) (lib.filterAttrs (_: s: s.exposure == exposure) cfg.sites);
in
{
  imports = [
    ./caddy.nix
    ./cloudflared.nix
    ./router.nix
  ];
  options.lab.endpoints = {
    enable = lib.mkEnableOption "caddy-internal and caddy-public for lab.endpoints.sites";
    public = {
      namespace = lib.mkOption {
        type = lib.types.nullOr lib.types.str;
        default = null;
        example = "guest";
        description = "lab.namespaces entry caddy-public (and the ingress) run in";
      };
      listenOnVlan = lib.mkOption {
        type = lib.types.bool;
        default = false;
        description = ''
          Also serve the public sites on this host's address on vlan-<namespace>
          (needs a direct namespace), for LAN clients.
        '';
      };
      ingress = lib.mkOption {
        type = lib.types.nullOr (lib.types.enum [ "cloudflare-tunnel" ]);
        default = null;
        description = "How internet clients reach caddy-public; null: LAN only";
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
              namespaceClients = lib.mkOption {
                type = lib.types.listOf lib.types.str;
                default = [ ];
                example = [ "nextcloud" ];
                description = ''
                  public sites: nat namespaces via public.namespace that reach this site at
                  their gateway address, e.g. a service calling its own URL. Their
                  /etc/hosts maps the hostname there; caddy-public serves only this site
                  on that address and trusts the namespace as a proxy.
                '';
              };
            };
          }
        )
      );
    };
    publicHostnames = lib.mkOption {
      type = lib.types.listOf lib.types.str;
      readOnly = true;
      default = hostnamesOf "public";
    };
    internalHostnames = lib.mkOption {
      type = lib.types.listOf lib.types.str;
      readOnly = true;
      default = hostnamesOf "internal";
    };
  };
}
