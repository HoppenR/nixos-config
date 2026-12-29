# IoT devices, the iot plane (machines are in inventory.nix): one directory per device with
#   device.nix    { topology; mac; id; ports ? [ ... ]; }  (address <ipBase>.<iot>.<id>)
#   esphome.yaml  for ESPHome devices, built by the ESPHome Device Builder
let
  entries = builtins.readDir ./.;
  names = builtins.filter (n: entries.${n} == "directory") (builtins.attrNames entries);
  device =
    name:
    let
      dir = ./. + "/${name}";
    in
    import (dir + "/device.nix")
    // (
      if builtins.pathExists (dir + "/esphome.yaml") then { esphome = dir + "/esphome.yaml"; } else { }
    );
in
builtins.listToAttrs (
  map (name: {
    inherit name;
    value = device name;
  }) names
)
