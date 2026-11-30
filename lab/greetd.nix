{
  config,
  lib,
  pkgs,
  ...
}:
let

  cmdAndArgsArray = [
    "${lib.getExe pkgs.tuigreet}"
    "--remember-session"
    "--theme ${lib.strings.escapeShellArg config.lab.greetd.theme}"
    "--time"
    "--time-format %R"
    "--user-menu"
    "--user-menu-min-uid 1000"
    # NOTE: nixbld users start at 30001
    "--user-menu-max-uid 30000"
  ]
  ++ lib.optional config.lab.greetd.useZshLogin "--cmd 'zsh --login'";
in
{
  options.lab.greetd = {
    enable = lib.mkEnableOption "enable greetd lab configuration";
    useZshLogin = lib.mkEnableOption "use a fallback login for when no sessions exist";
    theme = lib.mkOption {
      type = lib.types.str;
      default = "container=black;text=white";
      description = "The greetd theme string";
    };
  };

  config = lib.mkIf config.lab.greetd.enable {
    services.greetd = {
      enable = true;
      useTextGreeter = true;
      settings = {
        default_session = {
          command = lib.concatStringsSep " " cmdAndArgsArray;
        };
        terminal = {
          vt = 1;
        };
      };
    };
  };
}
