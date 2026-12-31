{
  config,
  lib,
  pkgs,
  siteMachines,
  site,
  net,
  ...
}:
let
  # VLAN -> its untagged Wi-Fi interfaces
  vlans = {
    mgmt = "wlan_24 wlan_5";
    guest = "wlan_24_guest wlan_5_guest";
    iot = "wlan_24_iot";
  };
  perVlan = f: lib.mapAttrs' f vlans;
  transitNetworks = perVlan (
    name: _:
    lib.nameValuePair "25-veth-tr-${name}" {
      matchConfig.Name = "veth-tr-${name}";
      networkConfig = {
        Address = "${net.transit net.${name} 1}/30";
        VRF = "vrf-transit";
        IPv4Forwarding = true;
      };
      linkConfig = {
        MACAddress = config.lab.namespaces.${name}.gatewayMac;
        RequiredForOnline = false;
      };
      routes = [
        { Destination = "${net.transit net.${name} 2}/32"; }
        {
          Destination = net.subnet net.${name} site;
          Gateway = net.transit net.${name} 2;
        }
      ];
    }
  );
  wifiNetworks = perVlan (
    name: interfaces:
    lib.nameValuePair "35-br-lan-wifi-${name}" {
      matchConfig.Name = interfaces;
      bridgeVLANs = [
        {
          PVID = net.${name};
          EgressUntagged = net.${name};
        }
      ];
      networkConfig.Bridge = "br-lan";
    }
  );
