{ lib, ... }:
{
  imports = [
    ./greetd.nix
    ./home-assistant.nix
    ./openssh.nix
    ./pins.nix
    ./relations.nix
    ./adguardhome.nix
    ./proxmox.nix
    ./rclone-mount.nix
    ./streams.nix
    ./zed.nix
    ./zfs-replication.nix
    ./booklore.nix
    ./backup-external.nix
    ./chrony.nix
    ./crowdsec.nix
    ./ddns.nix
    ./dnsmasq.nix
    ./esphome
    ./endpoints
    ./hostapd.nix
    ./immich.nix
    ./iot.nix
    ./joplin.nix
    ./mysql.nix
    ./namespaces
    ./postfix.nix
    ./postgres.nix
    ./vaultwarden.nix
    ./wireguard.nix
  ];

  options.lab = {
    mainUser = lib.mkOption {
      type = lib.types.str;
      default = "mainuser";
    };
  };
}
