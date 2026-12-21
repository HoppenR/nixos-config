# The IoT VLAN on the router: devices get a fixed address and nothing else. No
# internet, no mgmt or guest; only the controllers may connect to them.
{
  config,
  lib,
  pkgs,
  inventory,
  topology,
  net,
  ...
}:
let
  cfg = config.lab.iot;
  ns = config.lab.namespaces.iot;
  hostName = config.networking.hostName;
  top = topology.${inventory.${hostName}.topology};
  gateway = net.ip net.iot hostName;
  subnet = net.subnet net.iot top;
  deviceIp = d: "${top.ipBase}.${toString net.iot}.${toString d.id}";
  controllers = lib.concatMapStringsSep ", " (h: net.ip net.mgmt h) cfg.controllers;
  ports = lib.concatMapStringsSep ", " toString cfg.controllerPorts;
  # ping: ESPHome's device builder uses it to show whether a device is online
  controllersToDevices = iif: oif: ''
    iifname "${iif}" oifname "${oif}" ip saddr { ${controllers} } ip daddr ${subnet} tcp dport { ${ports} } accept
    iifname "${iif}" oifname "${oif}" ip saddr { ${controllers} } ip daddr ${subnet} icmp type echo-request accept
  '';

  dnsmasqConf = pkgs.writeText "dnsmasq-iot.conf" ''
    interface=vlan-iot
    bind-interfaces
    no-resolv
    no-hosts
    no-poll
    domain-needed
    domain=iot.${config.networking.domain}
    local=/iot.${config.networking.domain}/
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
    dhcp-option=option:dns-server,${gateway}
  '';
in
{
  options.lab.iot = {
    enable = lib.mkEnableOption "the IoT VLAN on the router";
    devices = lib.mkOption {
      default = { };
      description = "IoT devices: fixed address <ipBase>.<iot>.<id>, DNS <name>.iot.<domain> for mgmt";
      type = lib.types.attrsOf (
        lib.types.submodule {
          options = {
            mac = lib.mkOption { type = lib.types.strMatching "([0-9a-f]{2}:){5}[0-9a-f]{2}"; };
            id = lib.mkOption {
              type = lib.types.ints.between 2 199;
              description = "Last octet (200-249 is the pool for undeclared devices)";
            };
          };
        }
      );
    };
    controllers = lib.mkOption {
      type = lib.types.listOf lib.types.str;
      default = [ ];
      example = [ "skadi" ];
      description = "Hosts whose mgmt address may connect to the devices";
    };
    controllerPorts = lib.mkOption {
      type = lib.types.listOf lib.types.port;
      default = [
        6053 # ESPHome native API
        3232 # ESP32 OTA
      ];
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
    ];

    lab.namespaces.iot.firewall = {
      extraInputRules = ''
        iifname "vlan-iot" udp dport { 53, 67 } accept
        iifname "vlan-iot" tcp dport 53 accept
      '';
      extraForwardRules = lib.optionalString (cfg.controllers != [ ]) (
        controllersToDevices "veth-iot" "vlan-iot"
      );
    };

    networking.firewall.extraForwardRules = lib.mkMerge [
      # before the general transit -> wan0 accept
      (lib.mkBefore ''
        iifname "vrf-transit" oifname "wan0" ip saddr ${subnet} drop
      '')
      (lib.optionalString (cfg.controllers != [ ]) (controllersToDevices "vrf-transit" "veth-tr-iot"))
    ];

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
