{
  inputs,
  config,
  lib,
  osConfig,
  pkgs,
  identities,
  writeZshBin,
  ...
}:
let
  stpepog-upload = writeZshBin "stpepog-upload" /* zsh */ ''
    typeset -a latest_png
    latest_png=( ${config.home.homeDirectory}/Pictures/Screenshots/*.png(om[1]) )
    if [[ -z "$latest_png" ]]; then
      print -ru2 -- "No screenshots found."
      exit 1
    fi
    response=$(${lib.getExe pkgs.curl} -s -F "file=@$latest_png" https://st.pepog.com)
    if [[ $? -eq 0 && -n "$response" ]]; then
      typeset -a resp_lines
      resp_lines=( ''${(f)response} )
      printf "https://$resp_lines[1]" | ${pkgs.wl-clipboard}/bin/wl-copy
      ${pkgs.hyprland}/bin/hyprctl notify 0 5000 "rgb(52FFFF)" "Uploaded: $resp_lines[1] (Copied to clipboard)"
    else
      ${pkgs.hyprland}/bin/hyprctl notify 3 5000 "rgb(FF0000)" "Upload failed!"
    fi
  '';

  monitors = [
    rec {
      enabled = true;
      desc = "Dell Inc. DELL P2425D ${serial}";
      mode = "2560x1440@100Hz";
      position = "-2560x0";
      scale = 1;
      serial = "DVH9D94";
      wallpaper = "${config.home.homeDirectory}/Pictures/backgrounds/bunny-pc-bg.png";
    }
    rec {
      enabled = true;
      desc = "Dell Inc. DELL P2425D ${serial}";
      mode = "2560x1440@100Hz";
      position = "0x0";
      scale = 1;
      serial = "CVH9D94";
      wallpaper = "${config.home.homeDirectory}/Pictures/backgrounds/saabbackground.png";
    }
    rec {
      enabled = false;
      desc = "California Institute of Technology ${serial}";
      mode = "1920x1200@60";
      position = "2560x0";
      scale = 1;
      serial = "0x1404";
      wallpaper = "${config.home.homeDirectory}/Pictures/backgrounds/hyprland-islands.png";
    }
  ];

  mainUser = config.home.username;
in
{
  _module.args = { inherit monitors; };
  home = {
    packages = builtins.attrValues {
      inherit
        stpepog-upload
        ;

      inherit (pkgs)
        ddcutil
        koreader
        libnotify
        mpv
        nix-output-monitor
        scrcpy
        wl-clipboard
        telegram-desktop
        wezterm
        ;
      inherit (pkgs.wezterm)
        terminfo
        ;
    };
    pointerCursor = {
      enable = true;
      package = pkgs.catppuccin-cursors.mochaTeal;
      name = "catppuccin-mocha-teal-cursors";
      hyprcursor = {
        enable = true;
      };
    };
    sessionVariables = {
      BROWSER = "firefox";
      TERMINAL = "wezterm";
    };
    stateVersion = "25.11";
  };

  imports = [
    inputs.caelestia-shell.homeManagerModules.default
    ../lab/hyprland.nix
    ./hyprland-binds.nix
    ./caelestia.nix
  ];

  programs = {
    bat = {
      enable = true;
    };
    delta = {
      enable = true;
      enableGitIntegration = true;
      enableJujutsuIntegration = true;
    };
    direnv = {
      enable = true;
    };
    eza = {
      enable = true;
      git = true;
      icons = "auto";
      enableZshIntegration = true;
      extraOptions = [
        "--group-directories-first"
      ];
    };
    firefox = {
      enable = true;
      configPath = "${config.xdg.configHome}/mozilla/firefox";
      languagePacks = [
        "en-US"
        "sv-SE"
      ];
      profiles.default = {
        isDefault = true;
        settings = {
          "layout.css.devPixelsPerPx" = "1.25";
        };
      };
      policies = {
        ExtensionSettings = {
          "{446900e4-71c2-419f-a6a7-df9c091e268b}" = {
            install_url = "https://addons.mozilla.org/firefox/downloads/latest/bitwarden-password-manager/latest.xpi";
            installation_mode = "force_installed";
          };
        };
      };
    };
    git = {
      settings = {
        core.pager = "${lib.getExe pkgs.bat} --style=plain --color=always";
      };
    };
    hyprlock = {
      enable = true;
      settings = {
        general = {
          hide_cursor = true;
          ignore_empty_input = true;
        };
        background = [
          {
            path = "${config.home.homeDirectory}/Pictures/backgrounds/Palma_screensaver_Bunny_leaping_from_moon.png";
            blur_passes = 3;
            blur_size = 8;
          }
        ];
        input-field = [
          {
            monitor = "";
            size = "200, 50";
            position = "0, -200";
            dots_center = true;
            fade_on_empty = false;
            font_color = "rgb(254, 254, 254)";
            inner_color = "rgb(26, 27, 38)";
            outline_thickness = 2;
          }
        ];
        label = [
          {
            text = "$TIME";
            position = "0, 0";
            halign = "center";
            valign = "center";
            font_size = 80;
            font_family = "Maple Mono NF Italic";
            color = "rgb(205, 214, 244)";
          }
        ];
      };
    };
    joplin-desktop = {
      enable = true;

      settings = {
        editor = "${lib.getExe pkgs.wezterm} start -- ${lib.getExe config.programs.neovim.finalPackage}";
        "editor.keyboardMode" = "vim";
        "sync.9.path" = "https://joplin.${osConfig.networking.domain}";
        "sync.9.username" = identities.people.${mainUser}.email;
        "sync.interval" = 300;
        "sync.target" = 9;
      };
    };
    jujutsu = {
      enable = true;
      settings = {
        user = {
          name = "Christoffer Lundell";
          email = identities.people.christoffer.email;
        };
        signing = {
          behavior = "own";
          backend = "gpg";
          key = "EB37A6ACFEC39658";
        };
      };
    };
    neovim = {
      initLua = /* lua */ ''
        vim.env.nix = '/persist/nixos'
        vim.env.personal = '${config.home.homeDirectory}/Projects/personal'
      '';
    };
    obs-studio = {
      enable = true;
    };
    pi-coding-agent = {
      enable = true;
      configDir = "${config.xdg.configHome}/pi/agent";
      settings = {
        defaultProvider = "claude-bridge";
        defaultModel = "claude-sonnet-4-6";
        enabledModels = [
          "claude-bridge/*"
        ];
        packages = [
          "npm:@termdraw/pi"
          "npm:pi-permission-system"
          "npm:pi-claude-bridge"
        ];
        theme = "dark";
      };
    };
    wezterm = {
      enable = true;
      extraConfig = /* lua */ ''
        local act = wezterm.action
        wezterm.on('trigger-less-with-scrollback', function(window, pane)
          local dims = pane:get_dimensions()
          local text = pane:get_lines_as_escapes(dims.scrollback_rows)
          local name = os.tmpname()
          local f = assert(io.open(name, 'w+'))
          f:write(text)
          f:flush()
          f:close()
          window:perform_action(act.SplitPane {
            direction = "Down",
            size = { Percent = 95 },
            command = {
              args = {
                'less',
                '--force',
                '--chop-long-lines',
                '--RAW-CONTROL-CHARS',
                '+G',
                name,
              },
            },
          }, pane)
          wezterm.sleep_ms(1000)
          os.remove(name)
        end)

        wezterm.on('format-window-title', function(tab, pane, tabs, panes, config)
          local user_vars = tab.active_pane.user_vars
          local title = tab.active_pane.title
          return title
        end)

        local function caelestia_colors()
          local state = os.getenv('XDG_STATE_HOME') or (wezterm.home_dir .. '/.local/state')
          local path = state .. '/caelestia/scheme.json'
          local f = io.open(path, 'r')
          if not f then
            return nil
          end
          local ok, scheme = pcall(wezterm.json_parse, f:read('*a'))
          f:close()
          if not ok or type(scheme) ~= 'table' or type(scheme.colours) ~= 'table' then
            return nil
          end
          wezterm.add_to_config_reload_watch_list(path)
          local c = scheme.colours
          local function hex(name)
            return '#' .. c[name]
          end
          local ansi, brights = {}, {}
          for i = 0, 7 do
            ansi[i + 1] = hex('term' .. i)
            brights[i + 1] = hex('term' .. (i + 8))
          end
          return {
            foreground = hex('onSurface'),
            background = hex('surface'),
            cursor_bg = hex('secondary'),
            cursor_border = hex('secondary'),
            selection_bg = hex('secondary'),
            ansi = ansi,
            brights = brights,
            indexed = { [16] = hex('primary'), [17] = hex('secondary'), [18] = hex('tertiary') },
          }
        end
        local colors = caelestia_colors()

        return {
          font = wezterm.font("monospace"),
          font_size = 17.0,
          colors = colors,
          color_scheme = colors == nil and "Tokyo Night" or nil,
          window_background_opacity = 0.95,
          text_background_opacity = 1.0,
          audible_bell = "Disabled",
          visual_bell = {
            fade_in_duration_ms = 75,
            fade_out_duration_ms = 425,
            target = 'CursorColor',
          },
          scrollback_lines = 5000,
          enable_tab_bar = true,
          tab_max_width = 40,
          use_fancy_tab_bar = false,
          tab_bar_at_bottom = false,
          hide_tab_bar_if_only_one_tab = false,
          keys = {
            { key = 't', mods = 'CTRL|SHIFT', action = act.SpawnCommandInNewTab { domain = 'CurrentPaneDomain' } },
            { key = 'y', mods = 'CTRL|SHIFT', action = act.SpawnCommandInNewTab { cwd = wezterm.home_dir } },
            { key = '1', mods = 'ALT', action = act.ActivateTab(0) },
            { key = '2', mods = 'ALT', action = act.ActivateTab(1) },
            { key = '3', mods = 'ALT', action = act.ActivateTab(2) },
            { key = '4', mods = 'ALT', action = act.ActivateTab(3) },
            { key = 'H', mods = 'CTRL|SHIFT', action = act.EmitEvent 'trigger-less-with-scrollback' },
          },
        }
      '';
    };
    yazi = {
      enable = true;
      shellWrapperName = "y";
    };
    zoxide = {
      enable = true;
    };
    zsh = {
      initContent = /* zsh */ ''
        function reset_prog_title() {
          print -Pn "\e]2;%~\a"
        }
        function set_running_title() {
          print -Pn "\e]2;$1\a"
        }
        add-zsh-hook precmd reset_prog_title
        add-zsh-hook preexec set_running_title
      '';
      dirHashes = {
        nix = "/persist/nixos";
        personal = "${config.home.homeDirectory}/Projects/personal";
        projects = "${config.home.homeDirectory}/Projects";
      };
      shellAliases = {
        run0 = "${pkgs.systemd}/bin/run0 --background='48;2;0;95;96' --setenv=TERM=xterm-256color --via-shell";

        ls = "eza";
        ll = "eza -la";
      };
    };
  };

  services = {
    cliphist = {
      enable = true;
    };
    gpg-agent = {
      pinentry.package = pkgs.pinentry-qt;
    };
    hyprpolkitagent = {
      enable = true;
    };
    hyprsunset = {
      enable = true;
      settings = {
        max-gamma = 150;

        profile = [
          {
            time = "6:00";
            identity = true;
          }
          {
            time = "21:30";
            temperature = 5000;
            gamma = 0.8;
          }
        ];
      };
    };
    nextcloud-client = {
      enable = true;
    };
  };

  xdg = {
    desktopEntries = {
      "scrcpy-pixel" = rec {
        name = "Scrcpy Pixel";
        genericName = "Android Mirror";
        exec = "${lib.getExe pkgs.scrcpy} --render-driver=vulkan --video-codec=h265 --keyboard=uhid --video-bit-rate=16M --stay-awake";
        icon = "phone";
        terminal = false;
        categories = [ "Utility" ];
        actions = {
          "virtual" = {
            name = "Start Virtual Display";
            exec = "${exec} --new-display=2508x1344/250";
          };
        };
      };

      "steam-friends" = {
        name = "Steam Friends";
        genericName = "Steam Friends List";
        exec = "xdg-open steam://open/friends";
        icon = "steam";
        terminal = false;
        categories = [ "Game" ];
      };

      "stpepog-upload" = {
        name = "Upload Latest Screenshot";
        genericName = "Screenshot Uploader";
        exec = "${lib.getExe stpepog-upload}";
        icon = "camera-photo";
        terminal = true;
        categories = [ "Utility" ];
      };

      "wezterm-directory" = {
        name = "Open in Wezterm";
        genericName = "Terminal Emulator";
        exec = "${lib.getExe pkgs.wezterm} start --cwd %f";
        terminal = false;
        mimeType = [ "inode/directory" ];
        type = "Application";
        noDisplay = false;
      };
    };
    configFile = {
      "pi/agent/claude-bridge.json".text = builtins.toJSON {
        provider = {
          pathToClaudeCodeExecutable = "${lib.getExe pkgs.claude-code}";
        };
      };
      "hypr/hyprtoolkit.conf".text = ''
        background = 0xFF1B1C21
        base = 0xFF1E1F20
        alternate_base = 0xFF005F60
        text = 0xFF26BDBD
        bright_text = 0xFF52FFFF
        accent = 0xFF52FFFF
        accent_secondary = 0xFF0D4747
        font_family_monospace = monospace
        h1_size = 19
        h2_size = 18
        h3_size = 16
        font_size = 15
        small_font_size = 12
        rounding_large = 10
        rounding_small = 5
      '';
    };
    mimeApps = {
      enable = true;
      defaultApplications = {
        "text/*" = [ "nvim.desktop" ];
        "inode/directory" = [ "wezterm-directory.desktop" ];
      };
    };
  };
}
