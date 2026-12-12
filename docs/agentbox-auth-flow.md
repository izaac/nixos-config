# agentbox credentials

How credentials reach, or are kept away from, the agentbox guest. This page describes mechanisms
only; it never holds a secret value. Placement commands and file formats are in
[agentbox.md, Credentials](agentbox.md#credentials).

## Contents

- [Summary](#summary)
- [Bedrock: host SigV4 proxy](#bedrock-host-sigv4-proxy)
- [AWS EC2: forced-command broker](#aws-ec2-forced-command-broker)
- [GitHub: read-only PAT (accepted risk)](#github-read-only-pat-accepted-risk)
- [What the guest can and cannot obtain](#what-the-guest-can-and-cannot-obtain)
- [Known limits](#known-limits)

## Summary

| Credential                   | Where it lives                                       | Guest sees                        | Rotation                                  |
| ---------------------------- | ---------------------------------------------------- | --------------------------------- | ----------------------------------------- |
| Bedrock (AWS SSO, `bedrock`) | Host user's `~/.aws`, SSO cache on the host          | Dummy SigV4 values only           | `aws sso login --profile bedrock` on host |
| EC2 broker AWS keys          | `/var/lib/agentbox-aws/credentials`, host only       | Nothing; only broker output       | Replace the file, no rebuild              |
| Broker ssh key               | `/var/lib/agentbox-secrets/aws_broker_ed25519`       | Private key (forced command only) | New pair, update module, rebuild          |
| GitHub PAT                   | `/var/lib/agentbox-secrets/gh_pat`                   | Token, plaintext                  | Replace the file, re-login or restart VM  |
| opencode server password     | `/var/lib/agentbox-secrets/opencode_server_password` | Password, plaintext               | Delete, restart unit, restart VM          |

## Bedrock: host SigV4 proxy

`agentbox-bedrock.service` on `10.99.0.1:8765` runs as the host user with `AWS_PROFILE=bedrock` and
re-signs every allowlisted request with host credentials; the guest only holds dummy SigV4 values
that the proxy discards. Allowlist, header stripping, bounds and the 502 and SSO refresh steps are
in [agentbox.md, Bedrock](agentbox.md#bedrock-through-the-host-proxy). Credential points not covered
there:

- Upstream is https only: the proxy refuses to start if its upstream base is not an `https` URL with
  a host, so signed requests never leave in clear text.
- The SSO cache stays on the host; nothing from it is sent to the guest.

## AWS EC2: forced-command broker

The guest `aws` shim ssh's to `agentbox-aws@10.99.0.1`, a dedicated system user whose only key
carries `restrict,from="10.99.0.2",command=...`: no shell, no forwarding, no pty. Allowlist, denied
flags, environment and audit are in [agentbox.md, P5](agentbox.md#p5-aws-broker); key placement is
in [AWS credentials](agentbox.md#aws-credentials-host-broker-only). Beyond that, awscli2 gets a
fixed `PATH` and `HOME`, stdin `/dev/null` (the guest cannot feed it input) and a 120 s timeout.

## GitHub: read-only PAT (accepted risk)

Issues and Metadata read-only on named repos. The token sits in plaintext in the guest at
`/mnt/secrets/gh_pat` and in the `gh` `hosts.yml`, by design: an agent that is prompt-injected could
send it out over WAN, so the read-only scope and the 90-day expiry are the mitigation. Placement and
rotation steps are in [agentbox.md, GitHub PAT](agentbox.md#github-pat-guest).

## What the guest can and cannot obtain

Can obtain (everything in `/mnt/secrets` is readable by the agent's uid):

- the GitHub PAT, the broker ssh private key, the guest ssh host key, the opencode server password;
- whatever is placed in `opencode_env` or `opencode_auth.json`;
- the dummy Bedrock values and the output of allowlisted broker and proxy calls;
- every note in `<notes dir>` when `agentboxNotesDir` is set: read-only at `/mnt/notes`, and it
  could be sent over WAN (accepted, see [MCP servers](agentbox.md#mcp-servers)).

Cannot obtain:

- the host user's AWS SSO token, cache or `~/.aws` files;
- any real SigV4 signing key or Bedrock credential;
- the broker's AWS keys in `/var/lib/agentbox-aws/credentials`;
- a shell or any other command as `agentbox-aws` on the host.

## Known limits

- The proxy spends real money: every allowlisted call is billed to the host identity. The caps bound
  the rate, not the spend.
- The host IAM identities still decide what AWS allows. The proxy allowlist and the broker allowlist
  narrow that, but they are application checks; scope both IAM identities to the same narrow actions
  so they are not the only control.
- The proxy runs as the host user with `ProtectHome=read-only`. A bug in its request handling would
  run with that user's read access to the host home, including the SSO cache.
- The broker allowlist depends on how awscli2 parses arguments. A future awscli change that adds new
  expanding parameter forms could widen what an allowed verb does.
- The broker ssh key is usable by anything in the guest, so the agent can run every allowlisted EC2
  verb, including start and stop on any instance the IAM identity permits.
- The GitHub PAT expiry is not tracked in the repo; check it in GitHub settings and mint the next
  token about 30 days before it lapses.
