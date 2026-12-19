{ ... }:
{
  imports = [
    ../../roles/logic.nix
    ./disko.nix
    ./hardware-configuration.nix
  ];

  boot = {
    zfs = {
      forceImportRoot = true;
      extraPools = [ "tank" ];
    };
  };

  networking = {
    hostId = "8425e349";
    hostName = "skadi";
  };
  services = {
    zfs = {
      trim = {
        enable = true;
        interval = "weekly";
      };
    };
  };
  systemd.network = {
    links = {
      "20-lan0" = {
        matchConfig = {
          MACAddress = "bc:24:11:51:3b:c5";
          Kind = "!*";
        };
        linkConfig.Name = "lan0";
      };
    };
  };

  system.stateVersion = "25.11";
}
