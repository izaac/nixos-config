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
  # Wipe first: --safe-links ignores out-of-tree symlinks but can leave a
  # stale copy from an earlier snapshot in the destination.
  rm -rf @stageRoot@/"${repo_name:?}"
  mkdir -p @stageRoot@/"$repo_name"
  @rsync@/bin/rsync -a --safe-links --delete --delete-excluded \
    --exclude-from=@excludeFile@ \
    "${repo_source:?}"/ @stageRoot@/"$repo_name"/
done
