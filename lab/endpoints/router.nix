# The router's side of the client's lab.endpoints: DNS records for every site, and
# the routes to caddy-public (from mgmt and VPN) and caddy-internal (from VPN).
{
  inputs,
  lib,
  config,
  pkgs,
  relations,
  inventory,
  topology,
  net,
  ...
}:
let
  rel = relations.endpoints;
  top = topology.${inventory.${config.networking.hostName}.topology};
  client = lib.head rel.clients;
  endpoints = inputs.self.nixosConfigurations.${client}.config.lab.endpoints;
  ns = endpoints.public.namespace;
  public4 = net.ip net.${ns} client;
  public6 = net.ip6 net.${ns} client;
  vpn = config.lab.wireguard;
  sources = lib.concatStringsSep ", " (
    [ (net.subnet net.mgmt top) ] ++ lib.optional vpn.enable vpn.subnet
  );
  toPublic = iif: oif: ''
    iifname "${iif}" oifname "${oif}" ip saddr { ${sources} } ip daddr ${public4} tcp dport { 80, 443 } accept
    iifname "${iif}" oifname "${oif}" ip saddr { ${sources} } ip daddr ${public4} udp dport 443 accept
  '';
  vpnToInternal = iif: oif: ''
    iifname "${iif}" oifname "${oif}" ip saddr ${vpn.subnet} ip daddr ${net.ip net.mgmt client} tcp dport { 80, 443 } accept
  '';

  # port forwarding: wan0 tcp 80/443 to caddy-public, 443 only from allowedCountries
  portForward = endpoints.portForwardHostnames != [ ];
  inherit (endpoints.public) allowedCountries allowedPrefixes;
  geoip = allowedCountries != [ ];
  filtered = geoip || allowedPrefixes != [ ];
  geoipDir = "/var/lib/endpoints-geoip";
  mgmtNs = config.lab.namespaces.mgmt;
  geoipUpdate = pkgs.writeShellApplication {
    name = "endpoints-geoip-update";
    runtimeInputs = [
      pkgs.coreutils
      pkgs.curl
      pkgs.gawk
      pkgs.nftables
      config.systemd.package
    ];
    text = ''
      cd "$STATE_DIRECTORY"
      curl -fsS --retry 3 --max-time 600 -o delegated.tmp \
        https://ftp.ripe.net/pub/stats/ripencc/delegated-ripencc-latest
      # registry|cc|type|start|count|date|status: one range per IPv4 allocation
      awk -F"|" -v cc=${lib.escapeShellArg (toString allowedCountries)} '
        BEGIN { n = split(cc, a, " "); for (i = 1; i <= n; i++) want[a[i]] = 1 }
        $3 == "ipv4" && ($2 in want) && ($7 == "allocated" || $7 == "assigned") {
          split($4, o, "."); e = ((o[1] * 256 + o[2]) * 256 + o[3]) * 256 + o[4] + $5 - 1
          printf "%s-%d.%d.%d.%d\n", $4, int(e / 16777216) % 256, int(e / 65536) % 256, int(e / 256) % 256, e % 256
        }' delegated.tmp > ranges.tmp
      count=$(wc -l < ranges.tmp)
      if [ "$count" -lt 100 ]; then
        echo "only $count ranges for ${toString allowedCountries}, keeping the previous set" >&2
        exit 1
      fi
      echo "elements = { $(paste -sd, ranges.tmp) }" > allow.tmp
      # a broken file would break every later nftables load: check it first
      printf 'table ip check {\n  set s {\n    type ipv4_addr\n    flags interval\n    auto-merge\n    include "%s"\n  }\n}\n' \
        "$PWD/allow.tmp" > check.nft
      nft -c -f check.nft
      mv allow.tmp allow.nft
      rm -f delegated.tmp ranges.tmp check.nft
      echo "$count ranges for ${toString allowedCountries}"
      systemctl reload nftables.service
    '';
  };
