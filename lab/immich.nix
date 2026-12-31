{
  site,
  lib,
  config,
  pkgs,
  relations,
  ...
}:
let
  rel = relations.rcloneMounts;
  cfg = config.services.immich;
  ns = config.lab.namespaces.immich;
  appDir = "/replicated/apps/immich";
  # not in /run/immich: that is immich-server's RuntimeDirectory, removed when it stops
  socketPath = "/run/immich-http/http.sock";
in
{
  options.lab.immich = {
    enable = lib.mkEnableOption "enable immich lab configuration";
  };

  config = lib.mkMerge [
    (lib.mkIf rel.isActive {
      lab.rcloneMounts.services."immich" = {
        enable = true;
        mountpoint = "media";
        sshKeyPublic = lib.mkIf rel.isHost (site.keys + "/id_sftp_immich.pub");
        sshKeySecret = lib.mkIf rel.isClient config.sops.secrets."sftp-immich-ssh-key".path;
      };
    })
    (lib.mkIf config.lab.immich.enable {
      lab = {
        endpoints.sites."photos" = {
          exposure = "internal";
          caddyConfig = "reverse_proxy unix/${socketPath}";
        };
        namespaces.immich = {
          uplink = "none";
          toHost.http = {
            inherit (cfg) port;
            listen.unix = {
              path = socketPath;
              group = config.lab.endpoints.sites."photos".backendGroup;
            };
          };
        };
        postgres = {
          enable = true;
          clients = [ cfg.database.user ];
        };
      };

      sops = {
        secrets."sftp-immich-ssh-key" = {
          key = "sftp/immich-ssh-key";
          owner = cfg.user;
          inherit (cfg) group;
        };
        templates."immich-env" = {
          owner = cfg.user;
          inherit (cfg) group;
          # overrides the module's password-less DB_URL (EnvironmentFile wins over Environment)
          content = ''
            DB_URL=postgresql://${cfg.database.user}:${
              config.sops.placeholder."postgresql-${cfg.database.user}-password"
            }@/${cfg.database.name}?host=${cfg.database.host}
          '';
          restartUnits = [ "immich-server.service" ];
        };
      };

      services.immich = {
        enable = true;
        host = "127.0.0.1";
        mediaLocation = "${appDir}/media";
        secretsFile = config.sops.templates."immich-env".path;
        machine-learning.enable = false;
        environment.IMMICH_TRUSTED_PROXIES = "127.0.0.1";
        settings = {
          machineLearning.enabled = false;
          server.externalDomain = "https://${config.lab.endpoints.sites."photos".hostname}";
          backup.database.keepLastAmount = 3;
          integrityChecks.checksumFiles.cronExpression = "0 3 1 * *";
        };
      };

      users = {
        users.${cfg.user}.uid = 985;
        groups.${cfg.group}.gid = 979;
      };

      systemd = {
        tmpfiles.rules = [ "d ${appDir} 0700 ${cfg.user} ${cfg.group} - -" ];
        services = {
          immich-server = {
            after = [
              ns.setupUnit
              "rclone-immich.service"
            ];
            requires = [
              ns.setupUnit
              "rclone-immich.service"
            ];
            bindsTo = [ "rclone-immich.service" ];
            serviceConfig = ns.serviceConfig;
          };
          rclone-immich.serviceConfig.ExecStartPre = "${pkgs.coreutils}/bin/mkdir -p ${cfg.mediaLocation}";
        };
      };
    })
  ];
}
