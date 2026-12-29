_: {
  config = {
    home.stateVersion = "25.11";
    lab.neovim.useOsc52 = true;

    programs.zsh.shellAliases = {
      nsx = "run0 ip netns exec";
    };
  };
}
