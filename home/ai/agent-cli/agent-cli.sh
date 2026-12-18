# agent-cli: run a task in its own git worktree, in an agent started as an hc
# child of the calling terminal, so its report comes back with hc send.
# Agent-agnostic (profiles are argv templates) and tracker-agnostic (the
# caller passes the task text).

config="${AGENT_CLI_CONFIG:-$HOME/.config/agent-cli/config.json}"
data="${AGENT_CLI_HOME:-$HOME/.local/share/agent-cli}"
runs="$data/runs"
gate_lock="$data/gate.lock"

usage() {
  cat <<'EOF'
agent-cli start <repo> (--task TEXT | --task-file FILE) [--key KEY] [--profile NAME]
                [--gate CMD] [--base BRANCH] [--no-worktree]
                [--pane auto|right|down|tab|none]
agent-cli gate <key>
agent-cli status [--json]
agent-cli clean <key> [--force]

start   Creates worktree and branch <key> from --base (default main), starts
        the profile's agent as an hc child of this terminal with the task,
        and tells it to report with hc send. --pane shows it in the Herdr
        app (default: config default_pane, else none); auto opens the first
        worker to the right and stacks later ones below the last.
gate    Runs the run's --gate command in its directory at nice 10; one gate
        at a time per machine. Prints the last 40 lines and the full log path,
        and exits with the gate's code.
status  Lists runs with their terminal, status, commits ahead and dirtiness.
clean   Removes a finished run's worktree, branch and record. Refuses while
        its terminal is live, or with commits not in base unless --force.

Profiles come from ~/.config/agent-cli/config.json. Nothing is read from the
repo: put any repo brief in the task.
EOF
}

die() {
  echo "agent-cli: $*" >&2
  exit 1
}

slug() {
  printf '%s' "$1" | tr '[:upper:]' '[:lower:]' | tr -c 'a-z0-9' '-' | tr -s '-' | sed 's/^-//; s/-$//' | cut -c "1-${2:-24}"
}

run_file() {
  printf '%s/%s.json' "$runs" "$1"
}

run_get() {
  local file
  file="$(run_file "$1")"
  [ -f "$file" ] || die "no run $1"
  jq -r --arg f "$2" '.[$f] // empty' "$file"
}

# Prints the terminal's JSON, or nothing when hc no longer knows it.
term_json() {
  [ -n "$1" ] || return 0
  hc get "$1" --json 2>/dev/null | jq -c 'select(.error == null)' 2>/dev/null || true
}

term_live() {
  [ "$(term_json "$1" | jq -r '.state // empty')" = "live" ]
}

herdr_pane_of() {
  herdr-app ls 2>/dev/null | jq -r --arg t "$1" '[.spaces[]?.tabs[]?.terminals[]? | select(.terminal == $t) | .pane // empty] | first // empty'
}

