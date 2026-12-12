if [ -r /mnt/secrets/opencode_server_password ]; then
  OPENCODE_PASSWORD="$(cat /mnt/secrets/opencode_server_password)"
  export OPENCODE_PASSWORD
fi
exec @opencodeWrapper@/bin/opencode serve --hostname 127.0.0.1 --port @opencodePort@
