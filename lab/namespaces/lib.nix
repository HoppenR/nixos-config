{ lib, pkgs }:
namespaces: rec {
  ip = "${pkgs.iproute2}/bin/ip";
  sysctl = "${pkgs.procps}/bin/sysctl";
  enabled = lib.filterAttrs (_: ns: ns.enable) namespaces;
  byUplink = uplinks: lib.filterAttrs (_: ns: lib.elem ns.uplink uplinks) enabled;
  # nat namespaces egressing through the direct namespace `via`
  natChildren = via: lib.filterAttrs (_: ns: ns.nat.via == via) (byUplink [ "nat" ]);
  natSubnet = ns: "10.254.${toString ns.nat.id}";
  nsPath = name: "/run/netns/ns-${name}";
}
