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
      devices = import ./devices;
      identities = import ./identities.nix;
      inventory = import ./inventory.nix;
      system = "x86_64-linux";
      topology = import ./topology.nix;
      pkgs = nixpkgs.legacyPackages.${system};
      pins = import ./tools/pins.nix {
        inherit pkgs;
        inherit (nixpkgs) lib;
        inherit (self) nixosConfigurations;
        lockFile = ./flake.lock;
      };
      specialArgs = {
        inherit
          devices
          identities
          inputs
          inventory
          system
          topology
          ;
      };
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

      nixosConfigurations = {
        bifrost = nixpkgs.lib.nixosSystem {
          inherit specialArgs;
          modules = [ ./hosts/bifrost ];
        };

        hoddmimir = nixpkgs.lib.nixosSystem {
          inherit specialArgs;
          modules = [ ./hosts/hoddmimir ];
        };

        rime = nixpkgs.lib.nixosSystem {
          inherit specialArgs;
          modules = [ ./hosts/rime ];
        };

        skadi = nixpkgs.lib.nixosSystem {
          inherit specialArgs;
          modules = [ ./hosts/skadi ];
        };
      };
    };
}
