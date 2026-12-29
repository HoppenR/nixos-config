{
  pkgs,
  lib,
  nixosConfigurations,
  lockFile,
}:
let
  # the same pin on several hosts is reported once, with its hosts
  pins = lib.foldlAttrs (
    acc: host: c:
    acc
    // lib.mapAttrs (
      name: p: p // { hosts = (acc.${name}.hosts or [ ]) ++ [ host ]; }
    ) c.config.lab.pins
  ) { } nixosConfigurations;

  behind = lib.filterAttrs (
    _: p: p.latest != null && p.hold == null && lib.versionOlder p.current p.latest
  ) pins;

  pinsJson = pkgs.writeText "pins.json" (
    builtins.toJSON (lib.mapAttrsToList (name: p: p // { inherit name; }) pins)
  );
  inputsJson = pkgs.writeText "flake-inputs.json" (
    builtins.toJSON (
      let
        lock = lib.importJSON lockFile;
      in

      lib.mapAttrsToList (name: node: {
        inherit name;
        inherit (lock.nodes.${node}.locked) lastModified;
      }) (lib.filterAttrs (_: node: builtins.isString node) lock.nodes.root.inputs)
    )
  );
in
{
  check = pkgs.runCommand "pins-check" { } (
    if behind == { } then
      "touch $out"
    else
      ''
        echo "pinned versions behind nixpkgs (set hold, or update):" >&2
        ${lib.concatStrings (
          lib.mapAttrsToList (n: p: ''
            echo "  ${n}: ${p.current} < ${p.latest} (${toString p.hosts})" >&2
          '') behind
        )}
        exit 1
      ''
  );

  report = pkgs.writeShellApplication {
    name = "pins";
    runtimeInputs = [
      pkgs.coreutils
      pkgs.curl
      pkgs.jq
      pkgs.skopeo
    ];
    text = ''
      row() { printf '%-22s %-30s %-30s %s\n' "$@"; }
      short() { [ -n "$1" ] && echo "''${1:7:12}" || echo "?"; }
      label() { jq -r '.Labels["org.opencontainers.image.version"] // empty' <<<"$1"; }

      row PIN CURRENT AVAILABLE STATUS
      while read -r p; do
        get() { jq -r ".$1 // empty" <<<"$p"; }
        name=$(get name) current=$(get current) hold=$(get hold) update=$(get update)
        status=ok
        if [ -n "$(get latest)" ]; then
          available=$(get latest)
          [ "$current" = "$available" ] || status="update available"
        elif [ -n "$(get oci)" ]; then
          ref="docker://$(get oci):$(get tag)"
          raw=$(skopeo inspect --raw "$ref") || { row "$name" "$current" "?" "registry error"; continue; }
          top="sha256:$(printf '%s' "$raw" | sha256sum | cut -d' ' -f1)"
          new=$(skopeo inspect "$ref")
          old=$(skopeo inspect "docker://$(get oci)@$current" 2>/dev/null || true)
          platform=$(jq -r .Digest <<<"$new")
          if [ "$current" != "$top" ] && [ "$current" != "$platform" ]; then
            status="update available"
          fi
          available="$(label "$new") ($(short "$top"))"
          current="$(label "$old") ($(short "$current"))"
        elif [ -n "$(get github)" ]; then
          api="https://api.github.com/repos/$(get github)"
          available=$(curl -fsS "$api/releases/latest" 2>/dev/null | jq -r .tag_name) ||
            available=$(curl -fsS "$api/tags?per_page=100" | jq -r '.[].name' | sort -V | tail -n 1) ||
            available=""
          if [ -z "$available" ]; then
            available="?" status="check failed"
          elif [ "$current" != "$available" ]; then
            status="update available"
          fi
        else
          available="-"
        fi
        if [ "$status" != ok ] && [ -n "$hold" ]; then status="held: $hold"; fi
        row "$name" "$current" "$available" "$status"
        if [ "$status" = "update available" ] && [ -n "$update" ]; then echo "    -> $update"; fi
      done < <(jq -c '.[]' ${pinsJson})

      echo
      echo "flake inputs (age of the locked revision):"
      now=$(date +%s)
      jq -r '.[] | "\(.name) \(.lastModified)"' ${inputsJson} | while read -r name modified; do
        printf '  %-22s %4d days\n' "$name" $(((now - modified) / 86400))
      done
    '';
  };
}
