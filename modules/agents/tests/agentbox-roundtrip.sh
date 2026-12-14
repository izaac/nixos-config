#!/usr/bin/env bash
# Offline round trip v5: guest diff into the inbox, host apply
# subcommands against host-only push state. Covers symlink attacks,
# required combined request sha256, inbox patch/meta swaps after
# check applying the reviewed copy only, re-check with a new hash,
# quoted paths, replay, excluded paths, in-tree symlinks, the host
# flock, and the guest diff no-changes exit code. When AGENTBOX_OR_HOST
# points at the built opencode-safe wrapper it also covers the launch
# decision (box reachable, unreachable fallback, AGENTBOX_REQUIRE=1)
# against stubs.
set -u
TEST_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# Binaries under test: AGENTBOX_APPLY / AGENTBOX_DIFF win, else PATH.
ROOT="${AGENTBOX_TEST_ROOT:-${TMPDIR:-/tmp}/agentbox-roundtrip}"
APPLY_BIN="${AGENTBOX_APPLY:-$(command -v agentbox-apply || true)}"
DIFF_BIN="${AGENTBOX_DIFF:-$(command -v agentbox-diff || true)}"
if [ -z "$APPLY_BIN" ] || [ ! -x "$APPLY_BIN" ]; then
  printf 'agentbox-roundtrip: set AGENTBOX_APPLY or put agentbox-apply on PATH\n' >&2
  exit 2
fi
if [ -z "$DIFF_BIN" ] || [ ! -x "$DIFF_BIN" ]; then
  printf 'agentbox-roundtrip: set AGENTBOX_DIFF or put agentbox-diff on PATH\n' >&2
  exit 2
fi
failures=0
check() {
  if [ "$2" = "$3" ]; then
    printf 'PASS %s\n' "$1"
  else
    printf 'FAIL %s (got %s want %s)\n' "$1" "$2" "$3"
    failures=$((failures + 1))
  fi
}
apply_cmd() {
  AGENTBOX_INBOX_DIR="$ROOT/inbox" AGENTBOX_PUSH_DIR="$ROOT/push" AGENTBOX_REPO_TESTREPO="$ROOT/repo" "$APPLY_BIN" "$@"
}
mk_req() {
  local id="$1" msg="$2"
  mkdir -p "$ROOT/inbox/$id"
  printf '{"repo": "testrepo", "id": "%s", "created": "2026-12-12T01:01:01Z", "message": "%s"}\n' "$id" "$msg" >"$ROOT/inbox/$id/meta.json"
}
# Combined digest: sha256("agentbox-request-v1\n" + "meta.json <len>\n" + meta
# + "changes.patch <len>\n" + patch), meta first.
req_sha() {
  local id="$1"
  python3 - "$ROOT/inbox/$id/meta.json" "$ROOT/inbox/$id/changes.patch" <<'PY'
import hashlib
import sys
h = hashlib.sha256()
h.update(b"agentbox-request-v1\n")
for name, path in (("meta.json", sys.argv[1]), ("changes.patch", sys.argv[2])):
    data = open(path, "rb").read()
    h.update(f"{name} {len(data)}\n".encode())
    h.update(data)
print(h.hexdigest())
PY
}

rm -rf "$ROOT"
mkdir -p "$ROOT/orig/testrepo/sub" "$ROOT/scratch/testrepo/sub" "$ROOT/inbox" "$ROOT/push" "$ROOT/repo/sub"
cd "$ROOT/repo" || exit 99
git init -q
git config user.email test@example.invalid
git config user.name test
printf 'one\ntwo\n' >a.txt
printf 'keep\n' >sub/b.txt
printf 'gone\n' >deleted.txt
git add -A
git -c commit.gpgsign=false commit -qm init

cp -a a.txt deleted.txt "$ROOT/orig/testrepo/"
cp -a sub/b.txt "$ROOT/orig/testrepo/sub/"
ln -s a.txt "$ROOT/orig/testrepo/link.txt"
ln -s sub "$ROOT/orig/testrepo/dirlink"
cp -a "$ROOT/orig/testrepo/." "$ROOT/scratch/testrepo/"
printf 'one\nTWO\n' >"$ROOT/scratch/testrepo/a.txt"
printf 'added\n' >"$ROOT/scratch/testrepo/added.txt"
printf 'extra\n' >>"$ROOT/scratch/testrepo/sub/b.txt"
rm "$ROOT/scratch/testrepo/deleted.txt"
mkdir -p "$ROOT/scratch/testrepo/node_modules" "$ROOT/scratch/testrepo/.aws"
printf 'junk\n' >"$ROOT/scratch/testrepo/node_modules/junk.txt"
printf 'secret\n' >"$ROOT/scratch/testrepo/.env"
printf 'creds\n' >"$ROOT/scratch/testrepo/.aws/credentials"
printf 'key\n' >"$ROOT/scratch/testrepo/id_rsa"
printf 'cert\n' >"$ROOT/scratch/testrepo/cert.p12"
mkdir -p "$ROOT/scratch/testrepo/.devenv"
printf 'junk\n' >"$ROOT/scratch/testrepo/.devenv/junk.txt"
printf 'junk\n' >"$ROOT/scratch/testrepo/result"
printf 'junk\n' >"$ROOT/scratch/testrepo/result-foo"

sed -e "s|/mnt/repos|$ROOT/orig|g" -e "s|/srv/scratch|$ROOT/scratch|g" -e "s|/mnt/drop|$ROOT/inbox|g" \
  "$DIFF_BIN" >"$ROOT/agentbox-diff-test"
chmod +x "$ROOT/agentbox-diff-test"

diff_out="$("$ROOT/agentbox-diff-test" testrepo "roundtrip test" 2>&1)"
diff_rc=$?
printf '%s\n' "$diff_out"
check "agentbox-diff exit" "$diff_rc" "0"
req_id="$(printf '%s\n' "$diff_out" | sed -n 's/created drop request //p')"
check "agentbox-diff printed an id" "$([ -n "$req_id" ] && echo yes)" "yes"
printf 'id=%s\n' "$req_id"
check "diff wrote only into inbox" "$([ -f "$ROOT/inbox/$req_id/meta.json" ] && echo yes || echo no)" "yes"
check "patch has no node_modules" "$(grep -c node_modules "$ROOT/inbox/$req_id/changes.patch" || true)" "0"
check "patch has no .aws" "$(grep -c aws "$ROOT/inbox/$req_id/changes.patch" || true)" "0"
check "patch has no id_rsa" "$(grep -c id_rsa "$ROOT/inbox/$req_id/changes.patch" || true)" "0"
check "patch has no p12" "$(grep -c p12 "$ROOT/inbox/$req_id/changes.patch" || true)" "0"
check "patch has no .devenv" "$(grep -c devenv "$ROOT/inbox/$req_id/changes.patch" || true)" "0"
check "patch has no result" "$(grep -c result "$ROOT/inbox/$req_id/changes.patch" || true)" "0"
check "patch has no identical symlink" "$(grep -c 'link.txt' "$ROOT/inbox/$req_id/changes.patch" || true)" "0"
check "patch has no identical dirlink" "$(grep -c 'dirlink' "$ROOT/inbox/$req_id/changes.patch" || true)" "0"
check "patch adds /dev/null for new file" "$(grep -c '^--- /dev/null' "$ROOT/inbox/$req_id/changes.patch" || true)" "1"
check "patch deletes via /dev/null" "$(grep -c '^+++ /dev/null' "$ROOT/inbox/$req_id/changes.patch" || true)" "1"

list_out="$(apply_cmd list 2>&1)"
list_rc=$?
printf '%s\n' "$list_out"
check "list exit" "$list_rc" "0"
check "list shows id repo message" "$(printf '%s' "$list_out" | grep -c "$req_id.*testrepo.*roundtrip test" || true)" "1"

show_out="$(apply_cmd show "$req_id" 2>&1)"
show_rc=$?
printf '%s\n' "$show_out"
check "show exit" "$show_rc" "0"
check "show prints full patch" "$(printf '%s' "$show_out" | grep -c '^+TWO' || true)" "1"
check "show prints patch sha256" "$(printf '%s' "$show_out" | grep -E -c '^patch_sha256=[0-9a-f]{64}$' || true)" "1"
check "show sha matches patch file" "$(printf '%s' "$show_out" | sed -n 's/^patch_sha256=//p')" "$(sha256sum "$ROOT/inbox/$req_id/changes.patch" | cut -d' ' -f1)"
check "show prints request sha256" "$(printf '%s' "$show_out" | grep -E -c '^request_sha256=[0-9a-f]{64}$' || true)" "1"
req_sha_from_show="$(printf '%s' "$show_out" | sed -n 's/^request_sha256=//p')"
check "show request sha matches combined digest" "$req_sha_from_show" "$(req_sha "$req_id")"
check "show prints exact check command" "$(printf '%s\n' "$show_out" | grep -c -F "agentbox-apply check $req_id --sha256 $req_sha_from_show" || true)" "1"
check "show did not apply" "$(cat "$ROOT/repo/a.txt")" "$(printf 'one\ntwo')"

_missing_hash_out="$(apply_cmd check "$req_id" 2>&1)"
check "check without --sha256 refused exit 2" "$?" "2"
check "check without hash stores no reviewed copy" "$([ -e "$ROOT/push/reviewed/$req_id" ] && echo yes || echo no)" "no"
wrong_hash_out="$(apply_cmd check "$req_id" --sha256 0000000000000000000000000000000000000000000000000000000000000000 2>&1)"
wrong_hash_rc=$?
printf '%s\n' "$wrong_hash_out"
check "check with wrong hash refused" "$([ "$wrong_hash_rc" -ne 0 ] && echo yes || echo no)" "yes"
check "wrong hash reason host-only" "$(grep -c 'request sha256 mismatch' "$ROOT/push/results/$req_id.reason.txt" || true)" "1"
check "wrong hash stores no reviewed copy" "$([ -e "$ROOT/push/reviewed/$req_id" ] && echo yes || echo no)" "no"

