inbox_dir="${AGENTBOX_INBOX_DIR:-/var/lib/agentbox-drop/pending}"
push_dir="${AGENTBOX_PUSH_DIR:-/var/lib/agentbox-push}"
applied_dir="$push_dir/applied"
rejected_dir="$push_dir/rejected"
results_dir="$push_dir/results"
reviewed_dir="$push_dir/reviewed"
max_request_bytes=@maxRequestBytes@
max_pending_requests=@maxPendingRequests@
lock_fd=""
snap_dir=""
cur_req_id=""
cur_meta=""
cur_patch=""
cur_repo=""
cur_repo_dir=""
fail_reason=""

usage() {
  cat <<'USAGE'
usage: agentbox-apply <command> [args]
  list                show pending ids with repo, created, message
  show <id>           print meta.json, request_sha256, the exact check
                      command, patch sha256, full changes.patch
  check <id> --sha256 <digest>
                      validate paths, git apply --check, and store a
                      host-only reviewed copy; digest is REQUIRED
  apply <id> [--yes]  apply the reviewed copy of the one named request
  reject <id> [why]   move the request to rejected/ with a reason

Digest: request_sha256 is the sha256 of
"agentbox-request-v1\n" then, in fixed order, the header
"meta.json <byte-length>\n" plus the meta.json bytes, then
"changes.patch <byte-length>\n" plus the changes.patch
bytes. The length prefixes make the digest unambiguous for
any split of bytes between the two files.

State layout: the guest writes only the inbox
(/var/lib/agentbox-drop/pending/<id>/). Lock, applied archives,
rejected archives, failure reasons and reviewed copies live
host-only under /var/lib/agentbox-push/. show and check copy
meta.json and changes.patch exactly once from the inbox into
a host-only snapshot and read only those bytes afterwards.

check requires the digest printed by show for the bytes just
snapshotted. On mismatch (or any later validation failure) it
refuses and clears any previous reviewed copy. On success,
after validation, it stores meta.json and changes.patch under
/var/lib/agentbox-push/reviewed/<id>/ (directory 0700, files
0600) plus request.sha256 holding the digest. apply requires
that reviewed copy, re-verifies its digest, validates and
applies only those bytes, and never reads the inbox for this
id afterwards, with no fallback; a patch or meta.repo swapped
into pending/ after check therefore cannot apply. A successful
apply and any reject remove the reviewed copy. The host agent
or user may edit pending/<id>/meta.json or changes.patch (or
the target files in the repo) before check. Re-run show and
check --sha256 with the new digest after any such edit; apply
re-validates the reviewed patch against the current target
files. Apply needs an explicit id every time and never applies
all pending requests. A failed check or apply leaves the
request in the inbox and writes the reason to
/var/lib/agentbox-push/results/<id>.reason.txt. Nothing is
committed or pushed; review the working tree after apply and
commit by hand.

Caps: meta.json + changes.patch over @maxRequestBytes@
bytes is refused, and check/show refuse while more than
@maxPendingRequests@ pending dirs exist in the inbox
(list and reject stay available to clean it; apply reads only
the reviewed copy, so it does not consult the inbox cap).
USAGE
}

repo_source() {
  local repo_name="$1"
  local upper_name override_value
  upper_name="$(printf %s "$repo_name" | tr "a-z-" "A-Z_")"
  override_value="$(printenv "AGENTBOX_REPO_$upper_name" || true)"
  if [[ -n "$override_value" ]]; then
    printf %s "$override_value"
    return 0
  fi
  case "$repo_name" in
@repoCases@
    *) return 1 ;;
  esac
  return 0
}

meta_field() {
  local meta_path="$1"
  local field_name="$2"
  python3 - "$meta_path" "$field_name" <<'PY'
import json
import sys
meta_path = sys.argv[1]
field_name = sys.argv[2]
with open(meta_path, encoding="utf-8") as handle:
    data = json.load(handle)
value = data.get(field_name, "")
if not isinstance(value, str):
    value = str(value)
sys.stdout.write(value)
PY
}