in
{
  config = lib.mkIf (rel.isActive && rel.isHost) {
    assertions = [
      { assertion = builtins.length rel.clients == 1; }
      {
        assertion = endpoints.publicHostnames != [ ] -> endpoints.public.listenOnVlan;
        message = "lab.endpoints on ${client}: public sites are routed to its VLAN address, set public.listenOnVlan";
      }
    ];

    networking.firewall.extraForwardRules = lib.mkMerge [
      (toPublic "vrf-transit" "veth-tr-${ns}")
      (lib.mkIf vpn.enable (vpnToInternal "vrf-transit" "veth-tr-mgmt"))
    ];
    lab.namespaces = {
      # port-forwarded connections, from any source (the root namespace's firewall
      # lets DNATed connections through: NixOS's "ct status dnat accept")
      ${ns}.firewall.extraForwardRules = lib.mkMerge [
        (toPublic "veth-${ns}" "vlan-${ns}")
        (lib.mkIf portForward ''
          iifname "veth-${ns}" oifname "vlan-${ns}" ip daddr ${public4} tcp dport { 80, 443 } accept
        '')
      ];
      mgmt.firewall.extraForwardRules = lib.mkIf vpn.enable (vpnToInternal "veth-mgmt" "vlan-mgmt");
    };

    networking.nftables.tables.endpoints = lib.mkIf (portForward || filtered) {
      family = "ip";
      content = ''
        ${lib.optionalString geoip ''
          # filled by endpoints-geoip-update; empty (nothing allowed) until its first run
          set geo_allow {
            type ipv4_addr
            flags interval
            auto-merge
            include "${geoipDir}/*.nft"
          }
        ''}
        ${lib.optionalString (allowedPrefixes != [ ]) ''
          set allow_extra {
            type ipv4_addr
            flags interval
            auto-merge
            elements = { ${lib.concatStringsSep ", " allowedPrefixes} }
          }
        ''}
        ${lib.optionalString portForward ''
          chain prerouting {
            type nat hook prerouting priority dstnat; policy accept;
            iifname "wan0" tcp dport 80 counter dnat to ${public4}
            ${
              if filtered then
                lib.concatMapStrings (set: ''
                  iifname "wan0" tcp dport 443 ip saddr @${set} counter dnat to ${public4}
                '') (lib.optional geoip "geo_allow" ++ lib.optional (allowedPrefixes != [ ]) "allow_extra")
              else
                ''
                  iifname "wan0" tcp dport 443 counter dnat to ${public4}
                ''
            }
          }
        ''}
      '';
    };

    systemd = lib.mkIf geoip {
      services.endpoints-geoip-update = {
        description = "Allowed countries' IPv4 ranges for port-forwarded HTTPS";
        after = [
          mgmtNs.setupUnit
          "adguardhome.service"
        ];
        requires = [ mgmtNs.setupUnit ];
        # the root namespace has no internet: download in ns-mgmt
        serviceConfig = mgmtNs.serviceConfig // {
          Type = "oneshot";
          StateDirectory = "endpoints-geoip";
          ExecStart = lib.getExe geoipUpdate;
        };
      };
      timers.endpoints-geoip-update = {
        wantedBy = [ "timers.target" ];
        timerConfig = {
          OnBootSec = "2min";
          OnCalendar = "weekly";
          RandomizedDelaySec = "6h";
          Persistent = true;
        };
      };
    };

    # mgmt clients: public sites A only (the route is IPv4 only); AAAA/HTTPS get
    # an empty answer
    services.adguardhome.settings.filtering.rewrites =
      map (n: {
        domain = n;
        answer = public4;
        enabled = true;
      }) endpoints.publicHostnames
      ++ lib.concatMap (n: [
        {
          domain = n;
          answer = net.ip net.mgmt client;
          enabled = true;
        }
        {
          domain = n;
          answer = net.ip6 net.mgmt client;
          enabled = true;
        }
      ]) endpoints.internalHostnames;

    services.dnsmasq.settings = lib.mkIf config.lab.dnsmasq.enable {
      host-record = map (n: "${n},${public4},${public6}") endpoints.publicHostnames;
      # Our own HTTPS record (1 . alpn="h3,h2"): the upstream one carries
      # Cloudflare's ECH config, which caddy-public can't use
      dns-rr = map (n: "${n},65,00010000010006026833026832") endpoints.publicHostnames;
    };
  };
}
