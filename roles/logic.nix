{
  config,
  lib,
  pkgs,
  inventory,
  topology,
  net,
  ...
}:
let
  machine = inventory.${config.networking.hostName};
  top = topology.${machine.topology};
  gateway = top.gateway;
  frontpageSites =
    exposure:
    lib.concatStringsSep ";" (
      lib.mapAttrsToList (_: s: "${s.hostname}|${s.title}") (
        lib.filterAttrs (_: s: s.exposure == exposure && s.listed) config.lab.endpoints.sites
      )
    );
in
{
  imports = [
    ./common.nix
  ];

  networking = {
    firewall = {
      # a single interface (vlan-mgmt): no asymmetric paths (NixOS defaults to loose)
      checkReversePath = "strict";
      interfaces."vlan-mgmt".allowedUDPPorts = [
        # mDNS
        5353
      ];
    };
  };

  console.colors = lib.attrValues {
    c01_black = "2e3440";
    c02_red = "bf616a";
    c03_green = "a3be8c";
    c04_yellow = "ebcb8b";
    c05_blue = "81a1c1";
    c06_magenta = "01145e";
    c07_cyan = "88c0d0";
    c08_white = "e5e9f0";
    c09_blackFg = "4c566a";
    c10_redFg = "bf616a";
    c11_greenFg = "a3be8c";
    c12_yellowFg = "ebcb8b";
    c13_blueFg = "88c0d0";
    c14_magentaFg = "b48ead";
    c15_cyanFg = "8fbcbb";
    c16_whiteFg = "eceff4";
  };

  environment = {
    systemPackages = builtins.attrValues {
      inherit (pkgs)
        mailutils
        ;
    };
  };

  home-manager = {
    users = {
      ${config.lab.mainUser} = import ../home/logic.nix;
    };
  };

  lab = {
    booklore.enable = true;
    crowdsec.enable = true;
    ddns = {
      enable = true;
      names = [ "vpn" ];
    };
    esphome.enable = true;
    homeAssistant.enable = true;
    immich.enable = true;
    joplin.enable = true;
    openssh.enable = true;
    vaultwarden.enable = true;
    endpoints = {
      enable = true;
      public = {
        namespace = "guest";
        allowedCountries = [ "SE" ];
      };
      sites = {
        "@" = {
          exposure = "public";
          listed = false;
          # mgmt and VPN clients. client_ip can't be faked: guests are rp-filtered at
          # bifrost, WireGuard pins each peer's address, and caddy-public trusts no
          # forwarding headers
          caddyConfig = ''
            @mgmt client_ip ${net.subnet net.mgmt top} ${net.subnet6 net.mgmt top} ${net.subnet net.vpn top}
            vars public_sites "${frontpageSites "public"}"
            vars @mgmt internal_sites "${frontpageSites "internal"}"
            @frontpage path / /index.html
            templates @frontpage
            header @frontpage Cache-Control no-cache
            root * /replicated/web
            file_server browse
          '';
        };
        "www" = {
          exposure = "public";
          listed = false;
          caddyConfig = "redir https://${config.networking.domain}{uri}";
        };
      };
    };
    namespaces.guest = {
      uplink = "direct";
      parentDevice = "lan0";
    };
    greetd = {
      enable = true;
      theme = "container=blue;window=black;border=magenta;greet=magenta;prompt=magenta;input=magenta;action=blue";
      useZshLogin = true;
    };
  };

  assertions = [
    {
      assertion = !config.services.nginx.enable;
      message = "something enables nginx next to Caddy; serve it through lab.endpoints instead";
    }
  ];

  security = {
    run0.persistentAuth.enableRemote = true;
  };

  services = {
    pipewire.enable = false;
  };

  systemd.network = {
    netdevs = {
      "30-vlan-mgmt" = {
        netdevConfig = {
          Kind = "vlan";
          Name = "vlan-mgmt";
        };
        vlanConfig.Id = 10;
      };
    };
    networks = {
      "40-lan0" = {
        matchConfig.Name = "lan0";
        vlan = [ "vlan-mgmt" ];
        networkConfig = {
          DHCP = false;
          IPv6AcceptRA = false;
          KeepConfiguration = "static";
          LinkLocalAddressing = false;
        };
      };
      "50-vlan-mgmt" = {
        matchConfig.Name = "vlan-mgmt";
        domains = [ config.networking.domain ];
        networkConfig = {
          Address = [
            "${net.ip net.mgmt config.networking.hostName}/24"
            "${net.ip6 net.mgmt config.networking.hostName}/64"
          ];
          DNS = [
            (net.ip net.mgmt gateway)
            (net.ip6 net.mgmt gateway)
          ];
          IPv4ReversePathFilter = "strict";
          IPv6AcceptRA = false;
          NTP = [
            (net.ip net.mgmt gateway)
            (net.ip6 net.mgmt gateway)
          ];
          MulticastDNS = true;
        };
        routes = [
          {
            Gateway = net.ip net.mgmt gateway;
            GatewayOnLink = true;
          }
          {
            Gateway = net.ip6 net.mgmt gateway;
            GatewayOnLink = true;
          }
        ];
      };
    };
  };

  programs.fuse = {
    enable = true;
    userAllowOther = true;
  };

  virtualisation = {
    containers = {
      enable = true;
      containersConf.settings = {
        containers = {
          newuidmap = "/run/wrappers/bin/newuidmap";
          newgidmap = "/run/wrappers/bin/newgidmap";
          host_containers_internal_ip = "none";
        };
      };
    };
    podman = {
      enable = true;
      extraPackages = [ pkgs.passt ];
      autoPrune = {
        enable = true;
        dates = "weekly";
      };
    };
  };
}
