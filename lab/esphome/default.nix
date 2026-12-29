{
  config,
  lib,
  pkgs,
  devices,
  inventory,
  ...
}:
let
  port = 6052;
  hostname = "esphome.${config.networking.domain}";
  stateDir = "/var/lib/esphome";
  # the ESPHome devices of this host's topology (devices/<name>/esphome.yaml)
  site = inventory.${config.networking.hostName}.topology;
  esphomeDevices = lib.filterAttrs (_: d: d.topology == site && d ? esphome) devices;
  names = lib.attrNames esphomeDevices;
  secretName = d: "${lib.replaceStrings [ "-" ] [ "_" ] d}_api_key";
  # shared by every device
  # a device sets substitutions name/friendly_name and its api key
  common = pkgs.writeText "esphome-common.yaml" ''
    esphome:
      name: ''${name}
      friendly_name: ''${friendly_name}

    logger:

    # the OTA key is the API encryption key
    ota:
      - platform: esphome
        encryption:

    wifi:
      ssid: !secret wifi_ssid
      password: !secret wifi_password
      domain: .iot.${config.networking.domain}

    time:
      - platform: homeassistant
  '';
  # The Device Builder edits this file, it is created once and never
  # overwritten, so local experiments survive deploys. Final configurations
  # belong in the repo once they work.
  wrapper =
    d:
    pkgs.writeText "${d}.yaml" ''
      # The device's config comes from the repo (devices/${d}/esphome.yaml)
      # Additions below are merged over it
      # list entries by id: `- id: !extend <id>` (its lists are appended), `!remove <id>`.
      packages:
        nix: !include nix/${d}.yaml
    '';
in
{
  options.lab.esphome = {
    enable = lib.mkEnableOption "ESPHome Device Builder (builds and OTA-flashes IoT devices)";
  };

  config = lib.mkIf config.lab.esphome.enable {
    lab.endpoints.sites."esphome" = {
      title = "ESPHome";
      exposure = "internal";
      caddyConfig = "reverse_proxy 127.0.0.1:${toString port}";
    };

    sops = {
      secrets = {
        "esphome-dashboard-password".key = "esphome/dashboard-password";
        "esphome-wifi-password".key = "wifi/iot-password";
      }
      // lib.listToAttrs (
        map (d: lib.nameValuePair "esphome-${d}-api-key" { key = "esphome/${d}-api-key"; }) names
      );
      templates = {
        "esphome-env" = {
          content = ''
            ESPHOME_USERNAME=${config.lab.mainUser}
            ESPHOME_PASSWORD=${config.sops.placeholder."esphome-dashboard-password"}
          '';
          restartUnits = [ "esphome.service" ];
        };
        "esphome-secrets" = {
          path = "${stateDir}/secrets.yaml";
          owner = "esphome";
          group = "esphome";
          content = ''
            wifi_ssid: helheim
            wifi_password: "${config.sops.placeholder."esphome-wifi-password"}"
          ''
          + lib.concatMapStrings (d: ''
            ${secretName d}: "${config.sops.placeholder."esphome-${d}-api-key"}"
          '') names;
        };
      };
    };

    # ESPHome downloads prebuilt toolchains (cmake, GCC) for generic Linux: they
    # need a /lib64 loader. nix-ld sets its variables only for login sessions.
    programs.nix-ld.enable = true;
    systemd.tmpfiles.rules = [
      "d ${stateDir}/nix 0750 esphome esphome - -"
      "L+ ${stateDir}/nix/common.yaml - - - - ${common}"
      # !secret looks next to the including file
      "L+ ${stateDir}/nix/secrets.yaml - - - - ${stateDir}/secrets.yaml"
    ]
    ++ lib.concatMap (d: [
      "L+ ${stateDir}/nix/${d}.yaml - - - - ${esphomeDevices.${d}.esphome}"
      "C ${stateDir}/${d}.yaml - - - - ${wrapper d}"
      "z ${stateDir}/${d}.yaml 0640 esphome esphome - -"
    ]) names;

    systemd.services.esphome = {
      environment = {
        inherit (config.environment.sessionVariables) NIX_LD NIX_LD_LIBRARY_PATH;
      };
      # nixpkgs' ninja runs build steps with `sh` from PATH, not /bin/sh
      path = [ pkgs.bash ];
    };

    services.esphome = {
      enable = true;
      address = "127.0.0.1";
      inherit port;
      remoteBuildAddress = "127.0.0.1";
      trustedDomains = [ hostname ];
      environmentFile = config.sops.templates."esphome-env".path;
      allowedDevices = [ ];
    };
  };
}
