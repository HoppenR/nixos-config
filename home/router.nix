_: {
  config = {
    home.stateVersion = "25.11";
    lab.neovim.useOsc52 = true;

    programs.zsh.shellAliases = {
      rootns = "run0 nsenter -t 1 -n";
      nsx = "run0 ip netns exec";
    };
  };
}
