export HOME=/home/agent
install -d -m 0700 /home/agent/.config
if [ -L /home/agent/.config/opencode ]; then
  rm -f /home/agent/.config/opencode
fi
install -d -m 0700 /home/agent/.config/opencode
for entry in /mnt/repos/nixos-config/home/ai-agents/opencode/*; do
  ln -sfn "$entry" "/home/agent/.config/opencode/$(basename "$entry")"
done
