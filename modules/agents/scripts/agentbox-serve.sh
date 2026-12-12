printf "agentbox-serve: forwarding 127.0.0.1:%s to the guest opencode server; Ctrl-C to stop\n" "@opencodePort@" >&2
exec @agentboxSsh@/bin/agentbox-ssh -N \
  -o ExitOnForwardFailure=yes \
  -L 127.0.0.1:@opencodePort@:127.0.0.1:@opencodePort@ \
  "$@"
