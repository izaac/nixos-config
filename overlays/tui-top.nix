# tui-top: Ada read-only system and process monitor built from its own flake
# (github:izaac/tui-top), which pins the tui library as a flake input.
inputs: _final: prev: {
  tui-top = inputs.tui-top.packages.${prev.stdenv.hostPlatform.system}.tui-top;
}
