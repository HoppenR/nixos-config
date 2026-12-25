{
  lib,
  config,
  net,
  ...
}:
let
  gateway = net.gatewayFor config.networking.hostName;
in
{
  imports = [
    ./network.nix
    ./nftables.nix
  ];

  options.lab.namespaces = lib.mkOption {
    default = { };
    type = lib.types.attrsOf (
      lib.types.submodule (
        { name, config, ... }:
        let
          ns = config;
          nsName = name;
        in
        {
          options = {
            enable = lib.mkOption {
              type = lib.types.bool;
              default = true;
              description = "Enable namespace ${name}";
            };
            uplink = lib.mkOption {
              type = lib.types.enum [
                "transit"
                "direct"
                "nat"
                "none"
              ];
              default = "transit";
              description = ''
                transit: router (bifrost). vlan-${name} and veth-${name} (to vrf-transit),
                forwarding on.
                direct: client. vlan-${name} only, default route and DNS via the VLAN's
                gateway, forwarding only for nat children.
                nat: egress through nat.via: veth uplink <-> nat-${name}, masqueraded out
                of the VLAN there. Nothing in nat.via is reachable (its input is drop).
                none: lo only.
              '';
            };
            parentDevice = lib.mkOption {
              type = lib.types.nullOr lib.types.str;
              default = null;
              example = "lan0";
              description = ''
                transit/direct: vlan-${name} (VLAN id net.${name}) is created on this device
                directly inside the namespace, as is transit's veth pair. They must not be
                networkd netdevs, or a networkd restart tries to recreate them and fails
                the parent link.
              '';
            };
            gatewayMac = lib.mkOption {
              type = lib.types.strMatching "([0-9a-fA-F]{2}:){5}[0-9a-fA-F]{2}";
              description = "transit: MAC of the transit gateway (veth-tr-${name})";
            };
            nat = {
              via = lib.mkOption {
                type = lib.types.nullOr lib.types.str;
                default = null;
                example = "guest";
                description = "nat: the direct namespace to egress through";
              };
              id = lib.mkOption {
                type = lib.types.ints.between 1 254;
                default = 1;
                description = "nat: unique per namespace, selects the veth subnet 10.254.<id>.0/30";
              };
              gateway = lib.mkOption {
                type = lib.types.str;
                readOnly = true;
                default = "10.254.${toString ns.nat.id}.1";
                description = "nat: address of nat-${name} in nat.via, this namespace's gateway";
              };
              address = lib.mkOption {
                type = lib.types.str;
                readOnly = true;
                default = "10.254.${toString ns.nat.id}.2";
                description = "nat: this namespace's address on its uplink";
              };
            };
            search = lib.mkOption {
              type = lib.types.bool;
              default = false;
              description = "Whether to include domain search in resolv.conf";
            };
            extraHosts = lib.mkOption {
              type = lib.types.lines;
              default = "";
              description = "Additional lines to append to this namespace's /etc/hosts";
            };

            fromHost = lib.mkOption {
              default = { };
              description = ''
                Host-namespace TCP services made reachable on 127.0.0.1:<port> inside this
                namespace (socket bound here, systemd-socket-proxyd in the host namespace).
                Only allowedUsers may connect; anything else gets a TCP reset.
              '';
              type = lib.types.attrsOf (
                lib.types.submodule (
                  { name, ... }:
                  {
                    options = {
                      port = lib.mkOption { type = lib.types.port; };
                      target = lib.mkOption {
                        type = lib.types.str;
                        example = "127.0.0.1:25";
                        description = "Address in the host namespace";
                      };
                      allowedUsers = lib.mkOption { type = lib.types.nonEmptyListOf lib.types.str; };
                      socketUnit = lib.mkOption {
                        type = lib.types.str;
                        readOnly = true;
                        default = "ns-${nsName}-host-${name}.socket";
                      };
                    };
                  }
                )
              );
            };
            toHost = lib.mkOption {
              default = { };
              description = ''
                Services on 127.0.0.1:<port> inside this namespace made reachable from
                outside it (socket in the host namespace, systemd-socket-proxyd here).
              '';
              type = lib.types.attrsOf (
                lib.types.submodule (
                  { name, config, ... }:
                  {
                    options = {
                      port = lib.mkOption {
                        type = lib.types.port;
                        description = "Port the service listens on (127.0.0.1, inside the namespace)";
                      };
                      listen = lib.mkOption {
                        description = "Host-side listener: exactly one of tcp or unix";
                        default.tcp = config.port;
                        defaultText = lib.literalExpression "{ tcp = port; }";
                        type = lib.types.attrTag {
                          tcp = lib.mkOption {
                            type = lib.types.port;
                            description = "127.0.0.1:<tcp> in the host namespace";
                          };
                          unix = lib.mkOption {
                            description = "A unix socket (root:<group> 0660), reachable from any namespace";
                            type = lib.types.submodule {
                              options = {
                                path = lib.mkOption { type = lib.types.strMatching "/.+"; };
                                group = lib.mkOption { type = lib.types.str; };
                              };
                            };
                          };
                        };
                      };
                      socketUnit = lib.mkOption {
                        type = lib.types.str;
                        readOnly = true;
                        default = "ns-${nsName}-expose-${name}.socket";
                      };
                    };
                  }
                )
              );
            };

            firewall = {
              tcp = lib.mkOption {
                type = lib.types.listOf lib.types.int;
                default = [ ];
              };
              udp = lib.mkOption {
                type = lib.types.listOf lib.types.int;
                default = [ ];
              };
              extraInputRules = lib.mkOption {
                type = lib.types.lines;
                default = "";
              };
              extraForwardRules = lib.mkOption {
                type = lib.types.lines;
                default = "";
              };
              extraOutputRules = lib.mkOption {
                type = lib.types.lines;
                default = "";
                description = "Rules in the namespace's output chain (e.g. which users may reach a loopback port)";
              };
              extraReversePathFilterRules = lib.mkOption {
                type = lib.types.lines;
                default = "";
              };
            };

            setupUnit = lib.mkOption {
              type = lib.types.str;
              readOnly = true;
              default = "setup-network@${name}.service";
              description = "Order after and require this for services in ns-${name}";
            };
            serviceConfig = lib.mkOption {
              type = lib.types.attrs;
              readOnly = true;
              default = {
                NetworkNamespacePath = "/run/netns/ns-${name}";
                BindReadOnlyPaths = [
                  "/etc/netns/ns-${name}/resolv.conf:/etc/resolv.conf"
                  "/etc/netns/ns-${name}/hosts:/etc/hosts"
                ];
                # the host's resolvers answer with the mgmt view; only their sockets are
                # hidden, as resolv.conf may point into /run/systemd/resolve
                InaccessiblePaths = [
                  "-/run/nscd"
                  "-/run/systemd/resolve/io.systemd.Resolve"
                ];
                # Go: only resolv.conf/hosts, never glibc NSS
                Environment = [ "GODEBUG=netdns=go" ];
              };
              description = "serviceConfig for a service in ns-${name} (namespace, resolv.conf/hosts, no host resolvers)";
            };
            pastaOptions = lib.mkOption {
              type = lib.types.listOf lib.types.str;
              readOnly = true;
              default = lib.optionals (ns.uplink == "direct") [
                "--no-map-gw"
                "--map-guest-addr"
                "none"
                "--interface"
                "vlan-${name}"
                "--outbound-if4"
                "vlan-${name}"
                "--outbound-if6"
                "vlan-${name}"
                # the default (first host nameserver) is unreachable when bound to vlan-${name}
                "--dns-host"
                (net.ip net.${name} gateway)
              ];
              description = "direct: pasta options for a podman container egressing via vlan-${name}";
            };
          };
        }
      )
    );
  };
}
