# Safety net for the host opencode background service.
# Prints only variable NAMES from the running service environment, never
# values, and fails if any AWS credential variable is present. Those
# variables outrank the SSO profile used by the local-bedrock provider.
# @awsCredRegex@ is substituted by home/shell/packages.nix.

pids=$(pgrep -u "$(id -u)" -f 'opencode.* serve --service' || true)
if [ -z "$pids" ]; then
  echo "opencode-envcheck: no opencode service running"
  exit 0
fi

bad=0
for pid in $pids; do
  names=$(tr '\0' '\n' <"/proc/$pid/environ" 2>/dev/null | cut -d= -f1 | grep -E '^(@awsCredRegex@)$' || true)
  if [ -n "$names" ]; then
    echo "opencode-envcheck: service pid $pid holds: $(echo "$names" | tr '\n' ' ')"
    bad=1
  fi
done

if [ "$bad" -ne 0 ]; then
  echo "Fix: opencode service restart (the wrapped opencode scrubs these)"
  exit 1
fi
echo "opencode-envcheck: ok, no AWS credential variables in service env"
