{
  config,
  lib,
  pkgs,
  ...
}:
{
  options.lab.mysql = {
    enable = lib.mkEnableOption "enable mysql lab configuration";
  };

  config = lib.mkIf config.lab.mysql.enable {
    services = {
      mysql = {
        enable = true;
        # TODO: update?
        package = pkgs.mariadb_114;
        dataDir = "/replicated/db/mariadb";
        settings.mysqld = {
          innodb_checksum_algorithm = "crc32";
          innodb_doublewrite = 0;
          innodb_flush_method = "O_DIRECT";
          innodb_page_size = "16k";
          innodb_use_atomic_writes = 0;
          innodb_use_native_aio = 0;
          bind-address = "127.0.0.1";
          port = 3306;
        };
      };
    };
    systemd.services = {
      mysql = {
        after = [ "replicated-db-mariadb.mount" ];
        requires = [ "replicated-db-mariadb.mount" ];
      };
    };
  };
}
