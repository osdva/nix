# wt-sweep: removes git worktrees whose branch is already in the default
# branch, across every repo under the given roots. worktrunk decides what is
# merged (squash and rebase included) and skips dirty, locked, main and young
# worktrees; this adds the multi-repo scan and skips worktrees a process is
# still running in. Branches without a worktree are left alone.

usage() {
  cat <<'EOF'
wt-sweep [--yes] [--min-age AGE] [-C REPO] [PATH...]

Lists worktrees whose branch is merged into the repo's default branch, in
every git repo under each PATH (default ~/dev, one level deep; a PATH that is
itself a repo is used as is). Nothing is removed without --yes.

  --yes          remove the listed worktrees and their merged branches
  --min-age AGE  skip worktrees younger than AGE (default 1d)
  -C REPO        sweep only REPO

Skipped: dirty, locked and main worktrees, worktrees younger than AGE, and
worktrees a process has its working directory in. agent-cli worktrees are
removed with agent-cli clean, so its run record goes too.
EOF
}

die() {
  echo "wt-sweep: $*" >&2
  exit 1
}

yes=0
min_age=1d
paths=()
while [ $# -gt 0 ]; do
  case "$1" in
    --yes | -y) yes=1; shift ;;
    --min-age) [ $# -ge 2 ] || die "--min-age needs a value"; min_age="$2"; shift 2 ;;
    -C) [ $# -ge 2 ] || die "-C needs a repo"; paths+=("$2"); shift 2 ;;
    -h | --help) usage; exit 0 ;;
    -*) usage >&2; exit 2 ;;
    *) paths+=("$1"); shift ;;
  esac
done
[ ${#paths[@]} -gt 0 ] || paths=("$HOME/dev")

agent_data="${AGENT_CLI_HOME:-$HOME/.local/share/agent-cli}"

# Main checkouts only: a linked worktree has a .git file, not a directory.
repos=()
for p in "${paths[@]}"; do
  [ -d "$p" ] || die "no such directory: $p"
  p="$(realpath "$p")"
  if [ -d "$p/.git" ]; then
    repos+=("$p")
  else
    for d in "$p"/*/; do
      [ -d "$d.git" ] && repos+=("${d%/}")
    done
  fi
done
[ ${#repos[@]} -gt 0 ] || { echo "no git repos under ${paths[*]}"; exit 0; }

# Working directories of every process we can see, once.
cwds="$(for l in /proc/[0-9]*/cwd; do readlink "$l" 2>/dev/null || true; done | sort -u)"

in_use() {
  grep -qxF -e "$1" <<<"$cwds" || grep -qF -e "$1/" <<<"$cwds"
}

found=0
failed=0
for repo in "${repos[@]}"; do
  if ! json="$(wt -C "$repo" step prune --dry-run --format json --min-age "$min_age" 2>/dev/null)"; then
    echo "$repo: skipped (wt step prune failed)" >&2
    continue
  fi
  rows="$(jq -r '.[]? | select(.kind == "worktree") | [.branch, .path, "\(.reason) \(.target)"] | @tsv' <<<"$json")"
  [ -n "$rows" ] || continue
  echo "== $repo"
  while IFS=$'\t' read -r branch path reason; do
    if in_use "$path"; then
      echo "  skip    $branch  $path  (in use)"
      continue
    fi
    found=$((found + 1))
    if [ "$yes" = 0 ]; then
      echo "  remove  $branch  $path  ($reason)"
      continue
    fi
    key="$(basename "$path")"
    if [ "$path" = "$agent_data/worktrees/$(basename "$repo")/$key" ] && [ -f "$agent_data/runs/$key.json" ]; then
      # worktrunk already proved the branch is integrated; --force lets
      # agent-cli drop a squash-merged branch whose commits are not in base.
      if agent-cli clean "$key" --force; then continue; fi
    elif wt -C "$repo" remove "$path" --foreground --yes >/dev/null; then
      echo "  removed $branch  $path"
      continue
    fi
    echo "  failed  $branch  $path" >&2
    failed=$((failed + 1))
  done <<<"$rows"
  [ "$yes" = 1 ] && git -C "$repo" worktree prune
done

if [ "$found" = 0 ]; then
  echo "nothing to sweep"
elif [ "$yes" = 0 ]; then
  echo "$found worktree(s) to remove; rerun with --yes"
fi
[ "$failed" = 0 ]
