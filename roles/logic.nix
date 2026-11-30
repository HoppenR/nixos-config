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
  gateway = topology.${machine.topology}.gateway;
in
{
  imports = [
    ./common.nix
  ];

  networking = {
    firewall = {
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
    joplin.enable = true;
    nextcloud.enable = true;
    openssh.enable = true;
    vaultwarden.enable = true;
    endpoints = {
      caddy.enable = true;
      cloudflared.enable = true;
      hosts = {
        "@".caddy.extraConfig = ''
          root * /replicated/web
          file_server browse
        '';
        # "ssh" = {
        #   caddy.enable = false;
        #   ingress = "ssh://127.0.0.1:${toString (builtins.head config.services.openssh.ports)}";
        # };
        "www".caddy.extraConfig = "redir https://${config.networking.domain}{uri}";
      };
    };
    greetd = {
      enable = true;
      theme = "container=blue;window=black;border=magenta;greet=magenta;prompt=magenta;input=magenta;action=blue";
      useZshLogin = true;
    };
  };

  services = {
    pipewire.enable = false;
    # Nginx is fairly ingrained into a lot of modules, so they mkDefault true
    nginx.enable = lib.mkForce false;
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
      "30-vlan-guest" = {
        netdevConfig = {
          Kind = "vlan";
          Name = "vlan-guest";
        };
        vlanConfig.Id = 20;
      };
    };
    networks = {
      "40-lan0" = {
        matchConfig.Name = "lan0";
        vlan = [
          "vlan-mgmt"
          "vlan-guest"
        ];
        networkConfig = {
          DHCP = false;
          IPv6AcceptRA = false;
          KeepConfiguration = "static";
          LinkLocalAddressing = false;
        };
      };
      "50-vlan-mgmt" = {
        # TODO: add different namespaces for each vlan on this system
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
      "50-vlan-guest" = {
        matchConfig.Name = "vlan-guest";
        networkConfig = {
          Address = [
            "${net.ip net.guest config.networking.hostName}/24"
            "${net.ip6 net.guest config.networking.hostName}/64"
          ];
          DNS = [
            (net.ip net.guest gateway)
            (net.ip6 net.guest gateway)
          ];
          IPv4ReversePathFilter = "strict";
          IPv6AcceptRA = false;
          KeepConfiguration = "static";
          MulticastDNS = true;
        };
        routes = [
          {
            Gateway = net.ip net.guest gateway;
            GatewayOnLink = true;
          }
          {
            Gateway = net.ip6 net.guest gateway;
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
