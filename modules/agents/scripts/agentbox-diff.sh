if [[ $# -lt 1 || $# -gt 2 ]]; then
  printf "usage: agentbox-diff <repo> [message]\n" >&2
  exit 2
fi
repo_name="$1"
message=""
if [[ $# -eq 2 ]]; then
  message="$2"
fi
if [[ ! "$repo_name" =~ ^[A-Za-z0-9][A-Za-z0-9._-]*$ || "$repo_name" == *".."* ]]; then
  printf "invalid repo name: %s\n" "$repo_name" >&2
  exit 2
fi
orig_dir="/mnt/repos/$repo_name"
scratch_dir="/srv/scratch/$repo_name"
drop_dir="/mnt/drop"
if [[ ! -d "$orig_dir" ]]; then
  printf "snapshot not found: %s\n" "$orig_dir" >&2
  exit 1
fi
if [[ ! -d "$scratch_dir" ]]; then
  printf "edited copy not found: %s\n" "$scratch_dir" >&2
  exit 1
fi
if [[ ! -d "$drop_dir" ]]; then
  printf "drop inbox not mounted: %s\n" "$drop_dir" >&2
  exit 1
fi
if ! python3 - "$orig_dir" "$scratch_dir" <<'PY'
import fnmatch
import os
import stat
import sys
exclude_pats = [@agentboxExcludes@]
def excluded(name):
    return any(fnmatch.fnmatchcase(name, pat) for pat in exclude_pats)
def bad_name(rel):
    if any(ord(ch) < 32 or ord(ch) == 127 or ord(ch) > 127 for ch in rel):
        return True
    if any(ch.isspace() for ch in rel):
        return True
    return '"' in rel or "'" in rel or "\\" in rel
def link_target(rel, full):
    target = os.readlink(full)
    if os.path.isabs(target):
        return ("abs", target)
    resolved = os.path.normpath(os.path.join(os.path.dirname(rel), target))
    if resolved == ".." or resolved.startswith("../"):
        return ("escape", target)
    return ("rel", target)
def scan(root):
    entries = {}
    for dirpath, dirnames, filenames in os.walk(root):
        rel_dir = os.path.relpath(dirpath, root)
        kept_dirs = []
        for name in dirnames:
            if excluded(name):
                continue
            full = os.path.join(dirpath, name)
            rel = name if rel_dir == "." else rel_dir + "/" + name
            if bad_name(rel):
                print(f"unsupported path name: {rel!r}", file=sys.stderr)
                sys.exit(4)
            if os.path.islink(full):
                entries[rel] = ("symlink", link_target(rel, full))
                continue
            kept_dirs.append(name)
        dirnames[:] = kept_dirs
        for name in filenames:
            if excluded(name):
                continue
            full = os.path.join(dirpath, name)
            rel = name if rel_dir == "." else rel_dir + "/" + name
            if bad_name(rel):
                print(f"unsupported path name: {rel!r}", file=sys.stderr)
                sys.exit(4)
            if os.path.islink(full):
                entries[rel] = ("symlink", link_target(rel, full))
                continue
            info = os.lstat(full)
            if stat.S_ISREG(info.st_mode):
                entries[rel] = ("file", stat.S_IMODE(info.st_mode))
            else:
                entries[rel] = ("other", 0)
    return entries
orig_entries = scan(sys.argv[1])
new_entries = scan(sys.argv[2])
# Identical symlinks (including absolute or escaping ones that already
# existed in the snapshot) are harmless and produce no diff output.
# Anything that differs or exists on one side only is refused.
for rel in sorted(set(orig_entries) | set(new_entries)):
    orig = orig_entries.get(rel)
    new = new_entries.get(rel)
    if orig == new:
        continue
    if (orig is not None and orig[0] == "symlink") or (new is not None and new[0] == "symlink"):
        print(f"unsupported symlink change: {rel}", file=sys.stderr)
        sys.exit(4)
for rel in sorted(set(orig_entries).intersection(new_entries)):
    if orig_entries[rel] != new_entries[rel]:
        print(f"unsupported type, mode or symlink target change: {rel}", file=sys.stderr)
        sys.exit(4)
for rel, entry in list(orig_entries.items()) + list(new_entries.items()):
    if entry[0] == "other":
        print(f"unsupported non-regular file: {rel}", file=sys.stderr)
        sys.exit(4)
PY
then
  printf "unsupported names, types or modes in %s; refusing to diff\n" "$repo_name" >&2
  exit 1
fi
created="$(date -u +%Y-%m-%dT%H:%M:%SZ)"
stamp="$(date -u +%Y%m%dT%H%M%SZ)"
# Exit codes: 0 request created, 1 error, 2 usage, 3 no changes.
# mkdir is the atomic claim on the id; on a collision retry with a
# fresh random suffix instead of failing.
req_id=""
req_dir=""
for _attempt in 1 2 3 4 5 6 7 8; do
  suffix="$(od -An -N3 -tx1 /dev/urandom | tr -d " \n")"
  candidate_id="$stamp-$suffix"
  if mkdir -- "$drop_dir/$candidate_id" 2>/dev/null; then
    req_id="$candidate_id"
    req_dir="$drop_dir/$req_id"
    break
  fi
  if [[ ! -e "$drop_dir/$candidate_id" && ! -L "$drop_dir/$candidate_id" ]]; then
    printf "cannot create request dir in %s\n" "$drop_dir" >&2
    exit 1
  fi
done
if [[ -z "$req_dir" ]]; then
  printf "cannot allocate a unique request id in %s\n" "$drop_dir" >&2
  exit 1
fi
raw_patch="$(mktemp)"
trap 'rm -f "$raw_patch"' EXIT
exclude_args=()
for exclude_pat in @excludePatsList@; do
  exclude_args+=(-x "$exclude_pat")
done
diff_rc=0
diff -ruN --no-dereference "${exclude_args[@]}" \
  "$orig_dir" "$scratch_dir" > "$raw_patch" || diff_rc=$?
if [[ $diff_rc -eq 0 ]]; then
  rm -r -- "$req_dir"
  printf "no changes in %s; nothing to propose\n" "$repo_name" >&2
  exit 3
fi
if [[ $diff_rc -gt 1 ]]; then
  rm -r -- "$req_dir"
  printf "diff failed with exit code %s\n" "$diff_rc" >&2
  exit 1
fi
if ! python3 - "$orig_dir" "$scratch_dir" "$raw_patch" "$req_dir/changes.patch" <<'PY'
import sys
orig_root = sys.argv[1].rstrip("/")
new_root = sys.argv[2].rstrip("/")
raw_path = sys.argv[3]
out_path = sys.argv[4]
def rel(path, root):
    prefix = root + "/"
    if not path.startswith(prefix):
        print(f"path outside expected root: {path}", file=sys.stderr)
        sys.exit(2)
    return path[len(prefix):]
def is_epoch_stamp(rest):
    fields = rest.split()
    return len(fields) > 1 and (fields[1].startswith("1969-") or fields[1].startswith("1970-"))
with open(raw_path, encoding="utf-8", errors="surrogateescape") as handle:
    lines = handle.readlines()
out = []
for index, line in enumerate(lines):
    stripped = line.rstrip("\n")
    if stripped.startswith("diff -ruN ") or stripped.startswith("diff -r ") or stripped.startswith("diff -Nru "):
        fields = stripped.split()
        if len(fields) < 2:
            print("malformed diff header", file=sys.stderr)
            sys.exit(2)
        old_rel = rel(fields[-2], orig_root)
        new_rel = rel(fields[-1], new_root)
        out.append(f"diff --git a/{old_rel} b/{new_rel}\n")
        old_header = lines[index + 1] if index + 1 < len(lines) else ""
        new_header = lines[index + 2] if index + 2 < len(lines) else ""
        if old_header.startswith("--- ") and is_epoch_stamp(old_header[4:]):
            out.append("new file mode 100644\n")
        elif new_header.startswith("+++ ") and is_epoch_stamp(new_header[4:]):
            out.append("deleted file mode 100644\n")
    elif stripped.startswith("--- "):
        rest = stripped[4:]
        fields = rest.split()
        if not fields:
            print("malformed --- header", file=sys.stderr)
            sys.exit(2)
        if is_epoch_stamp(rest):
            out.append("--- /dev/null\n")
        else:
            out.append(f"--- a/{rel(fields[0], orig_root)}\n")
    elif stripped.startswith("+++ "):
        rest = stripped[4:]
        fields = rest.split()
        if not fields:
            print("malformed +++ header", file=sys.stderr)
            sys.exit(2)
        if is_epoch_stamp(rest):
            out.append("+++ /dev/null\n")
        else:
            out.append(f"+++ b/{rel(fields[0], new_root)}\n")
    elif stripped.startswith("Symbolic links "):
        print("symlink target changes are not supported", file=sys.stderr)
        sys.exit(3)
    elif stripped.startswith("Binary files "):
        print("binary file changes are not supported", file=sys.stderr)
        sys.exit(3)
    elif stripped.startswith("Only in "):
        print(f"skipping directory-only entry: {stripped}", file=sys.stderr)
        continue
    else:
        out.append(line)
with open(out_path, "w", encoding="utf-8", errors="surrogateescape") as handle:
    handle.writelines(out)
PY
then
  printf "failed to normalize diff\n" >&2
  rm -r -- "$req_dir"
  exit 1
fi
if ! python3 - "$req_dir/meta.json" "$repo_name" "$req_id" "$created" "$message" <<'PY'
import json
import sys
meta_path = sys.argv[1]
data = {
    "repo": sys.argv[2],
    "id": sys.argv[3],
    "created": sys.argv[4],
    "message": sys.argv[5],
}
with open(meta_path, "w", encoding="utf-8") as handle:
    json.dump(data, handle, indent=2)
    handle.write("\n")
PY
then
  printf "failed to write meta.json\n" >&2
  rm -r -- "$req_dir"
  exit 1
fi
patch_bytes="$(stat -c %s "$req_dir/changes.patch")"
meta_bytes="$(stat -c %s "$req_dir/meta.json")"
if [[ $((patch_bytes + meta_bytes)) -gt @maxRequestBytes@ ]]; then
  printf "request for %s is %s bytes (meta.json + changes.patch), over the %s-byte cap; refusing\n" "$repo_name" "$((patch_bytes + meta_bytes))" "@maxRequestBytes@" >&2
  rm -r -- "$req_dir"
  exit 1
fi
printf "created drop request %s\n" "$req_id"
printf "on the host, run: agentbox-apply show %s\n" "$req_id"
