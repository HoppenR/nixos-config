{
  lib,
  config,
  pkgs,
  net,
  ...
}:
let
  cfg = config.lab.endpoints;
  hostName = config.networking.hostName;
  package = pkgs.caddy.withPlugins {
    plugins = [ "github.com/caddy-dns/cloudflare@v0.2.4" ];
    hash = "sha256-rpvV/CHi6aqTqJbMtoSDuOUIENkhOdXwbOiXtOkJEmw=";
  };
  sitesOf = exposure: lib.filter (s: s.exposure == exposure) (lib.attrValues cfg.sites);
  publicSites = sitesOf "public";
  tunnel = cfg.tunnelHostnames != [ ];

  mgmtAddrs = "${net.ip net.mgmt hostName} ${net.ip6 net.mgmt hostName}";
  publicNs = cfg.public.namespace;
  publicAddrs = "127.0.0.1 ::1${lib.optionalString cfg.public.listenOnVlan " ${net.ip net.${publicNs} hostName} ${net.ip6 net.${publicNs} hostName}"}";
  nsCfg = ns: config.lab.namespaces.${ns};
  namespaceClients = lib.unique (lib.concatMap (s: s.namespaceClients) publicSites);

  site =
    {
      tls,
      bind,
      body,
      log,
    }:
    s: ''
      ${s.hostname} {
        ${bind s}
        ${tls}
        ${log}
        header {
          Strict-Transport-Security "max-age=63072000; includeSubDomains; preload"
          defer
        }
        ${body s}
      }
    '';

  instances = {
    # ACME DNS-01: the Cloudflare token only lives here
    internal = {
      user = "caddy";
      stateDir = "caddy";
      namespace = null;
      sites = sitesOf "internal";
      environmentFile = config.sops.templates."caddy-internal-env".path;
      wants = [ ];
      global = ''
        default_bind ${mgmtAddrs}
        servers {
          trusted_proxies static ${net.ip net.mgmt hostName}/32 ${net.ip6 net.mgmt hostName}/128
          client_ip_headers X-Forwarded-For
          strict_sni_host on
        }
      '';
      extra = ''
        (tls_dns) {
          tls {
            dns cloudflare {env.CLOUDFLARE_API_TOKEN}
            resolvers 1.1.1.1
          }
        }
        :443, :80 {
          abort
        }
        *.${config.networking.domain} {
          import tls_dns
          abort
        }
      '';
      tls = "import tls_dns";
      bind = _: "";
      body = s: s.caddyConfig;
      log = "";
      logsDirectory = null;
    };
    public = {
      user = "caddy-public";
      stateDir = "caddy-public";
      namespace = publicNs;
      sites = publicSites;
      environmentFile = null;
      wants = map (ns: (nsCfg ns).setupUnit) namespaceClients;
      global = ''
        default_bind ${publicAddrs}
        # HTTP-01 only: 443 may be country-filtered at the router, and Let's Encrypt
        # validates from several countries
        cert_issuer acme {
          disable_tlsalpn_challenge
        }
        servers {
          trusted_proxies static 127.0.0.1/32 ::1/128
          client_ip_headers ${lib.optionalString tunnel "CF-Connecting-IP "}X-Forwarded-For
          strict_sni_host on
        }
        ${lib.concatMapStrings (ns: ''
          servers ${(nsCfg ns).nat.gateway}:443 {
            trusted_proxies static ${(nsCfg ns).nat.address}/32
            client_ip_headers X-Forwarded-For
            strict_sni_host on
          }
        '') namespaceClients}
      '';
      # access log for intrusion detection (CrowdSec), apart from the journal; Caddy
      # redacts Cookie and Authorization headers. Group-readable for the reader.
      logsDirectory = "caddy-public";
      extra = ''
        (access_log) {
          log {
            output file /var/log/caddy-public/access.log {
              roll_size 10MiB
              roll_keep 5
              roll_keep_for 168h
              mode 0640
            }
            format json
          }
        }
        # port 80 in the access log too (Caddy's automatic redirect isn't logged): the
        # sites redirect, anything else (e.g. scans of the bare IP) gets a 404 that
        # CrowdSec's probing scenarios count. ACME challenges are answered before routes.
        http:// {
          import access_log
          @sites host ${toString cfg.publicHostnames}
          redir @sites https://{host}{uri} 308
          respond 404
        }
      '';
      tls = ''
        tls {
          protocols tls1.3
        }
      '';
      log = "import access_log";
      bind =
        s:
        lib.optionalString (s.namespaceClients != [ ])
          "bind ${publicAddrs} ${toString (map (ns: (nsCfg ns).nat.gateway) s.namespaceClients)}";
      # tunnel sites behind Cloudflare's WAF: refuse anyone reaching caddy-public directly
      # from a public address (the port forward); remote_ip is the TCP peer, not a header
      body =
        s:
        if s.ingress == "cloudflare-tunnel" then
          ''
            @direct not remote_ip private_ranges
            handle @direct {
              abort
            }
            handle {
              ${s.caddyConfig}
            }
          ''
        else
          s.caddyConfig;
    };
  };

  adminSocket = name: "/run/caddy-${name}/admin.sock";

  caddyfile =
    name: inst:
    let
      raw = pkgs.writeText "Caddyfile-${name}" ''
        {
          admin unix/${adminSocket name}
          ${inst.global}
        }
        ${inst.extra}
        ${lib.concatMapStrings (site {
          inherit (inst)
            tls
            bind
            body
            log
            ;
        }) inst.sites}
      '';
    in
    # formatted, and adapted once at build time to catch syntax errors
    pkgs.runCommand "Caddyfile-${name}" { nativeBuildInputs = [ package ]; } ''
      cp --no-preserve=mode ${raw} Caddyfile
      caddy fmt --overwrite Caddyfile
      caddy adapt --config Caddyfile --adapter caddyfile > /dev/null
      cp Caddyfile $out
    '';

  mkService =
    name: inst:
    let
      configFile = caddyfile name inst;
      runOptions = "--config ${configFile} --adapter caddyfile";
      ns = inst.namespace;
    in
    lib.nameValuePair "caddy-${name}" {
      description = "Caddy (${name})";
      wantedBy = [ "multi-user.target" ];
      after = [
        "network-online.target"
      ]
      ++ lib.optional (ns != null) config.lab.namespaces.${ns}.setupUnit
      ++ inst.wants;
      wants = [ "network-online.target" ] ++ inst.wants;
      requires = lib.optional (ns != null) config.lab.namespaces.${ns}.setupUnit;
      startLimitIntervalSec = 14400;
      startLimitBurst = 10;
      reloadTriggers = [ configFile ];
      serviceConfig = lib.optionalAttrs (ns != null) config.lab.namespaces.${ns}.serviceConfig // {
        Type = "notify";
        User = inst.user;
        Group = inst.user;
        ExecStart = "${lib.getExe package} run ${runOptions}";
        ExecReload = "${lib.getExe package} reload ${runOptions} --address unix/${adminSocket name} --force";
        StateDirectory = inst.stateDir;
        StateDirectoryMode = "0700";
        RuntimeDirectory = "caddy-${name}";
        RuntimeDirectoryMode = "0700";
        LogsDirectory = lib.mkIf (inst.logsDirectory != null) inst.logsDirectory;
        LogsDirectoryMode = lib.mkIf (inst.logsDirectory != null) "0750";
        EnvironmentFile = lib.optional (inst.environmentFile != null) inst.environmentFile;
        Restart = "on-failure";
        RestartPreventExitStatus = 1;
        RestartSec = "5s";
        LimitNOFILE = 1048576;
        AmbientCapabilities = [ "CAP_NET_BIND_SERVICE" ];
        CapabilityBoundingSet = [ "CAP_NET_BIND_SERVICE" ];
        NoNewPrivileges = true;
        ProtectSystem = "strict";
        ProtectHome = true;
        PrivateTmp = true;
        PrivateDevices = true;
        ProtectKernelTunables = true;
        ProtectKernelModules = true;
        ProtectControlGroups = true;
        RestrictSUIDSGID = true;
        LockPersonality = true;
        RestrictAddressFamilies = [
          "AF_INET"
          "AF_INET6"
          "AF_UNIX"
          "AF_NETLINK"
        ];
      };
    };
