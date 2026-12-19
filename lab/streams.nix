{
  pkgs,
  lib,
  config,
  relations,
  writeZsh,
  ...
}:
let
  rel = relations.streams;
in
{
  config = lib.mkIf rel.isActive (
    lib.mkMerge [
      {
        sops = {
          secrets = {
            "streamserver-basic-auth-pass".key = "streamserver/basic-auth-pass";
          };
        };
      }
      (lib.mkIf rel.isClient {
        assertions = [
          {
            assertion = config.programs.hyprland.enable;
            message = "Expected hyprland for streamshower keybind";
          }
        ];
        sops = {
          templates = {
            "streamshower-env" = {
              content = ''
                STREAMS_BASIC_AUTH_PASS=${config.sops.placeholder."streamserver-basic-auth-pass"}
                STREAMS_BASIC_AUTH_USER=hoppenr
              '';
              owner = config.lab.mainUser;
            };
          };
        };
        home-manager.users.${config.lab.mainUser} = {
          config.lab.hyprland.binds =
            let
              streamshower-wrapped = writeZsh "streamshower-wrapped" /* zsh */ ''
                typeset -a env_vars
                env_vars=("''${(f)$(<"${config.sops.templates."streamshower-env".path}")}")
                export "''${env_vars[@]}"
                exec ${lib.getExe pkgs.streamshower} -a "https://streams.${config.networking.domain}/stream-data"
              '';
            in
            [
              {
                mods = [ "MOD3" ];
                key = "s";
                exec_raw = toString streamshower-wrapped;
                settings.terminal = true;
              }
            ];
        };
      })
      (lib.mkIf rel.isHost {
        lab.endpoints.sites."streams" = {
          exposure = "public";
          caddyConfig = "reverse_proxy unix/${config.services.streamserver.socket.path}";
        };
        # internet via NAT through ns-guest, nothing else reachable
        lab.namespaces.streams = {
          uplink = "nat";
          nat = {
            via = "guest";
            id = 1;
          };
        };
        sops = {
          secrets = {
            "streamserver-client-id".key = "streamserver/client-id";
            "streamserver-client-secret".key = "streamserver/client-secret";
          };
          templates = {
            "streamserver-env" = {
              content = ''
                CLIENT_ID=${config.sops.placeholder."streamserver-client-id"}
                CLIENT_SECRET=${config.sops.placeholder."streamserver-client-secret"}
                STREAMS_BASIC_AUTH_PASS=${config.sops.placeholder."streamserver-basic-auth-pass"}
                USER_NAME=hoppenr
              '';
            };
          };
        };
        services.streamserver = {
          enable = true;
          socket = {
            enable = true;
            group = config.lab.endpoints.public.backendGroup;
          };
          domain = config.networking.domain;
          environmentFile = config.sops.templates."streamserver-env".path;
        };
        systemd.services = {
          streamserver = {
            after = [ config.lab.namespaces.streams.setupUnit ];
            requires = [ config.lab.namespaces.streams.setupUnit ];
            serviceConfig = config.lab.namespaces.streams.serviceConfig;
            restartTriggers = [
              config.sops.templates."streamserver-env".path
            ];
          };
        };
      })
    ]
  );
}
