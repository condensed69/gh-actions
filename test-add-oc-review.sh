#!/usr/bin/env bash
set -euo pipefail

# test-add-oc-review.sh

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
SCRIPT_TO_TEST="$SCRIPT_DIR/add-oc-review.sh"

TEST_TMP=""
MOCK_BIN=""
LOG_DIR=""
ORIG_PATH="$PATH"

setup() {
  TEST_TMP="$(mktemp -d)"
  MOCK_BIN="$TEST_TMP/bin"
  LOG_DIR="$TEST_TMP/log"
  mkdir -p "$MOCK_BIN" "$LOG_DIR"

  export PATH="$MOCK_BIN:$ORIG_PATH" HOME="$TEST_TMP"

  # Clear environment variables
  unset OPENCODE_GO_API_KEY || true
  unset BW_SESSION || true
}

teardown() {
  export PATH="$ORIG_PATH"
  if [ -n "${TEST_TMP:-}" ] && [ -d "$TEST_TMP" ]; then
    rm -rf "$TEST_TMP"
  fi
}

create_mock() {
  local cmd="$1"
  local body="$2"
  cat <<'EOF' > "$MOCK_BIN/$cmd"
#!/usr/bin/env bash
EOF
  # Appending dynamic content safely
  echo "echo \"$cmd\" \"\$@\" >> \"$LOG_DIR/${cmd}.log\"" >> "$MOCK_BIN/$cmd"
  echo 'if [[ -n "${BW_SESSION:-}${OPENCODE_GO_API_KEY:-}" ]]; then echo leak >> "$HOME/log/leak"; fi' >> "$MOCK_BIN/$cmd"
  echo "$body" >> "$MOCK_BIN/$cmd"
  if [[ "$cmd" == git ]]; then
    echo 'if [[ "$1" == ls-remote ]]; then exit 2; fi' >> "$MOCK_BIN/$cmd"
  fi
  chmod +x "$MOCK_BIN/$cmd"
}

assert_success() {
  "$@" > "$LOG_DIR/out" 2> "$LOG_DIR/err" || {
    echo "Expected success but got failure: $*"
    echo "stdout:"
    cat "$LOG_DIR/out"
    echo "stderr:"
    cat "$LOG_DIR/err"
    return 1
  }
}

assert_failure() {
  if "$@" > "$LOG_DIR/out" 2> "$LOG_DIR/err"; then
    echo "Expected failure but got success: $*"
    echo "stdout:"
    cat "$LOG_DIR/out"
    echo "stderr:"
    cat "$LOG_DIR/err"
    return 1
  fi
}

assert_log_contains() {
  local file="$1"
  local pattern="$2"
  if [ ! -f "$LOG_DIR/$file" ]; then
    echo "Expected log '$file' does not exist."
    return 1
  fi
  if ! grep -qE "$pattern" "$LOG_DIR/$file"; then
    echo "Expected log '$file' to contain regex '$pattern'"
    echo "Contents of $file:"
    cat "$LOG_DIR/$file"
    return 1
  fi
}

assert_log_contains_literal() {
  local file="$1"
  local text="$2"
  if [ ! -f "$LOG_DIR/$file" ]; then
    echo "Expected log '$file' does not exist."
    return 1
  fi
  if ! grep -qF "$text" "$LOG_DIR/$file"; then
    echo "Expected log '$file' to contain literal '$text'"
    echo "Contents of $file:"
    cat "$LOG_DIR/$file"
    return 1
  fi
}

run_test() {
  local name="$1"
  echo "Running test: $name"
  setup

  if ! "test_$name"; then
    echo "Test failed: $name"
    # Ensure failure is visible, teardown will run via EXIT trap if script aborts
    # but we handle subshell/function returns manually here
    exit 1
  fi

  teardown
  echo "Passed: $name"
}

# Ensure global cleanup on script exit
trap teardown EXIT

# --- Helpers ---

