# nixpkgs settings shared by every host (NixOS and Darwin). nixpkgs.overlays
# merges across modules, so host-specific overlays can be appended elsewhere.
inputs: {
  nixpkgs = {
    config.allowUnfree = true;
    overlays = [
      (import ../overlays/opencode.nix inputs)
      (import ../overlays/tui-ping.nix inputs)
      (import ../overlays/tui-du.nix inputs)
      (import ../overlays/tui-top.nix inputs)
    ];
  };
}
