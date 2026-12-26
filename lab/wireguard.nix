{
  config,
  lib,
  inventory,
  topology,
  net,
  ...
}:
let
  cfg = config.lab.wireguard;
  top = topology.${inventory.${config.networking.hostName}.topology};
  vpnBase = "${top.ipBase}.${toString net.vpn}";
  vrfTable = config.systemd.network.netdevs."10-vrf-transit".vrfConfig.Table;
  # marks WireGuard's own UDP packets, routed via the VRF (the root has no default route)
  fwmark = 51820;
in
{
  options.lab.wireguard = {
    enable = lib.mkEnableOption "WireGuard on the router";
    port = lib.mkOption {
      type = lib.types.port;
      default = 51820;
    };
    subnet = lib.mkOption {
      type = lib.types.str;
      readOnly = true;
      default = "${vpnBase}.0/24";
    };
    peers = lib.mkOption {
      default = { };
      description = "Peers: address <ipBase>.<vpn>.<id>; PSK from sops wireguard/psk-<name>";
      type = lib.types.attrsOf (
        lib.types.submodule {
          options = {
            id = lib.mkOption { type = lib.types.ints.between 2 254; };
            publicKeyFile = lib.mkOption { type = lib.types.path; };
          };
        }
      );
    };
  };

  config = lib.mkIf cfg.enable {
    assertions = [
      {
        assertion =
          let
            ids = lib.mapAttrsToList (_: p: p.id) cfg.peers;
          in
          lib.length ids == lib.length (lib.unique ids);
        message = "lab.wireguard.peers: ids must be unique";
      }
    ];

    sops.secrets = {
      "wireguard-private-key" = {
        key = "wireguard/private-key";
        owner = "systemd-network";
      };
    }
    // lib.mapAttrs' (
      name: _:
      lib.nameValuePair "wireguard-psk-${name}" {
        key = "wireguard/psk-${name}";
        owner = "systemd-network";
      }
    ) cfg.peers;

    # wg0's socket is in the default VRF; let it receive what arrives on VRF legs
    boot.kernel.sysctl."net.ipv4.udp_l3mdev_accept" = 1;

    networking.firewall = {
      # in a VRF the input hook sees vrf-transit as iif; sdif is the real interface
      extraInputRules = ''
        iifname "vrf-transit" meta sdifname "wan0" udp dport ${toString cfg.port} accept
      '';
      # DNS; the sites' rules are in lab/endpoints/router.nix
      extraForwardRules = ''
        iifname "vrf-transit" oifname "veth-tr-mgmt" ip saddr ${cfg.subnet} ip daddr ${net.ip net.mgmt config.networking.hostName} meta l4proto { tcp, udp } th dport 53 accept
      '';
    };
    # ns-mgmt's service ports answer only vlan-mgmt: peers come in over the transit leg
    lab.namespaces.mgmt.firewall.extraInputRules = ''
      iifname "veth-mgmt" ip saddr ${cfg.subnet} meta l4proto { tcp, udp } th dport 53 accept
    '';
    # private_networks: else no local rewrites for peers
    services.adguardhome.settings.dns = {
      allowed_clients = [ cfg.subnet ];
      private_networks = [ cfg.subnet ];
    };

    systemd.network = {
      netdevs."40-wg0" = {
        netdevConfig = {
          Kind = "wireguard";
          Name = "wg0";
        };
        wireguardConfig = {
          PrivateKeyFile = config.sops.secrets."wireguard-private-key".path;
          ListenPort = cfg.port;
          FirewallMark = fwmark;
          RouteTable = "off";
        };
        wireguardPeers = lib.mapAttrsToList (name: p: {
          PublicKey = lib.trim (builtins.readFile p.publicKeyFile);
          PresharedKeyFile = config.sops.secrets."wireguard-psk-${name}".path;
          AllowedIPs = [ "${vpnBase}.${toString p.id}/32" ];
        }) cfg.peers;
      };
      networks."40-wg0" = {
        matchConfig.Name = "wg0";
        networkConfig = {
          Address = "${vpnBase}.1/24";
          VRF = "vrf-transit";
          IPv4Forwarding = true;
        };
        linkConfig.RequiredForOnline = false;
        routingPolicyRules = [
          {
            FirewallMark = fwmark;
            Table = vrfTable;
            Priority = 900;
          }
        ];
      };
    };
  };
}