snapshot_copy() {
  local mode="$1"
  local src_dir="$2"
  local dest_path="$3"
  python3 - "$mode" "$src_dir" "$dest_path" "$max_request_bytes" <<'PY'
import os
import stat
import sys
mode = sys.argv[1]
src_dir = sys.argv[2]
dest_path = sys.argv[3]
limit = int(sys.argv[4])
total = [0]
def fail(message):
    print(message, file=sys.stderr)
    sys.exit(1)
try:
    dir_fd = os.open(src_dir, os.O_RDONLY | os.O_DIRECTORY | os.O_NOFOLLOW)
except OSError as exc:
    fail(f"cannot open request dir: {exc}")
def copy_one(name, target):
    try:
        src_fd = os.open(name, os.O_RDONLY | os.O_NOFOLLOW | os.O_NONBLOCK, dir_fd=dir_fd)
    except OSError as exc:
        fail(f"cannot open {name}: {exc}")
    try:
        info = os.fstat(src_fd)
        if not stat.S_ISREG(info.st_mode):
            fail(f"{name} is not a regular file")
        try:
            dst_fd = os.open(target, os.O_WRONLY | os.O_CREAT | os.O_EXCL | os.O_NOFOLLOW, 0o600)
        except OSError as exc:
            fail(f"cannot create snapshot of {name}: {exc}")
        try:
            while True:
                chunk = os.read(src_fd, 65536)
                if not chunk:
                    break
                total[0] += len(chunk)
                if total[0] > limit:
                    fail(f"request exceeds {limit}-byte cap (meta.json + changes.patch)")
                view = memoryview(chunk)
                while view:
                    written = os.write(dst_fd, view)
                    view = view[written:]
        finally:
            os.close(dst_fd)
    finally:
        os.close(src_fd)
try:
    if mode == "meta":
        copy_one("meta.json", dest_path)
    elif mode == "request":
        copy_one("meta.json", os.path.join(dest_path, "meta.json"))
        copy_one("changes.patch", os.path.join(dest_path, "changes.patch"))
    else:
        fail("unknown snapshot mode")
finally:
    os.close(dir_fd)
PY
}

cleanup_all() {
  if [[ -n "$snap_dir" && -d "$snap_dir" ]]; then
    rm -rf -- "$snap_dir"
  fi
}

ensure_state() {
  mkdir -p "$inbox_dir" "$push_dir" "$applied_dir" "$rejected_dir" "$results_dir" "$reviewed_dir"
  chmod 0700 "$reviewed_dir"
}