check_out="$(apply_cmd check "$req_id" --sha256 "$(req_sha "$req_id")" 2>&1)"
check_rc=$?
printf '%s\n' "$check_out"
check "check exit" "$check_rc" "0"
check "check stores reviewed request sha" "$(cat "$ROOT/push/reviewed/$req_id/request.sha256" 2>/dev/null)" "$(req_sha "$req_id")"
check "reviewed meta matches inbox meta" "$(cmp -s "$ROOT/inbox/$req_id/meta.json" "$ROOT/push/reviewed/$req_id/meta.json" && echo yes || echo no)" "yes"
check "reviewed patch matches inbox patch" "$(cmp -s "$ROOT/inbox/$req_id/changes.patch" "$ROOT/push/reviewed/$req_id/changes.patch" && echo yes || echo no)" "yes"
check "reviewed dir mode 700" "$(stat -c %a "$ROOT/push/reviewed")" "700"
check "reviewed id dir mode 700" "$(stat -c %a "$ROOT/push/reviewed/$req_id")" "700"
check "reviewed meta mode 600" "$(stat -c %a "$ROOT/push/reviewed/$req_id/meta.json")" "600"
check "reviewed patch mode 600" "$(stat -c %a "$ROOT/push/reviewed/$req_id/changes.patch")" "600"
check "reviewed digest mode 600" "$(stat -c %a "$ROOT/push/reviewed/$req_id/request.sha256")" "600"
check "check still pending" "$([ -d "$ROOT/inbox/$req_id" ] && echo yes || echo no)" "yes"
check "check did not apply" "$(cat "$ROOT/repo/a.txt")" "$(printf 'one\ntwo')"

_bare_out="$(apply_cmd 2>&1)"
check "bare invocation exit 2" "$?" "2"
_yes_out="$(apply_cmd apply --yes 2>&1)"
check "apply --yes without id exit 2" "$?" "2"

apply_out="$(apply_cmd apply "$req_id" 2>&1)"
apply_rc=$?
printf '%s\n' "$apply_out"
check "apply good patch exit" "$apply_rc" "0"
check "a.txt updated" "$(cat "$ROOT/repo/a.txt")" "$(printf 'one\nTWO')"
check "added.txt created" "$(cat "$ROOT/repo/added.txt")" "added"
check "deleted.txt removed" "$([ -e "$ROOT/repo/deleted.txt" ] && echo yes || echo no)" "no"
check "archived in push applied" "$([ -f "$ROOT/push/applied/$req_id/changes.patch" ] && echo yes || echo no)" "yes"
check "archive result has sha" "$(grep -c '^patch_sha256=' "$ROOT/push/applied/$req_id/result.txt" || true)" "1"
check "archive result has request sha" "$(grep -c '^request_sha256=' "$ROOT/push/applied/$req_id/result.txt" || true)" "1"
check "inbox entry removed after apply" "$([ -e "$ROOT/inbox/$req_id" ] && echo yes || echo no)" "no"
check "reviewed copy removed after apply" "$([ -e "$ROOT/push/reviewed/$req_id" ] && echo yes || echo no)" "no"
check "no commit made" "$(git -C "$ROOT/repo" log --oneline | wc -l | tr -d ' ')" "1"
saved_patch="$ROOT/saved-good.patch"
cp "$ROOT/push/applied/$req_id/changes.patch" "$saved_patch"
cp "$ROOT/push/applied/$req_id/meta.json" "$ROOT/saved-good-meta.json"

# Replay: same id and bytes recreated in the inbox after applied.
mkdir -p "$ROOT/inbox/$req_id"
cp "$ROOT/saved-good-meta.json" "$ROOT/inbox/$req_id/meta.json"
cp "$saved_patch" "$ROOT/inbox/$req_id/changes.patch"
replay_check="$(apply_cmd check "$req_id" --sha256 "$(req_sha "$req_id")" 2>&1)"
replay_check_rc=$?
printf '%s\n' "$replay_check"
check "replay check refused" "$([ "$replay_check_rc" -ne 0 ] && echo yes || echo no)" "yes"
check "replay reason host-only" "$(grep -c 'replay refused' "$ROOT/push/results/$req_id.reason.txt" || true)" "1"
_replay_apply="$(apply_cmd apply "$req_id" 2>&1)"
replay_apply_rc=$?
check "replay apply refused" "$([ "$replay_apply_rc" -ne 0 ] && echo yes || echo no)" "yes"
check "replay left repo alone" "$(cat "$ROOT/repo/a.txt")" "$(printf 'one\nTWO')"
_rej_replay="$(apply_cmd reject "$req_id" replay of applied request 2>&1)"
check "reject replay exit" "$?" "0"
check "replay inbox discarded" "$([ -e "$ROOT/inbox/$req_id" ] && echo yes || echo no)" "no"
check "applied archive intact" "$(grep -c '^+TWO' "$ROOT/push/applied/$req_id/changes.patch" || true)" "1"

# Patch swap in the inbox after check: apply must use the reviewed
# copy (FOUR), never the swapped inbox bytes (FIVE).
swap_id="20261212T020202Z-swap0001"
mk_req "$swap_id" "swap test"
cat >"$ROOT/inbox/$swap_id/changes.patch" <<'PATCH'
diff --git a/a.txt b/a.txt
--- a/a.txt
+++ b/a.txt
@@ -1,2 +1,2 @@
 one
-TWO
+FOUR
PATCH
_swap_check="$(apply_cmd check "$swap_id" --sha256 "$(req_sha "$swap_id")" 2>&1)"
check "swap initial check ok" "$?" "0"
check "swap reviewed patch has FOUR" "$(grep -c '^+FOUR' "$ROOT/push/reviewed/$swap_id/changes.patch" || true)" "1"
cat >"$ROOT/inbox/$swap_id/changes.patch" <<'PATCH'
diff --git a/a.txt b/a.txt
--- a/a.txt
+++ b/a.txt
@@ -1,2 +1,2 @@
 one
-TWO
+FIVE
PATCH
swap_apply="$(apply_cmd apply "$swap_id" 2>&1)"
swap_apply_rc=$?
printf '%s\n' "$swap_apply"
check "apply after inbox patch swap ok from reviewed copy" "$swap_apply_rc" "0"
check "reviewed patch applied not swapped patch" "$(cat "$ROOT/repo/a.txt")" "$(printf 'one\nFOUR')"
check "applied archive has reviewed FOUR not FIVE" "$(grep -c '^+FIVE' "$ROOT/push/applied/$swap_id/changes.patch" || true)" "0"
check "swap reviewed copy removed after apply" "$([ -e "$ROOT/push/reviewed/$swap_id" ] && echo yes || echo no)" "no"
check "swap inbox entry removed after apply" "$([ -e "$ROOT/inbox/$swap_id" ] && echo yes || echo no)" "no"

# meta.repo swap in the inbox after check: apply must use the
# reviewed meta (testrepo), not the swapped repo (evilrepo).
meta_id="20261212T020203Z-metaswap1"
mk_req "$meta_id" "meta swap test"
cat >"$ROOT/inbox/$meta_id/changes.patch" <<'PATCH'
diff --git a/a.txt b/a.txt
--- a/a.txt
+++ b/a.txt
@@ -1,2 +1,2 @@
 one
-FOUR
+FIVE
PATCH
_meta_check="$(apply_cmd check "$meta_id" --sha256 "$(req_sha "$meta_id")" 2>&1)"
check "meta swap initial check ok" "$?" "0"
printf '{"repo": "evilrepo", "id": "%s", "created": "2026-12-12T01:01:01Z", "message": "meta swap test"}\n' "$meta_id" >"$ROOT/inbox/$meta_id/meta.json"
meta_apply="$(apply_cmd apply "$meta_id" 2>&1)"
meta_apply_rc=$?
printf '%s\n' "$meta_apply"
check "apply after inbox meta.repo swap ok from reviewed copy" "$meta_apply_rc" "0"
check "reviewed repo applied not swapped repo" "$(cat "$ROOT/repo/a.txt")" "$(printf 'one\nFIVE')"
check "applied archive meta has reviewed testrepo" "$(grep -c '"repo": "testrepo"' "$ROOT/push/applied/$meta_id/meta.json" || true)" "1"
check "meta swap reviewed copy removed after apply" "$([ -e "$ROOT/push/reviewed/$meta_id" ] && echo yes || echo no)" "no"

# Edit in the inbox after check, then re-check with the new hash:
# the wrong (old) hash refuses and clears the reviewed copy, the
# new hash stores the edited bytes, and apply applies the edit.
recheck_id="20261212T020204Z-recheck1"
mk_req "$recheck_id" "recheck test"
cat >"$ROOT/inbox/$recheck_id/changes.patch" <<'PATCH'
diff --git a/a.txt b/a.txt
--- a/a.txt
+++ b/a.txt
@@ -1,2 +1,2 @@
 one
-FIVE
+SIX
PATCH
recheck_old_sha="$(req_sha "$recheck_id")"
_recheck_check="$(apply_cmd check "$recheck_id" --sha256 "$recheck_old_sha" 2>&1)"
check "recheck initial check ok" "$?" "0"
cat >"$ROOT/inbox/$recheck_id/changes.patch" <<'PATCH'
diff --git a/a.txt b/a.txt
--- a/a.txt
+++ b/a.txt
@@ -1,2 +1,2 @@
 one
