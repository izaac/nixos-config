#!/bin/sh
# Distrobox init hook: give the container its own xterm-kitty terminfo entry.
#
# The Slackware image ships no xterm-kitty terminfo entry, so a kitty shell
# only works because distrobox-enter forwards the host TERMINFO, which points
# into /nix/store. Inside the container sudo is not real sudo: the wrapper from
# sudo-fix.sh runs `podman exec -u root`, which starts from a clean environment
# and drops TERMINFO. Every privileged ncurses client then aborts with
# "cannot initialize terminal type", and slackpkg word-splits that message into
# bogus package names (ncurses:, cannot, initialize, terminal, type, ...).
#
# Installing the entry into the container's own database makes it resolvable
# through the default search path, so root clients find it without the host
# environment. Idempotent, because init hooks run on every container start.
#
# $1 is the host store path of the compiled entry, passed from distrobox.nix.
# It is copied rather than compiled with tic: the host ships a newer ncurses
# than the image, and the binary terminfo format is far more stable across
# versions than the textual extended-capability syntax.
entry_dir=/usr/share/terminfo/x
entry="$entry_dir/xterm-kitty"

# -s, not -e: a copy interrupted mid-write leaves a 0-byte file that would
# otherwise satisfy the guard forever.
[ -s "$entry" ] && exit 0

src="${1:-}"
if [ -z "$src" ] || [ ! -r "$src" ]; then
  echo "kitty-terminfo: compiled entry not readable at '${src}', skipping" >&2
  exit 0
fi

install_entry() {
  # Direct write first: some distrobox versions run init hooks as root, and an
  # image with a writable terminfo dir needs no escalation at all.
  mkdir -p "$entry_dir" 2>/dev/null && cp "$src" "$entry" 2>/dev/null && return 0
  # Otherwise escalate. The sudo wrapper is a podman exec, so it can fail on a
  # container with no tty; treat that as a skip rather than a start failure.
  sudo mkdir -p "$entry_dir" && sudo cp "$src" "$entry" && return 0
  sudo rm -f "$entry" 2>/dev/null
  return 1
}

if ! install_entry || [ ! -s "$entry" ]; then
  echo "kitty-terminfo: could not install $src as $entry, container start continues" >&2
  exit 0
fi
exit 0
