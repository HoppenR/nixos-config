{
  pkgs,
  lib,
  config,
  relations,
  net,
  ...
}:
let
  rel = relations.rcloneMounts;
  # Expects on the client: /replicated/apps/{name}/{mountpoint} owned by {user}
  # On the host, /srv/sftp/apps/{name}/files is created (owned by sftpuser-{name})

  mkRcloneMount =
    {
      name,
      user ? name,
      group ? name,
      allowOther,
      mountpoint,
      sshKeySecret,
      ...
    }:
    {
      description = "Rclone mount for ${name}";
      after = [ "network-online.target" ];
      wants = [ "network-online.target" ];
      wantedBy = [ "multi-user.target" ];
      path = [ "/run/wrappers" ];
      serviceConfig = {
        Type = "notify";
        CacheDirectory = "rclone-${name}";
        ExecStart =
          let
            args = [
              ":sftp,host=${net.ip net.mgmt rel.host},user=sftpuser-${name},key_file=${sshKeySecret}:/files"
              "/replicated/apps/${name}/${mountpoint}"
              "--config=/dev/null"
              "--vfs-cache-mode=full"
              "--dir-perms=0770"
              "--file-perms=0660"
              "--vfs-cache-max-size=4Gi"
              "--vfs-write-back=5m"
              "--cache-dir=%C/rclone-${name}"
              "--uid=${toString config.users.users.${user}.uid}"
              "--gid=${toString config.users.groups.${group}.gid}"
              "--dir-cache-time=48h"
              "--attr-timeout=48h"
              "--vfs-cache-max-age=48h"
            ]
            ++ lib.optionals allowOther [ "--allow-other" ];
          in
          "${lib.getExe pkgs.rclone} mount ${lib.escapeShellArgs args}";
        ExecStop = "${pkgs.fuse}/bin/fusermount3 -u -z /replicated/apps/${name}/${mountpoint}";
        Restart = "on-failure";
        User = user;
        Group = group;
      };
    };

  makeSftpMatchBlock = name: ''
    Match User sftpuser-${name}
      ChrootDirectory /srv/sftp/apps/${name}
      ForceCommand internal-sftp
      PasswordAuthentication no
      AllowTcpForwarding no
      X11Forwarding no
  '';

  makeSftpUser = name: cfg: {
    groups."sftpuser-${name}" = { };
    users."sftpuser-${name}" = {
      isSystemUser = true;
      home = "/"; # Note that this is relative to the ChrootDirectory
      group = "sftpuser-${name}";
      openssh.authorizedKeys.keyFiles = [ cfg.sshKeyPublic ];
    };
  };

  enabledMountpoints = lib.filterAttrs (_: v: v.enable) config.lab.rcloneMounts.services;
in
{
  options.lab.rcloneMounts = {
    services = lib.mkOption {
      default = { };
      description = "attribute set of applications requiring clone mounts.";
      type = lib.types.attrsOf (
        lib.types.submodule (
          { name, ... }:
          {
            options = {
              enable = lib.mkEnableOption "enable this mount relationship";
              allowOther = lib.mkOption {
                type = lib.types.bool;
                default = false;
                description = "whether to allow other users or namespaces access to the mount";
              };
              user = lib.mkOption {
                type = lib.types.str;
                default = name;
                description = "the user that owns the mount and runs rclone.";
              };
              group = lib.mkOption {
                type = lib.types.str;
                default = name;
                description = "the group that owns the mount.";
              };
              sshKeySecret = lib.mkOption {
                type = lib.types.nullOr lib.types.str;
                default = null;
              };
              sshKeyPublic = lib.mkOption {
                type = lib.types.nullOr lib.types.path;
                default = null;
              };
              mountpoint = lib.mkOption {
                type = lib.types.str;
                default = "remote";
              };
            };
          }
        )
      );
    };
  };

  config = lib.mkIf rel.isActive (
    lib.mkMerge [
      (lib.mkIf rel.isClient {
        systemd.services = lib.mapAttrs' (
          name: cfg: lib.nameValuePair "rclone-${name}" (mkRcloneMount ({ inherit name; } // cfg))
        ) enabledMountpoints;
      })
      (lib.mkIf rel.isHost {
        users = lib.mkMerge (lib.mapAttrsToList makeSftpUser enabledMountpoints);
        services = {
          openssh.extraConfig = lib.concatStringsSep "\n" (
            map makeSftpMatchBlock (lib.attrNames enabledMountpoints)
          );

          sanoid = {
            enable = true;
            datasets = {
              "holt/replicated/apps" = {
                autosnap = true;
                autoprune = true;
                recursive = true;

                hourly = 0;
                daily = 30;
                weekly = 4;
                monthly = 6;
                yearly = 0;
              };
            };
          };
        };
        systemd.tmpfiles.rules = lib.concatLists (
          map (name: [
            "d /srv/sftp/apps/${name} 0755 root root - -"
            "d /srv/sftp/apps/${name}/files 0700 sftpuser-${name} sftpuser-${name} - -"
          ]) (lib.attrNames enabledMountpoints)
        );
      })
    ]
  );
}
