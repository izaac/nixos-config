filter_file="$(mktemp)"
ignored_file="$(mktemp)"
trap 'rm -f "$filter_file" "$ignored_file"' EXIT
for repo_entry in @repoStages@; do
  repo_name="${repo_entry%%=*}"
  repo_source="${repo_entry#*=}"
  # Refuse names that would make the rm -rf below hit the stage root
  # itself, its parent, or a nested path.
  case "$repo_name" in
    "" | . | .. | */*)
      printf "agentbox-stage: refusing unsafe repo name: '%s'\n" "$repo_name" >&2
      exit 1
      ;;
  esac
  if [[ -z "$repo_source" || "$repo_source" == "$repo_entry" ]]; then
    printf "agentbox-stage: missing source for repo: '%s'\n" "$repo_name" >&2
    exit 1
  fi
  # Sync in place: the top-level directory must keep its inode, because the
  # guest's virtiofs mount holds it open and goes stale if it is replaced.
  # Only a non-directory (or a symlink, which rsync would follow) at the
  # stage path is removed.
  stage_dir=@stageRoot@/"${repo_name:?}"
  if [[ -L "$stage_dir" || ( -e "$stage_dir" && ! -d "$stage_dir" ) ]]; then
    rm -f "$stage_dir"
  fi
  mkdir -p "$stage_dir"
  # --safe-links skips unsafe links on the sender but leaves an older copy
  # in place, so drop absolute and upward links here (the rsync below
  # recreates the safe in-tree ones). Files and directories are untouched.
  find "$stage_dir" -type l \( -lname '/*' -o -lname '*..*' \) -delete
  # The shared exclude list, NUL-delimited, is the base filter. For a git
  # checkout the untracked-but-ignored paths are appended as anchored
  # excludes, so ignored files (local config, devenv.nix, .claude local
  # settings) are never staged and --delete-excluded drops stale copies.
  # --files-from would not work here: rsync does no deletion with it.
  tr '\n' '\0' <@excludeFile@ >"$filter_file"
  if [[ -e "${repo_source:?}/.git" ]]; then
    # Fail closed: without the ignored list, ignored files would be staged.
    if ! @git@/bin/git -c "safe.directory=$repo_source" -C "$repo_source" \
      ls-files -z --others --ignored --exclude-standard --directory >"$ignored_file"; then
      printf "agentbox-stage: cannot list ignored files for repo: '%s'\n" "$repo_name" >&2
      exit 1
    fi
    if ! sed -z 's/[][*?\\]/\\&/g; s|^|/|' <"$ignored_file" >>"$filter_file"; then
      printf "agentbox-stage: cannot build ignore filter for repo: '%s'\n" "$repo_name" >&2
      exit 1
    fi
  fi
  # --delete-before with --delete-excluded removes every file that is
  # excluded or gone from the source before anything is transferred, so
  # the guest never sees excluded content (for example a stale .env from an
  # older exclude list) next to freshly staged files. --safe-links drops
  # out-of-tree symlinks from the file list, so --delete also removes any
  # copy left from an earlier snapshot.
  @rsync@/bin/rsync -a --safe-links --delete-before --delete-excluded \
    --from0 --exclude-from="$filter_file" \
    "${repo_source:?}"/ "$stage_dir"/
done
