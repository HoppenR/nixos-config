{ lib, ... }:
{
  imports = lib.mapAttrsToList (name: _: ./. + "/${name}") (
    lib.filterAttrs (
      name: type: type == "directory" || (name != "default.nix" && lib.hasSuffix ".nix" name)
    ) (builtins.readDir ./.)
  );

  options.lab = {
    mainUser = lib.mkOption {
      type = lib.types.str;
      default = "mainuser";
    };
  };
}
