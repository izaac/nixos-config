# Darwin counterpart of mkSystem.nix.
{
  inputs,
  userConfig,
  siteConfig,
}: hostname: system:
inputs.darwin.lib.darwinSystem {
  inherit system;
  specialArgs = {inherit inputs userConfig siteConfig;};

  modules = [
    ../hosts/${hostname}/configuration.nix
    inputs.home-manager.darwinModules.home-manager
    (import ./common-nixpkgs.nix inputs)
  ];
}
