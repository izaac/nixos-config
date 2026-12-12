umask 077
if [ ! -s /var/lib/agentbox-secrets/opencode_server_password ]; then
  @openssl@/bin/openssl rand -base64 32 > /var/lib/agentbox-secrets/opencode_server_password
fi
chmod 0400 /var/lib/agentbox-secrets/opencode_server_password
