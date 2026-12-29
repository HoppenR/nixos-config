{
  config,
  lib,
  ...
}:
let
  inherit (lib) mkOption types;
  behind = lib.filterAttrs (
    _: p: p.latest != null && p.hold == null && lib.versionOlder p.current p.latest
  ) config.lab.pins;
in
{
  options.lab.pins = mkOption {
    default = { };
    description = ''
      Versions pinned on purpose, declared where they are used. `nix run .#pins` reports
      all of them (online: registries, GitHub); builds warn and `nix flake check` fails when
      a pin with `latest` falls behind without a `hold`.
    '';
    type = types.attrsOf (
      types.submodule {
        options = {
          current = mkOption {
            type = types.str;
            description = "What is deployed: a version, or a digest for `oci`";
          };
          latest = mkOption {
            type = types.nullOr types.str;
            default = null;
            description = "What nixpkgs offers, compared offline (null: checked online)";
          };
          oci = mkOption {
            type = types.nullOr types.str;
            default = null;
            example = "ghcr.io/owner/image";
            description = "Container repository: `current` is a digest, compared with `tag`";
          };
          tag = mkOption {
            type = types.str;
            default = "latest";
            description = "The tag an `oci` pin follows";
          };
          github = mkOption {
            type = types.nullOr types.str;
            default = null;
            example = "owner/repo";
            description = "Compared with the repository's latest release";
          };
          hold = mkOption {
            type = types.nullOr types.str;
            default = null;
            description = "Why the pin deliberately stays behind";
          };
          update = mkOption {
            type = types.nullOr types.str;
            default = null;
            description = "How to update it";
          };
        };
      }
    );
  };

  config.warnings = lib.mapAttrsToList (
    name: p:
    "lab.pins.${name}: ${p.current} is pinned, nixpkgs has ${p.latest}"
    + lib.optionalString (p.update != null) " (${p.update})"
  ) behind;
}
