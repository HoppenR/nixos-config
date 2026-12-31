# Resolves data/relations.nix at this host's site: host and clients as host names, and
# whether this host takes part. A relation is inactive where its host role is missing.
{
  config,
  lib,
  site,
  hostsWith,
  ...
}:
let
  relations = import ../data/relations.nix;

  hostName = config.networking.hostName;
  resolve =
    _: rel:
    let
      hosts = hostsWith site.name rel.host;
      host = lib.head (hosts ++ [ null ]);
      clients = lib.concatMap (hostsWith site.name) rel.clients;
    in
    rec {
      inherit host clients;
      isHost = host != null && hostName == host;
      isClient = host != null && lib.elem hostName clients;
      isActive = isHost || isClient;
    };
in
{
  config = {
    _module.args.relations = lib.mapAttrs resolve relations;
    assertions = lib.mapAttrsToList (name: rel: {
      assertion = lib.length (hostsWith site.name rel.host) <= 1;
      message = "relation ${name}: more than one ${rel.host} at site ${site.name}";
    }) relations;
  };
}
