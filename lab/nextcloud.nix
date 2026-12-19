{
  lib,
  config,
  pkgs,
  relations,
  ...
}:
let
  # NOTE: adminuser/adminpassFile were removed in NixOS 26.11.
  # On a fresh install with an empty DB, create the admin user manually:
  #   sudo nextcloud-occ user:add admin
  #   sudo nextcloud-occ group:adduser admin admin
  # Password is "nextcloud/adminpass" in ../secrets/secrets.yaml

  rel = relations.rcloneMounts;
  ns = config.lab.namespaces.nextcloud;
  # everything that runs Nextcloud code (or serves it) runs in ns-nextcloud
  nsUnits = [
    "phpfpm-nextcloud"
    "nextcloud-setup"
    "nextcloud-cron"
    "nextcloud-update-db"
    "nextcloud-notify_push"
    "nextcloud-notify_push_setup"
  ];
  nsSockets = lib.mapAttrsToList (_: s: s.socketUnit) ns.fromHost;
  # occ in ns-nextcloud with the units' credentials.
  occNs =
    let
      serviceConfig = ns.serviceConfig // {
        inherit (config.systemd.services.nextcloud-cron.serviceConfig) LoadCredential;
      };
      properties = lib.concatLists (
        lib.mapAttrsToList (k: v: map (x: "--property=${k}=${toString x}") (lib.toList v)) serviceConfig
      );
    in
    pkgs.writeShellApplication {
      name = "nextcloud-occ-ns";
      text = ''
        exec ${lib.getExe' config.systemd.package "systemd-run"} \
          ${lib.escapeShellArgs properties} \
          --property=After=${ns.setupUnit} \
          --property=Requires=${ns.setupUnit} \
          --uid=nextcloud \
          --working-directory=/ \
          --pty \
          --pipe \
          --wait \
          --collect \
          --service-type=exec \
          --setenv OC_PASS \
          --setenv NC_PASS \
          --quiet \
          -- ${lib.getExe config.services.nextcloud.occ} "$@"
      '';
    };
in
{
  options.lab.nextcloud = {
    enable = lib.mkEnableOption "enable nextcloud lab configuration";
    port = lib.mkOption {
      type = lib.types.port;
      default = 8081;
      readOnly = true;
    };
    machine = lib.mkOption {
      type = lib.types.addCheck lib.types.attrs (attrs: (attrs ? id));
      description = "attribute set containing at least 'id'";
    };
  };

  config = lib.mkMerge [
    (lib.mkIf rel.isActive {
      lab.rcloneMounts.services."nextcloud" = {
        enable = true;
        allowOther = true;
        mountpoint = "data";
        sshKeyPublic = lib.mkIf rel.isHost ../keys/id_sftp_nextcloud.pub;
        sshKeySecret = lib.mkIf rel.isClient config.sops.secrets."sftp-nextcloud-ssh-key".path;
      };
    })
    (lib.mkIf config.lab.nextcloud.enable {
      lab = {
        postgres = {
          enable = true;
          clients = [ "nextcloud" ];
        };
        postfix = {
          enable = true;
          namespaceClients.nextcloud = [ config.users.users.nextcloud.name ];
        };
        # NAT through ns-guest: push proxy, calendar subscriptions, federation
        namespaces.nextcloud = {
          uplink = "nat";
          nat = {
            via = "guest";
            id = 2;
          };
        };
        endpoints.sites."cloud" = {
          exposure = "public";
          namespaceClients = [ "nextcloud" ];
          caddyConfig = ''
            root ${config.services.nginx.virtualHosts."cloud.${config.networking.domain}".root}
            file_server
            encode zstd gzip
            header {
              ?Permissions-Policy interest-cohort=()
              ?Referrer-Policy no-referrer
              ?Strict-Transport-Security "max-age=31536000; includeSubDomains"
              ?X-Content-Type-Options nosniff
              ?X-Frame-Options sameorigin
              ?X-Permitted-Cross-Domain-Policies none
              ?X-Robots-Tag "noindex, nofollow"
              ?X-XSS-Protection "1; mode=block"
              -X-Powered-By
            }
            handle_path /push/* {
              reverse_proxy unix/${config.services.nextcloud.notify_push.socketPath} {
                header_up Host {host}
                flush_interval -1
              }
            }
            redir /.well-known/carddav /remote.php/dav/ 301
            redir /.well-known/caldav /remote.php/dav/ 301
            rewrite /.well-known/host-meta /public.php?service=host-meta
            rewrite /.well-known/host-meta.json /public.php?service=host-meta-json

            @forbidden {
                path /build/* /tests/* /config/* /lib/* /3rdparty/* /templates/*
                path /data/* /autotest* /occ* /issue* /indie* /db_* /console*
                path /.*
                not path /.well-known/*
            }
            error @forbidden 404

            @is_versioned {
                path *.css *.js *.mjs *.svg *.gif *.ico *.jpg *.jpeg *.png *.webp *.wasm *.tflite *.map *.ttf
                query v=*
            }
            @not_versioned {
                path *.css *.js *.mjs *.svg *.gif *.ico *.jpg *.jpeg *.png *.webp *.wasm *.tflite *.map *.ttf
                not query v=*
            }
            header @is_versioned Cache-Control "max-age=15778463, immutable"
            header @not_versioned Cache-Control "max-age=15778463"

            php_fastcgi unix/${config.services.phpfpm.pools.nextcloud.socket} {
              env front_controller_active true
              env modHeadersAvailable true
            }
          '';
        };
      };

      sops.secrets = {
        "sftp-nextcloud-ssh-key" = {
          key = "sftp/nextcloud-ssh-key";
          owner = config.users.users.nextcloud.name;
          inherit (config.users.users.nextcloud) group;
        };
      };

      users = {
        users = {
          nextcloud = {
            uid = 990;
            extraGroups = [ "redis-nextcloud" ];
          };
        };
        groups.nextcloud = {
          # reads config.php and the data dir; caddy-public reaches the sockets via
          # lab.endpoints.public.backendGroup
          members = [ config.users.users.nextcloud.name ];
          gid = 987;
        };
      };

      systemd.services = lib.mkMerge [
        {
          "nextcloud-notify_push" = {
            after = [ "postgresql.target" ];
            requires = [ "postgresql.target" ];
            # notify_push creates its socket 0660 with its primary group: make that
            # the caddy upstream group, keep nextcloud for reading config.php
            serviceConfig = {
              Group = lib.mkForce config.lab.endpoints.public.backendGroup;
              SupplementaryGroups = [ "nextcloud" ];
            };
          };
          "redis-nextcloud" = {
            after = [ "rclone-nextcloud.service" ];
            requires = [ "rclone-nextcloud.service" ];
            bindsTo = [ "rclone-nextcloud.service" ];
          };
          "nextcloud-setup" = {
            after = [
              "rclone-nextcloud.service"
              "redis-nextcloud.service"
              "postgresql.target"
            ];
            requires = [
              "rclone-nextcloud.service"
              "redis-nextcloud.service"
              "postgresql.target"
            ];
            bindsTo = [ "rclone-nextcloud.service" ];
          };
          "phpfpm-nextcloud" = {
            after = [
              "rclone-nextcloud.service"
              "redis-nextcloud.service"
              "nextcloud-setup.service"
            ];
            requires = [
              "rclone-nextcloud.service"
              "nextcloud-setup.service"
            ];
            bindsTo = [ "rclone-nextcloud.service" ];
          };
        }
        (lib.genAttrs nsUnits (_: {
          after = [ ns.setupUnit ] ++ nsSockets;
          requires = [ ns.setupUnit ] ++ nsSockets;
          serviceConfig = ns.serviceConfig;
        }))
      ];
      environment.systemPackages = [ occNs ];

      services = {
        nextcloud = {
          enable = true;
          datadir = "/replicated/apps/nextcloud";
          extraAppsEnable = true;
          hostName = "cloud.${config.networking.domain}";
          https = true;
          maxUploadSize = "10G";
          package = pkgs.nextcloud35;

          # configureRedis runs redis as the nextcloud user instead of the
          # intended redis-nextcloud user
          caching.redis = true;
          configureRedis = false;

          appstoreEnable = false;
          extraApps = {
            inherit (config.services.nextcloud.package.packages.apps)
              calendar
              ;
          };
          notify_push.enable = true;

          settings = {
            default_phone_region = "SE";
            "memcache.local" = "\\OC\\Memcache\\APCu";
            "memcache.distributed" = "\\OC\\Memcache\\Redis";
            "memcache.locking" = "\\OC\\Memcache\\Redis";
            mail_domain = config.networking.domain;
            mail_from_address = "contact";
            mail_sendmailmode = "smtp";
            mail_smtpauth = false;
            mail_smtphost = "127.0.0.1";
            mail_smtpport = 25;
            mail_smtpsecure = "";
            redis = {
              host = config.services.redis.servers.nextcloud.unixSocket;
              port = 0;
            };
            trashbin_retention_obligation = "auto, 1";
            # peers that forward a client IP: cloudflared (loopback), ns-nextcloud
            # (own-URL calls)
            trusted_proxies = [
              "127.0.0.1"
              "::1"
              ns.nat.address
            ];
          };
          config = {
            dbtype = "pgsql";
            dbuser = "nextcloud";
            dbhost = "/run/postgresql";
            dbpassFile = config.sops.secrets."postgresql-nextcloud-password".path;
          };
          # forbids dbpassFile; db, role and ordering are declared below
          database.createLocally = false;
          # The module builds "postgresql://user:pass/db?host=/socket" (no '@')
          # for socket+password. A percent-encoded host avoids that branch;
          # sqlx treats a decoded host starting with '/' as the socket dir.
          notify_push.dbhost = "%2Frun%2Fpostgresql";
        };
        phpfpm = {
          pools.nextcloud.settings = {
            catch_workers_output = "yes";
            "listen.owner" = config.users.users.nextcloud.name;
            "listen.group" = config.lab.endpoints.public.backendGroup;
            "listen.mode" = "0660";
          };
        };
        redis.servers = {
          nextcloud.enable = true;
        };
        postgresql = {
          ensureDatabases = [ "nextcloud" ];
          ensureUsers = [
            {
              name = "nextcloud";
              ensureDBOwnership = true;
            }
          ];
        };
      };
    })
  ];
}
