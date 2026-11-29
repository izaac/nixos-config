# Take deno from nixos-unstable.
#
# 26.05's deno cannot be built locally right now: its rusty-v8 150.4.0 runs
# `gn gen`, and nixpkgs' gn_inputs_fix.patch misses the `alink` `inputs` line in
# v8's build/ submodule, so gn aborts with "Assignment had no effect" before a
# single object is compiled. The unstable deno is already in cache.nixos.org,
# and yt-dlp (pulled in by mpv-with-scripts, clapper-enhancers and monophony)
# only needs it at runtime, so no V8 build happens at all.
#
# Drop this overlay once the 26.05 build is fixed and cached again.
inputs: final: _prev: {
  deno = inputs.nixpkgs-unstable.legacyPackages.${final.stdenv.hostPlatform.system}.deno;
}