-FIVE
+SEVEN
PATCH
_recheck_wrong="$(apply_cmd check "$recheck_id" --sha256 "$recheck_old_sha" 2>&1)"
recheck_wrong_rc=$?
check "recheck with old hash refused" "$([ "$recheck_wrong_rc" -ne 0 ] && echo yes || echo no)" "yes"
check "wrong recheck clears reviewed copy" "$([ -e "$ROOT/push/reviewed/$recheck_id" ] && echo yes || echo no)" "no"
recheck_new_out="$(apply_cmd show "$recheck_id" 2>&1)"
recheck_new_sha="$(printf '%s' "$recheck_new_out" | sed -n 's/^request_sha256=//p')"
check "recheck show new sha matches edited bytes" "$recheck_new_sha" "$(req_sha "$recheck_id")"
_recheck_check2="$(apply_cmd check "$recheck_id" --sha256 "$recheck_new_sha" 2>&1)"
check "recheck with new hash ok" "$?" "0"
check "reviewed copy picked up edit SEVEN" "$(grep -c '^+SEVEN' "$ROOT/push/reviewed/$recheck_id/changes.patch" || true)" "1"
_recheck_apply="$(apply_cmd apply "$recheck_id" 2>&1)"
check "recheck apply ok" "$?" "0"
check "edited patch applied after recheck" "$(cat "$ROOT/repo/a.txt")" "$(printf 'one\nSEVEN')"
check "recheck reviewed copy removed after apply" "$([ -e "$ROOT/push/reviewed/$recheck_id" ] && echo yes || echo no)" "no"

# Symlink attacks: leaf symlinks in the guest inbox must fail closed.
printf 'precious host data\n' >"$ROOT/victim.txt"
sym_id="20261212T030303Z-sym00001"
mk_req "$sym_id" "symlink patch"
printf 'diff --git a/a.txt b/a.txt\n--- a/a.txt\n+++ b/a.txt\n@@ -1 +1 @@\n-x\n+y\n' >"$ROOT/real.patch"
ln -s "$ROOT/victim.txt" "$ROOT/inbox/$sym_id/changes.patch"
ln -s "$ROOT/victim.txt" "$ROOT/inbox/$sym_id/reason.txt"
sym_show="$(apply_cmd show "$sym_id" 2>&1)"
sym_show_rc=$?
printf '%s\n' "$sym_show"
check "symlink patch show refused" "$([ "$sym_show_rc" -ne 0 ] && echo yes || echo no)" "yes"
check "show did not leak victim" "$(printf '%s' "$sym_show" | grep -c precious || true)" "0"
sym_apply="$(apply_cmd apply "$sym_id" 2>&1)"
sym_apply_rc=$?
printf '%s\n' "$sym_apply"
check "symlink patch apply refused" "$([ "$sym_apply_rc" -ne 0 ] && echo yes || echo no)" "yes"
check "victim untouched" "$(cat "$ROOT/victim.txt")" "precious host data"
check "symlink reason host-only" "$(grep -c 'no reviewed request' "$ROOT/push/results/$sym_id.reason.txt" || true)" "1"
check "inbox reason leaf still a symlink" "$([ -L "$ROOT/inbox/$sym_id/reason.txt" ] && echo yes || echo no)" "yes"
sym_list="$(apply_cmd list 2>&1)"
check "list survives symlink request" "$(printf '%s' "$sym_list" | grep -c "$sym_id" || true)" "1"
rm "$ROOT/inbox/$sym_id/changes.patch" "$ROOT/inbox/$sym_id/reason.txt"
cp "$ROOT/real.patch" "$ROOT/inbox/$sym_id/changes.patch"
printf 'x\n' >"$ROOT/repo/a.txt.tmp"
rm "$ROOT/repo/a.txt.tmp"
_sym_rej="$(apply_cmd reject "$sym_id" symlink request rejected 2>&1)"
check "reject after symlink cleanup exit" "$?" "0"
check "symlink-era request archived" "$([ -f "$ROOT/push/rejected/$sym_id/reason.txt" ] && echo yes || echo no)" "yes"
check "victim still untouched" "$(cat "$ROOT/victim.txt")" "precious host data"

# Quoted and whitespace paths fail closed.
quote_id="20261212T040404Z-quote001"
mk_req "$quote_id" "quoted path"
cat >"$ROOT/inbox/$quote_id/changes.patch" <<'PATCH'
diff --git "a/sp ace.txt" "b/sp ace.txt"
--- "a/sp ace.txt"
+++ "b/sp ace.txt"
@@ -1 +1 @@
-x
+y
PATCH
quote_out="$(apply_cmd check "$quote_id" --sha256 "$(req_sha "$quote_id")" 2>&1)"
quote_rc=$?
printf '%s\n' "$quote_out"
check "quoted path check refused" "$([ "$quote_rc" -ne 0 ] && echo yes || echo no)" "yes"
check "quoted path repo file absent" "$([ -e "$ROOT/repo/sp ace.txt" ] && echo yes || echo no)" "no"
_quote_rej="$(apply_cmd reject "$quote_id" quoted path 2>&1)"
check "quoted path reject exit" "$?" "0"

space_id="20261212T040405Z-space001"
mk_req "$space_id" "whitespace path"
cat >"$ROOT/inbox/$space_id/changes.patch" <<'PATCH'
diff --git a/sp ace2.txt b/sp ace2.txt
--- a/sp ace2.txt
+++ b/sp ace2.txt
@@ -1 +1 @@
-x
+y
PATCH
_space_out="$(apply_cmd apply "$space_id" 2>&1)"
space_out_rc=$?
check "whitespace path apply refused" "$([ "$space_out_rc" -ne 0 ] && echo yes || echo no)" "yes"
_space_rej="$(apply_cmd reject "$space_id" whitespace path 2>&1)"
check "whitespace path reject exit" "$?" "0"

# Rename into a forbidden path is caught on the new side too.
ren_id="20261212T050505Z-rename01"
mk_req "$ren_id" "rename to env"
cat >"$ROOT/inbox/$ren_id/changes.patch" <<'PATCH'
diff --git a/a.txt b/.env
similarity index 90%
rename from a.txt
rename to .env
--- a/a.txt
+++ b/.env
@@ -1,2 +1,2 @@
 one
-SEVEN
+pwned
PATCH
ren_out="$(apply_cmd check "$ren_id" --sha256 "$(req_sha "$ren_id")" 2>&1)"
ren_rc=$?
printf '%s\n' "$ren_out"
check "rename to .env refused" "$([ "$ren_rc" -ne 0 ] && echo yes || echo no)" "yes"
check "rename target not created" "$([ -e "$ROOT/repo/.env" ] && echo yes || echo no)" "no"
_ren_rej="$(apply_cmd reject "$ren_id" rename to env 2>&1)"
check "rename reject exit" "$?" "0"

# Excluded paths from the shared policy are rejected on the host.
excl_id="20261212T060606Z-excl0001"
mk_req "$excl_id" "touch node_modules"
cat >"$ROOT/inbox/$excl_id/changes.patch" <<'PATCH'
diff --git a/node_modules/junk.txt b/node_modules/junk.txt
new file mode 100644
--- /dev/null
+++ b/node_modules/junk.txt
@@ -0,0 +1 @@
+junk
PATCH
_excl_check="$(apply_cmd check "$excl_id" --sha256 "$(req_sha "$excl_id")" 2>&1)"
excl_check_rc=$?
check "excluded path check refused" "$([ "$excl_check_rc" -ne 0 ] && echo yes || echo no)" "yes"
check "excluded reason host-only" "$(grep -c 'excluded path' "$ROOT/push/results/$excl_id.reason.txt" || true)" "1"
check "excluded check stores no reviewed copy" "$([ -e "$ROOT/push/reviewed/$excl_id" ] && echo yes || echo no)" "no"
excl_out="$(apply_cmd apply "$excl_id" 2>&1)"
excl_rc=$?
printf '%s\n' "$excl_out"
check "excluded path apply refused" "$([ "$excl_rc" -ne 0 ] && echo yes || echo no)" "yes"
check "unchecked apply reason host-only" "$(grep -c 'no reviewed request' "$ROOT/push/results/$excl_id.reason.txt" || true)" "1"
check "excluded file not created" "$([ -e "$ROOT/repo/node_modules/junk.txt" ] && echo yes || echo no)" "no"
_excl_rej="$(apply_cmd reject "$excl_id" excluded path 2>&1)"
check "excluded reject exit" "$?" "0"

# Directory excludes carry a trailing slash in the shared list; host check
# must refuse a file inside each dir and still pass similar-looking sources.
dn=0
for dp in .ssh/x .kube/config .aws/credentials .gnupg/x .docker/x .terraform/x sub/.ssh/x; do
  dn=$((dn + 1))
  dir_id="20261212T0707${dn}0Z-dirx000${dn}"
  mk_req "$dir_id" "touch $dp"
  printf 'diff --git a/%s b/%s\nnew file mode 100644\n--- /dev/null\n+++ b/%s\n@@ -0,0 +1 @@\n+x\n' "$dp" "$dp" "$dp" >"$ROOT/inbox/$dir_id/changes.patch"
  _dir_out="$(apply_cmd check "$dir_id" --sha256 "$(req_sha "$dir_id")" 2>&1)"
  dir_rc=$?
  check "dir exclude $dp refused" "$([ "$dir_rc" -ne 0 ] && echo yes || echo no)" "yes"
  check "dir exclude $dp reason" "$(grep -c 'excluded path' "$ROOT/push/results/$dir_id.reason.txt" 2>/dev/null || true)" "1"
done
ok_id="20261212T070800Z-dirok001"
mk_req "$ok_id" "legit similar names"
: >"$ROOT/inbox/$ok_id/changes.patch"
for lp in src/lib/util.ts docs/secrets.md sub/kubeconfig.po.ts; do
  printf 'diff --git a/%s b/%s\nnew file mode 100644\n--- /dev/null\n+++ b/%s\n@@ -0,0 +1 @@\n+x\n' "$lp" "$lp" "$lp" >>"$ROOT/inbox/$ok_id/changes.patch"
done
_ok_out="$(apply_cmd check "$ok_id" --sha256 "$(req_sha "$ok_id")" 2>&1)"
check "legit similar names pass check" "$?" "0"

