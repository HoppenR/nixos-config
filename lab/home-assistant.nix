{
  site,
  config,
  lib,
  pkgs,
  relations,
  ...
}:
let
  rel = relations.rcloneMounts;
  cfg = config.services.home-assistant;
  role = "homeassistant";
  port = 8123;
  # HA keeps http settings in .storage/http (YAML is imported once, as a trial that
  # reverts unless confirmed in the UI): write it as confirmed, in HA's normalized form
  httpStore = pkgs.writeText "home-assistant-http-store.json" (
    builtins.toJSON {
      version = 3;
      minor_version = 1;
      key = "http";
      data = {
        pending = null;
        stable = {
          cors_allowed_origins = [ "https://cast.home-assistant.io" ];
          created_at = "2026-12-21T00:00:00+00:00";
          error = null;
          error_message = null;
          ip_ban_enabled = true;
          login_attempts_threshold = -1;
          server_host = [
            "127.0.0.1"
            "::1"
          ];
          server_port = port;
          ssl_profile = "intermediate_v6";
          trusted_proxies = [
            "127.0.0.1/32"
            "::1/128"
          ];
          use_x_forwarded_for = true;
          use_x_frame_options = true;
        };
        yaml_migration_done = true;
      };
    }
  );
in
{
  options.lab.homeAssistant = {
    enable = lib.mkEnableOption "enable home assistant lab configuration";
  };

  config = lib.mkMerge [
    (lib.mkIf rel.isActive {
      lab.rcloneMounts.services."home-assistant" = {
        enable = true;
        user = "hass";
        group = "hass";
        mountpoint = "backups";
        sshKeyPublic = lib.mkIf rel.isHost (site.keys + "/id_sftp_home-assistant.pub");
        sshKeySecret = lib.mkIf rel.isClient config.sops.secrets."sftp-home-assistant-ssh-key".path;
      };
    })
    (lib.mkIf config.lab.homeAssistant.enable {
      lab = {
        endpoints.sites."home" = {
          title = "Home Assistant";
          exposure = "internal";
          caddyConfig = "reverse_proxy 127.0.0.1:${toString port}";
        };
        postgres = {
          enable = true;
          clients = [ role ];
        };
      };

      services.postgresql = {
        ensureDatabases = [ role ];
        ensureUsers = [
          {
            name = role;
            ensureDBOwnership = true;
          }
        ];
      };

      sops = {
        secrets."sftp-home-assistant-ssh-key" = {
          key = "sftp/home-assistant-ssh-key";
          owner = "hass";
          group = "hass";
        };
        templates."home-assistant-secrets" = {
          owner = "hass";
          group = "hass";
          content = ''
            db_url: postgresql://${role}:${
              config.sops.placeholder."postgresql-${role}-password"
            }@/${role}?host=/run/postgresql
          '';
          restartUnits = [ "home-assistant.service" ];
        };
      };

      services.home-assistant = {
        enable = true;
        configDir = "/replicated/apps/home-assistant";
        # integrations added in the UI need their Python dependencies here
        extraComponents = [
          "default_config"
          "esphome"
          "local_calendar"
          "local_todo"
        ];
        extraPackages = ps: [ ps.psycopg2 ];
        config = {
          default_config = { };
          # here, as the module's homeassistant: block locks them in the UI
          homeassistant = lib.genAttrs [ "internal_url" "external_url" ] (
            _: "https://${config.lab.endpoints.sites."home".hostname}"
          );
          recorder.db_url = "!secret db_url";
          "automation ui" = "!include automations.yaml";
          "script ui" = "!include scripts.yaml";
          "scene ui" = "!include scenes.yaml";
        };
      };

      systemd = {
        tmpfiles.rules = [
          "d ${cfg.configDir} 0700 hass hass - -"
        ]
        ++ lib.mapAttrsToList (f: empty: "f ${cfg.configDir}/${f} 0600 hass hass - ${empty}") {
          "automations.yaml" = "[]";
          "scenes.yaml" = "[]";
          "scripts.yaml" = "{}";
        };
        services = {
          home-assistant = {
            unitConfig.RequiresMountsFor = [ cfg.configDir ];
            after = [ "rclone-home-assistant.service" ];
            wants = [ "rclone-home-assistant.service" ];
            requires = [ "postgresql.target" ];
            preStart = lib.mkBefore ''
              ln -sfn ${config.sops.templates."home-assistant-secrets".path} "${cfg.configDir}/secrets.yaml"
              install -D -m 0600 ${httpStore} "${cfg.configDir}/.storage/http"
            '';
          };
          rclone-home-assistant = {
            unitConfig.RequiresMountsFor = [ cfg.configDir ];
            serviceConfig.ExecStartPre = "${pkgs.coreutils}/bin/mkdir -p ${cfg.configDir}/backups";
          };
        };
      };
    })
  ];
}
