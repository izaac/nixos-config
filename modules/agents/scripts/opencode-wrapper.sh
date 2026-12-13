if [[ -r /mnt/secrets/opencode_env ]]; then
  set -a
  # shellcheck source=/dev/null
  . /mnt/secrets/opencode_env
  set +a
fi
unset AWS_BEARER_TOKEN_BEDROCK
export XDG_DATA_HOME='@opencodeDataHome@'
export OPENCODE_CONFIG_CONTENT='{"providers":{"local-bedrock":{"settings":{"baseURL":"http://@agentboxHostAddress@:8765","auth":"sigv4","credentials":{"accessKeyId":"dummy","secretAccessKey":"dummy","region":"us-east-1"},"region":"us-east-1"}}},"agents":{"general":{"model":"local-bedrock/claude-haiku"},"explore":{"model":"local-bedrock/claude-haiku"}},"mcp":{"servers":@mcpForcedServers@}}'
export OPENCODE_CONFIG='@mcpDefaultConfig@'
exec @opencode@/bin/opencode "$@"
