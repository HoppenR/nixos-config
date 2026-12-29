{ ... }:
{
  imports = [
    ../../roles/router.nix
    ./hardware-configuration.nix
  ];

  boot = {
    zfs = {
      forceImportRoot = true;
      extraPools = [ "tank" ];
    };
    kernel.sysctl = {
      "vm.swappiness" = 120;
      "vm.page-cluster" = 0;
    };
  };

  lab = {
    iot.devices = {
      esp-card-holder-sensor = {
        mac = "68:09:47:48:c1:4c";
        id = 10;
      };
    };
    wireguard.peers = {
      phone = {
        id = 2;
        publicKeyFile = ../../keys/wg-phone.pub;
      };
    };
  };

  services = {
    zfs = {
      trim = {
        enable = true;
        interval = "weekly";
      };
    };
  };
  networking = {
    hostId = "80a98287";
    hostName = "bifrost";
  };
  systemd.network = {
    links = {
      "10-lan1" = {
        linkConfig.Name = "lan1";
        matchConfig = {
          MACAddress = "64:62:66:25:7e:bd";
          Kind = "!*";
        };
      };
      "10-lan2" = {
        linkConfig.Name = "lan2";
        matchConfig = {
          MACAddress = "64:62:66:25:7e:be";
          Kind = "!*";
        };
      };
      "10-lan3" = {
        linkConfig.Name = "lan3";
        matchConfig = {
          MACAddress = "64:62:66:25:7e:bf";
          Kind = "!*";
        };
      };
      "10-wan0" = {
        linkConfig.Name = "wan0";
        matchConfig = {
          MACAddress = "64:62:66:25:7e:c0";
          Kind = "!*";
        };
      };
      "10-wlan-24" = {
        matchConfig = {
          MACAddress = "00:0a:52:0e:e4:14";
          Kind = "!*";
        };
        linkConfig.Name = "wlan_24";
      };
      "10-wlan-5" = {
        matchConfig = {
          MACAddress = "00:0a:52:0e:e4:15";
          Kind = "!*";
        };
        linkConfig.Name = "wlan_5";
      };
    };
    # lan3 is unused: no bridge, so no VLAN on an open port
    networks = {
      # workstation dock: plain mgmt, so any computer works without VLAN config
      "35-br-lan-workstation" = {
        matchConfig.Name = "lan1";
        networkConfig.Bridge = "br-lan";
        bridgeVLANs = [
          {
            PVID = 10;
            EgressUntagged = 10;
          }
        ];
      };
      "35-br-lan-hypervisor" = {
        matchConfig.Name = "lan2";
        networkConfig.Bridge = "br-lan";
        bridgeVLANs = [
          { VLAN = 10; }
          { VLAN = 20; }
          { VLAN = 30; }
        ];
      };
    };
  };

  hardware = {
    enableRedistributableFirmware = true;
    wirelessRegulatoryDatabase = true;
  };

  zramSwap = {
    enable = true;
    algorithm = "zstd";
    memoryPercent = 25;
  };

  system.stateVersion = "25.11";
}
