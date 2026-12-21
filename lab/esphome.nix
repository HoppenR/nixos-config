{
  config,
  lib,
  pkgs,
  ...
}:
let
  port = 6052;
  hostname = "esphome.${config.networking.domain}";
in
{
  options.lab.esphome = {
    enable = lib.mkEnableOption "ESPHome Device Builder (builds and OTA-flashes IoT devices)";
  };

  config = lib.mkIf config.lab.esphome.enable {
    lab.endpoints.sites."esphome" = {
      exposure = "internal";
      caddyConfig = "reverse_proxy 127.0.0.1:${toString port}";
    };

    sops = {
      secrets = {
        "esphome-dashboard-password".key = "esphome/dashboard-password";
        "esphome-wifi-password".key = "wifi/iot-password";
      };
      templates = {
        "esphome-env" = {
          content = ''
            ESPHOME_USERNAME=${config.lab.mainUser}
            ESPHOME_PASSWORD=${config.sops.placeholder."esphome-dashboard-password"}
          '';
          restartUnits = [ "esphome.service" ];
        };
        # device configs use `!secret wifi_ssid` / `!secret wifi_password`
        "esphome-secrets" = {
          path = "/var/lib/esphome/secrets.yaml";
          owner = "esphome";
          group = "esphome";
          content = ''
            wifi_ssid: helheim
            wifi_password: "${config.sops.placeholder."esphome-wifi-password"}"
          '';
        };
      };
    };

    # ESPHome downloads prebuilt toolchains (cmake, GCC) for generic Linux: they
    # need a /lib64 loader. nix-ld sets its variables only for login sessions.
    programs.nix-ld.enable = true;
    systemd.services.esphome = {
      environment = {
        NIX_LD = "/run/current-system/sw/share/nix-ld/lib/ld.so";
        NIX_LD_LIBRARY_PATH = "/run/current-system/sw/share/nix-ld/lib";
      };
      # nixpkgs' ninja runs build steps with `sh` from PATH, not /bin/sh
      path = [ pkgs.bash ];
    };

    services.esphome = {
      enable = true;
      address = "127.0.0.1";
      inherit port;
      # only bound when remote builds are enabled in its settings; keep it local
      remoteBuildAddress = "127.0.0.1";
      trustedDomains = [ hostname ];
      environmentFile = config.sops.templates."esphome-env".path;
      # flashing over USB happens on a workstation; skadi only does OTA
      allowedDevices = [ ];
    };
  };
}