in
{
  config = lib.mkIf cfg.enable {
    assertions = [
      {
        assertion = publicSites != [ ] -> publicNs != null;
        message = "lab.endpoints: public sites need public.namespace";
      }
      {
        assertion = cfg.portForwardHostnames != [ ] -> config.lab.ddns.enable;
        message = "lab.endpoints: port-forward sites need lab.ddns for their DNS records";
      }
      {
        assertion = cfg.public.listenOnVlan -> publicNs != null && (nsCfg publicNs).uplink == "direct";
        message = "lab.endpoints.public.listenOnVlan needs a direct public.namespace";
      }
    ]
    ++ lib.concatMap (
      s:
      map (ns: {
        assertion =
          s.exposure == "public"
          && config.lab.namespaces ? ${ns}
          && (nsCfg ns).enable
          && (nsCfg ns).uplink == "nat"
          && (nsCfg ns).nat.via == publicNs;
        message = "${s.hostname}: namespaceClients needs a public site, and \"${ns}\" a nat namespace via public.namespace (${toString publicNs})";
      }) s.namespaceClients
    ) (lib.attrValues cfg.sites);

    lab.ddns.names = lib.attrNames (
      lib.filterAttrs (_: s: s.exposure == "public" && s.ingress == "port-forward") cfg.sites
    );

    networking.firewall.interfaces."vlan-mgmt".allowedTCPPorts = [
      80
      443
    ];
    lab.namespaces = lib.mkMerge (
      [
        (lib.mkIf (publicNs != null) {
          ${publicNs}.firewall.extraInputRules = lib.mkMerge [
            (lib.mkIf cfg.public.listenOnVlan ''
              iifname "vlan-${publicNs}" tcp dport { 80, 443 } accept
              iifname "vlan-${publicNs}" udp dport 443 accept
            '')
            (lib.concatMapStrings (ns: ''
              iifname "nat-${ns}" ip daddr ${(nsCfg ns).nat.gateway} tcp dport 443 accept
            '') namespaceClients)
          ];
        })
      ]
      ++ map (
        s:
        lib.genAttrs s.namespaceClients (ns: {
          extraHosts = "${(nsCfg ns).nat.gateway} ${s.hostname}";
        })
      ) publicSites
    );
    boot.kernel.sysctl = {
      "net.core.rmem_max" = lib.mkDefault 2500000;
      "net.core.wmem_max" = lib.mkDefault 2500000;
    };

    sops = {
      secrets = {
        "cloudflare-api-token".key = "cloudflare/api-token";
      };
      templates."caddy-internal-env" = {
        content = ''
          CLOUDFLARE_API_TOKEN=${config.sops.placeholder.cloudflare-api-token}
        '';
        restartUnits = [ "caddy-internal.service" ];
      };
    };

    users = {
      users = {
        # the nixpkgs module's uid/home: /var/lib/caddy holds its certificates
        caddy = {
          isSystemUser = true;
          group = "caddy";
          uid = config.ids.uids.caddy;
          home = "/var/lib/caddy";
        };
        caddy-public = {
          isSystemUser = true;
          group = "caddy-public";
          home = "/var/lib/caddy-public";
        };
      };
      groups = {
        caddy.gid = config.ids.gids.caddy;
        caddy-public = { };
      }
      // lib.mapAttrs' (
        name: inst: lib.nameValuePair "caddy-${name}-backends" { members = [ inst.user ]; }
      ) instances;
    };

    systemd.services = lib.mapAttrs' mkService instances;
  };
}
