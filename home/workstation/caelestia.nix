{
  pkgs,
  ...
}:
{

  config.programs = {
    caelestia = {
      enable = true;
      cli.enable = true;

      settings = {
        general = {
          apps = {
            terminal = [ "wezterm" ];
            audio = [ "pwvucontrol" ];
            playback = [ "mpv" ];
            explorer = [ "wezterm-directory" ];
          };
          idle = {
            timeouts = [
              {
                timeout = 900;
                idleAction = "lock";
                respectInhibitors = true;
              }
              {
                timeout = 1200;
                idleAction = "${pkgs.hyprland}/bin/hyprctl dispatch 'hl.dsp.dpms({ action = \"off\" })'";
                returnAction = "${pkgs.hyprland}/bin/hyprctl dispatch 'hl.dsp.dpms({ action = \"on\" })'";
                respectInhibitors = true;
              }
              {
                timeout = 1800;
                idleAction = [ "suspend" ];
              }
            ];
          };
        };
        bar = {
          statusIcons = [
            {
              id = "lockStatus";
              enabled = false;
            }
            {
              id = "kbLayout";
              enabled = true;
            }
            {
              id = "audio";
              enabled = true;
            }
            {
              id = "bluetooth";
              enabled = true;
            }
            {
              id = "battery";
              enabled = true;
            }
          ];
        };

        launcher = {
          vimKeybinds = true;
          specialPrefix = "@";
          actionPrefix = ":";
          enableDangerousActions = true;
        };

        paths = {
          wallpaperDir = "~/Pictures/backgrounds";
        };
      };
    };
  };
}