in
{
  imports = [
    ./common.nix
  ];

  assertions = [
    {
      assertion =
        builtins.length config.networking.firewall.allowedTCPPorts == 0
        && builtins.length config.networking.firewall.allowedUDPPorts == 0;
      message = "Global list of allowed firewall ports must be empty.";
    }
    {
      assertion =
        builtins.length config.networking.firewall.interfaces."wan0".allowedTCPPorts == 0
        && builtins.length config.networking.firewall.interfaces."wan0".allowedUDPPorts == 0;
      message = "wan0 list of allowed firewall ports must be empty.";
    }
    {
      assertion =
        let
          ids = lib.mapAttrsToList (_: v: v.id) siteMachines;
        in
        builtins.length (lib.unique ids) == builtins.length ids;
      message = "machines: ids must be unique per site (they are the last octet on every VLAN)";
    }
  ];

  boot.kernel.sysctl = {
    "net.ipv4.conf.all.arp_announce" = 2;
    "net.ipv4.conf.all.arp_filter" = 1;
    "net.ipv4.conf.all.arp_ignore" = 1;
    "net.ipv4.conf.all.rp_filter" = 1;
    "net.ipv4.conf.default.arp_announce" = 2;
    "net.ipv4.conf.default.arp_filter" = 1;
    "net.ipv4.conf.default.arp_ignore" = 1;
    "net.ipv4.conf.default.rp_filter" = 1;
  };

  console.colors = lib.attrValues {
    c01_black = "2e3440";
    c02_red = "bf616a";
    c03_green = "a3be8c";
    c04_yellow = "d08770";
    c05_blue = "5e81ac";
    c06_magenta = "b48ead";
    c07_cyan = "88c0d0";
    c08_white = "e5e9f0";
    c09_blackFg = "4c566a";
    c10_redFg = "d08770";
    c11_greenFg = "8fbcbb";
    c12_yellowFg = "ebcb8b";
    c13_blueFg = "81a1c1";
    c14_magentaFg = "d08770";
    c15_cyanFg = "8fbcbb";
    c16_whiteFg = "eceff4";
  };

  environment = {
    systemPackages = builtins.attrValues {
      inherit (pkgs)
        bridge-utils
        dig
        iw
        nload
        nmap
        tcpdump
        ;
    };
  };

  home-manager = {
    users = {
      ${config.lab.mainUser} = import ../users/server.nix;
    };
  };

  lab = {
    chrony = {
      enable = true;
    };
    dnsmasq = {
      enable = true;
    };
    greetd = {
      enable = false;
    };
    hostapd = {
      enable = true;
      bssid24 = config.systemd.network.links."10-wlan-24".matchConfig.MACAddress;
      bssid5 = config.systemd.network.links."10-wlan-5".matchConfig.MACAddress;
    };
    namespaces = {
      mgmt = {
        enable = true;
        parentDevice = "br-lan";
        gatewayMac = "5a:6f:79:3a:33:1a";
        search = true;
        extraHosts = lib.concatMapStrings (hostName: ''
          ${net.ip net.mgmt hostName} ${hostName}.${config.networking.domain}
          ${net.ip6 net.mgmt hostName} ${hostName}.${config.networking.domain}
        '') (lib.attrNames siteMachines);
        firewall.extraForwardRules = ''
          iifname "vlan-mgmt" oifname "veth-mgmt" accept
        '';
      };
      guest = {
        enable = true;
        parentDevice = "br-lan";
        gatewayMac = "8e:9d:a2:87:aa:76";
        firewall.extraForwardRules = ''
          iifname "vlan-guest" oifname "veth-guest" accept
        '';
      };
      iot = {
        enable = true;
        parentDevice = "br-lan";
        gatewayMac = "3e:1c:5a:9d:40:7b";
      };
    };
    iot.enable = true;
    wireguard.enable = true;
    openssh = {
      enable = true;
      namespace = true;
    };
  };

  networking = {
    resolvconf.enable = true;
    nftables.tables."nixos-nat" = {
      family = "ip";
      content = ''
        chain postrouting {
          type nat hook postrouting priority srcnat; policy accept;
          oifname "wan0" iifname "vrf-transit" counter masquerade
        }
      '';
    };
    firewall = {
      allowPing = false;
      allowedTCPPorts = [ ];
      allowedUDPPorts = [ ];
      checkReversePath = "strict";
      # internet only for listed sources: mgmt, guest, and ns-mgmt/ns-guest themselves
      # (their upstream DNS and NTP use the transit address)
      extraForwardRules = ''
        iifname "vrf-transit" oifname "wan0" ip saddr { ${
          lib.concatStringsSep ", " [
            (net.subnet net.mgmt site)
            (net.subnet net.guest site)
            (net.transit net.mgmt 2)
            (net.transit net.guest 2)
          ]
        } } accept
      '';
      filterForward = true;
      interfaces = {
        "wan0" = {
          allowedTCPPorts = [ ];
          allowedUDPPorts = [ ];
        };
      };
      logRefusedConnections = false;
      logRefusedPackets = false;
      logReversePathDrops = true;
    };
  };

  security = {
    run0.persistentAuth.enableRemote = true;
  };

  services = {
    nscd.enable = false;
    pipewire.enable = false;
    resolved.enable = false;
  };
  system.nssModules = lib.mkForce [ ];

  systemd.network = {
    netdevs = {
      "10-vrf-transit" = {
        netdevConfig = {
          Kind = "vrf";
          Name = "vrf-transit";
        };
        vrfConfig.Table = 100;
      };
      # vlan-<ns> and veth-<ns>/veth-tr-<ns>: created by lab.namespaces;
      # networkd only configures veth-tr-*
      "20-br-lan" = {
        netdevConfig = {
          Kind = "bridge";
          MACAddress = config.systemd.network.links."10-lan1".matchConfig.MACAddress;
          Name = "br-lan";
        };
        bridgeConfig = {
          AgeingTimeSec = 60;
          ForwardDelaySec = 2;
          MulticastQuerier = false;
          MulticastSnooping = false;
          VLANFiltering = true;
          DefaultPVID = "none";
        };
      };
    };
    networks =
      transitNetworks
      // wifiNetworks
      // {
        "10-vrf-transit" = {
          matchConfig.Name = "vrf-transit";
          networkConfig = {
            IPv4Forwarding = true;
            IPv4ReversePathFilter = "strict";
          };
        };
        "30-br-lan-server" = {
          matchConfig.Name = "br-lan";
          networkConfig = {
            DHCP = false;
            IPv6AcceptRA = false;
            KeepConfiguration = "static";
            LinkLocalAddressing = false;
          };
          bridgeVLANs = map (vlan: { VLAN = vlan; }) (
            lib.sort lib.lessThan (lib.mapAttrsToList (name: _: net.${name}) vlans)
          );
        };
        # IPv4 only until the ISP offers IPv6 (every forward rule and route is IPv4)
        "40-wan" = {
          matchConfig.Name = "wan0";
          networkConfig = {
            DHCP = "ipv4";
            IPv4Forwarding = true;
            IPv4ReversePathFilter = "strict";
            IPv6AcceptRA = false;
            IPv6SendRA = false;
            VRF = "vrf-transit";
          };
          dhcpV4Config = {
            RouteMetric = 10;
            UseDNS = false;
            UseHostname = false;
            UseRoutes = true;
          };
        };
      };
  };
}