isolate_path_for_missing() {
  local tool_to_miss="$1"
  local TEMP_BIN="$TEST_TMP/fake_bin"
  mkdir -p "$TEMP_BIN"

  # Allow fundamental tools to pass through
  for tool in bash echo cat grep mktemp rm ls mkdir printf chmod sed awk; do
    if [ "$tool" != "$tool_to_miss" ]; then
      local tool_path
      tool_path="$(command -v "$tool" 2>/dev/null || true)"
      if [ -n "$tool_path" ]; then
        ln -s "$tool_path" "$TEMP_BIN/$tool"
      fi
    fi
  done

  # Allow mocks to pass through
  export PATH="$MOCK_BIN:$TEMP_BIN"
}

# --- Tests ---

test_shared_workflow_contract() {
  local workflow
  workflow="$(sed -n 's|.*uses: condensed69/gh-actions/\([^@ ]*\)@main.*|\1|p' "$SCRIPT_DIR/stub/opencode.yml")"
  if [[ -z "$workflow" || ! -f "$SCRIPT_DIR/$workflow" ]]; then
    echo "Caller stub references a missing reusable workflow: $workflow"
    return 1
  fi
  if ! grep -qE '^[[:space:]]+workflow_call:' "$SCRIPT_DIR/$workflow"; then
    echo "Caller target does not declare workflow_call: $workflow"
    return 1
  fi
  for contract in \
    "(github.repository == 'condensed69/Scent-Smart' || github.repository == 'condensed69/mom-site' || github.repository == 'condensed69/afterglow') && 25 || 15" \
    "(github.repository == 'condensed69/Scent-Smart' || github.repository == 'condensed69/mom-site' || github.repository == 'condensed69/afterglow') && 'minimax-plan/MiniMax-M3.1-Flash-Preview' || 'opencode/longcat-2.5-preview-free'" \
    'MINIMAX_API_KEY: ${{ secrets.MINIMAX_API_KEY }}' \
    'MiniMax-M3.1-Flash-Preview'; do
    if ! grep -qF "$contract" "$SCRIPT_DIR/$workflow"; then
      echo "Reusable workflow is missing caller-specific reviewer contract: $contract"
      return 1
    fi
  done
}

test_stub_contract() {
  local stub="$SCRIPT_DIR/stub/opencode.yml"
  local guard="github.event.comment.user.type != 'Bot' &&"
  if [[ "$(grep -cF "$guard" "$stub")" != 2 ]] ||
     grep -qF 'github.event.comment.user.bot' "$stub"; then
    echo "Both concurrency and job guards must reject Bot users using user.type"
    return 1
  fi
  local contract
  for contract in \
    '    uses: condensed69/gh-actions/.github/workflows/oc-review.yml@main' \
    "github.event.comment.author_association == 'OWNER'" \
    "github.event.comment.author_association == 'MEMBER'" \
    "github.event.comment.author_association == 'COLLABORATOR'" \
    '    permissions:' \
    '      contents: write' \
    '      pull-requests: write' \
    '      issues: write'; do
    if ! grep -qF "$contract" "$stub"; then
      echo "Caller stub is missing reviewer contract: $contract"
      return 1
    fi
  done
}

test_missing_args() {
  assert_failure "$SCRIPT_TO_TEST"
  assert_log_contains_literal err "usage: add-oc-review.sh <owner/repo>"
}

test_missing_gh() {
  create_mock git ""
  isolate_path_for_missing "gh"

  assert_failure "$SCRIPT_TO_TEST" "owner/repo"
  assert_log_contains_literal err "error: 'gh' is required"
}

test_missing_git() {
  create_mock gh ""
  isolate_path_for_missing "git"

  assert_failure "$SCRIPT_TO_TEST" "owner/repo"
  assert_log_contains_literal err "error: 'git' is required"
}

test_gh_api_fetch_failure() {
  create_mock gh '
    if [[ "$*" == *"api repos/condensed69/gh-actions/contents/stub/opencode.yml"* ]]; then
      exit 1
    fi
  '
  create_mock git ""

  assert_failure "$SCRIPT_TO_TEST" "owner/repo"
  assert_log_contains_literal err "error: could not fetch stub/opencode.yml from condensed69/gh-actions"
}