# The last live worker of this parent that already has a pane, if any.
sibling_with_pane() {
  local self="$1" f addr found=""
  for f in "$runs"/*.json; do
    [ -e "$f" ] || continue
    [ "$(jq -r .parent "$f")" = "$HC_TERMINAL_ID" ] || continue
    addr="$(jq -r .terminal "$f")"
    [ "$addr" != "$self" ] || continue
    term_live "$addr" || continue
    [ -n "$(herdr_pane_of "$addr")" ] && found="$addr"
  done
  printf '%s' "$found"
}

# Shows the worker in the Herdr app; never fails the start.
open_pane() {
  local addr="$1" place="$2" sibling i
  [ "$place" = none ] && return 0
  command -v herdr-app >/dev/null 2>&1 || { echo "agent-cli: no herdr-app on PATH; $addr has no pane" >&2; return 0; }
  if [ "$place" = auto ]; then
    sibling="$(sibling_with_pane "$addr")"
    if [ -n "$sibling" ]; then
      herdr-app "do" pane.focus --terminal "$sibling" >/dev/null 2>&1 || true
      place=down
    else
      place=right
    fi
  fi
  # The app learns of a new hc terminal a moment after hc run returns.
  for ((i = 0; i < 50; i++)); do
    herdr-app "do" terminal.keep --terminal "$addr" --place "$place" 2>/dev/null | jq -e '.error == null' >/dev/null && break
    sleep 0.1
  done
  if [ "$i" = 50 ]; then
    echo "agent-cli: herdr-app could not give $addr a pane" >&2
    return 0
  fi
  [ "$place" = tab ] && return 0
  for ((i = 0; i < 30; i++)); do
    [ -n "$(herdr_pane_of "$addr")" ] && break
    sleep 0.1
  done
  herdr-app "do" pane.focus --terminal "$HC_TERMINAL_ID" >/dev/null 2>&1 || true
}

cmd_start() {
  local repo="" task="" key="" profile="" gate="" base="main" worktree_mode=1 pane=
  repo="${1:-}"
  [ -n "$repo" ] || die "start needs <repo>"
  shift
  while [ $# -gt 0 ]; do
    case "$1" in
      --task) task="$2"; shift 2 ;;
      --task-file) task="$(cat "$2")"; shift 2 ;;
      --key) key="$2"; shift 2 ;;
      --profile) profile="$2"; shift 2 ;;
      --gate) gate="$2"; shift 2 ;;
      --base) base="$2"; shift 2 ;;
      --no-worktree) worktree_mode=0; shift ;;
      --pane) pane="$2"; shift 2 ;;
      *) die "unknown option $1" ;;
    esac
  done
  [ -n "${task//[[:space:]]/}" ] || die "give --task or --task-file"
  [ -n "${HC_TERMINAL_ID:-}" ] || die "run agent-cli inside an hc terminal: reports go to \$HC_TERMINAL_ID"
  repo="$(cd "$repo" && pwd)" || die "no directory $repo"
  [ -f "$config" ] || die "no config at $config"

  [ -n "$key" ] || key="d-$(date +%m%d%H%M%S)-$(slug "$task" 16)"
  printf '%s' "$key" | grep -Eq '^[A-Za-z0-9][A-Za-z0-9._-]*$' || die "key must match [A-Za-z0-9._-]+"

  profile="${profile:-$(jq -r '.default_profile' "$config")}"
  jq -e --arg p "$profile" '.profiles[$p].argv | type == "array"' "$config" >/dev/null || die "unknown profile $profile"
  pane="${pane:-$(jq -r '.default_pane // "none"' "$config")}"
  case "$pane" in auto | right | down | tab | none) ;; *) die "--pane must be auto, right, down, tab or none" ;; esac

  mkdir -p "$runs"
  if [ -f "$(run_file "$key")" ] && term_live "$(run_get "$key" terminal)"; then
    die "$key is already running in $(run_get "$key" terminal)"
  fi

  local dir="$repo" branch=""
  if [ "$worktree_mode" = 1 ]; then
    git -C "$repo" rev-parse --git-dir >/dev/null 2>&1 || die "$repo is not a git checkout"
    branch="$key"
    dir="$data/worktrees/$(basename "$repo")/$key"
    if [ ! -d "$dir" ]; then
      mkdir -p "$(dirname "$dir")"
      if git -C "$repo" rev-parse --verify --quiet "refs/heads/$branch" >/dev/null; then
        git -C "$repo" worktree add "$dir" "$branch" >&2
      else
        git -C "$repo" worktree add -b "$branch" "$dir" "$base" >&2
      fi
    fi
  fi

  local prompt
  prompt="$(
    printf 'You are a dispatched worker. Key: %s\n' "$key"
    printf 'Work only in %s' "$dir"
    [ -n "$branch" ] && printf ' (git branch %s, from %s; commit your work there; never merge, push or switch branches)' "$branch" "$base"
    printf '.\n'
    printf '\nTask:\n%s\n' "$task"
    printf '\nWhen done, blocked or failed:\n'
    if [ -n "$gate" ]; then
      printf -- '- Run the full gate only with: agent-cli gate %s (one gate at a time per machine: it may queue). Never run its command (%s) yourself, nor any repo brief'"'"'s gate commands; while iterating, run only the tests you touched.\n' "$key" "$gate"
    fi
    printf -- '- Report once with: hc send %s "<report>"\n' "$HC_TERMINAL_ID"
    printf '  The report has these lines: key: %s / state: done|failed|blocked / commits: <count ahead of %s> / dirty: yes|no / gate: pass|fail|none, with its last lines / summary: <what you did or what you need>\n' "$key" "$base"
    printf -- '- Questions for the orchestrator go the same way; then stop and wait.\n'
    printf -- '- If an agent-cli-worker skill is available, load it first.\n'
  )"

  local name argv_json addr
  name="$(slug "$key" 32)"
  argv_json="$(jq -c --arg p "$profile" --arg t "$prompt" '.profiles[$p].argv | map(if . == "{task}" then $t else . end)' "$config")"
  # One jq call per element keeps the multi-line task in a single argument.
  local -a argv=()
  local i n
  n="$(jq 'length' <<<"$argv_json")"
  for ((i = 0; i < n; i++)); do
    argv+=("$(jq -r --argjson i "$i" '.[$i]' <<<"$argv_json")")
  done

  addr="$(hc run --bg --json --name "$name" --cwd "$dir" --label "agent-cli=$key" -- "${argv[@]}" | jq -r '.address // empty')"
  [ -n "$addr" ] || die "hc run did not return a terminal"

  jq -n \
    --arg key "$key" --arg repo "$repo" --arg dir "$dir" --arg branch "$branch" \
    --arg base "$base" --arg gate "$gate" --arg profile "$profile" \
    --arg terminal "$addr" --arg parent "$HC_TERMINAL_ID" --arg task "$task" \
    --arg started "$(date -Is)" \
    '{key: $key, repo: $repo, dir: $dir, branch: $branch, base: $base, gate: $gate,
      profile: $profile, terminal: $terminal, parent: $parent, task: $task, started_at: $started}' \
    >"$(run_file "$key")"

  open_pane "$addr" "$pane"

  echo "$key started in $addr ($profile) at $dir${branch:+ on $branch}; its report arrives here via hc send."
}

cmd_gate() {
  local key="${1:-}" dir gate out code
  [ -n "$key" ] || die "gate needs <key>"
  dir="$(run_get "$key" dir)"
  gate="$(run_get "$key" gate)"
  [ -n "$gate" ] || { echo "gate: none (started without --gate)"; return 0; }
  mkdir -p "$data/logs"
  out="$data/logs/$key-gate.log"
  set +e
  (
    flock 9
    cd "$dir" && nice -n 10 bash -c "$gate"
  ) 9>"$gate_lock" >"$out" 2>&1
  code=$?
  set -e
  tail -n 40 "$out"
  echo "gate log: $out"
  if [ "$code" = 0 ]; then echo "gate: pass"; else echo "gate: fail (exit $code)"; fi
  return "$code"
}

cmd_status() {
  local json=0 f
  [ "${1:-}" = "--json" ] && json=1
  local rows="[]"
  for f in "$runs"/*.json; do
    [ -e "$f" ] || continue
    local key dir branch base addr term ahead="" dirty=""
    key="$(jq -r .key "$f")"
    dir="$(jq -r .dir "$f")"
    branch="$(jq -r .branch "$f")"
    base="$(jq -r .base "$f")"
    addr="$(jq -r .terminal "$f")"
    term="$(term_json "$addr")"
    if [ -n "$branch" ] && [ -d "$dir" ]; then
      ahead="$(git -C "$dir" rev-list --count "$base..HEAD" 2>/dev/null || true)"
      if [ -n "$(git -C "$dir" status --porcelain 2>/dev/null)" ]; then dirty=yes; else dirty=no; fi
    fi
    rows="$(jq -c --slurpfile r "$f" --arg term "${term:-null}" --arg ahead "$ahead" --arg dirty "$dirty" \
      '. + [$r[0] + {state: (($term | fromjson? // {}) | .state // "gone"),
                     status: (($term | fromjson? // {}) | .status | if type == "object" then .state else . end),
                     ahead: $ahead, dirty: $dirty} | del(.task)]' <<<"$rows")"
  done
  if [ "$json" = 1 ]; then
    jq . <<<"$rows"
  elif [ "$rows" = "[]" ]; then
    echo "no runs"
  else
    jq -r '.[] | "\(.key)\t\(.terminal) \(.state)/\(.status // "-")\t\(.profile)\tahead=\(.ahead) dirty=\(.dirty)\t\(.dir)"' <<<"$rows"
  fi
}

cmd_clean() {
  local key="" force=0
  while [ $# -gt 0 ]; do
    case "$1" in
      --force) force=1; shift ;;
      *) key="$1"; shift ;;
    esac
  done
  [ -n "$key" ] || die "clean needs <key>"
  local repo dir branch base addr
  repo="$(run_get "$key" repo)"
  dir="$(run_get "$key" dir)"
  branch="$(run_get "$key" branch)"
  base="$(run_get "$key" base)"
  addr="$(run_get "$key" terminal)"
  if term_live "$addr"; then
    die "$key is still live in $addr; end it first (hc kill $addr)"
  fi
  if [ -n "$branch" ]; then
    local ahead
    ahead="$(git -C "$repo" log --oneline "$base..$branch" 2>/dev/null || true)"
    if [ -n "$ahead" ] && [ "$force" = 0 ]; then
      die "$branch has commits not in $base:
$ahead
pass --force to delete anyway"
    fi
    if [ -d "$dir" ]; then
      git -C "$repo" worktree remove --force "$dir"
    fi
    git -C "$repo" branch -D "$branch" >/dev/null 2>&1 || true
  fi
  [ -n "$(term_json "$addr")" ] && hc rm "$addr" >/dev/null 2>&1 || true
  rm -f "$data/logs/$key-gate.log"
  rm -f "$(run_file "$key")"
  echo "removed $key${branch:+ (worktree $dir, branch $branch)}"
}

case "${1:-}" in
  start) shift; cmd_start "$@" ;;
  gate) shift; cmd_gate "$@" ;;
  status) shift; cmd_status "$@" ;;
  clean) shift; cmd_clean "$@" ;;
  -h | --help | help | "") usage ;;
  *) usage >&2; exit 2 ;;
esac
