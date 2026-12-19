{
  lib,
  config,
  pkgs,
  utils,
  net,
  writeZsh,
  ...
}:
let
  h = import ./lib.nix { inherit lib pkgs; } config.lab.namespaces;
  inherit (h) ip sysctl;
  hostName = config.networking.hostName;
  gateway = net.gatewayFor hostName;
  proxyd = "${config.systemd.package}/lib/systemd/systemd-socket-proxyd";
  proxydHardening = {
    DynamicUser = true;
    PrivateTmp = true;
    PrivateDevices = true;
    ProtectSystem = "strict";
    ProtectHome = true;
    NoNewPrivileges = true;
    CapabilityBoundingSet = "";
    RestrictAddressFamilies = [
      "AF_INET"
      "AF_INET6"
      "AF_UNIX"
    ];
  };
  oneshot = ExecStart: {
    Type = "oneshot";
    RemainAfterExit = true;
    inherit ExecStart;
  };

  # setup-network@<name>, runs inside the namespace
  setupScript =
    name: ns:
    writeZsh "setup-network-${name}" (
      {
        # icmp ratelimit 0: without upstream IPv6, throttled "unreachable"s to our
        # clients stall dual-stack connects for seconds before IPv4 fallback
        transit = ''
          ${sysctl} -w net.ipv4.ip_forward=1
          ${sysctl} -w net.ipv6.icmp.ratelimit=0
          ${ip} link set lo up
          ${ip} link set vlan-${name} up
          ${ip} addr replace ${net.ip net.${name} hostName}/24 dev vlan-${name}
          # nodad: static address; a tentative one can't be bound (sshd in ns-mgmt)
          ${ip} addr replace ${net.ip6 net.${name} hostName}/64 dev vlan-${name} nodad
          ${ip} neighbor replace 172.26.${toString net.${name}}.1 lladdr "${ns.gatewayMac}" dev veth-${name}
          ${sysctl} -w net.ipv4.conf.vlan-${name}.forwarding=1
          ${sysctl} -w net.ipv4.conf.vlan-${name}.rp_filter=1
          ${ip} link set veth-${name} up
          ${ip} addr replace 172.26.${toString net.${name}}.2/30 dev veth-${name}
          ${ip} route replace default via 172.26.${toString net.${name}}.1
          ${sysctl} -w net.ipv4.conf.veth-${name}.forwarding=1
          ${sysctl} -w net.ipv4.conf.veth-${name}.rp_filter=1
        '';
        # forwarding only for nat children (nftables' forward chain restricts it)
        direct = ''
          set -e
          ${sysctl} -w net.ipv4.ip_forward=${if h.natChildren name != { } then "1" else "0"}
          ${sysctl} -w net.ipv6.conf.all.forwarding=0
          ${ip} link set lo up
          ${ip} link set vlan-${name} up
          ${ip} addr replace ${net.ip net.${name} hostName}/24 dev vlan-${name}
          ${ip} addr replace ${net.ip6 net.${name} hostName}/64 dev vlan-${name} nodad
          ${sysctl} -w net.ipv4.conf.vlan-${name}.rp_filter=1
          ${ip} route replace default via ${net.ip net.${name} gateway} dev vlan-${name} onlink
          ${ip} -6 route replace default via ${net.ip6 net.${name} gateway} dev vlan-${name} onlink
        '';
        nat = ''
          set -e
          ${sysctl} -w net.ipv4.ip_forward=0
          ${sysctl} -w net.ipv6.conf.all.forwarding=0
          ${ip} link set lo up
          ${ip} link set uplink up
          ${ip} addr replace ${h.natSubnet ns}.2/30 dev uplink
          ${ip} route replace default via ${h.natSubnet ns}.1 dev uplink
        '';
        none = ''
          set -e
          ${sysctl} -w net.ipv4.ip_forward=0
          ${sysctl} -w net.ipv6.conf.all.forwarding=0
          ${ip} link set lo up
        '';
      }
      .${ns.uplink}
    );

  # move-netdev@<name>, runs in the host namespace: creates the uplink devices
  moveNetdevUnit =
    name: ns:
    let
      # '-' in a unit name means '/': br-lan must become br\x2dlan
      parentUnit = "${utils.escapeSystemdPath "/sys/subsystem/net/devices/${ns.parentDevice}"}.device";
      netns = "netns@${name}.service";
      vlanDeps = {
        after = [
          netns
          parentUnit
        ];
        requires = [ netns ];
        bindsTo = [ parentUnit ];
      };
    in
    {
      transit = vlanDeps;
      direct = vlanDeps;
      nat = {
        after = [
          netns
          "setup-network@${ns.nat.via}.service"
        ];
        requires = [
          netns
          "setup-network@${ns.nat.via}.service"
        ];
        # the parent end disappears with the parent namespace
        bindsTo = [ "netns@${ns.nat.via}.service" ];
      };
      none = {
        after = [ netns ];
        requires = [ netns ];
      };
    }
    .${ns.uplink}
    // {
      serviceConfig = oneshot (
        if ns.uplink == "none" then
          "${pkgs.coreutils}/bin/true"
        else
          writeZsh "move-netdev-${name}.zsh" (
            # veth: uplink here, nat-<name> in nat.via
            if ns.uplink == "nat" then
              ''
                set -e
                if ! ${ip} -n ns-${name} link show uplink >/dev/null 2>&1; then
                  ${ip} link add uplink netns ns-${name} type veth peer name nat-${name} netns ns-${ns.nat.via}
                fi
                ${ip} -n ns-${ns.nat.via} addr replace ${h.natSubnet ns}.1/30 dev nat-${name}
                ${ip} -n ns-${ns.nat.via} link set nat-${name} up
              ''
            # vlan-<name> created inside the namespace. loose_binding: it can come up
            # before networkd raises the parent (else ENETDOWN), and a parent bounce
            # doesn't down it and flush the namespace's routes.
            else
              ''
                set -e
                if ${ip} -n ns-${name} link show vlan-${name} >/dev/null 2>&1; then
                  ${ip} -n ns-${name} link set vlan-${name} type vlan loose_binding on
                else
                  ${ip} link add link ${ns.parentDevice} name vlan-${name} \
                    netns ns-${name} type vlan id ${toString net.${name}} loose_binding on
                fi
              ''
              # veth-<name> here, veth-tr-<name> in the host (configured by networkd)
              + lib.optionalString (ns.uplink == "transit") ''
                if ! ${ip} -n ns-${name} link show veth-${name} >/dev/null 2>&1; then
                  # a leftover host end would block re-creating the pair
                  ${ip} link del veth-tr-${name} 2>/dev/null || true
                  ${ip} link add veth-${name} netns ns-${name} type veth peer name veth-tr-${name}
                fi
              ''
          )
      );
    };

  unitName = lib.removeSuffix ".socket";
  fromHost = lib.concatMapAttrs (
    name: ns:
    lib.mapAttrs' (_: s: lib.nameValuePair (unitName s.socketUnit) (s // { ns = name; })) ns.fromHost
  ) h.enabled;
  toHost = lib.concatMapAttrs (
    name: ns:
    lib.mapAttrs' (_: s: lib.nameValuePair (unitName s.socketUnit) (s // { ns = name; })) ns.toHost
  ) h.enabled;
