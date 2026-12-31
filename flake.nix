{
  description = "NixOS for my homelab and workstation";
  inputs = {
    nixpkgs.url = "github:NixOS/nixpkgs/nixos-26.11";
    flake-utils.url = "github:numtide/flake-utils";

    disko = {
      url = "github:nix-community/disko";
      inputs.nixpkgs.follows = "nixpkgs";
    };
    home-manager = {
      url = "github:nix-community/home-manager/release-26.11";
      inputs.nixpkgs.follows = "nixpkgs";
    };
    nix-index-database = {
      url = "github:nix-community/nix-index-database";
      inputs.nixpkgs.follows = "nixpkgs";
    };
    sops-nix = {
      url = "github:Mic92/sops-nix";
      inputs.nixpkgs.follows = "nixpkgs";
    };
    caelestia-shell = {
      url = "github:caelestia-dots/shell";
      inputs.nixpkgs.follows = "nixpkgs";
    };

    streamserver = {
      url = "github:HoppenR/streamserver";
      inputs.nixpkgs.follows = "nixpkgs";
      inputs.flake-utils.follows = "flake-utils";
    };
    streamshower = {
      url = "github:HoppenR/streamshower";
      inputs.nixpkgs.follows = "nixpkgs";
      inputs.flake-utils.follows = "flake-utils";
    };
    storm-mode-nvim = {
      url = "github:HoppenR/storm-mode.nvim";
      inputs.nixpkgs.follows = "nixpkgs";
    };
  };
  outputs =
    { self, nixpkgs, ... }@inputs:
    let
      devices = nixpkgs.lib.mapAttrs (
        name: device:
        let
          esphome = ./devices + "/${name}/esphome.yaml";
        in
        device // nixpkgs.lib.optionalAttrs (builtins.pathExists esphome) { inherit esphome; }
      ) (import ./data/devices.nix);
      machines = import ./data/machines.nix;
      people = import ./data/people.nix;
      system = "x86_64-linux";
      sites = import ./data/sites.nix;
      pkgs = nixpkgs.legacyPackages.${system};
      pins = import ./tools/pins.nix {
        inherit pkgs;
        inherit (nixpkgs) lib;
        inherit (self) nixosConfigurations;
        lockFile = ./flake.lock;
      };
      # machines with a hosts/<name>/; each sees the others' configs as `nodes`
      nodes =
        nixpkgs.lib.genAttrs
          (builtins.filter (name: builtins.pathExists (./hosts + "/${name}")) (builtins.attrNames machines))
          (
            name:
            nixpkgs.lib.nixosSystem {
              specialArgs = {
                inherit
                  devices
                  people
                  inputs
                  machines
                  nodes
                  system
                  sites
                  ;
              };
              modules = [
                (./hosts + "/${name}")
                (./roles + "/${machines.${name}.role}.nix")
              ];
            }
          );
    in
    {
      apps.${system}.pins = {
        type = "app";
        program = nixpkgs.lib.getExe pins.report;
        meta = {
          description = "Check pins";
        };
      };
      checks.${system}.pins = pins.check;

      nixosConfigurations = nodes;
    };
}
