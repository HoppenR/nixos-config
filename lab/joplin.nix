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
  pin = config.lab.pins.joplin-server;
  ns = config.lab.namespaces.guest;
  joplinPort = config.virtualisation.oci-containers.containers."joplin-server".environment.APP_PORT;
in
{
  options.lab.joplin = {
    enable = lib.mkEnableOption "enable joplin lab configuration";
  };

  config = lib.mkMerge [
    (lib.mkIf rel.isActive {
      lab.rcloneMounts.services."joplin" = {
        enable = true;
        allowOther = true;
        sshKeyPublic = lib.mkIf rel.isHost (site.keys + "/id_sftp_joplin.pub");
        sshKeySecret = lib.mkIf rel.isClient config.sops.secrets."sftp-joplin-ssh-key".path;
      };
    })
    (lib.mkIf config.lab.joplin.enable {
      lab = {
        pins.joplin-server = {
          oci = "docker.io/joplin/server";
          current = "sha256:389203934a6cd710742db0d760be0a71e0fe18777a7f6851dd6bfca6372fb232";
          update = "new digest as current (check the release notes)";
        };
        endpoints.sites."joplin" = {
          exposure = "public";
          caddyConfig = "reverse_proxy 127.0.0.1:${joplinPort}";
        };
        postfix = {
          enable = true;
          namespaceClients.guest = [ config.users.users.joplin.name ];
        };
        postgres = {
          enable = true;
          clients = [ "joplin" ];
        };
      };
      sops = {
        secrets = {
          "sftp-joplin-ssh-key" = {
            key = "sftp/joplin-ssh-key";
            owner = config.users.users.joplin.name;
            inherit (config.users.users.joplin) group;
          };
        };
        templates = {
          "joplin-env" = {
            owner = config.users.users.joplin.name;
            restartUnits = [ "podman-joplin-server.service" ];
            content = ''
              POSTGRES_PASSWORD=${config.sops.placeholder."postgresql-joplin-password"}
            '';
          };
        };
      };
      users.users.joplin = {
        group = "joplin";
        isSystemUser = true;
        uid = 992;
        linger = true;
        createHome = true;
        home = "/var/lib/containers/joplin";
        subUidRanges = [
          {
            startUid = 200000;
            count = 65536;
          }
        ];
        subGidRanges = [
          {
            startGid = 200000;
            count = 65536;
          }
        ];
      };
      users.groups.joplin.gid = 989;

      virtualisation.oci-containers.containers."joplin-server" = rec {
        podman = {
          user = "joplin";
        };
        image = "${pin.oci}@${pin.current}";
        volumes = [
          "/run/postgresql:/run/postgresql"
          "/replicated/apps/joplin/remote:/app/storage"
        ];
        environmentFiles = [ config.sops.templates."joplin-env".path ];
        extraOptions = [
          "--network=pasta:${
            lib.concatStringsSep "," (
              ns.pastaOptions
              ++ [
                "--tcp-ports"
                "127.0.0.1/${environment.APP_PORT}"
                "--tcp-ns"
                (toString config.lab.postfix.port)
              ]
            )
          }"
          "--storage-opt=overlay.mount_program=${pkgs.fuse-overlayfs}/bin/fuse-overlayfs"
          "--storage-opt=overlay.mountopt=nodev,metacopy=on"
          "--user=1001:1001"
          "--userns=keep-id:uid=1001,gid=1001"
        ];

        environment = {
          APP_BASE_URL = "https://joplin.${config.networking.domain}";
          APP_PORT = "22300";
          DB_CLIENT = "pg";
          HEARTBEAT_MESSAGE_SCHEDULE = "0 * * * *";
          LOG_LEVEL = "warn";
          MAILER_AUTH_PASSWORD = "";
          MAILER_AUTH_USER = "";
          MAILER_ENABLED = "1";
          MAILER_HOST = "127.0.0.1";
          MAILER_NOREPLY_EMAIL = "contact@${config.networking.domain}";
          MAILER_NOREPLY_NAME = "Joplin Service";
          MAILER_PORT = toString config.lab.postfix.port;
          MAILER_SECURITY = "none";
          POSTGRES_DATABASE = "joplin";
          POSTGRES_HOST = "/run/postgresql";
          POSTGRES_USER = "joplin";
          STORAGE_DRIVER = "Type=Filesystem; Path=/app/storage";
        };
      };

      services.postgresql = {
        ensureDatabases = [ "joplin" ];
        ensureUsers = [
          {
            name = "joplin";
            ensureDBOwnership = true;
          }
        ];
      };

      systemd.services = {
        "podman-joplin-server" = {
          # only the namespace, not ns.serviceConfig: rootless podman re-enters its
          # pause process's mount namespace, so binds would apply inconsistently
          serviceConfig.NetworkNamespacePath = ns.serviceConfig.NetworkNamespacePath;
          after = [
            "rclone-joplin.service"
            "postgresql.service"
            ns.setupUnit
            ns.fromHost.smtp.socketUnit
          ];
          requires = [
            "rclone-joplin.service"
            "postgresql.service"
            ns.setupUnit
            ns.fromHost.smtp.socketUnit
          ];
          bindsTo = [
            "rclone-joplin.service"
          ];
        };
      };
    })
  ];
}
