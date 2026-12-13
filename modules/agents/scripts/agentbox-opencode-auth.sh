export HOME=/home/agent
export XDG_DATA_HOME='@opencodeDataHome@'
install -d -m 0700 "$XDG_DATA_HOME/opencode"
if [ -r /mnt/secrets/opencode_auth.json ]; then
  install -m 0600 /mnt/secrets/opencode_auth.json "$XDG_DATA_HOME/opencode/auth.json"
  @python3@/bin/python3 - <<'PY'
import json
import os
import sys
path = os.path.join(os.environ["XDG_DATA_HOME"], "opencode", "auth.json")
if not os.path.exists(path):
    sys.exit(0)
with open(path, encoding="utf-8") as handle:
    data = json.load(handle)
if isinstance(data, dict):
    for key in ("amazon-bedrock", "aws"):
        data.pop(key, None)
        for container in ("provider", "providers"):
            nested = data.get(container)
            if isinstance(nested, dict):
                nested.pop(key, None)
tmp_path = path + ".tmp"
with open(tmp_path, "w", encoding="utf-8") as handle:
    json.dump(data, handle)
    handle.write("\n")
os.chmod(tmp_path, 0o600)
os.replace(tmp_path, path)
os.chmod(path, 0o600)
PY
fi