# Guest diff: files inside excluded dirs never reach the patch.
mkdir -p "$ROOT/orig/dirrepo" "$ROOT/scratch/dirrepo"
printf 'base\n' >"$ROOT/orig/dirrepo/base.txt"
cp -a "$ROOT/orig/dirrepo/." "$ROOT/scratch/dirrepo/"
for dp in .ssh/x .kube/config .aws/profile .gnupg/x .docker/x .terraform/x sub/.ssh/x \
  src/lib/util.ts docs/secrets.md kubeconfig.po.ts; do
  mkdir -p "$ROOT/scratch/dirrepo/$(dirname "$dp")"
  printf 'new\n' >"$ROOT/scratch/dirrepo/$dp"
done
gd_out="$("$ROOT/agentbox-diff-test" dirrepo "dir excludes" 2>&1)"
check "guest dir-exclude diff exit" "$?" "0"
gd_id="$(printf '%s\n' "$gd_out" | sed -n 's/created drop request //p')"
gd_patch="$ROOT/inbox/$gd_id/changes.patch"
for dp in .ssh/ .kube/ .aws/ .gnupg/ .docker/ .terraform/; do
  check "guest patch has no $dp" "$(grep -c -- "/$dp" "$gd_patch" || true)" "0"
done
for lp in src/lib/util.ts docs/secrets.md kubeconfig.po.ts; do
  check "guest patch keeps $lp" "$(grep -c -- "^+++ b/$lp\$" "$gd_patch" || true)" "1"
done

aws_id="20261212T060607Z-aws00001"
mk_req "$aws_id" "touch aws"
cat >"$ROOT/inbox/$aws_id/changes.patch" <<'PATCH'
diff --git a/.aws/credentials b/.aws/credentials
new file mode 100644
--- /dev/null
+++ b/.aws/credentials
@@ -0,0 +1 @@
+creds
PATCH
_aws_out="$(apply_cmd check "$aws_id" --sha256 "$(req_sha "$aws_id")" 2>&1)"
aws_out_rc=$?
check ".aws path check refused" "$([ "$aws_out_rc" -ne 0 ] && echo yes || echo no)" "yes"
_aws_rej="$(apply_cmd reject "$aws_id" aws path 2>&1)"
check ".aws reject exit" "$?" "0"

# Guest cannot hold the host lock: fake lock and archive dirs in the
# inbox are just unreadable pending entries, apply still works.
# Apply without a prior check is refused (no reviewed copy).
mkdir -p "$ROOT/inbox/.apply.lock" "$ROOT/inbox/applied" "$ROOT/inbox/results"
lock_id="20261212T070707Z-locktest1"
mk_req "$lock_id" "lock test"
cat >"$ROOT/inbox/$lock_id/changes.patch" <<'PATCH'
diff --git a/a.txt b/a.txt
--- a/a.txt
+++ b/a.txt
@@ -1,2 +1,2 @@
 one
-SEVEN
+EIGHT
PATCH
_nocheck_out="$(apply_cmd apply "$lock_id" 2>&1)"
nocheck_out_rc=$?
check "apply without check refused" "$([ "$nocheck_out_rc" -ne 0 ] && echo yes || echo no)" "yes"
check "no-lock reason host-only" "$(grep -c 'no reviewed request' "$ROOT/push/results/$lock_id.reason.txt" || true)" "1"
check "no-check left repo alone" "$(cat "$ROOT/repo/a.txt")" "$(printf 'one\nSEVEN')"
_lock_check="$(apply_cmd check "$lock_id" --sha256 "$(req_sha "$lock_id")" 2>&1)"
check "lock test check ok" "$?" "0"
lock_out="$(apply_cmd apply "$lock_id" 2>&1)"
lock_rc=$?
printf '%s\n' "$lock_out"
check "apply works despite fake guest lock" "$lock_rc" "0"
check "lock test applied" "$(cat "$ROOT/repo/a.txt")" "$(printf 'one\nEIGHT')"
check "lock test reviewed copy removed" "$([ -e "$ROOT/push/reviewed/$lock_id" ] && echo yes || echo no)" "no"
check "real lock not held after exit" "$(flock -n "$ROOT/push/.apply.flock" true && echo yes || echo no)" "yes"
check "no archive staging leftovers" "$(find "$ROOT/push/applied" -maxdepth 1 -name '.staging.*' | wc -l | tr -d ' ')" "0"
check "no snapshot temp leftovers" "$(ls -d "$ROOT/push"/.snap.* 2>/dev/null | wc -l | tr -d ' ')" "0"
rm -rf "$ROOT/inbox/.apply.lock" "$ROOT/inbox/applied" "$ROOT/inbox/results"

# A held host lock blocks check, apply and reject; a lock file left
# behind by a dead holder (flock is released by the kernel) does not.
held_id="20261212T070709Z-heldlock1"
mk_req "$held_id" "held lock test"
cat >"$ROOT/inbox/$held_id/changes.patch" <<'PATCH'
diff --git a/a.txt b/a.txt
--- a/a.txt
+++ b/a.txt
@@ -1,2 +1,2 @@
 one
-EIGHT
+NINE
PATCH
held_out="$(
  exec 9>>"$ROOT/push/.apply.flock"
  flock -n 9 || exit 98
  apply_cmd check "$held_id" --sha256 "$(req_sha "$held_id")" 2>&1
)"
held_rc=$?
printf '%s\n' "$held_out"
check "check refused while lock held" "$held_rc" "1"
check "held lock message" "$(printf '%s' "$held_out" | grep -c 'agentbox-apply already running' || true)" "1"
check "held lock stores no reviewed copy" "$([ -e "$ROOT/push/reviewed/$held_id" ] && echo yes || echo no)" "no"
_held_rej="$(apply_cmd reject "$held_id" held lock test 2>&1)"
check "reject works after holder exits" "$?" "0"

# Reject removes the reviewed copy.
rejlock_id="20261212T070708Z-rejlock1"
mk_req "$rejlock_id" "reject lock test"
cat >"$ROOT/inbox/$rejlock_id/changes.patch" <<'PATCH'
diff --git a/a.txt b/a.txt
--- a/a.txt
+++ b/a.txt
@@ -1,2 +1,2 @@
 one
-EIGHT
+NINE
PATCH
_rejlock_check="$(apply_cmd check "$rejlock_id" --sha256 "$(req_sha "$rejlock_id")" 2>&1)"
check "reject-test check ok" "$?" "0"
check "reject-test reviewed copy stored" "$([ -f "$ROOT/push/reviewed/$rejlock_id/request.sha256" ] && echo yes || echo no)" "yes"
mkdir -p "$ROOT/push/applied/.staging.$rejlock_id"
stale_out="$(apply_cmd apply "$rejlock_id" 2>&1)"
stale_rc=$?
printf '%s\n' "$stale_out"
check "apply refused on stale staging dir" "$stale_rc" "1"
check "stale staging left repo alone" "$(cat "$ROOT/repo/a.txt")" "$(printf 'one\nEIGHT')"
check "stale staging not archived" "$([ -e "$ROOT/push/applied/$rejlock_id" ] && echo yes || echo no)" "no"
rmdir "$ROOT/push/applied/.staging.$rejlock_id"
_rejlock_out="$(apply_cmd reject "$rejlock_id" reject lock test 2>&1)"
check "reject exit" "$?" "0"
check "reject removes reviewed copy" "$([ -e "$ROOT/push/reviewed/$rejlock_id" ] && echo yes || echo no)" "no"
check "reject left repo alone" "$(cat "$ROOT/repo/a.txt")" "$(printf 'one\nEIGHT')"

# Host validator: modes, hook paths and control bytes. Patches are
# hand-crafted in the inbox format; each must be refused by check with a
# one-line reason that names the offence, and must leave no reviewed copy.
expect_refused() {
  local id="$1" label="$2" pattern="$3"
  mk_req "$id" "$label"
  cat >"$ROOT/inbox/$id/changes.patch"
  local out rc
  out="$(apply_cmd check "$id" --sha256 "$(req_sha "$id")" 2>&1)"
  rc=$?
  printf '%s\n' "$out"
  check "$label check refused" "$([ "$rc" -ne 0 ] && echo yes || echo no)" "yes"
  check "$label reason names the offence" "$(grep -c -e "$pattern" "$ROOT/push/results/$id.reason.txt" || true)" "1"
  check "$label reason is one line" "$(wc -l <"$ROOT/push/results/$id.reason.txt" | tr -d ' ')" "1"
  check "$label stores no reviewed copy" "$([ -e "$ROOT/push/reviewed/$id" ] && echo yes || echo no)" "no"
  apply_cmd reject "$id" "$label" >/dev/null 2>&1
}
expect_refused "20261212T080801Z-modeexec1" "executable new file" "forbidden file mode in patch: '100755'" <<'PATCH'
diff --git a/tool.sh b/tool.sh
new file mode 100755
--- /dev/null
+++ b/tool.sh
@@ -0,0 +1 @@
+echo hi
PATCH
expect_refused "20261212T080802Z-modechg001" "mode change" "mode change not supported" <<'PATCH'
diff --git a/a.txt b/a.txt
old mode 100644
new mode 100755
PATCH
expect_refused "20261212T080803Z-indexexec1" "index line mode" "forbidden file mode in patch: '100755'" <<'PATCH'
diff --git a/a.txt b/a.txt
index 1111111..2222222 100755
--- a/a.txt
+++ b/a.txt
@@ -1,2 +1,2 @@
 one
