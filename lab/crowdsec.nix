{
  config,
  lib,
  ...
}:
let
  cfg = config.lab.crowdsec;
  endpoints = config.lab.endpoints;
  ns = config.lab.namespaces.${cfg.namespace};
  bouncer = "crowdsec-firewall-bouncer";
  lapiPort = lib.toInt (
    lib.last (lib.splitString ":" config.services.crowdsec.settings.config.api.server.listen_uri)
  );
  # all in the namespace caddy-public serves from: its clients keep their real
  # address there (DNAT), the local API stays on that namespace's loopback, and the
  # hub is reachable through its uplink
  inNamespace = {
    after = [ ns.setupUnit ];
    requires = [ ns.setupUnit ];
    serviceConfig = ns.serviceConfig;
  };
in
{
  options.lab.crowdsec = {
    enable = lib.mkEnableOption "CrowdSec on caddy-public's access log, bans in its namespace";
    namespace = lib.mkOption {
      type = lib.types.str;
      default = endpoints.public.namespace;
      defaultText = lib.literalExpression "config.lab.endpoints.public.namespace";
      description = "lab.namespaces entry caddy-public runs in";
    };
  };

  config = lib.mkIf cfg.enable {
    assertions = [
      {
        assertion = endpoints.enable && endpoints.public.namespace != null;
        message = "lab.crowdsec reads caddy-public's access log: needs lab.endpoints with a public namespace";
      }
    ];

    # the local API and the metrics only for CrowdSec, the bouncer and root (cscli);
    # anything else in the namespace (caddy-public, the containers' pasta) is refused
    lab.namespaces.${cfg.namespace}.firewall.extraOutputRules =
      let
        ports = lib.concatMapStringsSep ", " toString [
          lapiPort
          config.services.crowdsec.settings.config.prometheus.listen_port
        ];
      in
      ''
        oifname "lo" ip daddr 127.0.0.1 tcp dport { ${ports} } meta skuid { 0, "crowdsec", "${bouncer}" } accept
        oifname "lo" ip daddr 127.0.0.1 tcp dport { ${ports} } reject with tcp reset
      '';
    # a static user: the rule above names it before the bouncer (DynamicUser) runs
    users = {
      users.${bouncer} = {
        isSystemUser = true;
        group = bouncer;
      };
      groups.${bouncer} = { };
    };

    services.crowdsec = {
      enable = true;
      autoUpdateService = true;
      extraGroups = [ config.users.users.caddy-public.group ];
      hub = {
        collections = [
          # file and syslog first stages, timestamps, GeoIP enrichment (its SSH
          # scenarios stay idle: no SSH logs are read)
          "crowdsecurity/linux"
          "crowdsecurity/caddy"
          "crowdsecurity/base-http-scenarios"
          "crowdsecurity/http-cve"
        ];
        # private ranges (LAN, VPN, the tunnel's loopback) are never banned
        parsers = [ "crowdsecurity/whitelists" ];
      };
      # 6060 (its default) is Grimmory's port in the same namespace
      settings.config.prometheus.listen_port = 6061;
      # central API: the community blocklist in, our detections (IP, scenario, time;
      # no log lines: console.configuration shares no context) out. Registered by
      # crowdsec-setup on first start, no account needed.
      settings.config.api.server.online_client.credentials_path =
        "${config.services.crowdsec.settings.config.config_paths.data_dir}/online_api_credentials.yaml";
      settings.acquisitions = [
        {
          source = "file";
          filenames = [ endpoints.public.accessLog ];
          labels.type = "caddy";
        }
      ];
    };

    services.crowdsec-firewall-bouncer = {
      enable = true;
      # the module's rulesets would go into the root namespace: the bouncer creates
      # its own tables in the namespace instead
      createRulesets = false;
      settings.nftables = {
        ipv4.set-only = false;
        ipv6.set-only = false;
      };
    };

    systemd.services = {
      crowdsec = inNamespace;
      crowdsec-setup = inNamespace;
      crowdsec-update-hub = inNamespace;
      # the namespace's ruleset starts with "flush ruleset": recreate the tables and
      # reload all decisions whenever it is loaded again
      crowdsec-firewall-bouncer = lib.mkMerge [
        inNamespace
        {
          # restarting fetches all decisions again: in stream mode it can miss existing
          # ones after CrowdSec restarts
          partOf = [
            "nftables@${cfg.namespace}.service"
            "crowdsec.service"
          ];
          after = [ "nftables@${cfg.namespace}.service" ];
        }
      ];
    };
  };
}