in
{
  config = {
    assertions =
      lib.mapAttrsToList
        (name: ns: {
          assertion = ns.parentDevice != null;
          message = "lab.namespaces.${name}: uplink = ${ns.uplink} requires parentDevice";
        })
        (
          h.byUplink [
            "direct"
            "transit"
          ]
        )
      ++ lib.concatLists (
        lib.mapAttrsToList (name: ns: [
          {
            assertion = ns.nat.via != null && (h.enabled.${ns.nat.via}.uplink or null) == "direct";
            message = "lab.namespaces.${name}: uplink = nat requires nat.via to be an enabled direct namespace";
          }
          {
            assertion = lib.stringLength "nat-${name}" <= 15;
            message = "lab.namespaces.${name}: name too long for the interface nat-${name} (max 15 chars)";
          }
          {
            assertion =
              lib.length (lib.filter (o: o.nat.id == ns.nat.id) (lib.attrValues (h.byUplink [ "nat" ]))) == 1;
            message = "lab.namespaces.${name}: nat.id ${toString ns.nat.id} is not unique";
          }
        ]) (h.byUplink [ "nat" ])
      );

    environment.etc = lib.concatMapAttrs (name: ns: {
      "netns/ns-${name}/hosts".text = ''
        127.0.0.1 localhost
        ::1 localhost
        127.0.0.2 ${lib.optionalString ns.search "${hostName}.${config.networking.domain} "}${hostName}
        ${ns.extraHosts}
      '';
      "netns/ns-${name}/resolv.conf".text =
        let
          search = lib.optionalString ns.search "search ${config.networking.domain}";
        in
        {
          transit = ''
            nameserver 127.0.0.1
            nameserver ::1
            nameserver ${net.ip net.${name} hostName}
            nameserver ${net.ip6 net.${name} hostName}
            ${search}
            options edns0 trust-ad
          '';
          direct = ''
            nameserver ${net.ip net.${name} gateway}
            nameserver ${net.ip6 net.${name} gateway}
            ${search}
            options edns0 trust-ad
          '';
          # the parent VLAN's resolver through the NAT (IPv4 only)
          nat = ''
            nameserver ${net.ip net.${ns.nat.via} gateway}
            options edns0 trust-ad
          '';
          none = ''
            # ns-${name} has no uplink and no resolver
            options edns0
          '';
        }
        .${ns.uplink};
    }) h.enabled;

    systemd = {
      targets.multi-user.wants = map (name: "setup-network@${name}.service") (lib.attrNames h.enabled);
      services = {
        "netns@" = {
          before = [ "network.target" ];
          serviceConfig = oneshot "${ip} netns add ns-%i" // {
            ExecStop = "${ip} netns del ns-%i";
          };
        };
        "setup-network@" = {
          after = [ "move-netdev@%i.service" ];
          requires = [ "move-netdev@%i.service" ];
          serviceConfig =
            oneshot "${writeZsh "setup-netdevs-ns" ''
              ${lib.concatStrings (
                lib.mapAttrsToList (name: ns: ''
                  if [[ "$1" == "${name}" ]]; then
                    exec ${setupScript name ns}
                  fi
                '') h.enabled
              )}
              exit 1
            ''} %i"
            // {
              NetworkNamespacePath = "/run/netns/ns-%i";
            };
        };
      }
      // lib.mapAttrs' (
        name: ns: lib.nameValuePair "move-netdev@${name}" (moveNetdevUnit name ns)
      ) h.enabled
      // lib.mapAttrs (unit: s: {
        description = "Proxy into the host namespace for ${unit} (${s.target})";
        after = [ s.socketUnit ];
        requires = [ s.socketUnit ];
        serviceConfig = proxydHardening // {
          ExecStart = "${proxyd} ${s.target}";
        };
      }) fromHost
      // lib.mapAttrs (unit: s: {
        description = "Proxy into ns-${s.ns} for ${unit} (127.0.0.1:${toString s.port})";
        after = [
          s.socketUnit
          "setup-network@${s.ns}.service"
        ];
        requires = [
          s.socketUnit
          "setup-network@${s.ns}.service"
        ];
        serviceConfig = proxydHardening // {
          NetworkNamespacePath = h.nsPath s.ns;
          ExecStart = "${proxyd} 127.0.0.1:${toString s.port}";
        };
      }) toHost;

      sockets =
        # bound inside the namespace, so ordered after its lo is up: no default
        # dependencies (they would cycle via sockets.target -> basic.target)
        lib.mapAttrs (unit: s: {
          description = "${unit}: 127.0.0.1:${toString s.port} in ns-${s.ns}";
          wantedBy = [ "multi-user.target" ];
          before = [
            "multi-user.target"
            "shutdown.target"
          ];
          conflicts = [ "shutdown.target" ];
          after = [ "setup-network@${s.ns}.service" ];
          requires = [ "setup-network@${s.ns}.service" ];
          bindsTo = [ "netns@${s.ns}.service" ];
          unitConfig.DefaultDependencies = false;
          socketConfig = {
            ListenStream = "127.0.0.1:${toString s.port}";
            NetworkNamespacePath = h.nsPath s.ns;
          };
        }) fromHost
        // lib.mapAttrs (
          unit: s:
          if s.listen ? unix then
            {
              description = "${unit}: ${s.listen.unix.path} -> ns-${s.ns} 127.0.0.1:${toString s.port}";
              wantedBy = [ "sockets.target" ];
              socketConfig = {
                ListenStream = s.listen.unix.path;
                SocketUser = "root";
                SocketGroup = s.listen.unix.group;
                SocketMode = "0660";
                DirectoryMode = "0755";
                RemoveOnStop = true;
              };
            }
          else
            {
              description = "${unit}: 127.0.0.1:${toString s.listen.tcp} -> ns-${s.ns} 127.0.0.1:${toString s.port}";
              wantedBy = [ "sockets.target" ];
              socketConfig.ListenStream = "127.0.0.1:${toString s.listen.tcp}";
            }
        ) toHost;
    };
  };
}
