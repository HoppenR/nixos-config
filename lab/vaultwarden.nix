{
  lib,
  config,
  ...
}:
let
  port = config.services.vaultwarden.config.ROCKET_PORT;
  # Rocket 0.5 only listens on TCP: this socket fronts it from outside the namespace
  socketPath = "/run/vaultwarden/http.sock";
  ns = config.lab.namespaces.vaultwarden;
in
{
  options.lab.vaultwarden = {
    enable = lib.mkEnableOption "enable vaultwarden lab configuration";
  };

  config = lib.mkIf config.lab.vaultwarden.enable {
    lab = {
      endpoints.sites."vaultwarden" = {
        exposure = "public";
        caddyConfig = "reverse_proxy unix/${socketPath}";
      };
      # lo only. In: the socket above. Out: postgres (unix socket) and postfix.
      namespaces.vaultwarden = {
        uplink = "none";
        toHost.http = {
          inherit port;
          listen.unix = {
            path = socketPath;
            group = config.lab.endpoints.public.backendGroup;
          };
        };
      };
      postfix = {
        enable = true;
        namespaceClients.vaultwarden = [ config.users.users.vaultwarden.name ];
      };
      postgres = {
        enable = true;
        clients = [ "vaultwarden" ];
      };
    };
    sops = {
      secrets = {
        "vaultwarden-admin-token" = {
          key = "vaultwarden/admin-token";
          owner = config.users.users.vaultwarden.name;
          inherit (config.users.users.vaultwarden) group;
        };
      };
      templates = {
        "vaultwarden-env" = {
          # DATABASE_URL here overrides the password-less one set by
          # configurePostgres (environmentFile is read after the module's)
          content = ''
            ADMIN_TOKEN='${config.sops.placeholder."vaultwarden-admin-token"}'
            DATABASE_URL='postgresql://vaultwarden:${
              config.sops.placeholder."postgresql-vaultwarden-password"
            }@/vaultwarden?host=/run/postgresql'
          '';
        };
      };
    };
    services = {
      vaultwarden = {
        enable = true;
        dbBackend = "postgresql";
        configurePostgres = true;
        domain = "vaultwarden.${config.networking.domain}";
        environmentFile = config.sops.templates."vaultwarden-env".path;
        config = {
          # no internet in ns-vaultwarden: clients fetch icons from the provider
          ICON_SERVICE = "duckduckgo";
          IP_HEADER = "X-Forwarded-For";
          ROCKET_ADDRESS = "127.0.0.1";
          ROCKET_PORT = 8222;
          SIGNUPS_ALLOWED = false;
          SMTP_FROM = "contact@${config.networking.domain}";
          SMTP_FROM_NAME = "Vaultwarden Service";
          # the smtp bridge (lab.postfix.namespaceClients)
          SMTP_HOST = "127.0.0.1";
          SMTP_PORT = 25;
          SMTP_SECURITY = "off";
        };
      };
    };

    systemd.services = {
      vaultwarden = {
        after = [
          ns.setupUnit
          ns.fromHost.smtp.socketUnit
        ];
        requires = [
          ns.setupUnit
          ns.fromHost.smtp.socketUnit
        ];
        serviceConfig = ns.serviceConfig;
        restartTriggers = [
          config.sops.templates."vaultwarden-env".path
        ];
      };
    };
  };
}
