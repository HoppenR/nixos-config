{
  config,
  lib,
  ...
}:
{
  options.lab.postfix = {
    enable = lib.mkEnableOption "enable postfix lab configuration";
    port = lib.mkOption {
      type = lib.types.port;
      default = 25;
      readOnly = true;
    };
    namespaceClients = lib.mkOption {
      type = lib.types.attrsOf (lib.types.listOf lib.types.str);
      default = { };
      example = {
        guest = [ "joplin" ];
      };
      description = ''
        Users in lab.namespaces.<name> that may send mail: they get the
        fromHost.smtp bridge to postfix on 127.0.0.1:<port> there.
      '';
    };
  };

  config = lib.mkIf config.lab.postfix.enable {
    lab.namespaces = lib.mapAttrs (_: users: {
      fromHost.smtp = {
        inherit (config.lab.postfix) port;
        target = "127.0.0.1:${toString config.lab.postfix.port}";
        allowedUsers = users;
      };
    }) config.lab.postfix.namespaceClients;
    sops = {
      secrets = {
        "postfix-token".key = "postfix/token";
      };
      templates = {
        "postfix-password-map" = {
          owner = config.services.postfix.user;
          inherit (config.services.postfix) group;
          content = ''
            [smtp.protonmail.ch]:587 contact@${config.networking.domain}:${
              config.sops.placeholder."postfix-token"
            }
          '';
        };
      };
    };
    services = {
      postfix = {
        enable = true;
        settings.main = {
          inet_interfaces = lib.mkDefault "loopback-only";
          mynetworks = [ "127.0.0.0/8" ];

          # contain a compromised client: one envelope sender, few messages per hour
          smtpd_sender_restrictions = [
            "check_sender_access inline:{ contact@${config.networking.domain}=OK }"
            "reject"
          ];
          anvil_rate_time_unit = "3600s";
          smtpd_client_message_rate_limit = 30;
          smtpd_client_recipient_rate_limit = 60;
          smtpd_recipient_limit = 20;
          # the default ($mynetworks) would exempt every client here
          smtpd_client_event_limit_exceptions = "";

          mailbox_size_limit = 51200000;
          message_size_limit = 51200000;
          relayhost = [ "[smtp.protonmail.ch]:587" ];
          smtp_generic_maps = "inline:{ { root@${config.networking.hostName} = contact@${config.networking.domain} } }";
          smtp_sasl_auth_enable = "yes";
          smtp_sasl_password_maps = "texthash:${config.sops.templates.postfix-password-map.path}";
          smtp_sasl_security_options = "noanonymous";
          smtp_tls_loglevel = "1";
          smtp_tls_note_starttls_offer = "yes";
          smtp_tls_security_level = "encrypt";
          smtp_tls_wrappermode = "no";
        };
      };
    };
    systemd.services = {
      postfix = {
        restartTriggers = [
          config.sops.templates."postfix-password-map".path
        ];
      };
    };
  };
}
