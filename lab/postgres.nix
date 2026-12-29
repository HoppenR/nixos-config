{
  lib,
  config,
  pkgs,
  ...
}:
let
  cfg = config.lab.postgres;
  secretName = role: "postgresql-${role}-password";
in
{
  options.lab.postgres = {
    enable = lib.mkEnableOption "enable postgres lab configuration";
    clients = lib.mkOption {
      type = lib.types.listOf lib.types.str;
      default = [ ];
      description = ''
        Roles that authenticate with scram-sha-256 over the unix socket.
        Each role may only connect to the database of the same name; every
        other socket or TCP connection is rejected (except peer-authenticated
        `postgres`). The password is read from the sops key
        `postgresql/<role>-password` and exposed as the sops secret
        `postgresql-<role>-password` (owned by postgres, for use in
        templates or LoadCredential).
      '';
    };
  };

  config = lib.mkIf cfg.enable {
    lab.pins.postgresql = {
      current = lib.versions.major config.services.postgresql.package.version;
      latest = lib.versions.major pkgs.postgresql.version;
      update = "major upgrade with pg_upgrade";
    };

    assertions = [
      {
        assertion = lib.all (u: lib.elem u.name cfg.clients) config.services.postgresql.ensureUsers;
        message = ''
          Every services.postgresql.ensureUsers role must be listed in
          lab.postgres.clients, otherwise pg_hba.conf rejects it.
        '';
      }
    ];

    sops.secrets = lib.listToAttrs (
      map (
        role:
        lib.nameValuePair (secretName role) {
          key = "postgresql/${role}-password";
          owner = "postgres";
          group = "postgres";
          restartUnits = [ "postgresql-setup.service" ];
        }
      ) cfg.clients
    );

    services = {
      postgresql = {
        enable = true;
        package = pkgs.postgresql_18;
        dataDir = "/replicated/db/postgres";
        initdbArgs = [ "--data-checksums" ];
        settings = {
          full_page_writes = "off";
          password_encryption = "scram-sha-256";
          port = 5432;
        };

        authentication = lib.mkForce ''
          # TYPE  DATABASE  USER      ADDRESS    METHOD
          local   all       postgres             peer map=postgres
          ${lib.concatMapStrings (role: "local   ${role}  ${role}  scram-sha-256\n") cfg.clients}
          local   all       all                  reject
          host    all       all       0.0.0.0/0  reject
          host    all       all       ::/0       reject
        '';
      };
    };

    systemd.services = {
      postgresql = {
        after = [ "replicated-db-postgres.mount" ];
        requires = [ "replicated-db-postgres.mount" ];
      };

      postgresql-setup.script = lib.mkAfter (
        lib.concatMapStrings (role: ''
          psql -d postgres -v ON_ERROR_STOP=1 <<'EOF'
          \set pw `cat ${config.sops.secrets.${secretName role}.path}`
          ALTER ROLE "${role}" PASSWORD :'pw';
          EOF
        '') cfg.clients
      );
    };
  };
}
