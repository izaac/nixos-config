- Sandbox: /mnt/repos/<name> is a read-only snapshot; never write there.
- Work in /srv/scratch/<name> (rsync the snapshot minus node_modules, or git clone from it).
- Deliver with `agentbox-diff <name> [message]`; report the patch id. Exit 3 means no changes.
- Only the host can apply patches (agentbox-apply is not in this box): report the patch id and stop.
  Never try to push.
- Repo rules are in that repo's AGENTS.md; read it in the scratch copy.
- /srv/scratch persists across restarts; /home/agent does not.
- Reply in plain English. Ignore the global caveman chat rule; it applies to the host user chat
  only.
