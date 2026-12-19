# The router's side of the client's lab.endpoints: DNS records for every site, and
# the route from mgmt to caddy-public on the client's public VLAN address.
{
  inputs,
  lib,
  config,
  relations,
  inventory,
  topology,
  net,
  ...
}:
let
  rel = relations.endpoints;
  top = topology.${inventory.${config.networking.hostName}.topology};
  client = lib.head rel.clients;
  endpoints = inputs.self.nixosConfigurations.${client}.config.lab.endpoints;
  ns = endpoints.public.namespace;
  public4 = net.ip net.${ns} client;
  public6 = net.ip6 net.${ns} client;
  # IPv4 only: transit has no IPv6
  mgmtToPublic = iif: oif: ''
    iifname "${iif}" oifname "${oif}" ip saddr ${net.subnet net.mgmt top} ip daddr ${public4} tcp dport { 80, 443 } accept
    iifname "${iif}" oifname "${oif}" ip saddr ${net.subnet net.mgmt top} ip daddr ${public4} udp dport 443 accept
  '';
in
{
  config = lib.mkIf (rel.isActive && rel.isHost) {
    assertions = [
      { assertion = builtins.length rel.clients == 1; }
      {
        assertion = endpoints.publicHostnames != [ ] -> endpoints.public.listenOnVlan;
        message = "lab.endpoints on ${client}: public sites are routed to its VLAN address, set public.listenOnVlan";
      }
    ];

    networking.firewall.extraForwardRules = mgmtToPublic "vrf-transit" "veth-tr-${ns}";
    lab.namespaces.${ns}.firewall.extraForwardRules = mgmtToPublic "veth-${ns}" "vlan-${ns}";

    # mgmt clients: public sites A only (the route is IPv4 only); AAAA/HTTPS get
    # an empty answer
    services.adguardhome.settings.filtering.rewrites =
      map (n: {
        domain = n;
        answer = public4;
        enabled = true;
      }) endpoints.publicHostnames
      ++ lib.concatMap (n: [
        {
          domain = n;
          answer = net.ip net.mgmt client;
          enabled = true;
        }
        {
          domain = n;
          answer = net.ip6 net.mgmt client;
          enabled = true;
        }
      ]) endpoints.internalHostnames;

    # guest clients: public sites only, directly on the VLAN
    services.dnsmasq.settings = lib.mkIf config.lab.dnsmasq.enable {
      host-record = map (n: "${n},${public4},${public6}") endpoints.publicHostnames;
      # Our own HTTPS record (1 . alpn="h3,h2"): the upstream one carries
      # Cloudflare's ECH config, which caddy-public can't use
      dns-rr = map (n: "${n},65,00010000010006026833026832") endpoints.publicHostnames;
    };
  };
}
