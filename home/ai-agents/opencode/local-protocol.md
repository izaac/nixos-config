# Local OpenCode Protocol & Agent Rules (Local Only)

## Model Visibility (Hard Rule)

- Every task description, plan, and todo must explicitly name the model each agent task runs on as
  `agent` / Model Name.
  - Examples: `bedrock` / Claude Sonnet 5.5, `bedrock-haiku` / Claude Haiku 5.5, `bedrock-opus` /
    Claude Opus 5.5, `general` / DeepSeek V4.1 Flash 1214, `reviewer` / GLM-5.3, `arbiter` / Kimi
    K3.1 Pro. Non-Bedrock seats follow the active profile (`just opencode-switch status`).
- Never leave the executing model implicit in plans, descriptions, or status updates.

## QA Plans & Issue Investigation Protocol

- When Bedrock Claude models are requested:
  - `bedrock` (Claude Sonnet 5.5) handles high-depth reasoning, issue analysis, and test authoring.
  - `bedrock-haiku` (Claude Haiku 5.5) handles rapid triage and bulk text execution.
- Default standard workers (`general`, `explore`, `reader`) remain available when Bedrock is not
  specifically targeted.

## Issue Evidence Captures (Local Only)

- When producing screenshots or recordings to attach to a GitHub issue, always add a readable
  caption banner injected at the top of the page by the capture script (navy bar, white text). Keep
  the captions; the user wants them on every issue attachment.
- Captions are factual and short: who is logged in, what state the cluster is in, what the viewer
  should notice (for example "Restricted view (user, role), same cluster, same moment: Nodes card
  present, no Deployments card").
- For recordings, use a live caption with step labels and, where relevant, counters (blocked
  attempts, elapsed seconds). Use a 1280x900 viewport, 20-40 s, slow deliberate actions, and convert
  webm to mp4 with ffmpeg.
- Provide stills of the key frames as PNG alongside the videos. Name files descriptively
  (still-<what>.png, <what>.mp4) in /tmp/opencode/<issue>/issue-evidence/.
- Do not mention the caption overlay as a caveat in the issue draft. Do not include internal markers
  such as "(break)" in captions; use plain wording like "unhealthy workloads present".
- The assistant cannot upload to GitHub user-attachments. Draft the issue with [ATTACH n: filename]
  markers and tell the user where each file goes. Never file the issue before showing the draft.