-EIGHT
+TEN
PATCH
expect_refused "20261212T080804Z-gitlink001" "gitlink" "forbidden file mode in patch: '160000'" <<'PATCH'
diff --git a/vendor/sub b/vendor/sub
new file mode 160000
index 0000000..1234567
--- /dev/null
+++ b/vendor/sub
@@ -0,0 +1 @@
+Subproject commit 1234567890123456789012345678901234567890
PATCH
expect_refused "20261212T080805Z-husky0001" "husky hook" "git hook path in patch" <<'PATCH'
diff --git a/.husky/pre-commit b/.husky/pre-commit
new file mode 100644
--- /dev/null
+++ b/.husky/pre-commit
@@ -0,0 +1 @@
+echo hi
PATCH
expect_refused "20261212T080806Z-githooks01" "git-hooks dir" "git hook path in patch" <<'PATCH'
diff --git a/git-hooks/pre-commit b/git-hooks/pre-commit
new file mode 100644
--- /dev/null
+++ b/git-hooks/pre-commit
@@ -0,0 +1 @@
+echo hi
PATCH
expect_refused "20261212T080807Z-dotgithook1" "nested .githooks dir" "git hook path in patch" <<'PATCH'
diff --git a/tools/.githooks/pre-push b/tools/.githooks/pre-push
new file mode 100644
--- /dev/null
+++ b/tools/.githooks/pre-push
@@ -0,0 +1 @@
+echo hi
PATCH

git -C "$ROOT/repo" config core.hooksPath tools/myhooks
expect_refused "20261212T080808Z-hookspath1" "core.hooksPath relative" "core.hooksPath path in patch" <<'PATCH'
diff --git a/tools/myhooks/pre-commit b/tools/myhooks/pre-commit
new file mode 100644
--- /dev/null
+++ b/tools/myhooks/pre-commit
@@ -0,0 +1 @@
+echo hi
PATCH
git -C "$ROOT/repo" config core.hooksPath "$ROOT/repo/abs-hooks"
expect_refused "20261212T080809Z-hookspath2" "core.hooksPath absolute" "core.hooksPath path in patch" <<'PATCH'
diff --git a/abs-hooks/commit-msg b/abs-hooks/commit-msg
new file mode 100644
--- /dev/null
+++ b/abs-hooks/commit-msg
@@ -0,0 +1 @@
+echo hi
PATCH
# A hooksPath outside the repo cannot be reached by a patch: ordinary patches pass.
git -C "$ROOT/repo" config core.hooksPath "$ROOT/outside-hooks"
okhook_id="20261212T080810Z-hookspath3"
mk_req "$okhook_id" "hooksPath outside repo"
cat >"$ROOT/inbox/$okhook_id/changes.patch" <<'PATCH'
diff --git a/plain.txt b/plain.txt
new file mode 100644
--- /dev/null
+++ b/plain.txt
@@ -0,0 +1 @@
+plain
PATCH
_okhook_check="$(apply_cmd check "$okhook_id" --sha256 "$(req_sha "$okhook_id")" 2>&1)"
check "core.hooksPath outside repo does not block a plain patch" "$?" "0"
apply_cmd reject "$okhook_id" "hooksPath outside repo" >/dev/null 2>&1
git -C "$ROOT/repo" config --unset core.hooksPath

# Terminal control bytes: check refuses, show and list print them escaped,
# and the digests still cover the real bytes.
esc_id="20261212T080811Z-escbyte001"
mk_req "$esc_id" "esc byte"
printf 'diff --git a/a.txt b/a.txt\n--- a/a.txt\n+++ b/a.txt\n@@ -1,2 +1,2 @@\n one\n-EIGHT\n+\033[2Jowned\n' >"$ROOT/inbox/$esc_id/changes.patch"
esc_show="$(apply_cmd show "$esc_id" 2>&1)"
check "show of patch with ESC exits 0" "$?" "0"
check "show output has no raw ESC byte" "$(printf '%s' "$esc_show" | LC_ALL=C grep -c "$(printf '\033')" || true)" "0"
check "show output renders ESC as visible escape" "$(printf '%s' "$esc_show" | grep -c -F '+\x1b[2Jowned' || true)" "1"
check "show patch_sha256 is of the real bytes" "$(printf '%s' "$esc_show" | sed -n 's/^patch_sha256=//p')" "$(sha256sum "$ROOT/inbox/$esc_id/changes.patch" | cut -d' ' -f1)"
esc_out="$(apply_cmd check "$esc_id" --sha256 "$(req_sha "$esc_id")" 2>&1)"
esc_rc=$?
printf '%s\n' "$esc_out"
check "check refuses ESC byte" "$([ "$esc_rc" -ne 0 ] && echo yes || echo no)" "yes"
check "ESC reason names the byte" "$(grep -c 'control byte 0x1b' "$ROOT/push/results/$esc_id.reason.txt" || true)" "1"
check "ESC check stores no reviewed copy" "$([ -e "$ROOT/push/reviewed/$esc_id" ] && echo yes || echo no)" "no"
mk_req "$esc_id" 'list\u001b[2Jmsg'
esc_list="$(apply_cmd list 2>&1)"
check "list output has no raw ESC byte" "$(printf '%s' "$esc_list" | LC_ALL=C grep -c "$(printf '\033')" || true)" "0"
check "list renders ESC as visible escape" "$(printf '%s' "$esc_list" | grep -c -F 'list\x1b[2Jmsg' || true)" "1"
apply_cmd reject "$esc_id" "esc byte" >/dev/null 2>&1

# Guest diff fails closed on bad names, modes, and symlinks.
inbox_before="$(ls -1 "$ROOT/inbox" | wc -l | tr -d ' ')"
printf 'x\n' >"$ROOT/scratch/testrepo/sp ace.txt"
badname_out="$("$ROOT/agentbox-diff-test" testrepo "bad name" 2>&1)"
badname_rc=$?
printf '%s\n' "$badname_out"
check "guest diff refuses whitespace name" "$([ "$badname_rc" -ne 0 ] && echo yes || echo no)" "yes"
check "guest diff wrote no request for bad name" "$(ls -1 "$ROOT/inbox" | wc -l | tr -d ' ')" "$inbox_before"
rm "$ROOT/scratch/testrepo/sp ace.txt"

printf 'one\ntwo\n' >"$ROOT/scratch/testrepo/a.txt"
chmod 755 "$ROOT/scratch/testrepo/a.txt"
mode_out="$("$ROOT/agentbox-diff-test" testrepo "mode only" 2>&1)"
mode_rc=$?
printf '%s\n' "$mode_out"
check "guest diff refuses mode-only change" "$([ "$mode_rc" -ne 0 ] && echo yes || echo no)" "yes"
chmod 644 "$ROOT/scratch/testrepo/a.txt"

rm "$ROOT/scratch/testrepo/link.txt"
ln -s sub/b.txt "$ROOT/scratch/testrepo/link.txt"
link_out="$("$ROOT/agentbox-diff-test" testrepo "symlink target change" 2>&1)"
link_rc=$?
printf '%s\n' "$link_out"
check "guest diff refuses symlink target change" "$([ "$link_rc" -ne 0 ] && echo yes || echo no)" "yes"
check "guest diff wrote no request for target change" "$(ls -1 "$ROOT/inbox" | wc -l | tr -d ' ')" "$inbox_before"
rm "$ROOT/scratch/testrepo/link.txt"
ln -s a.txt "$ROOT/scratch/testrepo/link.txt"

ln -s /etc/passwd "$ROOT/scratch/testrepo/abslink.txt"
abs_out="$("$ROOT/agentbox-diff-test" testrepo "absolute symlink" 2>&1)"
abs_rc=$?
printf '%s\n' "$abs_out"
check "guest diff refuses absolute symlink" "$([ "$abs_rc" -ne 0 ] && echo yes || echo no)" "yes"
rm "$ROOT/scratch/testrepo/abslink.txt"

ln -s ../outside.txt "$ROOT/scratch/testrepo/esclink.txt"
esc_out="$("$ROOT/agentbox-diff-test" testrepo "escaping symlink" 2>&1)"
esc_rc=$?
printf '%s\n' "$esc_out"
check "guest diff refuses escaping symlink" "$([ "$esc_rc" -ne 0 ] && echo yes || echo no)" "yes"
rm "$ROOT/scratch/testrepo/esclink.txt"

ln -s a.txt "$ROOT/scratch/testrepo/newlink.txt"
newlink_out="$("$ROOT/agentbox-diff-test" testrepo "new symlink" 2>&1)"
newlink_rc=$?
printf '%s\n' "$newlink_out"
check "guest diff refuses new symlink" "$([ "$newlink_rc" -ne 0 ] && echo yes || echo no)" "yes"
check "guest diff wrote no request for new symlink" "$(ls -1 "$ROOT/inbox" | wc -l | tr -d ' ')" "$inbox_before"
rm "$ROOT/scratch/testrepo/newlink.txt"

mkfifo "$ROOT/scratch/testrepo/pipe.fifo"
fifo_out="$("$ROOT/agentbox-diff-test" testrepo "special file" 2>&1)"
fifo_rc=$?
printf '%s\n' "$fifo_out"
check "guest diff refuses special file" "$([ "$fifo_rc" -ne 0 ] && echo yes || echo no)" "yes"
rm "$ROOT/scratch/testrepo/pipe.fifo"

ln -s ../a.txt "$ROOT/orig/testrepo/sub/uplink.txt"
ln -s ../a.txt "$ROOT/scratch/testrepo/sub/uplink.txt"
same_out="$("$ROOT/agentbox-diff-test" testrepo "identical upward symlink" 2>&1)"
same_rc=$?
printf '%s\n' "$same_out"
check "guest diff allows identical in-tree symlink" "$same_rc" "0"
same_id="$(printf '%s\n' "$same_out" | sed -n 's/created drop request //p')"
check "identical symlink patch has no uplink" "$(grep -c uplink "$ROOT/inbox/$same_id/changes.patch" || true)" "0"
rm -rf "$ROOT/inbox/$same_id"
check "identical symlink request cleaned up" "$(ls -1 "$ROOT/inbox" | wc -l | tr -d ' ')" "$inbox_before"
rm "$ROOT/orig/testrepo/sub/uplink.txt" "$ROOT/scratch/testrepo/sub/uplink.txt"