pending_count() {
  local entry count=0
  for entry in "$inbox_dir"/*; do
    if [[ -d "$entry" && ! -L "$entry" ]]; then
      count=$((count + 1))
    fi
  done
  printf %s "$count"
}

enforce_pending_cap() {
  local count
  ensure_state
  count="$(pending_count)"
  if [[ "$count" -gt "$max_pending_requests" ]]; then
    fail_reason="too many pending requests ($count > $max_pending_requests cap); reject stale requests first"
    return 1
  fi
  return 0
}

# flock(2) on a host-only file: the kernel drops the lock when the
# process exits for any reason (including SIGKILL), so a crash can
# never leave a stale lock behind. The file itself is never removed;
# unlinking it would let a waiter and a new caller lock different
# inodes.
acquire_lock() {
  local lock_file
  ensure_state
  lock_file="$push_dir/.apply.flock"
  exec {lock_fd}>>"$lock_file"
  if ! flock -n "$lock_fd"; then
    printf "agentbox-apply already running (lock: %s)\n" "$lock_file" >&2
    exit 1
  fi
  trap 'cleanup_all' EXIT
}

make_snapshot() {
  local req_id="$1"
  ensure_state
  snap_dir="$(mktemp -d "$push_dir/.snap.XXXXXX")"
  trap 'cleanup_all' EXIT
  local snap_err
  if ! snap_err="$(snapshot_copy request "$inbox_dir/$req_id" "$snap_dir" 2>&1)"; then
    fail_reason="snapshot failed: $snap_err"
    return 1
  fi
  cur_req_id="$req_id"
  cur_meta="$snap_dir/meta.json"
  cur_patch="$snap_dir/changes.patch"
  return 0
}

write_result_reason() {
  local req_id="$1"
  local reason_text="$2"
  mkdir -p "$results_dir"
  printf "%s %s\n" "$(date -u +%Y-%m-%dT%H:%M:%SZ)" "$reason_text" > "$results_dir/$req_id.reason.txt"
}

clear_result_reason() {
  local req_id="$1"
  rm -f -- "$results_dir/$req_id.reason.txt"
}

patch_sha256() {
  sha256sum -- "$1" | cut -d" " -f1
}

# Combined request digest over meta.json then changes.patch,
# each length-prefixed (see usage). Sizes come from the files
# given, which are always a fresh inbox snapshot (show/check)
# or the reviewed copy (apply).
request_sha256() {
  local meta_path="$1"
  local patch_path="$2"
  python3 - "$meta_path" "$patch_path" <<'PY'
import hashlib
import sys
digest = hashlib.sha256()
digest.update(b"agentbox-request-v1\n")
for name, path in (("meta.json", sys.argv[1]), ("changes.patch", sys.argv[2])):
    with open(path, "rb") as handle:
        data = handle.read()
    digest.update(f"{name} {len(data)}\n".encode())
    digest.update(data)
sys.stdout.write(digest.hexdigest())
PY
}

clear_reviewed_copy() {
  local req_id="$1"
  local reviewed_id_dir="$reviewed_dir/$req_id"
  : "${reviewed_id_dir:?}"
  rm -rf -- "$reviewed_id_dir"
  rm -f -- "$reviewed_dir/$req_id.sha256"
}

store_reviewed_copy() {
  local req_id="$1"
  local sha_value="$2"
  local reviewed_id_dir digest_tmp
  mkdir -p "$reviewed_dir"
  chmod 0700 "$reviewed_dir"
  clear_reviewed_copy "$req_id"
  reviewed_id_dir="$reviewed_dir/$req_id"
  mkdir -m 0700 -- "$reviewed_id_dir"
  cp -- "$cur_meta" "$reviewed_id_dir/meta.json"
  cp -- "$cur_patch" "$reviewed_id_dir/changes.patch"
  chmod 0600 "$reviewed_id_dir/meta.json" "$reviewed_id_dir/changes.patch"
  digest_tmp="$reviewed_id_dir/request.sha256.tmp.$$"
  printf "%s\n" "$sha_value" > "$digest_tmp"
  chmod 0600 "$digest_tmp"
  mv -- "$digest_tmp" "$reviewed_id_dir/request.sha256"
  chmod 0700 "$reviewed_id_dir"
}

# Point cur_meta/cur_patch at the reviewed copy and verify it.
# Never touches the inbox.
load_reviewed_copy() {
  local req_id="$1"
  local reviewed_id_dir digest_file reviewed_sha actual_sha
  reviewed_id_dir="$reviewed_dir/$req_id"
  if [[ ! -d "$reviewed_id_dir" || -L "$reviewed_id_dir" ]]; then
    fail_reason="no reviewed request for $req_id (run show, then check --sha256, first)"
    return 1
  fi
  digest_file="$reviewed_id_dir/request.sha256"
  if [[ ! -f "$digest_file" || -L "$digest_file" ]]; then
    fail_reason="no reviewed request digest for $req_id (re-run check --sha256)"
    return 1
  fi
  if [[ ! -f "$reviewed_id_dir/meta.json" || -L "$reviewed_id_dir/meta.json" || ! -f "$reviewed_id_dir/changes.patch" || -L "$reviewed_id_dir/changes.patch" ]]; then
    fail_reason="reviewed request for $req_id is incomplete (re-run check --sha256)"
    return 1
  fi
  reviewed_sha="$(cat -- "$digest_file")"
  reviewed_sha="${reviewed_sha//$'\n'/}"
  reviewed_sha="${reviewed_sha//$'\r'/}"
  reviewed_sha="${reviewed_sha//[[:space:]]/}"
  if [[ ! "$reviewed_sha" =~ ^[0-9a-f]{64}$ ]]; then
    fail_reason="reviewed request digest for $req_id is malformed (re-run check --sha256)"
    return 1
  fi
  cur_req_id="$req_id"
  cur_meta="$reviewed_id_dir/meta.json"
  cur_patch="$reviewed_id_dir/changes.patch"
  actual_sha="$(request_sha256 "$cur_meta" "$cur_patch")"
  if [[ "$actual_sha" != "$reviewed_sha" ]]; then
    fail_reason="reviewed request sha256 mismatch for $req_id: stored $reviewed_sha, reviewed copy $actual_sha (re-run check --sha256)"
    return 1
  fi
  return 0
}

duplicate_guard() {
  local req_id="$1"
  if [[ -e "$applied_dir/$req_id" || -L "$applied_dir/$req_id" || -e "$rejected_dir/$req_id" || -L "$rejected_dir/$req_id" ]]; then
    fail_reason="already applied or rejected (replay refused): $req_id"
    return 1
  fi
  return 0
}

# Prints the in-repo path prefix of core.hooksPath (empty if unset or
# outside the repo). Fails closed when git cannot read the setting.
hooks_prefix() {
  local repo_dir="$1"
  local hooks_cfg="" cfg_rc=0
  hooks_cfg="$(git -C "$repo_dir" config --get core.hooksPath)" || cfg_rc=$?
  if [[ $cfg_rc -gt 1 ]]; then
    printf "cannot read core.hooksPath for %s\n" "$repo_dir"
    return 1
  fi
  [[ -n "$hooks_cfg" ]] || return 0
  python3 - "$repo_dir" "$hooks_cfg" <<'PY'
import os
import sys
repo = os.path.realpath(sys.argv[1])
hooks = os.path.expanduser(sys.argv[2])
if not os.path.isabs(hooks):
    hooks = os.path.join(repo, hooks)
rel = os.path.relpath(os.path.realpath(hooks), repo)
if rel == ".." or rel.startswith("../"):
    sys.exit(0)
sys.stdout.write(rel)
PY
}

validate_patch() {
  local patch_path="$1"
  local hooks_rel="$2"
  python3 - "$patch_path" "$hooks_rel" <<'PY'
import fnmatch
import re
import sys
patch_path = sys.argv[1]
hooks_rel = sys.argv[2]
exclude_pats = [@validatorPats@]
forbid = {".git", ".github", "secrets"}
# Directories whose contents run on the host at commit time.
hook_dirs = {".husky", "git-hooks", ".githooks"}
def fail(message):
    print(message)
    sys.exit(1)
try:
    with open(patch_path, "rb") as handle:
        raw_bytes = handle.read()
except OSError as exc:
    fail(f"cannot read patch: {exc}")
bad = re.search(rb"[\x00-\x08\x0b\x0c\x0e-\x1f\x7f]", raw_bytes)
if bad:
    fail(f"control byte 0x{bad.group()[0]:02x} at offset {bad.start()} in patch")
lines = raw_bytes.decode("utf-8", "surrogateescape").splitlines()
found = []
def check(raw):
    raw = raw.strip()
    if raw == "/dev/null":
        return
    if raw == "":
        fail("empty path in patch header")
    if raw.startswith('"'):
        fail(f"quoted path not supported: {raw}")
    if any(ord(ch) < 32 or ord(ch) == 127 for ch in raw):
        fail(f"control character in patch path: {raw!r}")
    if any(ord(ch) > 127 for ch in raw):
        fail(f"non-ASCII patch path: {raw!r}")
    if any(ch.isspace() for ch in raw):
        fail(f"whitespace in patch path: {raw}")
    path = raw
    if path.startswith("a/") or path.startswith("b/"):
        path = path[2:]
    if path.startswith("/"):
        fail(f"absolute path in patch: {raw}")
    parts = path.split("/")
    if any(part == ".." for part in parts):
        fail(f"path traversal in patch: {raw}")
    if any(part in ("", ".") for part in parts):
        fail(f"malformed path in patch: {raw}")
    for part in parts:
        if part in forbid:
            fail(f"forbidden path in patch: {raw}")
        if part.startswith(".env"):
            fail(f"forbidden path in patch: {raw}")
        if part in hook_dirs:
            fail(f"git hook path in patch: {raw}")
        if any(fnmatch.fnmatchcase(part, pat) for pat in exclude_pats):
            fail(f"excluded path in patch: {raw}")
    if hooks_rel:
        hook_parts = [] if hooks_rel == "." else hooks_rel.split("/")
        if parts[: len(hook_parts)] == hook_parts:
            fail(f"core.hooksPath path in patch: {raw}")
    found.append(path)
mode_line = re.compile(r"^(?:(?:new|deleted) file mode|old mode|new mode) (\S+)$")
index_line = re.compile(r"^index \S+\.\.\S+ (\S+)$")
index = 0
while index < len(lines):
    line = lines[index]
    if line.startswith("GIT binary patch") or line.startswith("Binary files "):
        fail("binary patch not supported")
    if "mode" in line and line.rstrip().endswith("120000"):
        fail("symlink patch not supported")
    if line.startswith(("old mode ", "new mode ")):
        fail(f"mode change not supported: {line!r}")
    mode_match = mode_line.match(line) or index_line.match(line)
    if mode_match and mode_match.group(1) != "100644":
        fail(f"forbidden file mode in patch: {mode_match.group(1)!r}")
    if line.startswith("diff --git "):
        fields = line.split()
        if len(fields) != 4:
            fail("malformed diff --git header (quoted or whitespace path?)")
        check(fields[2])
        check(fields[3])
    elif line.startswith(("rename from ", "rename to ", "copy from ", "copy to ")):
        check(line.split(" ", 2)[-1])
    elif line.startswith("--- ") and index + 1 < len(lines) and lines[index + 1].startswith("+++ "):
        check(line[4:].split("\t")[0])
        check(lines[index + 1][4:].split("\t")[0])
        index += 1
    index += 1
if not found:
    fail("no file paths found in patch")
PY
}

validate_numstat() {
  local repo_dir="$1"
  local patch_path="$2"
  local hooks_rel="$3"
  python3 - "$repo_dir" "$patch_path" "$hooks_rel" <<'PY'
import fnmatch
import subprocess
import sys
repo_dir = sys.argv[1]
patch_path = sys.argv[2]
hooks_rel = sys.argv[3]
exclude_pats = [@validatorPats@]
forbid = {".git", ".github", "secrets"}
hook_dirs = {".husky", "git-hooks", ".githooks"}
def fail(message):
    print(message)
    sys.exit(1)
proc = subprocess.run(["git", "-C", repo_dir, "apply", "--numstat", patch_path], capture_output=True)
if proc.returncode != 0:
    detail = proc.stderr.decode("utf-8", "surrogateescape").strip()
    fail(f"git apply --numstat failed: {detail}")
text = proc.stdout.decode("utf-8", "surrogateescape")
def check(path):
    if path == "":
        fail("empty path in numstat output")
    if path.startswith('"'):
        fail(f"quoted path not supported: {path}")
    if any(ord(ch) < 32 or ord(ch) == 127 for ch in path):
        fail(f"control character in patch path: {path!r}")
    if any(ord(ch) > 127 for ch in path):
        fail(f"non-ASCII patch path: {path!r}")
    if any(ch.isspace() for ch in path):
        fail(f"whitespace in patch path: {path}")
    if path.startswith("/"):
        fail(f"absolute path in patch: {path}")
    parts = path.split("/")
    if any(part == ".." for part in parts):
        fail(f"path traversal in patch: {path}")
    if any(part in ("", ".") for part in parts):
        fail(f"malformed path in patch: {path}")
    for part in parts:
        if part in forbid:
            fail(f"forbidden path in patch: {path}")
        if part.startswith(".env"):
            fail(f"forbidden path in patch: {path}")
        if part in hook_dirs:
            fail(f"git hook path in patch: {path}")
        if any(fnmatch.fnmatchcase(part, pat) for pat in exclude_pats):
            fail(f"excluded path in patch: {path}")
    if hooks_rel:
        hook_parts = [] if hooks_rel == "." else hooks_rel.split("/")
        if parts[: len(hook_parts)] == hook_parts:
            fail(f"core.hooksPath path in patch: {path}")
for line in text.splitlines():
    if line == "":
        continue
    fields = line.split("\t", 2)
    if len(fields) < 3:
        fail(f"malformed numstat line: {line!r}")
    path_field = fields[2]
    if " => " in path_field:
        for side in path_field.split(" => "):
            check(side)
    else:
        check(path_field)
PY
}

valid_id() {
  local candidate="$1"
  [[ "$candidate" =~ ^[A-Za-z0-9][A-Za-z0-9._-]*$ && "$candidate" != *".."* ]]
}

load_snapshot_meta() {
  local meta_id
  fail_reason=""
  cur_repo=""
  cur_repo_dir=""
  if ! cur_repo="$(meta_field "$cur_meta" repo)"; then
    fail_reason="cannot parse meta.json"
    return 1
  fi
  meta_id="$(meta_field "$cur_meta" id || true)"
  if [[ "$meta_id" != "$cur_req_id" ]]; then
    fail_reason="meta.json id does not match request id"
    return 1
  fi
  if [[ ! "$cur_repo" =~ ^[A-Za-z0-9][A-Za-z0-9._-]*$ || "$cur_repo" == *".."* ]]; then
    fail_reason="invalid repo in meta.json: $cur_repo"
    return 1
  fi
  if ! cur_repo_dir="$(repo_source "$cur_repo")"; then
    fail_reason="unknown repo: $cur_repo"
    return 1
  fi
  if [[ ! -d "$cur_repo_dir" ]]; then
    fail_reason="repo path missing: $cur_repo_dir"
    return 1
  fi
  if ! git -C "$cur_repo_dir" rev-parse --is-inside-work-tree >/dev/null 2>&1; then
    fail_reason="not a git work tree: $cur_repo_dir"
    return 1
  fi
  return 0
}

run_checks() {
  local reason hooks_rel
  if ! hooks_rel="$(hooks_prefix "$cur_repo_dir" 2>&1)"; then
    fail_reason="$hooks_rel"
    return 1
  fi
  if ! reason="$(validate_patch "$cur_patch" "$hooks_rel" 2>&1)"; then
    fail_reason="$reason"
    return 1
  fi
  if ! reason="$(validate_numstat "$cur_repo_dir" "$cur_patch" "$hooks_rel" 2>&1)"; then
    fail_reason="$reason"
    return 1
  fi
  local check_log
  if ! check_log="$(git -C "$cur_repo_dir" apply -p1 --check "$cur_patch" 2>&1)"; then
    fail_reason="git apply check failed: $check_log"
    return 1
  fi
  return 0
}

remove_inbox_entry() {
  local req_id="$1"
  local entry_path="$inbox_dir/$req_id"
  if [[ -e "$entry_path" || -L "$entry_path" ]]; then
    rm -rf -- "$entry_path"
  fi
}

# Display-only filter for guest-controlled bytes: renders C0, DEL, C1,
# invalid UTF-8 and bidi controls as \xNN / \uNNNN, keeps tab and newline.
# Digests are always taken over the real files, never over this output.
escape_text() {
  python3 - "$@" <<'PY'
import sys
if sys.argv[1] == "-f":
    with open(sys.argv[2], "rb") as handle:
        data = handle.read()
else:
    data = sys.argv[2].encode("utf-8", "surrogateescape")
out = []
for ch in data.decode("utf-8", "surrogateescape"):
    code = ord(ch)
    if ch in "\t\n":
        out.append(ch)
    elif code < 32 or code == 127 or 0x80 <= code <= 0x9F:
        out.append(f"\\x{code:02x}")
    elif 0xDC80 <= code <= 0xDCFF:
        out.append(f"\\x{code - 0xDC00:02x}")
    elif code in (0x200E, 0x200F) or 0x202A <= code <= 0x202E or 0x2066 <= code <= 0x2069:
        out.append(f"\\u{code:04x}")
    else:
        out.append(ch)
sys.stdout.write("".join(out))
PY
}

do_list() {
  local found=0
  local dir_entry req_id field value meta_dest
  ensure_state
  snap_dir="$(mktemp -d "$push_dir/.snap.XXXXXX")"
  trap 'cleanup_all' EXIT
  shopt -s nullglob
  printf "id\trepo\tcreated\tmessage\n"
  for dir_entry in "$inbox_dir"/*; do
    req_id="$(basename -- "$dir_entry")"
    found=1
    printf "%s" "$(escape_text -s "$req_id" | tr '\n' ' ')"
    meta_dest="$snap_dir/$req_id.meta.json"
    value=""
    if [[ -d "$dir_entry" && ! -L "$dir_entry" ]] && snapshot_copy meta "$dir_entry" "$meta_dest" 2>/dev/null; then
      for field in repo created message; do
        value="$(meta_field "$meta_dest" "$field" 2>/dev/null || true)"
        value="${value//$'\t'/ }"
        value="${value//$'\n'/ }"
        value="${value//$'\r'/ }"
        printf "\t%s" "$(escape_text -s "$value")"
      done
    else
      printf "\t\t\t(unreadable meta.json)"
    fi
    printf "\n"
  done
  if [[ $found -eq 0 ]]; then
    printf "no pending requests in %s\n" "$inbox_dir" >&2
  fi
}

do_show() {
  local req_id="$1"
  if ! enforce_pending_cap; then
    printf "show failed %s: %s\n" "$req_id" "$fail_reason" >&2
    exit 1
  fi
  if ! make_snapshot "$req_id"; then
    printf "show failed %s: %s\n" "$req_id" "$fail_reason" >&2
    exit 1
  fi
  printf "==> meta.json (snapshot of pending/%s) ==>\n" "$req_id"
  escape_text -f "$cur_meta"
  local shown_sha
  shown_sha="$(request_sha256 "$cur_meta" "$cur_patch")"
  printf "request_sha256=%s\n" "$shown_sha"
  printf "agentbox-apply check %s --sha256 %s\n" "$req_id" "$shown_sha"
  printf "patch_sha256=%s\n" "$(patch_sha256 "$cur_patch")"
  printf "==> changes.patch (snapshot of pending/%s) ==>\n" "$req_id"
  escape_text -f "$cur_patch"
}

do_check() {
  local req_id="$1"
  local expected_sha="$2"
  local checked_sha patch_checked_sha
  acquire_lock
  if [[ ! "$expected_sha" =~ ^[0-9a-f]{64}$ ]]; then
    clear_reviewed_copy "$req_id"
    fail_reason="request sha256 argument is missing or malformed (run show first, then check --sha256 <digest>)"
    write_result_reason "$req_id" "$fail_reason"
    printf "check failed %s: %s\n" "$req_id" "$fail_reason" >&2
    exit 1
  fi
  if ! duplicate_guard "$req_id"; then
    clear_reviewed_copy "$req_id"
    write_result_reason "$req_id" "$fail_reason"
    printf "check failed %s: %s\n" "$req_id" "$fail_reason" >&2
    exit 1
  fi
  if ! enforce_pending_cap; then
    clear_reviewed_copy "$req_id"
    write_result_reason "$req_id" "$fail_reason"
    printf "check failed %s: %s\n" "$req_id" "$fail_reason" >&2
    exit 1
  fi
  if ! make_snapshot "$req_id"; then
    clear_reviewed_copy "$req_id"
    write_result_reason "$req_id" "$fail_reason"
    printf "check failed %s: %s\n" "$req_id" "$fail_reason" >&2
    exit 1
  fi
  checked_sha="$(request_sha256 "$cur_meta" "$cur_patch")"
  if [[ "$checked_sha" != "$expected_sha" ]]; then
    clear_reviewed_copy "$req_id"
    fail_reason="request sha256 mismatch for $req_id: expected $expected_sha, snapshot $checked_sha (re-run show)"
    write_result_reason "$req_id" "$fail_reason"
    printf "check failed %s: %s\n" "$req_id" "$fail_reason" >&2
    exit 1
  fi
  if ! load_snapshot_meta; then
    clear_reviewed_copy "$req_id"
    write_result_reason "$req_id" "$fail_reason"
    printf "check failed %s: %s\n" "$req_id" "$fail_reason" >&2
    exit 1
  fi
  if ! run_checks; then
    clear_reviewed_copy "$req_id"
    write_result_reason "$req_id" "$fail_reason"
    printf "check failed %s: %s\n" "$req_id" "$fail_reason" >&2
    exit 1
  fi
  store_reviewed_copy "$req_id" "$checked_sha"
  patch_checked_sha="$(patch_sha256 "$cur_patch")"
  clear_result_reason "$req_id"
  printf "check ok %s repo=%s request_sha256=%s patch_sha256=%s patch applies cleanly\n" "$req_id" "$cur_repo" "$checked_sha" "$patch_checked_sha"
}

do_apply() {
  local req_id="$1"
  local apply_log archive_dir staging_dir patch_sha request_sha
  acquire_lock
  if ! duplicate_guard "$req_id"; then
    write_result_reason "$req_id" "$fail_reason"
    printf "apply failed %s: %s (kept in pending/)\n" "$req_id" "$fail_reason" >&2
    exit 1
  fi
  if ! load_reviewed_copy "$req_id"; then
    write_result_reason "$req_id" "$fail_reason"
    printf "apply failed %s: %s (kept in pending/)\n" "$req_id" "$fail_reason" >&2
    exit 1
  fi
  if ! load_snapshot_meta; then
    write_result_reason "$req_id" "$fail_reason"
    printf "apply failed %s: %s (kept in pending/)\n" "$req_id" "$fail_reason" >&2
    exit 1
  fi
  if ! run_checks; then
    write_result_reason "$req_id" "$fail_reason"
    printf "apply failed %s: %s (kept in pending/)\n" "$req_id" "$fail_reason" >&2
    exit 1
  fi
  printf "applying %s to %s\n" "$req_id" "$cur_repo_dir"
  # Stage the archive before touching the working tree: if anything
  # fails after git apply, the exact applied bytes are already on disk
  # under applied/.staging.<id> and the error names that path. The
  # staging name starts with a dot, so it never matches a valid id.
  archive_dir="$applied_dir/$req_id"
  staging_dir="$applied_dir/.staging.$req_id"
  if [[ -e "$staging_dir" || -L "$staging_dir" ]]; then
    fail_reason="stale archive staging dir $staging_dir from an interrupted apply; inspect the working tree, then remove it"
    write_result_reason "$req_id" "$fail_reason"
    printf "apply failed %s: %s (kept in pending/)\n" "$req_id" "$fail_reason" >&2
    exit 1
  fi
  patch_sha="$(patch_sha256 "$cur_patch")"
  request_sha="$(request_sha256 "$cur_meta" "$cur_patch")"
  if ! {
    mkdir -- "$staging_dir" \
      && cp -- "$cur_meta" "$staging_dir/meta.json" \
      && cp -- "$cur_patch" "$staging_dir/changes.patch"
  }; then
    rm -rf -- "$staging_dir"
    fail_reason="cannot stage archive under $applied_dir; nothing applied"
    write_result_reason "$req_id" "$fail_reason"
    printf "apply failed %s: %s (kept in pending/)\n" "$req_id" "$fail_reason" >&2
    exit 1
  fi
  if ! apply_log="$(git -C "$cur_repo_dir" apply -p1 "$cur_patch" 2>&1)"; then
    rm -rf -- "$staging_dir"
    fail_reason="git apply failed, check the working tree: $apply_log"
    write_result_reason "$req_id" "$fail_reason"
    printf "apply failed %s: %s (kept in pending/)\n" "$req_id" "$fail_reason" >&2
    exit 1
  fi
  if ! {
    {
      printf "applied %s\n" "$(date -u +%Y-%m-%dT%H:%M:%SZ)"
      printf "repo=%s\n" "$cur_repo"
      printf "request_sha256=%s\n" "$request_sha"
      printf "patch_sha256=%s\n" "$patch_sha"
    } >"$staging_dir/result.txt" \
      && mv -T -- "$staging_dir" "$archive_dir"
  }; then
    fail_reason="patch applied to $cur_repo_dir but archiving failed; applied bytes kept in $staging_dir"
    write_result_reason "$req_id" "$fail_reason"
    printf "apply failed %s: %s (kept in pending/)\n" "$req_id" "$fail_reason" >&2
    exit 1
  fi
  remove_inbox_entry "$req_id"
  clear_reviewed_copy "$req_id"
  clear_result_reason "$req_id"
  printf "applied %s to %s\n" "$req_id" "$cur_repo_dir"
  printf "review the working tree and commit when satisfied; nothing was committed or pushed\n"
}

do_reject() {
  local req_id="$1"
  local reason_text="$2"
  local archive_dir stamp_line
  acquire_lock
  if [[ ! -e "$inbox_dir/$req_id" && ! -L "$inbox_dir/$req_id" ]]; then
    clear_reviewed_copy "$req_id"
    printf "request not found: %s\n" "$req_id" >&2
    exit 1
  fi
  if [[ -z "$reason_text" ]]; then
    reason_text="rejected from the host without a reason"
  fi
  stamp_line="$(date -u +%Y-%m-%dT%H:%M:%SZ) $reason_text"
  if [[ -e "$applied_dir/$req_id" || -L "$applied_dir/$req_id" ]]; then
    printf "%s\n" "$stamp_line" >> "$applied_dir/$req_id/result.txt"
    remove_inbox_entry "$req_id"
    clear_reviewed_copy "$req_id"
    printf "rejected %s: %s (inbox copy discarded, request already applied)\n" "$req_id" "$reason_text"
    return
  fi
  if [[ -e "$rejected_dir/$req_id" || -L "$rejected_dir/$req_id" ]]; then
    printf "%s\n" "$stamp_line" >> "$rejected_dir/$req_id/reason.txt"
    remove_inbox_entry "$req_id"
    clear_reviewed_copy "$req_id"
    printf "rejected %s: %s (inbox copy discarded, request already rejected)\n" "$req_id" "$reason_text"
    return
  fi
  archive_dir="$rejected_dir/$req_id"
  mkdir -- "$archive_dir"
  if make_snapshot "$req_id"; then
    cp -- "$cur_meta" "$archive_dir/meta.json"
    cp -- "$cur_patch" "$archive_dir/changes.patch"
    printf "%s\n" "$stamp_line" > "$archive_dir/reason.txt"
  else
    printf "%s (snapshot failed: %s)\n" "$stamp_line" "$fail_reason" > "$archive_dir/reason.txt"
  fi
  remove_inbox_entry "$req_id"
  clear_reviewed_copy "$req_id"
  clear_result_reason "$req_id"
  printf "rejected %s: %s\n" "$req_id" "$reason_text"
}

if [[ $# -lt 1 ]]; then
  usage >&2
  exit 2
fi
command_name="$1"
shift
case "$command_name" in
  list)
    if [[ $# -ne 0 ]]; then
      usage >&2
      exit 2
    fi
    do_list
    ;;
  show)
    if [[ $# -ne 1 ]]; then
      usage >&2
      exit 2
    fi
    if ! valid_id "$1"; then
      printf "invalid request id: %s\n" "$1" >&2
      exit 2
    fi
    do_show "$1"
    ;;
  check)
    check_id=""
    check_sha=""
    while [[ $# -gt 0 ]]; do
      case "$1" in
        --sha256)
          if [[ $# -lt 2 || -n "$check_sha" ]]; then
            usage >&2
            exit 2
          fi
          check_sha="$2"
          shift 2
          ;;
        --sha256=*)
          if [[ -n "$check_sha" ]]; then
            usage >&2
            exit 2
          fi
          check_sha="${1#--sha256=}"
          shift
          ;;
        *)
          if [[ -n "$check_id" ]]; then
            printf "check takes exactly one id and --sha256 <digest>\n" >&2
            usage >&2
            exit 2
          fi
          check_id="$1"
          shift
          ;;
      esac
    done
    if [[ -z "$check_id" || -z "$check_sha" ]]; then
      printf "check needs an id and a required --sha256 <digest> (run show first)\n" >&2
      usage >&2
      exit 2
    fi
    if ! valid_id "$check_id"; then
      printf "invalid request id: %s\n" "$check_id" >&2
      exit 2
    fi
    do_check "$check_id" "$check_sha"
    ;;
  apply)
    apply_id=""
    for arg in "$@"; do
      if [[ "$arg" == "--yes" ]]; then
        continue
      fi
      if [[ -n "$apply_id" ]]; then
        printf "apply takes exactly one id\n" >&2
        usage >&2
        exit 2
      fi
      apply_id="$arg"
    done
    if [[ -z "$apply_id" ]]; then
      printf "apply needs an explicit id; there is no apply-all mode\n" >&2
      usage >&2
      exit 2
    fi
    if ! valid_id "$apply_id"; then
      printf "invalid request id: %s\n" "$apply_id" >&2
      exit 2
    fi
    do_apply "$apply_id"
    ;;
  reject)
    if [[ $# -lt 1 ]]; then
      usage >&2
      exit 2
    fi
    req_id="$1"
    shift
    if ! valid_id "$req_id"; then
      printf "invalid request id: %s\n" "$req_id" >&2
      exit 2
    fi
    reason_text=""
    if [[ $# -gt 0 ]]; then
      reason_text="$*"
    fi
    do_reject "$req_id" "$reason_text"
    ;;
  -h|--help|help)
    usage
    ;;
  *)
    printf "unknown command: %s\n" "$command_name" >&2
    usage >&2
    exit 2
    ;;
esac
