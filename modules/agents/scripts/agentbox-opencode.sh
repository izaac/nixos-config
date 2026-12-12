if [ -r /var/lib/agentbox-secrets/opencode_server_password ]; then
  OPENCODE_PASSWORD="$(cat /var/lib/agentbox-secrets/opencode_server_password)"
  export OPENCODE_PASSWORD
fi
exec @opencode@/bin/opencode --server http://127.0.0.1:@opencodePort@ "$@"
