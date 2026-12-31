{
  config,
  devices,
  people,
  inputs,
  lib,
  pkgs,
  machines,
  sites,
  ...
}:
let
  machine = machines.${config.networking.hostName};
  # the machines of a role at a site
  hostsWith =
    siteName: role:
    lib.attrNames (lib.filterAttrs (_: m: m.site == siteName && m.role == role) machines);
  routerOf = siteName: lib.head (hostsWith siteName "router" ++ [ null ]);
  siteMachines = lib.filterAttrs (_: m: m.site == machine.site) machines;
  siteDevices = lib.filterAttrs (_: d: d.site == machine.site) devices;
  # this host's row in data/sites.nix
  site = sites.${machine.site} // {
    keys = ../keys + "/${machine.site}";
    name = machine.site;
    gateway = routerOf machine.site;
  };
  writeZsh = pkgs.writers.makeScriptWriter { interpreter = lib.getExe pkgs.zsh; };
  writeZshBin = name: text: pkgs.writeScriptBin name ("#!${lib.getExe pkgs.zsh}\n" + text);

  net = {
    mgmt = 10;
    guest = 20;
    iot = 30;
    vpn = 40;
    subnet = vlan: top: "${top.ipBase}.${toString vlan}.0/24";
    subnet6 = vlan: top: "${top.ip6Base}:${toString vlan}::0/64";
    ip =
      vlan: hostName:
      let
        host = machines.${hostName};
        base = sites.${host.site}.ipBase;
      in
      "${base}.${toString vlan}.${toString host.id}";
    ip6 =
      vlan: hostName:
      let
        host = machines.${hostName};
        base = sites.${host.site}.ip6Base;
      in
      "${base}:${toString vlan}::${toString host.id}";
    gatewayFor = hostName: routerOf machines.${hostName}.site;
    # the /30 between the router's vrf-transit (.1) and its ns-<vlan> (.2)
    transit = vlan: n: "172.26.${toString vlan}.${toString n}";
  };
in
{

  imports = [
    ../lab
    inputs.streamserver.nixosModules.default

    inputs.disko.nixosModules.disko
    inputs.home-manager.nixosModules.home-manager
    inputs.sops-nix.nixosModules.sops
  ];

  _module.args = {
    inherit
      hostsWith
      net
      site
      siteMachines
      siteDevices
      writeZsh
      writeZshBin
      ;
  };

  boot = {
    loader = {
      systemd-boot = {
        enable = true;
        configurationLimit = 10;
      };
      efi.canTouchEfiVariables = true;
    };
  };

  console = {
    packages = builtins.attrValues {
      inherit (pkgs)
        terminus_font
        ;
    };
    font = "Lat2-Terminus16";
    keyMap = "sv-latin1";
  };

  environment = {
    shellAliases = {
      l = null;
      ll = "ls --almost-all -lh";
      ls = "ls --color=auto";
    };
    systemPackages =
      (builtins.attrValues {
        inherit (pkgs)
          gcc
          git
          neovim-unwrapped
          psmisc
          sops
          yubikey-manager
          ;
      })
      ++ [
        (pkgs.writeShellScriptBin "vi" ''exec nvim "$@"'')
        (pkgs.writeShellScriptBin "vim" ''exec nvim "$@"'')
      ];
  };

  fonts.packages = builtins.attrValues {
    inherit (pkgs)
      fira-code
      cozette
      noto-fonts
      ;
    inherit (pkgs.maple-mono)
      NF
      ;
    inherit (pkgs.nerd-fonts)
      jetbrains-mono
      ;
  };

  home-manager = {
    useGlobalPkgs = true;
    useUserPackages = true;
    backupFileExtension = "backup";
    extraSpecialArgs = {
      inherit
        inputs
        people
        writeZsh
        writeZshBin
        ;
    };
    users = {
      ${config.lab.mainUser} = ../users/common.nix;
    };
  };

  i18n = {
    defaultLocale = "en_US.UTF-8";
    extraLocaleSettings = {
      LC_TIME = "sv_SE.UTF-8";
      LC_MONETARY = "sv_SE.UTF-8";
      LC_MEASUREMENT = "sv_SE.UTF-8";
      LC_PAPER = "sv_SE.UTF-8";
      LC_NUMERIC = "sv_SE.UTF-8";
    };
  };

  networking = {
    inherit (site) domain;
    nftables.enable = true;
    firewall.backend = "nftables";
    resolvconf.enable = lib.mkDefault false;
    useNetworkd = true;
    useDHCP = false;
  };

  nix = {
    channel.enable = false;
    gc = {
      automatic = true;
      dates = "weekly";
      options = "--delete-older-than 30d";
    };
    settings = {
      experimental-features = [
        "flakes"
        "nix-command"
        "pipe-operators"
      ];
      auto-optimise-store = true;
      allowed-users = [ "@wheel" ];
      trusted-users = [ "@wheel" ];
    };
  };

  programs = {
    ssh = {
      knownHosts = lib.mapAttrs (hostName: hostData: {
        hostNames = [
          hostName
          (net.ip net.mgmt hostName)
          (net.ip6 net.mgmt hostName)
        ];
        inherit (hostData) publicKey;
      }) (lib.filterAttrs (_: hostData: hostData ? publicKey) siteMachines);
      extraConfig =
        let
          mainuserHome = config.home-manager.users.${config.lab.mainUser};
        in
        ''
          Match localuser ${config.lab.mainUser}
            AddKeysToAgent yes
            IdentityFile ${mainuserHome.xdg.stateHome}/ssh/id_ed25519
            UserKnownHostsFile ${mainuserHome.xdg.stateHome}/ssh/known_hosts.d/%k
          Match localuser root
            IdentityFile /persist/etc/ssh/ssh_host_ed25519_key
        '';
    };
    zsh.enable = true;
  };

  sops = {
    defaultSopsFile = ../secrets + "/${machine.site}.yaml";
    age = {
      keyFile = "/persist/var/lib/sops-nix/age-pq.txt";
      sshKeyPaths = lib.mkForce [ ];
    };
    secrets.user-password.neededForUsers = true;
  };

  security = {
    pam.u2f = {
      enable = true;
      settings = {
        userpresence = 1;
        cue = true;
      };
    };
    run0 = {
      enable = true;
      persistentAuth = {
        enable = true;
        enableRemote = lib.mkDefault false;
      };
    };
  };

  services = {
    pcscd.enable = true;
    resolved = {
      enable = lib.mkDefault true;
      settings.Resolve = {
        LLMNR = false;
        MulticastDNS = true;
      };
    };
    udev = {
      packages = builtins.attrValues {
        inherit (pkgs)
          yubikey-personalization
          ;
      };
    };
    zfs = {
      autoScrub = {
        enable = true;
        interval = "monthly";
      };
    };
  };

  time.timeZone = site.timeZone;

  users = {
    mutableUsers = false;
    defaultUserShell = pkgs.zsh;
    users = {
      "${config.lab.mainUser}" = {
        useDefaultShell = true;
        extraGroups = [
          "video"
          "input"
          "disk"
          "wheel"
        ];
        hashedPasswordFile = config.sops.secrets.user-password.path;
        isNormalUser = true;
        uid = 1000;
        shell = pkgs.zsh;
        openssh.authorizedKeys.keys = lib.concatMap (name: people.${name}.publicKeys) machine.admins;
      };
      "root" = {
        hashedPassword = null;
      };
    };
    groups = {
      "users" = {
        gid = 100;
      };
    };
  };
}
