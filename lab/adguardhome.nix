{
  lib,
  config,
  pkgs,
  relations,
  inventory,
  topology,
  net,
  ...
}:
let
  rel = relations.adguardhome;
  machine = inventory.${config.networking.hostName};
  top = topology.${machine.topology};
  client = lib.head rel.clients;
  # substituted at service start, so the hash never enters the nix store
  adminPasswordHashPlaceholder = "@ADMIN_PASSWORD_HASH@";
  # public; the key is in sops (adguardhome/key)
  certificate = ../keys/adguardhome-certificate.crt;
in
{
  config = lib.mkIf rel.isActive (
    lib.mkMerge [
      {
        assertions = [
          { assertion = builtins.length rel.clients == 1; }
        ];
      }
      (lib.mkIf rel.isClient {
        lab.endpoints.sites = {
          "adguardhome" = {
            exposure = "internal";
            caddyConfig = ''
              reverse_proxy https://[${net.ip6 net.mgmt rel.host}]:443 {
                transport http {
                  tls_server_name adguardhome.${config.networking.domain}
                  tls_trusted_ca_certs ${certificate}
                }
              }
            '';
          };
        };
      })
      (lib.mkIf rel.isHost {
        lab.namespaces = {
          mgmt.firewall = {
            tcp = [
              53 # DNS
            ];
            udp = [
              53 # DNS
              67 # DHCPv4
              547 # DHCPv6
            ];
            extraInputRules = ''
              ip6 saddr ${net.ip6 net.mgmt client} tcp dport 443 accept
            '';
          };
        };
        sops.secrets = {
          "adguardhome-key".key = "adguardhome/key";
          "adguardhome-admin-password-hash" = {
            key = "adguardhome/admin-password-hash";
            restartUnits = [ "adguardhome.service" ];
          };
        };
        systemd.services = {
          adguardhome = {
            after = [ "setup-network@mgmt.service" ];
            requires = [ "setup-network@mgmt.service" ];
            serviceConfig = {
              BindPaths = [
                "/etc/netns/ns-mgmt/hosts:/etc/hosts"
                "/etc/netns/ns-mgmt/resolv.conf:/etc/resolv.conf"
              ];
              NetworkNamespacePath = "/run/netns/ns-mgmt";
              LoadCredential = [
                "cert:${certificate}"
                "key:${config.sops.secrets."adguardhome-key".path}"
                "admin-password-hash:${config.sops.secrets."adguardhome-admin-password-hash".path}"
              ];
            };
            # runs after the module copies the generated config into the state dir
            preStart = lib.mkAfter ''
              ${lib.getExe pkgs.replace-secret} \
                '${adminPasswordHashPlaceholder}' \
                "$CREDENTIALS_DIRECTORY/admin-password-hash" \
                "$STATE_DIRECTORY/AdGuardHome.yaml"
            '';
          };
        };
        services.adguardhome = {
          enable = true;
          mutableSettings = false;
          openFirewall = false;
          settings = {
            auth_attempts = 5;
            block_auth_min = 15;
            # plain-HTTP UI on a random port: it's used via tls.port_https
            http.address = "[${net.ip6 net.mgmt config.networking.hostName}]:0";
            users = [
              {
                name = "admin";
                password = adminPasswordHashPlaceholder;
              }
            ];
            dhcp = {
              enabled = true;
              interface_name = "vlan-mgmt";
              local_domain_name = config.networking.domain;
              dhcpv4 = {
                gateway_ip = net.ip net.mgmt config.networking.hostName;
                subnet_mask = "255.255.255.0";
                range_start = "${top.ipBase}.${toString net.mgmt}.127";
                range_end = "${top.ipBase}.${toString net.mgmt}.254";
                lease_duration = 86400;
              };
              dhcpv6 = {
                ra_slaac_only = false;
                ra_allow_slaac = false;
              };
            };
            dns = {
              allowed_clients = [
                "127.0.0.1"
                "::1"
                (net.subnet net.mgmt top)
                (net.subnet6 net.mgmt top)
              ];
              bind_hosts = [
                "127.0.0.1"
                "::1"
                (net.ip net.mgmt config.networking.hostName)
                (net.ip6 net.mgmt config.networking.hostName)
              ];
              bootstrap_dns = [ "9.9.9.9" ];
              cache_optimistic = true;
              clients = {
                runtime_sources = {
                  hosts = true;
                  rdns = true;
                };
              };
              enable_dnssec = true;
              hostsfile_enabled = true;
              use_private_ptr_resolvers = false;
              port = 53;
              private_networks = [
                "127.0.0.1/8"
                "::1/128"
                (net.subnet net.mgmt top)
                (net.subnet6 net.mgmt top)
              ];
              upstream_dns = [
                "quic://dns.quad9.net"
                "https://dns.quad9.net/dns-query"
              ];
              # first answer wins: one stalled upstream mustn't hold queries until
              # the timeout
              upstream_mode = "parallel";
              upstream_timeout = "3s";
              # the default (20 q/s per /24) silently drops the whole LAN's page-load
              # bursts; only allowed_clients can query anyway
              ratelimit = 0;
            };
            filtering = {
              rewrites =
                # Prevent leaking the 127.0.0.2 entry in /etc/hosts
                [
                  {
                    domain = "${config.networking.hostName}.${config.networking.domain}";
                    answer = net.ip net.mgmt config.networking.hostName;
                    enabled = true;
                  }
                  {
                    domain = "${config.networking.hostName}.${config.networking.domain}";
                    answer = net.ip6 net.mgmt config.networking.hostName;
                    enabled = true;
                  }
                  {
                    domain = "${config.networking.hostName}";
                    answer = net.ip net.mgmt config.networking.hostName;
                    enabled = true;
                  }
                  {
                    domain = "${config.networking.hostName}";
                    answer = net.ip6 net.mgmt config.networking.hostName;
                    enabled = true;
                  }
                ];
            };
            tls = {
              enabled = true;
              server_name = "adguardhome.${config.networking.domain}";
              force_https = true;
              certificate_path = "/run/credentials/adguardhome.service/cert";
              private_key_path = "/run/credentials/adguardhome.service/key";
              strict_sni_check = true;
            };
          };
        };
      })
    ]
  );
}