ln -s /etc/hostname "$ROOT/orig/testrepo/abssame.txt"
ln -s /etc/hostname "$ROOT/scratch/testrepo/abssame.txt"
abssame_out="$("$ROOT/agentbox-diff-test" testrepo "identical absolute symlink" 2>&1)"
abssame_rc=$?
printf '%s\n' "$abssame_out"
check "guest diff allows identical absolute symlink" "$abssame_rc" "0"
abssame_id="$(printf '%s\n' "$abssame_out" | sed -n 's/created drop request //p')"
check "identical absolute symlink not in patch" "$(grep -c abssame "$ROOT/inbox/$abssame_id/changes.patch" || true)" "0"
rm -rf "$ROOT/inbox/$abssame_id"
check "identical absolute symlink request cleaned up" "$(ls -1 "$ROOT/inbox" | wc -l | tr -d ' ')" "$inbox_before"
rm "$ROOT/orig/testrepo/abssame.txt" "$ROOT/scratch/testrepo/abssame.txt"

# No changes exits 3 (distinct from errors, which exit 1) and leaves
# no request dir behind.
mkdir -p "$ROOT/orig/samerepo" "$ROOT/scratch/samerepo"
printf 'same\n' >"$ROOT/orig/samerepo/s.txt"
printf 'same\n' >"$ROOT/scratch/samerepo/s.txt"
nochange_out="$("$ROOT/agentbox-diff-test" samerepo "no changes" 2>&1)"
nochange_rc=$?
printf '%s\n' "$nochange_out"
check "guest diff no changes exit 3" "$nochange_rc" "3"
check "guest diff no changes wrote no request" "$(ls -1 "$ROOT/inbox" | wc -l | tr -d ' ')" "$inbox_before"
_missing_out="$("$ROOT/agentbox-diff-test" nosuchrepo 2>&1)"
check "guest diff missing snapshot exit 1" "$?" "1"

empty_out="$(apply_cmd list 2>&1)"
empty_rc=$?
printf '%s\n' "$empty_out"
check "empty list exit" "$empty_rc" "0"

# opencode-safe launch decision, offline against stubs. The built wrapper
# has store paths baked in, so they are rewritten to stubs, as the diff
# test does for its mount points. Skipped when AGENTBOX_OR_HOST is unset.
OSAFE_SRC="${AGENTBOX_OR_HOST:-}"
if [ -z "$OSAFE_SRC" ] || [ ! -r "$OSAFE_SRC" ]; then
  printf 'SKIP opencode-safe cases (AGENTBOX_OR_HOST not set)\n'
else
  OS="$ROOT/osafe"
  rm -rf "$OS"
  mkdir -p "$OS/bin"
  OS_PORT="$(python3 -c 'import socket; s = socket.socket(); s.bind(("127.0.0.1", 0)); print(s.getsockname()[1])')"
  cat >"$OS/bin/systemctl" <<'STUB'
#!/usr/bin/env bash
[ "$STUB_VM" = active ]
STUB
  cat >"$OS/bin/agentbox-ssh" <<'STUB'
#!/usr/bin/env bash
if [ "$*" = true ]; then
  [ "$STUB_SSH" = ok ] && exit 0
  echo "Permission denied (publickey)" >&2
  exit 255
fi
[ "$STUB_GUEST" = active ]
STUB
  cat >"$OS/bin/agentbox-serve" <<STUB
#!/usr/bin/env bash
echo "serve started" >>"$OS/log"
if [ "\$STUB_SERVE" = ok ]; then
  exec python3 -c 'import socket, sys, time
s = socket.socket()
s.setsockopt(socket.SOL_SOCKET, socket.SO_REUSEADDR, 1)
s.bind(("127.0.0.1", int(sys.argv[1])))
s.listen(5)
time.sleep(60)' $OS_PORT
fi
echo "bind failed" >&2
exit 1
STUB
  cat >"$OS/bin/agentbox-opencode" <<STUB
#!/usr/bin/env bash
if (exec 3<>/dev/tcp/127.0.0.1/$OS_PORT) 2>/dev/null; then up=yes; else up=no; fi
echo "agentbox-opencode tunnel=\$up \$*" >>"$OS/log"
exit "\${STUB_RC:-0}"
STUB
  cat >"$OS/bin/opencode" <<STUB
#!/usr/bin/env bash
echo "host-opencode \$*" >>"$OS/log"
exit "\${STUB_RC:-0}"
STUB
  chmod +x "$OS"/bin/*
  sed -E \
    -e "s|/nix/store/[a-z0-9]{32}-systemd-[^/]*/bin/systemctl|$OS/bin/systemctl|g" \
    -e "s|/nix/store/[a-z0-9]{32}-agentbox-ssh/bin/agentbox-ssh|$OS/bin/agentbox-ssh|g" \
    -e "s|/nix/store/[a-z0-9]{32}-agentbox-serve/bin/agentbox-serve|$OS/bin/agentbox-serve|g" \
    -e "s|/nix/store/[a-z0-9]{32}-agentbox-opencode/bin/agentbox-opencode|$OS/bin/agentbox-opencode|g" \
    -e "s|/nix/store/[a-z0-9]{32}-opencode-[^/]*/bin/opencode|$OS/bin/opencode|g" \
    -e "s|^port=\"[0-9]+\"|port=\"$OS_PORT\"|" \
    "$OSAFE_SRC" >"$OS/opencode-safe"
  chmod +x "$OS/opencode-safe"
  check "opencode-safe stubs fully substituted" "$(grep -c '/nix/store/[a-z0-9]\{32\}-\(systemd\|agentbox\|opencode\)' "$OS/opencode-safe" || true)" "0"

  # osafe_run <expected-rc-name> VAR=value... ; leaves OS_RC, OS_ERR, OS_LOG.
  osafe_run() {
    : >"$OS/log"
    env STUB_VM=active STUB_SSH=ok STUB_GUEST=active STUB_SERVE=ok STUB_RC=0 "$@" \
      "$OS/opencode-safe" one two >"$OS/out" 2>"$OS/err"
    OS_RC=$?
    OS_ERR="$(cat "$OS/err")"
    OS_LOG="$(cat "$OS/log")"
  }
  osafe_count() { printf '%s\n' "$2" | grep -c -e "$1" || true; }
  osafe_port_closed() { if (exec 3<>"/dev/tcp/127.0.0.1/$OS_PORT") 2>/dev/null; then echo no; else echo yes; fi; }

  osafe_run
  check "safe reachable exit" "$OS_RC" "0"
  check "safe reachable starts tunnel" "$(osafe_count '^serve started$' "$OS_LOG")" "1"
  check "safe reachable runs agentbox-opencode with args and tunnel up" "$(osafe_count '^agentbox-opencode tunnel=yes one two$' "$OS_LOG")" "1"
  check "safe reachable never runs host opencode" "$(osafe_count '^host-opencode' "$OS_LOG")" "0"
  check "safe reachable prints no warning" "$(printf '%s' "$OS_ERR" | grep -c 'UNAVAILABLE' || true)" "0"
  check "safe tunnel stopped after session" "$(osafe_port_closed)" "yes"

  # An existing tunnel is reused, not started or stopped.
  python3 -c 'import socket, sys, time
s = socket.socket()
s.setsockopt(socket.SOL_SOCKET, socket.SO_REUSEADDR, 1)
s.bind(("127.0.0.1", int(sys.argv[1])))
s.listen(5)
time.sleep(60)' "$OS_PORT" &
  listener_pid=$!
  sleep 0.5
  osafe_run
  check "safe existing tunnel exit" "$OS_RC" "0"
  check "safe existing tunnel not restarted" "$(osafe_count '^serve started$' "$OS_LOG")" "0"
  check "safe existing tunnel runs agentbox-opencode" "$(osafe_count '^agentbox-opencode tunnel=yes one two$' "$OS_LOG")" "1"
  check "safe existing tunnel left running" "$(osafe_port_closed)" "no"
  kill "$listener_pid"
  wait "$listener_pid" 2>/dev/null || true

  # Decided once: a failing session is passed through, never retried on the host.
  osafe_run STUB_RC=7
  check "safe session exit status passed through" "$OS_RC" "7"
  check "safe session failure does not fall back" "$(osafe_count '^host-opencode' "$OS_LOG")" "0"

  osafe_run STUB_VM=inactive
  check "safe vm down falls back exit" "$OS_RC" "0"
  check "safe vm down runs host opencode with args" "$(osafe_count '^host-opencode one two$' "$OS_LOG")" "1"
  check "safe vm down skips agentbox-opencode" "$(osafe_count '^agentbox-opencode' "$OS_LOG")" "0"
  check "safe vm down warns loudly" "$(printf '%s' "$OS_ERR" | grep -c 'AGENTBOX UNAVAILABLE, RUNNING ON THE HOST' || true)" "1"
  check "safe vm down states reason" "$(printf '%s' "$OS_ERR" | grep -c 'microvm@agentbox.service is not active' || true)" "1"
  check "safe vm down mentions full user access" "$(printf '%s' "$OS_ERR" | grep -c 'full user access' || true)" "1"

  osafe_run STUB_SSH=fail
  check "safe ssh down falls back to host" "$(osafe_count '^host-opencode one two$' "$OS_LOG")" "1"
  check "safe ssh down states reason" "$(printf '%s' "$OS_ERR" | grep -c 'agentbox-ssh true failed.*Permission denied' || true)" "1"

  osafe_run STUB_GUEST=inactive
  check "safe guest server down falls back to host" "$(osafe_count '^host-opencode one two$' "$OS_LOG")" "1"
  check "safe guest server down states reason" "$(printf '%s' "$OS_ERR" | grep -c 'agentbox-opencode-serve.service is not active' || true)" "1"

  osafe_run STUB_SERVE=fail
  check "safe tunnel failure falls back to host" "$(osafe_count '^host-opencode one two$' "$OS_LOG")" "1"
  check "safe tunnel failure skips agentbox-opencode" "$(osafe_count '^agentbox-opencode' "$OS_LOG")" "0"
  check "safe tunnel failure states reason" "$(printf '%s' "$OS_ERR" | grep -c 'tunnel .* did not come up (bind failed)' || true)" "1"

  osafe_run STUB_VM=inactive AGENTBOX_REQUIRE=1
  check "safe REQUIRE=1 unavailable exits 1" "$OS_RC" "1"
  check "safe REQUIRE=1 unavailable never runs host opencode" "$(osafe_count '^host-opencode' "$OS_LOG")" "0"
  check "safe REQUIRE=1 unavailable says refusing" "$(printf '%s' "$OS_ERR" | grep -c 'refusing to run opencode on the host' || true)" "1"
  check "safe REQUIRE=1 unavailable states reason" "$(printf '%s' "$OS_ERR" | grep -c 'microvm@agentbox.service is not active' || true)" "1"

  osafe_run AGENTBOX_REQUIRE=1
  check "safe REQUIRE=1 reachable still uses the box" "$(osafe_count '^agentbox-opencode tunnel=yes one two$' "$OS_LOG")" "1"
  check "safe REQUIRE=1 reachable exit" "$OS_RC" "0"
