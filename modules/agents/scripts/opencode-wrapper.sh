if [[ -r /mnt/secrets/opencode_env ]]; then
  set -a
  # shellcheck source=/dev/null
  . /mnt/secrets/opencode_env
  set +a
fi
unset AWS_BEARER_TOKEN_BEDROCK
export XDG_DATA_HOME='@opencodeDataHome@'
# The guest config (proxy provider, seat pins, forced MCP entries) is a JSON
# file built in agentbox-guest.nix. The agentbox skill drives the host helper,
# which the guest does not have: denied by default. AGENTBOX_ENABLE_SKILL=1
# (for example a line in /mnt/secrets/opencode_env) drops the deny rule.
if [[ ${AGENTBOX_ENABLE_SKILL:-} == 1 ]]; then
  OPENCODE_CONFIG_CONTENT=$(jq -c . '@guestOpencodeConfig@')
else
  OPENCODE_CONFIG_CONTENT=$(jq -c '. + {permissions: [{action: "skill", resource: "agentbox", effect: "deny"}]}' '@guestOpencodeConfig@')
fi
export OPENCODE_CONFIG_CONTENT
export OPENCODE_CONFIG='@mcpDefaultConfig@'
exec @opencode@/bin/opencode "$@"
