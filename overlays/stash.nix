# stash-clipboard ships wl-copy and wl-paste symlinks that collide with
# wl-clipboard, which provides the same names. Lower its priority (10) so
# wl-clipboard wins the collision. 26.11 stable ships stash-clipboard 0.5.3,
# so this overlay only adjusts priority, not the source.
final: prev: {
  stash-clipboard = final.lib.setPrio 10 prev.stash-clipboard;
}