test_existing_remote_branch() {
  create_mock gh 'echo "dummy-stub-content"'
  create_mock git '
    if [[ "$1" == clone ]]; then mkdir -p "$4"; fi
    if [[ "$1" == ls-remote ]]; then exit 0; fi
  '

  assert_failure "$SCRIPT_TO_TEST" "owner/repo"
  assert_log_contains_literal git.log "ls-remote --exit-code --heads origin refs/heads/chore/add-oc-review"
  assert_log_contains_literal err "branch 'chore/add-oc-review' exists on origin"
  assert_log_contains_literal err "delete its branch before retrying"
  if grep -qE 'checkout|commit|push' "$LOG_DIR/git.log" ||
     grep -qE 'secret set|pr create' "$LOG_DIR/gh.log"; then
    echo "Existing branch must stop installation before mutations"
    return 1
  fi
}

test_remote_branch_suffix() {
  create_mock gh 'echo "dummy-stub-content"'
  create_mock git '
    if [[ "$1" == clone ]]; then mkdir -p "$4"; fi
    # A short pattern also matches archive/chore/add-oc-review.
    if [[ "$1" == ls-remote && "$5" == chore/add-oc-review ]]; then exit 0; fi
  '

  assert_success "$SCRIPT_TO_TEST" "owner/repo"
  assert_log_contains_literal gh.log "pr create -R owner/repo"
}

