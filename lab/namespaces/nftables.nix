{
  config,
  lib,
  pkgs,
  net,
  writeZsh,
  ...
}:
let
  h = import ./lib.nix { inherit lib pkgs; } config.lab.namespaces;
  gateway = net.gatewayFor config.networking.hostName;
  # numeric uid if pinned, else the name, quoted (caddy-public would lex as a range)
  uidOf =
    user:
    if config.users.users.${user}.uid != null then
      toString config.users.users.${user}.uid
    else
      ''"${user}"'';
  mkOutputChain =
    opts:
    lib.optionalString (opts.fromHost != { } || opts.firewall.extraOutputRules != "") (
      "\n"
      + ''
        chain output {
          type filter hook output priority filter; policy accept;
          ${lib.concatStrings (
            lib.mapAttrsToList (_: hs: ''
              oifname "lo" ip daddr 127.0.0.1 tcp dport ${toString hs.port} meta skuid { ${
                lib.concatMapStringsSep ", " uidOf hs.allowedUsers
              } } accept
              oifname "lo" ip daddr 127.0.0.1 tcp dport ${toString hs.port} reject with tcp reset
            '') opts.fromHost
          )}
          ${opts.firewall.extraOutputRules}
        }''
    );
  # direct namespaces with nat children: forward only child -> VLAN, masquerade.
  # Children get the internet and the VLAN's resolver, not the LAN.
  inherit (h) natChildren;
  nonGlobal4 = lib.concatStringsSep ", " [
    "0.0.0.0/8"
    "10.0.0.0/8"
    "100.64.0.0/10"
    "127.0.0.0/8"
    "169.254.0.0/16"
    "172.16.0.0/12"
    "192.0.0.0/24"
    "192.0.2.0/24"
    "192.168.0.0/16"
    "198.18.0.0/15"
    "198.51.100.0/24"
    "203.0.113.0/24"
    "224.0.0.0/4"
    "240.0.0.0/4"
  ];
  mkNatForwardRules =
    name:
    lib.concatStrings (
      lib.mapAttrsToList (child: _: ''

        iifname "nat-${child}" oifname "vlan-${name}" ip daddr ${net.ip net.${name} gateway} meta l4proto { tcp, udp } th dport 53 accept
        iifname "nat-${child}" oifname "vlan-${name}" ip daddr { ${nonGlobal4} } reject with icmpx admin-prohibited
        iifname "nat-${child}" oifname "vlan-${name}" meta nfproto ipv4 accept'') (natChildren name)
    );
  mkNatTable =
    name:
    lib.optionalString (natChildren name != { }) (
      "\n"
      + ''
        table ip nat {
          chain postrouting {
            type nat hook postrouting priority srcnat; policy accept;
            ${lib.concatStrings (
              lib.mapAttrsToList (_: c: ''
                ip saddr ${h.natSubnet c}.0/30 oifname "vlan-${name}" masquerade
              '') (natChildren name)
            )}
          }
        }''
    );
  mkNftRules =
    name: opts:
    let
      # service ports answer the namespace's own VLAN; other sources need explicit rules
      onVlan = lib.optionalString (lib.elem opts.uplink [
        "direct"
        "transit"
      ]) "iifname \"vlan-${name}\" ";
    in
    pkgs.writeText "nftables-${name}.conf" ''
      flush ruleset
      table inet nixos-fw {
        chain rpfilter {
          type filter hook prerouting priority mangle + 10; policy drop;
          meta nfproto ipv4 udp sport . udp dport { 68 . 67, 67 . 68 } accept comment "DHCPv4 client/server"
          fib saddr . mark . iif oif exists accept
          jump rpfilter-allow
          log level info prefix "rpfilter drop: "
        }
        chain rpfilter-allow {
          ${opts.firewall.extraReversePathFilterRules}
        }
        chain input {
          type filter hook input priority filter; policy drop;
          iifname "lo" accept
          icmpv6 type echo-reply accept
          ct state vmap { invalid : drop, established : accept, related : accept, new : jump input-allow, untracked : jump input-allow }
        }
        chain input-allow {
          icmpv6 type != { nd-redirect, 139 } accept
          ip6 daddr fe80::/64 udp dport 546 accept comment "DHCPv6 client"
          ${lib.optionalString (
            opts.firewall.tcp != [ ]
          ) "${onVlan}tcp dport { ${lib.concatStringsSep ", " (map toString opts.firewall.tcp)} } accept"}
          ${lib.optionalString (
            opts.firewall.udp != [ ]
          ) "${onVlan}udp dport { ${lib.concatStringsSep ", " (map toString opts.firewall.udp)} } accept"}
          ${opts.firewall.extraInputRules}
        }
        chain forward {
          type filter hook forward priority filter; policy drop;
          ct state vmap { established : accept, related : accept, new : jump forward-allow, untracked : jump forward-allow }
        }
        chain forward-allow {
          icmpv6 type != { router-renumbering, 139 } accept
          ${opts.firewall.extraForwardRules}${mkNatForwardRules name}
        }${mkOutputChain opts}
      }${mkNatTable name}
    '';
  ruleConfigs = lib.mapAttrs mkNftRules h.enabled;
in
{
  config = {
    systemd = {
      targets.multi-user.wants = map (n: "nftables@${n}.service") (lib.attrNames h.enabled);
      services."nftables@" = {
        description = "nftables firewall for namespace %i";
        bindsTo = [ "netns@%i.service" ];
        after = [ "netns@%i.service" ];
        before = [ "network.target" ];
        serviceConfig = {
          Type = "oneshot";
          RemainAfterExit = true;
          NetworkNamespacePath = "/run/netns/ns-%i";
          ExecStart = "${writeZsh "load-nft-ns" ''
            ${lib.concatStrings (
              lib.mapAttrsToList (name: path: ''
                if [[ "$1" == "${name}" ]]; then
                  exec ${pkgs.nftables}/bin/nft -f ${path}
                fi
              '') ruleConfigs
            )}
            exit 1
          ''} %i";
          ExecStop = "${pkgs.nftables}/bin/nft flush ruleset";
        };
      };
    };
  };
}
