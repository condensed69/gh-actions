#!/usr/bin/env bash
set +x
set -euo pipefail

# add-oc-review.sh — install the /oc OpenCode review workflow into a repo.
#
# Usage:
#   add-oc-review.sh <owner/repo>
#
# The workflow is a thin stub that calls the shared reusable workflow in
# condensed69/gh-actions, so future updates propagate automatically.
#
# The current review models are Zen free and need no API key. If
# OPENCODE_GO_API_KEY is available, the script still sets it as a repo secret
# so a later paid-model swap does not need a second install pass.
#
# Requirements: gh (authenticated), git.
#
# The installed oc-review-onboard entry also supports a bare repo or a
# listing. The portable installer uses only an explicitly supplied key.
unset BW_SESSION
export -n OPENCODE_GO_API_KEY
REPO="${1:-}"
if [[ ${0##*/} == oc-review-onboard ]]; then
  if [[ -z "$REPO" ]]; then
    echo "usage: oc-review-onboard <repo> or <owner/repo>"
    exec gh repo list condensed69 --limit 100 --json name,visibility \
      --jq '.[] | "  - \(.name) (\(.visibility))"'
  fi
  [[ "$REPO" == */* ]] || REPO="condensed69/$REPO"
fi
: "${REPO:?usage: add-oc-review.sh <owner/repo>}"
WORKFLOW_REPO="condensed69/gh-actions"
STUB_PATH="stub/opencode.yml"
BRANCH="chore/add-oc-review"

for cmd in gh git; do
  command -v "$cmd" >/dev/null 2>&1 || { echo "error: '$cmd' is required" >&2; exit 1; }
done

# --- fetch the stub from the shared repo (single source of truth) ---
STUB="$(gh api "repos/$WORKFLOW_REPO/contents/$STUB_PATH" \
  -H 'Accept: application/vnd.github.raw' 2>/dev/null)" || {
  echo "error: could not fetch $STUB_PATH from $WORKFLOW_REPO" >&2
  exit 1
}

TMP="$(mktemp -d)"
trap 'rm -rf "$TMP"' EXIT

git clone --quiet "https://github.com/$REPO.git" "$TMP/repo"
cd "$TMP/repo"

if git ls-remote --exit-code --heads origin "refs/heads/$BRANCH" >/dev/null; then
  echo "error: branch '$BRANCH' exists on origin; close or delete the old PR and delete its branch before retrying" >&2
  exit 1
fi

mkdir -p .github/workflows
printf '%s\n' "$STUB" > .github/workflows/opencode.yml

git checkout -b "$BRANCH"
git add .github/workflows/opencode.yml
git commit -m "ci: add /oc OpenCode review workflow"
git -c credential.helper='!gh auth git-credential' push -u origin "$BRANCH"

secret_target="$REPO"
# Preserve the local launcher's historical Zen field, distinct from Go.
# Never load it for another host, owner or redirected repository.
if [[ -z "${OPENCODE_GO_API_KEY:-}" && ${0##*/} == oc-review-onboard &&
      ${GH_HOST:-github.com} == github.com && "$REPO" =~ ^condensed69/[a-zA-Z0-9_.-]+$ &&
      -x "$HOME/bin/hl-secrets" ]] &&
   canonical_url="$(gh repo view "$REPO" --json url --jq .url)" &&
   [[ "$canonical_url" == "https://github.com/$REPO" ]]; then
  secret_target="github.com/$REPO"
  OPENCODE_GO_API_KEY="$("$HOME/bin/hl-secrets" get OPENCODE_ZEN_API_KEY 2>/dev/null)" || unset OPENCODE_GO_API_KEY
fi
if [[ -n "${OPENCODE_GO_API_KEY:-}" ]]; then
  printf '%s' "$OPENCODE_GO_API_KEY" | gh secret set OPENCODE_GO_API_KEY -R "$secret_target"
else
  echo "note: OPENCODE_GO_API_KEY not set; skipping secret (Zen free models do not need it)"
fi

gh pr create -R "$REPO" --base main --head "$BRANCH" \
  --title "ci: add /oc OpenCode review workflow" \
  --body "Adds the \`/oc\` review workflow (thin stub -> \`$WORKFLOW_REPO\` reusable workflow). Zen free models; no API key required."
