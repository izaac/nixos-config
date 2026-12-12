port="@opencodePort@"
reason=""
serve_pid=""
serve_log=""

tunnel_up() {
  (exec 3<>"/dev/tcp/127.0.0.1/$port") 2>/dev/null
}

cleanup() {
  if [[ -n "$serve_pid" ]]; then
    kill "$serve_pid" 2>/dev/null || true
    wait "$serve_pid" 2>/dev/null || true
  fi
  if [[ -n "$serve_log" ]]; then
    rm -f "$serve_log"
  fi
}

# Launch-time probe only: sets reason and returns 1 on the first failed
# check. The decision is made once, here; nothing below re-runs it.
probe() {
  local err
  if ! @systemd@/bin/systemctl is-active --quiet microvm@agentbox.service; then
    reason="microvm@agentbox.service is not active"
    return 1
  fi
  if ! err="$(timeout 10 @agentboxSsh@/bin/agentbox-ssh true </dev/null 2>&1 >/dev/null)"; then
    reason="agentbox-ssh true failed or timed out (${err##*$'\n'})"
    return 1
  fi
  if ! timeout 10 @agentboxSsh@/bin/agentbox-ssh systemctl is-active --quiet agentbox-opencode-serve.service </dev/null >/dev/null 2>&1; then
    reason="guest agentbox-opencode-serve.service is not active"
    return 1
  fi
  if tunnel_up; then
    return 0
  fi
  serve_log="$(mktemp "${XDG_RUNTIME_DIR:-/tmp}/opencode-safe-serve.XXXXXX")"
  @agentboxServe@/bin/agentbox-serve </dev/null >"$serve_log" 2>&1 &
  serve_pid=$!
  for _ in $(seq 1 100); do
    if tunnel_up; then
      return 0
    fi
    if ! kill -0 "$serve_pid" 2>/dev/null; then
      break
    fi
    sleep 0.1
  done
  reason="agentbox-serve tunnel on 127.0.0.1:$port did not come up ($(tail -n 1 "$serve_log" 2>/dev/null))"
  cleanup
  serve_pid=""
  serve_log=""
  return 1
}

if probe; then
  if [[ -z "$serve_pid" ]]; then
    exec @agentboxOpencode@/bin/agentbox-opencode "$@"
  fi
  # This wrapper started the tunnel, so it stays alive to stop it when the
  # session ends. The exit status is passed through unchanged; there is no
  # retry and never a host fallback after this point.
  trap cleanup EXIT
  trap 'exit 129' HUP
  trap 'exit 143' TERM
  rc=0
  @agentboxOpencode@/bin/agentbox-opencode "$@" || rc=$?
  exit "$rc"
fi

if [[ "${AGENTBOX_REQUIRE:-}" == "1" ]]; then
  printf "opencode-safe: agentbox unavailable: %s\n" "$reason" >&2
  printf "opencode-safe: AGENTBOX_REQUIRE=1 is set, refusing to run opencode on the host\n" >&2
  exit 1
fi

{
  printf "\n"
  printf "################################################################\n"
  printf "# opencode-safe: AGENTBOX UNAVAILABLE, RUNNING ON THE HOST\n"
  printf "#\n"
  printf "# reason: %s\n" "$reason"
  printf "#\n"
  printf "# This session is plain host opencode with your full user access:\n"
  printf "# live repos, secrets, ssh keys, no sandbox, no patch review.\n"
  printf "# Set AGENTBOX_REQUIRE=1 to fail instead of falling back.\n"
  printf "# Start the box with: systemctl start microvm@agentbox\n"
  printf "################################################################\n"
  printf "\n"
} >&2
exec @opencode@/bin/opencode "$@"
