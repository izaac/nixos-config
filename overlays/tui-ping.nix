# tui-ping: Ada terminal ping monitor built from its own flake
# (github:izaac/tui-ping), which pins the tui library as a flake input.
inputs: _final: prev: {
  tui-ping = inputs.tui-ping.packages.${prev.stdenv.hostPlatform.system}.tui-ping;
}