fi

# agentbox-stage restages in place: the staged top-level directory (the
# one the guest virtiofs mount holds open) keeps its inode, removed files
# disappear, and excluded files never appear. The script template is
# rendered with sed, as the other cases do; the exclude list here mirrors
# a representative subset of the policy in agentbox.nix.
STAGE_SRC="$TEST_DIR/../scripts/agentbox-stage.sh"
RSYNC_BIN="${AGENTBOX_RSYNC:-$(command -v rsync || true)}"
GIT_BIN="${AGENTBOX_GIT:-$(command -v git || true)}"
if [ ! -r "$STAGE_SRC" ] || [ -z "$RSYNC_BIN" ] || [ -z "$GIT_BIN" ]; then
  printf 'SKIP agentbox-stage cases (script or rsync not found)\n'
else
  ST="$ROOT/stage"
  rm -rf "$ST"
  mkdir -p "$ST/root" "$ST/live/sub" "$ST/live/node_modules"
  printf '.env\n.env.*\n*.pem\n.git/\nnode_modules/\n' >"$ST/excludes"
  printf 'keep\n' >"$ST/live/keep.txt"
  printf 'gone\n' >"$ST/live/gone.txt"
  printf 'sub\n' >"$ST/live/sub/s.txt"
  printf 'junk\n' >"$ST/live/node_modules/j.txt"
  printf 'secret\n' >"$ST/live/.env"
  printf 'secret\n' >"$ST/live/sub/.env.local"
  ln -s /etc/hostname "$ST/live/abslink"
  ln -s keep.txt "$ST/live/rellink"
  sed -e "s|@repoStages@|'stagerepo=$ST/live'|" \
    -e "s|@stageRoot@|$ST/root|g" \
    -e "s|@excludeFile@|$ST/excludes|g" \
    -e "s|@rsync@/bin/rsync|$RSYNC_BIN|g" \
    -e "s|@git@/bin/git|$GIT_BIN|g" \
    "$STAGE_SRC" >"$ST/stage.sh"
  mkdir -p "$ST/root/stagerepo"
  # Stale content from an older snapshot: excluded files and an
  # out-of-tree symlink must be gone after the first restage.
  printf 'old secret\n' >"$ST/root/stagerepo/.env"
  ln -s /etc/hostname "$ST/root/stagerepo/abslink"
  bash -e "$ST/stage.sh"
  check "stage first run exit" "$?" "0"
  inode1="$(stat -c %i "$ST/root/stagerepo")"
  check "stage copies live file" "$(cat "$ST/root/stagerepo/keep.txt")" "keep"
  check "stage keeps in-tree symlink" "$([ -L "$ST/root/stagerepo/rellink" ] && echo yes || echo no)" "yes"
  check "stage drops absolute symlink and its stale copy" "$([ -e "$ST/root/stagerepo/abslink" ] || [ -L "$ST/root/stagerepo/abslink" ] && echo yes || echo no)" "no"
  check "stage removes stale excluded .env" "$([ -e "$ST/root/stagerepo/.env" ] && echo yes || echo no)" "no"
  rm "$ST/live/gone.txt"
  printf 'new\n' >"$ST/live/added.txt"
  printf 'secret2\n' >"$ST/live/cert.pem"
  bash -e "$ST/stage.sh"
  check "stage second run exit" "$?" "0"
  check "stage top-level directory inode unchanged" "$(stat -c %i "$ST/root/stagerepo")" "$inode1"
  check "stage removed file disappears" "$([ -e "$ST/root/stagerepo/gone.txt" ] && echo yes || echo no)" "no"
  check "stage added file appears" "$(cat "$ST/root/stagerepo/added.txt")" "new"
  check "stage excluded .env stays absent" "$([ -e "$ST/root/stagerepo/.env" ] && echo yes || echo no)" "no"
  check "stage excluded nested .env.* stays absent" "$([ -e "$ST/root/stagerepo/sub/.env.local" ] && echo yes || echo no)" "no"
  check "stage excluded pem stays absent" "$([ -e "$ST/root/stagerepo/cert.pem" ] && echo yes || echo no)" "no"
  check "stage excluded node_modules stays absent" "$([ -e "$ST/root/stagerepo/node_modules" ] && echo yes || echo no)" "no"
  # A stale excluded file planted in the stage is removed, not kept.
  printf 'planted\n' >"$ST/root/stagerepo/.env"
  bash -e "$ST/stage.sh"
  check "stage third run removes planted excluded file" "$([ -e "$ST/root/stagerepo/.env" ] && echo yes || echo no)" "no"
  check "stage inode still unchanged after third run" "$(stat -c %i "$ST/root/stagerepo")" "$inode1"
  # Unsafe names still refused.
  sed -e "s|'stagerepo=$ST/live'|'../x=$ST/live'|" "$ST/stage.sh" >"$ST/stage-bad.sh"
  bash -e "$ST/stage-bad.sh" 2>/dev/null
  check "stage refuses unsafe repo name" "$([ $? -ne 0 ] && echo yes || echo no)" "yes"

  # Git checkout source: only tracked files and untracked-but-not-ignored
  # files are staged; ignored files never are, and stale copies of them
  # are removed. Names with glob characters must not leak or over-match.
  GL="$ST/gitlive"
  mkdir -p "$GL/ignoredir" "$GL/keepdir" "$GL/emptydir" "$ST/root/gitrepo"
  git -C "$GL" init -q
  printf '*.cfg\ndevenv.nix\nignoredir/\nkeepdir/*.log\n/a\\[1\\].tmp\n' >"$GL/.gitignore"
  printf 'tracked\n' >"$GL/tracked.txt"
  printf 'forced\n' >"$GL/keepdir/forced.log"
  printf 'bye\n' >"$GL/removed.txt"
  git -C "$GL" add .gitignore tracked.txt removed.txt
  git -C "$GL" add -f keepdir/forced.log
  printf 'untracked\n' >"$GL/untracked.txt"
  printf 'pw\n' >"$GL/muster.cfg"
  printf 'nix\n' >"$GL/devenv.nix"
  printf 'x\n' >"$GL/ignoredir/f.txt"
  printf 'junk\n' >"$GL/keepdir/other.log"
  printf 'ignored\n' >"$GL/a[1].tmp"
  printf 'sibling\n' >"$GL/a1.tmp"
  mkdir -p "$GL/src/lib"
  printf 'src\n' >"$GL/src/lib/util.ts"
  git -C "$GL" add src/lib/util.ts
  printf 'old\n' >"$ST/root/gitrepo/muster.cfg"
  sed "s|'stagerepo=$ST/live'|'gitrepo=$GL'|" "$ST/stage.sh" >"$ST/stage-git.sh"
  bash -e "$ST/stage-git.sh"
  check "stage git first run exit" "$?" "0"
  gitinode1="$(stat -c %i "$ST/root/gitrepo")"
  check "stage git tracked file present" "$(cat "$ST/root/gitrepo/tracked.txt")" "tracked"
  check "stage git untracked non-ignored file present" "$(cat "$ST/root/gitrepo/untracked.txt")" "untracked"
  check "stage git ignored *.cfg absent" "$([ -e "$ST/root/gitrepo/muster.cfg" ] && echo yes || echo no)" "no"
  check "stage git ignored devenv.nix absent" "$([ -e "$ST/root/gitrepo/devenv.nix" ] && echo yes || echo no)" "no"
  check "stage git ignored dir absent" "$([ -e "$ST/root/gitrepo/ignoredir" ] && echo yes || echo no)" "no"
  check "stage git ignored glob-named file absent" "$([ -e "$ST/root/gitrepo/a[1].tmp" ] && echo yes || echo no)" "no"
  check "stage git glob-lookalike sibling present" "$(cat "$ST/root/gitrepo/a1.tmp")" "sibling"
  check "stage git force-added file in ignored pattern present" "$(cat "$ST/root/gitrepo/keepdir/forced.log")" "forced"
  check "stage git untracked ignored sibling absent" "$([ -e "$ST/root/gitrepo/keepdir/other.log" ] && echo yes || echo no)" "no"
  check "stage git empty dir kept" "$([ -d "$ST/root/gitrepo/emptydir" ] && echo yes || echo no)" "yes"
  check "stage git tracked nested source file present" "$(cat "$ST/root/gitrepo/src/lib/util.ts")" "src"
  check "stage git .git dir absent" "$([ -e "$ST/root/gitrepo/.git" ] && echo yes || echo no)" "no"
  rm "$GL/removed.txt"
  printf 'late\n' >"$GL/late.cfg"
  printf 'planted\n' >"$ST/root/gitrepo/late.cfg"
  bash -e "$ST/stage-git.sh"
  check "stage git restage exit" "$?" "0"
  check "stage git restage keeps inode" "$(stat -c %i "$ST/root/gitrepo")" "$gitinode1"
  check "stage git restage drops planted ignored file" "$([ -e "$ST/root/gitrepo/late.cfg" ] && echo yes || echo no)" "no"
  check "stage git restage drops removed file" "$([ -e "$ST/root/gitrepo/removed.txt" ] && echo yes || echo no)" "no"
  check "stage git restage keeps tracked file" "$(cat "$ST/root/gitrepo/tracked.txt")" "tracked"

  # Fail closed: when git cannot list ignored files the run exits non-zero
  # (checked without errexit in the caller) and nothing is staged.
  printf '#!/bin/sh\nexit 1\n' >"$ST/fakegit"
  chmod +x "$ST/fakegit"
  sed -e "s|'gitrepo=$GL'|'failrepo=$GL'|" -e "s|$GIT_BIN|$ST/fakegit|g" \
    "$ST/stage-git.sh" >"$ST/stage-fail.sh"
  mkdir -p "$ST/root/failrepo"
  bash "$ST/stage-fail.sh" 2>"$ST/fail.err"
  check "stage git failure exits non-zero" "$([ $? -ne 0 ] && echo yes || echo no)" "yes"
  check "stage git failure names the repo" "$(grep -c "repo: 'failrepo'" "$ST/fail.err" || true)" "1"
  check "stage git failure stages no ignored file" "$([ -e "$ST/root/failrepo/muster.cfg" ] && echo yes || echo no)" "no"
  check "stage git failure stages nothing at all" "$(find "$ST/root/failrepo" -mindepth 1 | wc -l)" "0"

  # The real exclude list from agentbox.nix (AGENTBOX_EXCLUDES, rendered by
  # just agentbox-test): credential names drop at any depth, ordinary
  # sources with similar names stay.
  if [ -n "${AGENTBOX_EXCLUDES:-}" ] && [ -r "$AGENTBOX_EXCLUDES" ]; then
    RL="$ST/reallive"
    mkdir -p "$RL/sub/.kube" "$RL/sub/.ssh" "$RL/.terraform" "$RL/.docker" "$RL/.gnupg" "$RL/ok/lib"
    for n in .npmrc .netrc .pgpass .pypirc .git-credentials .vault-token \
      id_ecdsa id_ecdsa.pub id_dsa kubeconfig kubeconfig.yaml x.kubeconfig \
      db.kdbx a.jks a.keystore prod.tfvars terraform.tfstate terraform.tfstate.backup \
      credentials credentials.json secrets.json secrets.yaml api.token .env; do
      printf 's\n' >"$RL/$n"
      printf 's\n' >"$RL/sub/$n"
    done
    printf 's\n' >"$RL/sub/.kube/config"
    printf 's\n' >"$RL/sub/.ssh/id_x"
    printf 's\n' >"$RL/.terraform/s"
    printf 's\n' >"$RL/.docker/config.json"
    printf 's\n' >"$RL/.gnupg/k"
    for n in kubeconfig-list.po.ts kubeconfig.spec.ts credentials.vue credentials.ts secrets.md secrets.po.ts lib/index.ts; do
      printf 'ok\n' >"$RL/ok/$n"
    done
    sed -e "s|$ST/excludes|$AGENTBOX_EXCLUDES|g" -e "s|'stagerepo=$ST/live'|'realrepo=$RL'|" \
      "$ST/stage.sh" >"$ST/stage-real.sh"
    bash -e "$ST/stage-real.sh"
    check "stage real list exit" "$?" "0"
    leaked=""
    for n in .npmrc .netrc .pgpass .pypirc .git-credentials .vault-token \
      id_ecdsa id_ecdsa.pub id_dsa kubeconfig kubeconfig.yaml x.kubeconfig \
      db.kdbx a.jks a.keystore prod.tfvars terraform.tfstate terraform.tfstate.backup \
      credentials credentials.json secrets.json secrets.yaml api.token .env \
      sub/.kube sub/.ssh .terraform .docker .gnupg; do
      for p in "$n" "sub/$n"; do
        [ -e "$ST/root/realrepo/$p" ] && leaked="$leaked $p"
      done
    done
    check "stage real list drops every credential name" "$leaked" ""
    kept=""
    for n in kubeconfig-list.po.ts kubeconfig.spec.ts credentials.vue credentials.ts secrets.md secrets.po.ts lib/index.ts; do
      [ -e "$ST/root/realrepo/ok/$n" ] || kept="$kept $n"
    done
    check "stage real list keeps look-alike source files" "$kept" ""
  else
    printf 'SKIP stage real exclude list cases (AGENTBOX_EXCLUDES unset)\n'
  fi
