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
  pin = config.lab.pins.grimmory;
  ns = config.lab.namespaces.guest;
  mysqlPort = config.services.mysql.settings.mysqld.port;
in
{
  options.lab.booklore = {
    enable = lib.mkEnableOption "enable booklore lab configuration";
    port = lib.mkOption {
      type = lib.types.port;
      default = 6060;
      readOnly = true;
    };
  };

  config = lib.mkMerge [
    (lib.mkIf rel.isActive {
      lab.rcloneMounts.services."booklore" = {
        enable = true;
        allowOther = true;
        sshKeyPublic = lib.mkIf rel.isHost (site.keys + "/id_sftp_booklore.pub");
        sshKeySecret = lib.mkIf rel.isClient config.sops.secrets."sftp-booklore-ssh-key".path;
      };
    })
    (lib.mkIf config.lab.booklore.enable {
      lab = {
        pins.grimmory = {
          oci = "ghcr.io/grimmory-tools/grimmory";
          current = "sha256:aab055e8fe7ab34d5821b7ab3ad7b2b118f9aa8dfdd7e74764f9ea3aa35cc241";
          update = "new digest as current (check the release notes)";
        };
        endpoints.sites."books" = {
          title = "Grimmory";
          exposure = "public";
          caddyConfig = "reverse_proxy 127.0.0.1:${toString config.lab.booklore.port}";
        };
        mysql = {
          enable = true;
        };
        postfix = {
          enable = true;
          namespaceClients.guest = [ config.users.users.booklore.name ];
        };
        namespaces.guest = {
          # TCP on purpose: the booklore user is 'booklore'@'127.0.0.1'
          fromHost.mysql = {
            port = mysqlPort;
            target = "127.0.0.1:${toString mysqlPort}";
            allowedUsers = [ config.users.users.booklore.name ];
          };
        };
      };

      users.users.booklore = {
        group = "booklore";
        isSystemUser = true;
        uid = 994;
        linger = true;
        createHome = true;
        home = "/var/lib/containers/booklore";
        subUidRanges = [
          {
            startUid = 265536;
            count = 65536;
          }
        ];
        subGidRanges = [
          {
            startGid = 265536;
            count = 65536;
          }
        ];
      };
      users.groups.booklore.gid = 991;

      sops = {
        secrets = {
          "sftp-booklore-ssh-key" = {
            key = "sftp/booklore-ssh-key";
            owner = config.users.users.booklore.name;
            inherit (config.users.users.booklore) group;
          };
          "mysql-booklore-password" = {
            key = "mysql/booklore-password";
            owner = config.users.users.mysql.name;
            inherit (config.users.users.mysql) group;
          };
        };
        templates = {
          "booklore-env" = {
            content = ''
              DATABASE_PASSWORD=${config.sops.placeholder."mysql-booklore-password"}
            '';
            owner = config.users.users.booklore.name;
            inherit (config.users.users.booklore) group;
          };
        };
      };

      virtualisation.oci-containers.containers."booklore" = {
        podman = {
          user = "booklore";
        };
        image = "${pin.oci}@${pin.current}";
        volumes = [
          "/replicated/apps/booklore/remote/bookdrop:/bookdrop"
          "/replicated/apps/booklore/remote/books:/books"
          "/replicated/apps/booklore/remote/data:/app/data"
        ];
        extraOptions = [
          "--network=pasta:${
            lib.concatStringsSep "," (
              ns.pastaOptions
              ++ [
                "--tcp-ports"
                "127.0.0.1/${toString config.lab.booklore.port}"
                "--tcp-ns"
                (toString mysqlPort)
                "--tcp-ns"
                (toString config.lab.postfix.port)
              ]
            )
          }"
          "--storage-opt=overlay.mount_program=${pkgs.fuse-overlayfs}/bin/fuse-overlayfs"
          "--storage-opt=overlay.mountopt=nodev,metacopy=on"
          "--user=0:0"
        ];
        environmentFiles = [
          config.sops.templates."booklore-env".path
        ];
        environment = {
          APP_CORS_ALLOWED_ORIGINS = "https://${config.lab.endpoints.sites."books".hostname}";
          BOOKLORE_PORT = toString config.lab.booklore.port;
          DATABASE_URL = "jdbc:mariadb://127.0.0.1:${toString mysqlPort}/booklore";
          DATABASE_USERNAME = "booklore";
          SWAGGER_ENABLED = "false";
        };
      };
      services.mysql = {
        ensureDatabases = [ "booklore" ];
      };
      systemd.services = {
        mysql = {
          postStart = lib.mkAfter /* bash */ ''
            (
              echo "CREATE USER IF NOT EXISTS 'booklore'@'127.0.0.1';"
              echo "ALTER USER 'booklore'@'127.0.0.1' IDENTIFIED BY '$(cat ${
                config.sops.secrets."mysql-booklore-password".path
              })';"
              echo "GRANT ALL PRIVILEGES ON booklore.* TO 'booklore'@'127.0.0.1';"
              echo "INSERT INTO booklore.email_provider_v2
                (user_id, name, host, port, username, password, from_address, auth, start_tls, is_default, shared)
                VALUES (1, 'Postfix', '127.0.0.1', ${toString config.lab.postfix.port}, \"\", \"\", 'Booklore Service <contact@${config.networking.domain}>', 0, 0, 1, 1)
                ON DUPLICATE KEY UPDATE
                  host = VALUES(host),
                  port = VALUES(port),
                  from_address = VALUES(from_address);"
              echo "FLUSH PRIVILEGES;"
            ) | ${config.services.mysql.package}/bin/mariadb -N
          '';
          restartTriggers = [
            config.sops.secrets."mysql-booklore-password".path
          ];
        };
        "podman-booklore" = {
          # see podman-joplin-server: only the namespace, not ns.serviceConfig
          serviceConfig.NetworkNamespacePath = ns.serviceConfig.NetworkNamespacePath;
          after = [
            "rclone-booklore.service"
            "mysql.service"
            ns.setupUnit
            ns.fromHost.smtp.socketUnit
            ns.fromHost.mysql.socketUnit
          ];
          requires = [
            "rclone-booklore.service"
            "mysql.service"
            ns.setupUnit
            ns.fromHost.smtp.socketUnit
            ns.fromHost.mysql.socketUnit
          ];
          bindsTo = [
            "rclone-booklore.service"
          ];
        };
      };
    })
  ];
}
