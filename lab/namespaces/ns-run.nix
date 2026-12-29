# ns-run <namespace> [command...]: a command (or a shell) in a namespace with the same
# sandbox as its services: resolv.conf and hosts, no host resolver. `root` is the host's
# own network namespace (on the router, its shells start in ns-mgmt).
{
  config,
  lib,
  pkgs,
  ...
}:
let
  enabled = lib.filterAttrs (_: ns: ns.enable) config.lab.namespaces;
  names = lib.attrNames enabled ++ [ "root" ];
  # serviceConfig -> systemd-run properties (lists are space-separated)
  props =
    serviceConfig:
    lib.concatStringsSep " " (
      lib.mapAttrsToList (
        k: v: "-p ${lib.escapeShellArg "${k}=${lib.concatStringsSep " " (lib.toList v)}"}"
      ) serviceConfig
    );
  nsRun = pkgs.writeShellApplication {
    name = "ns-run";
    runtimeInputs = [ config.systemd.package ];
    text = ''
      if [ $# -lt 1 ]; then
        echo "usage: ns-run <${lib.concatStringsSep "|" names}> [command...]" >&2
        exit 1
      fi
      ns=$1
      shift
      case "$ns" in
      ${lib.concatStrings (
        lib.mapAttrsToList (name: ns: ''
          ${name}) props=(${props ns.serviceConfig}) ;;
        '') enabled
      )}
        root) props=(-p NetworkNamespacePath=/proc/1/ns/net) ;;
        *)
          echo "ns-run: unknown namespace $ns (${toString names})" >&2
          exit 1
          ;;
      esac
      [ $# -gt 0 ] || set -- "''${SHELL:-/bin/sh}"
      if [ -t 0 ]; then io=--pty; else io=--pipe; fi
      # the transient unit's default PATH has no NixOS profile
      exec systemd-run --quiet --wait --collect --same-dir "$io" \
        -E PATH="$PATH" -E TERM="''${TERM:-dumb}" "''${props[@]}" "$@"
    '';
  };
  completion = pkgs.writeTextDir "share/zsh/site-functions/_ns-run" ''
    #compdef ns-run
    _arguments '1:namespace:(${toString names})' '*::command:_normal'
  '';
in
{
  config = lib.mkIf (enabled != { }) {
    environment.systemPackages = [
      nsRun
      completion
    ];
  };
}
