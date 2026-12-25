{
  config,
  lib,
  pkgs,
  ...
}:
let
  cfg = config.lab.backupExternal;
  script = pkgs.writeShellApplication {
    name = "backup-external";
    runtimeInputs = [
      config.boot.zfs.package
      pkgs.sanoid
    ];
    text = ''
      pool=${lib.escapeShellArg cfg.pool}

      if [ "$(id -u)" -ne 0 ]; then
        echo "run as root (run0 backup-external)" >&2
        exit 1
      fi

      if ! zpool list -H "$pool" >/dev/null 2>&1; then
        zpool import -N -o cachefile=none "$pool"
      fi
      trap 'zpool export "$pool" && echo "$pool exported: the disk can be detached"' EXIT
      if [ "$(zfs get -H -o value keystatus "$pool")" != available ]; then
        zfs load-key "$pool"
      fi

      syncoid --recursive --delete-target-snapshots ${
        lib.escapeShellArgs (map (e: "--exclude-datasets=${e}") cfg.exclude)
      } ${lib.escapeShellArg cfg.source} "$pool/"${lib.escapeShellArg cfg.source}
    '';
  };
in
{
  options.lab.backupExternal = {
    enable = lib.mkEnableOption "backup-external: incremental copies to an external, usually detached pool";
    pool = lib.mkOption {
      type = lib.types.str;
      description = "Encrypted pool on the external disk; created by hand, imported only while backing up";
    };
    source = lib.mkOption {
      type = lib.types.str;
      description = "Dataset tree to copy, received as <pool>/<source> with the source's snapshots";
    };
    exclude = lib.mkOption {
      type = lib.types.listOf lib.types.str;
      default = [ ];
      description = "Regexes of datasets to skip (syncoid --exclude-datasets)";
    };
  };

  config = lib.mkIf cfg.enable {
    environment.systemPackages = [ script ];
  };
}
