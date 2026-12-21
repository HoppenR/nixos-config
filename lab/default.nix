{ lib, ... }:
{
  imports = [
    # Common
    ./greetd.nix
    ./home-assistant.nix
    ./openssh.nix
    # Relations
    ./relations.nix
    ./adguardhome.nix
    ./proxmox.nix
    ./rclone-mount.nix
    ./streams.nix
    ./zed.nix
    ./zfs-replication.nix
    # Specialized
    ./booklore.nix
    ./chrony.nix
    ./dnsmasq.nix
    ./esphome.nix
    ./endpoints
    ./hostapd.nix
    ./iot.nix
    ./joplin.nix
    ./mysql.nix
    ./namespaces
    ./nextcloud.nix
    ./postfix.nix
    ./postgres.nix
    ./vaultwarden.nix
  ];

  options.lab = {
    mainUser = lib.mkOption {
      type = lib.types.str;
      default = "mainuser";
    };
  };
}