fi

# agentbox skill in the guest: the real config link script (paths rewritten
# into a temp tree) must carry the repo skills dir through, and the real
# wrapper (placeholders rendered, opencode replaced by a stub that prints
# the inline config) must deny the skill by default and drop the deny with
# AGENTBOX_ENABLE_SKILL=1, set in the environment or in opencode_env.
OC_SRC_DIR="$TEST_DIR/../../../home/ai-agents/opencode"
CFG_SRC="$TEST_DIR/../scripts/agentbox-opencode-config.sh"
WRAP_SRC="$TEST_DIR/../scripts/opencode-wrapper.sh"
if [ ! -r "$CFG_SRC" ] || [ ! -r "$WRAP_SRC" ]; then
  printf 'SKIP agentbox skill cases (scripts not found)\n'
else
  OC="$ROOT/skillcase"
  rm -rf "$OC"
  mkdir -p "$OC/home" "$OC/stub/bin"
  OC_REAL="$(cd "$OC_SRC_DIR" && pwd)"
  check "skill source exists" "$([ -r "$OC_REAL/skills/agentbox/SKILL.md" ] && echo yes || echo no)" "yes"
  check "skill source names itself agentbox" "$(grep -c '^name: agentbox$' "$OC_REAL/skills/agentbox/SKILL.md" || true)" "1"
  check "skill source has a description" "$(grep -c '^description:' "$OC_REAL/skills/agentbox/SKILL.md" || true)" "1"
  check "skill description carries the trigger words" "$(grep -c 'agentbox workflow' "$OC_REAL/skills/agentbox/SKILL.md" || true)" "1"
  sed -e "s|/mnt/repos/nixos-config/home/ai-agents/opencode|$OC_REAL|g" \
    -e "s|/home/agent|$OC/home|g" \
    "$CFG_SRC" >"$OC/config.sh"
  bash -e "$OC/config.sh"
  check "guest config link step exit" "$?" "0"
  check "skill survives the guest link step" "$(grep -c '^name: agentbox$' "$OC/home/.config/opencode/skills/agentbox/SKILL.md" 2>/dev/null || true)" "1"
  printf '#!/bin/sh\nprintf "%%s" "$OPENCODE_CONFIG_CONTENT"\n' >"$OC/stub/bin/opencode"
  chmod +x "$OC/stub/bin/opencode"
  printf '{"mcp":{}}\n' >"$OC/mcp.json"
  printf '{"providers":{"local-bedrock":{"settings":{"baseURL":"http://10.99.0.1:8765"}}}}\n' >"$OC/guest.json"
  sed -e "s|@opencode@|$OC/stub|g" \
    -e "s|@guestOpencodeConfig@|$OC/guest.json|g" \
    -e "s|@opencodeDataHome@|$OC/data|g" \
    -e "s|@mcpDefaultConfig@|$OC/mcp.json|g" \
    -e "s|/mnt/secrets/opencode_env|$OC/opencode_env|g" \
    "$WRAP_SRC" >"$OC/wrapper.sh"
  skill_rule='.permissions // [] | map(select(.action == "skill" and .resource == "agentbox" and .effect == "deny")) | length'
  default_cfg="$(env -u AGENTBOX_ENABLE_SKILL bash "$OC/wrapper.sh")"
  enabled_cfg="$(AGENTBOX_ENABLE_SKILL=1 bash "$OC/wrapper.sh")"
  other_cfg="$(AGENTBOX_ENABLE_SKILL=0 bash "$OC/wrapper.sh")"
  printf 'AGENTBOX_ENABLE_SKILL=1\n' >"$OC/opencode_env"
  envfile_cfg="$(env -u AGENTBOX_ENABLE_SKILL bash "$OC/wrapper.sh")"
  rm -f "$OC/opencode_env"
  if command -v jq >/dev/null 2>&1; then
    check "wrapper config is valid json by default" "$(printf '%s' "$default_cfg" | jq -e . >/dev/null 2>&1 && echo yes || echo no)" "yes"
    check "skill denied by default" "$(printf '%s' "$default_cfg" | jq "$skill_rule")" "1"
    check "default config keeps the provider override" "$(printf '%s' "$default_cfg" | jq -r '.providers["local-bedrock"].settings.baseURL')" "http://10.99.0.1:8765"
    check "other switch values stay denied" "$(printf '%s' "$other_cfg" | jq "$skill_rule")" "1"
    check "wrapper config is valid json when enabled" "$(printf '%s' "$enabled_cfg" | jq -e . >/dev/null 2>&1 && echo yes || echo no)" "yes"
    check "activation switch removes the deny" "$(printf '%s' "$enabled_cfg" | jq "$skill_rule")" "0"
    check "enabled config keeps the provider override" "$(printf '%s' "$enabled_cfg" | jq -r '.providers["local-bedrock"].settings.baseURL')" "http://10.99.0.1:8765"
    check "opencode_env line removes the deny" "$(printf '%s' "$envfile_cfg" | jq "$skill_rule")" "0"
  else
    printf 'SKIP agentbox skill deny cases (jq not found)\n'
  fi
fi

printf 'FAILURES=%s\n' "$failures"
[ "$failures" -eq 0 ]
