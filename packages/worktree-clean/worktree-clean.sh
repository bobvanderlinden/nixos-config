usage() {
  cat <<'EOF'
Usage: worktree-clean [--delete] <directory>...

Finds linked Git worktrees below each directory and lists the ones that can be
removed without losing work. Nothing is removed unless --delete is given.

A worktree is removable when it has no uncommitted or untracked files, its HEAD
is available on a remote right now (including GitHub pull request refs), and no
process is running in it. Untracked links to files elsewhere and untracked
copies of files in the main checkout do not count, because "worktree" creates
those. Local branches are always kept. Ignored files are removed together with
the worktree.
EOF
}

delete=false
directories=()
for argument in "$@"; do
  case "$argument" in
    --delete) delete=true ;;
    -h | --help) usage; exit 0 ;;
    -*) usage >&2; exit 2 ;;
    *) directories+=("$argument") ;;
  esac
done
if [[ ${#directories[@]} -eq 0 ]]; then
  usage >&2
  exit 2
fi

export GIT_TERMINAL_PROMPT=0
export GIT_SSH_COMMAND="ssh -o BatchMode=yes -o ConnectTimeout=10"

state="$(mktemp -d)"
trap 'rm -rf "$state"' EXIT
find /proc -maxdepth 2 -name cwd -printf '%l\n' 2> /dev/null | sort -u > "$state/cwds" || true

# Writes every remote commit that also exists locally. Remote-tracking branches
# are not enough: they outlive branches that were deleted on the remote.
remote_commits() {
  local worktree="$1" output="$2" remote found=false
  : > "$output.refs"
  while read -r remote; do
    if git -C "$worktree" ls-remote "$remote" >> "$output.refs" 2>> "$state/errors" < /dev/null; then
      found=true
    fi
  done < <(git -C "$worktree" remote)
  "$found" || return 1
  cut -f1 "$output.refs" | sort -u \
    | git -C "$worktree" cat-file --batch-check='%(objecttype) %(objectname)' \
    | awk '$1 == "commit" { print $2 }' > "$output"
}

# Counts changes that would be lost by removing the worktree.
count_changes() {
  local worktree="$1" main="$2" entry path target count=0
  while IFS= read -r -d "" entry; do
    path="${entry:3}"
    if [[ "${entry:0:2}" == "??" ]]; then
      if [[ -L "$worktree/$path" ]]; then
        target="$(realpath -m "$worktree/$path")"
        [[ "$target" == "$worktree"/* ]] || continue
      elif [[ -f "$worktree/$path" && -f "$main/$path" ]] && cmp -s "$worktree/$path" "$main/$path"; then
        continue
      fi
    fi
    count=$((count + 1))
  done < "$state/status"
  echo "$count"
}

keep_reason() {
  local worktree="$1" git_dir common_dir main remote_file head changes unpushed
  git_dir="$(git -C "$worktree" rev-parse --absolute-git-dir 2> /dev/null)" || { echo "broken worktree"; return; }
  common_dir="$(git -C "$worktree" rev-parse --path-format=absolute --git-common-dir)"
  [[ "$git_dir" != "$common_dir" ]] || { echo "not a linked worktree"; return; }
  [[ ! -e "$git_dir/locked" ]] || { echo "locked"; return; }
  [[ ! -e "$git_dir/modules" ]] || { echo "has submodules"; return; }
  local operation
  for operation in rebase-merge rebase-apply MERGE_HEAD CHERRY_PICK_HEAD REVERT_HEAD BISECT_LOG; do
    [[ ! -e "$git_dir/$operation" ]] || { echo "git operation in progress"; return; }
  done
  if [[ -n "$(find "$worktree" -mindepth 2 -name node_modules -prune -o -name .git -print -quit 2> /dev/null)" ]]; then
    echo "contains another repository"
    return
  fi
  if awk -v path="$worktree" '$0 == path || index($0, path "/") == 1 { found = 1 } END { exit !found }' "$state/cwds"; then
    echo "in use by a process"
    return
  fi
  git -C "$worktree" status --porcelain -z --untracked-files=all > "$state/status" 2> /dev/null || { echo "git status failed"; return; }
  main="$(git -C "$worktree" worktree list --porcelain | sed -n '1s/^worktree //p')"
  changes="$(count_changes "$worktree" "$main")"
  [[ "$changes" -eq 0 ]] || { echo "uncommitted changes ($changes)"; return; }

  remote_file="$state/$(sha256sum <<< "$common_dir" | cut -d' ' -f1)"
  if [[ ! -e "$remote_file" && ! -e "$remote_file.failed" ]]; then
    remote_commits "$worktree" "$remote_file" || { rm -f "$remote_file"; touch "$remote_file.failed"; }
  fi
  [[ ! -e "$remote_file.failed" ]] || { echo "could not query remote"; return; }
  head="$(git -C "$worktree" rev-parse HEAD)"
  unpushed="$({ echo "$head"; sed 's/^/^/' "$remote_file"; } | git -C "$worktree" rev-list --count --stdin)" || { echo "could not compare with remote"; return; }
  [[ "$unpushed" -eq 0 ]] || echo "commits not on remote ($unpushed)"
}

status=0
# Visit nested worktrees before the ones that contain them.
while IFS= read -r git_file; do
  worktree="$(realpath "$(dirname "$git_file")")"
  reason="$(keep_reason "$worktree")"
  size="$(du -sh "$worktree" 2> /dev/null | cut -f1 || true)"
  if [[ -n "$reason" ]]; then
    printf 'keep\t%s\t%s\t%s\n' "$size" "$worktree" "$reason"
  elif ! "$delete"; then
    printf 'removable\t%s\t%s\n' "$size" "$worktree"
  # --force is needed for the harmless untracked files that keep_reason allows.
  elif git --git-dir="$(git -C "$worktree" rev-parse --path-format=absolute --git-common-dir)" worktree remove --force "$worktree"; then
    printf 'removed\t%s\t%s\n' "$size" "$worktree"
  else
    printf 'failed\t%s\t%s\n' "$size" "$worktree"
    status=1
  fi
done < <(find "${directories[@]}" -name node_modules -prune -o -name .git -type f -print | sort --reverse)
if [[ -s "$state/errors" ]]; then
  sort -u "$state/errors" >&2
fi
exit "$status"
