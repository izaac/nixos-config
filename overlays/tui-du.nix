# tui-du: Ada dust-style disk usage viewer built from its own flake
# (github:izaac/tui-du), which pins the tui library as a flake input.
inputs: _final: prev: {
  tui-du = inputs.tui-du.packages.${prev.stdenv.hostPlatform.system}.tui-du;
}
