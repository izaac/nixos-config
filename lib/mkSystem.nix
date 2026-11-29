{
  inputs,
  userConfig,
  siteConfig,
}: hostname: system:
inputs.nixpkgs.lib.nixosSystem {
  inherit system;
  specialArgs = {
    inherit inputs userConfig siteConfig;
  };

  # sops wiring lives in modules/core (default.nix -> sops.nix), which every
  # mkSystem host imports — not duplicated here.
  modules = [
    ../hosts/${hostname}/configuration.nix
    inputs.disko.nixosModules.disko
    inputs.stylix.nixosModules.stylix
    (import ./common-nixpkgs.nix inputs)
    {
      # Linux-only overlays on top of the shared list.
      nixpkgs.overlays = [
        (import ../overlays/copilot-cli-bash-path.nix)
        (import ../overlays/deno-unstable.nix inputs)
        (import ../overlays/envfs-unstable.nix inputs)
      ];
    }
  ];
}
