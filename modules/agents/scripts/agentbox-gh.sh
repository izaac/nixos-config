export HOME=/home/agent
install -d -m 0700 /home/agent/.config/gh
@gh@/bin/gh auth login --hostname github.com --git-protocol https --with-token < /mnt/secrets/gh_pat
