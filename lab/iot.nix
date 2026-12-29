# The IoT VLAN on the router: devices get a fixed address and nothing else. No
# internet, no mgmt or guest; only the controllers may connect to them.
{
  config,
  lib,
  pkgs,
  devices,
  inventory,
  topology,
  net,
  relations,
  ...
}:
let
  cfg = config.lab.iot;
  rel = relations.iot;
  ns = config.lab.namespaces.iot;
  hostName = config.networking.hostName;
  site = inventory.${hostName}.topology;
  top = topology.${site};
  gateway = net.ip net.iot hostName;
  subnet = net.subnet net.iot top;
  deviceIp = d: "${top.ipBase}.${toString net.iot}.${toString d.id}";
  controllers = lib.concatMapStringsSep ", " (h: net.ip net.mgmt h) rel.clients;
  # each device only on its own ports; ping to all: ESPHome's device builder uses it to
  # show whether a device is online
  controllersToDevices = iif: oif: ''
    ${lib.concatStrings (
      lib.mapAttrsToList (
        _: d:
        lib.optionalString (d.ports != [ ]) ''
          iifname "${iif}" oifname "${oif}" ip saddr { ${controllers} } ip daddr ${deviceIp d} tcp dport { ${
            lib.concatMapStringsSep ", " toString d.ports
          } } accept
        ''
      ) cfg.devices
    )}
    iifname "${iif}" oifname "${oif}" ip saddr { ${controllers} } ip daddr ${subnet} icmp type echo-request accept
  '';

  dnsmasqConf = pkgs.writeText "dnsmasq-iot.conf" ''
    port=0
    interface=vlan-iot
    bind-interfaces
    dhcp-authoritative
    dhcp-leasefile=/var/lib/dnsmasq-iot/dnsmasq.leases
    # fixed addresses for declared devices; a small pool for new ones, so their
    # MAC shows up in the log
    dhcp-range=${top.ipBase}.${toString net.iot}.0,static,24h
    dhcp-range=${top.ipBase}.${toString net.iot}.200,${top.ipBase}.${toString net.iot}.249,1h
    ${lib.concatStrings (
      lib.mapAttrsToList (name: d: ''
        dhcp-host=${d.mac},${deviceIp d},${name}
      '') cfg.devices
    )}
    # a router for replies to the controllers; nothing else is forwarded
    dhcp-option=option:router,${gateway}
  '';
in
{
  options.lab.iot = {
    enable = lib.mkEnableOption "the IoT VLAN on the router";
    devices = lib.mkOption {
      readOnly = true;
      default = lib.filterAttrs (_: d: d.topology == site) devices;
      defaultText = lib.literalMD "the devices in `devices/` of this host's topology";
      description = "IoT devices: fixed address <ipBase>.<iot>.<id>, DNS <name>.iot.<domain> for mgmt";
      type = lib.types.attrsOf (
        lib.types.submodule (
          { config, ... }:
          {
            options = {
              topology = lib.mkOption { type = lib.types.str; };
              mac = lib.mkOption { type = lib.types.strMatching "([0-9a-f]{2}:){5}[0-9a-f]{2}"; };
              id = lib.mkOption {
                type = lib.types.ints.between 2 199;
                description = "Last octet (200-249 is the pool for undeclared devices)";
              };
              esphome = lib.mkOption {
                type = lib.types.nullOr lib.types.path;
                default = null;
                description = "The device's ESPHome config (devices/<name>/esphome.yaml)";
              };
              ports = lib.mkOption {
                type = lib.types.listOf lib.types.port;
                default = lib.optionals (config.esphome != null) [
                  6053 # ESPHome native API
                  3232 # ESP32 OTA
                ];
                defaultText = lib.literalMD "the ESPHome ports for ESPHome devices, else none";
                description = "TCP ports the controllers may connect to on this device";
              };
            };
          }
        )
      );
    };
  };

  config = lib.mkIf cfg.enable {
    assertions = [
      {
        assertion =
          let
            ids = lib.mapAttrsToList (_: d: d.id) cfg.devices;
          in
          lib.length ids == lib.length (lib.unique ids);
        message = "lab.iot.devices: ids must be unique";
      }
      {
        assertion = rel.isHost;
        message = "lab.iot: enable it on the iot relation's host (lab/relations.nix)";
      }
    ];

    lab.namespaces.iot.firewall = {
      extraInputRules = ''
        iifname "vlan-iot" udp dport 67 accept
      '';
      extraForwardRules = lib.optionalString (rel.clients != [ ]) (
        controllersToDevices "veth-iot" "vlan-iot"
      );
    };

    networking.firewall.extraForwardRules = lib.optionalString (rel.clients != [ ]) (
      controllersToDevices "vrf-transit" "veth-tr-iot"
    );

    services.adguardhome.settings.filtering.rewrites = lib.mapAttrsToList (name: d: {
      domain = "${name}.iot.${config.networking.domain}";
      answer = deviceIp d;
      enabled = true;
    }) cfg.devices;

    # dnsmasq writes leases after dropping to its user
    systemd.tmpfiles.rules = [ "d /var/lib/dnsmasq-iot 0750 dnsmasq dnsmasq - -" ];
    systemd.services.dnsmasq-iot = {
      description = "dnsmasq for the IoT VLAN";
      wantedBy = [ "multi-user.target" ];
      after = [ ns.setupUnit ];
      requires = [ ns.setupUnit ];
      restartTriggers = [ dnsmasqConf ];
      serviceConfig = ns.serviceConfig // {
        ExecStart = "${pkgs.dnsmasq}/bin/dnsmasq --keep-in-foreground --conf-file=${dnsmasqConf} --user=dnsmasq --group=dnsmasq --pid-file=";
        Restart = "on-failure";
      };
    };
  };
}