test_happy_path_no_api_key() {
  create_mock gh "
    if [[ \"\$*\" == *\"api repos/condensed69/gh-actions/contents/stub/opencode.yml\"* ]]; then
      echo \"dummy-stub-content\"
    fi
    if [[ \"\$*\" == *\"pr create\"* ]]; then
      cat .github/workflows/opencode.yml > \"$LOG_DIR/stub_content_verification\"
    fi
  "
  create_mock git "
    if [[ \"\$1\" == \"clone\" ]]; then
      # \$1=clone, \$2=--quiet, \$3=url, \$4=path
      mkdir -p \"\$4\"
    fi
  "

  assert_success "$SCRIPT_TO_TEST" "owner/repo"

  assert_log_contains_literal out "note: OPENCODE_GO_API_KEY not set"
  assert_log_contains_literal gh.log "api repos/condensed69/gh-actions/contents/stub/opencode.yml"
  assert_log_contains_literal git.log "clone --quiet https://github.com/owner/repo.git"
  assert_log_contains_literal git.log "checkout -b chore/add-oc-review"
  assert_log_contains_literal git.log "add .github/workflows/opencode.yml"
  assert_log_contains_literal git.log "commit -m ci: add /oc OpenCode review workflow"
  assert_log_contains_literal git.log "push -u origin chore/add-oc-review"
  assert_log_contains_literal gh.log "pr create -R owner/repo"

  # Ensure secret set is NOT called
  if [ -f "$LOG_DIR/gh.log" ] && grep -q "secret set" "$LOG_DIR/gh.log" 2>/dev/null; then
    echo "Expected no secret set call"
    return 1
  fi

  if [ ! -f "$LOG_DIR/stub_content_verification" ]; then
    echo "Expected stub content to be dumped by gh pr create mock."
    return 1
  fi

  local stub_content
  stub_content="$(cat "$LOG_DIR/stub_content_verification")"
  if [ "$stub_content" != "dummy-stub-content" ]; then
    echo "Expected stub content 'dummy-stub-content', got: $stub_content"
    return 1
  fi
}

test_happy_path_with_env_api_key() {
  create_mock gh "
    if [[ \"\$*\" == *\"api repos/condensed69/gh-actions/contents/stub/opencode.yml\"* ]]; then
      echo \"dummy-stub-content\"
    fi
    if [[ \"\$*\" == *\"secret set\"* ]]; then
      cat - > \"$LOG_DIR/gh_stdin\"
    fi
  "
  create_mock git "
    if [[ \"\$1\" == \"clone\" ]]; then
      mkdir -p \"\$4\"
      echo \"\$4\" > \"$LOG_DIR/git_clone_dir\"
    fi
  "

  export OPENCODE_GO_API_KEY="test-api-key-from-env"
  assert_success "$SCRIPT_TO_TEST" "owner/repo"

  assert_log_contains_literal gh.log "secret set OPENCODE_GO_API_KEY -R owner/repo"
  assert_log_contains_literal gh_stdin "test-api-key-from-env"
}

test_installed_launcher() {
  local launcher="$MOCK_BIN/oc-review-onboard"
  ln -s "$SCRIPT_TO_TEST" "$launcher"
  export HOME="$TEST_TMP" BW_SESSION=synthetic-session GH_HOST=github.com
  create_mock bw 'exit 91'
  create_mock hl-secrets '
    [[ "$*" == "get OPENCODE_ZEN_API_KEY" ]] || exit 92
    echo synthetic-zen
    exit "${STORE_RC:-0}"
  '
  create_mock git 'if [[ "$1" == clone ]]; then mkdir -p "$4"; fi'
  create_mock gh '
    if [[ "$1 $2" == "repo view" ]]; then
      echo "https://${RESOLVED_HOST:-github.com}/${CANONICAL:-$3}"
      exit "${VIEW_RC:-0}"
    fi
    if [[ "$1 $2" == "secret set" ]]; then cat >> "$HOME/log/stdin"; fi
    if [[ "$1" == api ]]; then echo stub; fi
  '
  assert_success "$launcher" || return 1
  assert_log_contains_literal gh.log "repo list condensed69" || return 1
  assert_success "$launcher" other/repo || return 1
  assert_success "$SCRIPT_TO_TEST" condensed69/repo || return 1
  GH_HOST=alternate.example assert_success "$launcher" repo || return 1
  unset GH_HOST
  RESOLVED_HOST=enterprise.invalid assert_success "$launcher" repo || return 1
  VIEW_RC=1 assert_success "$launcher" repo || return 1
  CANONICAL=other/repo assert_success "$launcher" repo || return 1
  [[ ! -f "$LOG_DIR/hl-secrets.log" && ! -f "$LOG_DIR/stdin" ]] || return 1
  OPENCODE_GO_API_KEY=explicit assert_success "$launcher" repo || return 1
  [[ ! -f "$LOG_DIR/hl-secrets.log" && $(cat "$LOG_DIR/stdin") == explicit ]] || return 1
  assert_log_contains_literal gh.log "secret set OPENCODE_GO_API_KEY -R condensed69/repo" || return 1
  STORE_RC=1 assert_success "$launcher" repo || return 1
  # Failed lookups must not clear an existing secret with an empty write.
  [[ $(grep -c '^gh secret set ' "$LOG_DIR/gh.log") == 1 &&
     $(cat "$LOG_DIR/stdin") == explicit ]] || return 1
  assert_success "$launcher" repo || return 1
  assert_log_contains_literal gh.log "secret set OPENCODE_GO_API_KEY -R github.com/condensed69/repo" || return 1
  [[ $(grep -c '^gh secret set ' "$LOG_DIR/gh.log") == 2 &&
     $(cat "$LOG_DIR/stdin") == explicitsynthetic-zen && ! -f "$LOG_DIR/bw.log" &&
     ! -f "$LOG_DIR/leak" ]] || return 1
  ! grep -E 'synthetic-session|synthetic-zen|explicit' "$LOG_DIR"/*.log
}

run_test shared_workflow_contract
run_test stub_contract
run_test missing_args
run_test missing_gh
run_test missing_git
run_test gh_api_fetch_failure
run_test existing_remote_branch
run_test remote_branch_suffix
run_test happy_path_no_api_key
run_test happy_path_with_env_api_key
run_test installed_launcher

echo "All tests passed!"
