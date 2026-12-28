# gh-actions

Shared GitHub Actions workflows and scaffolding scripts for the `condensed69`
account.

## `/oc` OpenCode review workflow

Posts an AI code review to a PR when a collaborator comments `/oc` (or
`/opencode`).

- **`oc-review.yml`** — the reusable workflow (`workflow_call`). Runs the review:
  default primary `opencode/longcat-2.5-preview-free` (15 min limit), fallback
  `opencode/big-pickle` (20 min limit), so a run with no review ends within 35 min.
  Both are Zen **free** (no OpenCode Go quota, no
  API key). Single source of truth — updates here propagate to every consumer on `@main`.
  A bare `/oc` (ignoring whitespace, case and a trailing Claude Code footer) is a review-only run:
  its job token has `contents: read`, so neither Git pushes (including explicit
  URLs and fork remotes) nor contents API writes can change repository code.
  It retains permission to post review comments. Untracked scratch files are
  ignored, the origin push URL is disabled, and the prompt discourages edits.
  `/oc <instruction>` can still commit changes it was asked to make.
- **`stub/opencode.yml`** — the per-repo caller stub (triggers + guards + `secrets: inherit`).

Scent-Smart, mom-site, and afterglow under `condensed69` are selected by
`github.repository` for a MiniMax M3.1 Flash Preview trial with a 25-minute
window. Every other consumer keeps the default LongCat primary. The trial
requires a `MINIMAX_API_KEY` Actions secret in each selected repository; the
shared workflow declares the `minimax-plan` provider inline
because CI has no user OpenCode configuration. A failed primary still falls
back to `opencode/big-pickle`.

Do **not** point this workflow at `opencode-go/*` while Go tokens are exhausted.
`nemotron-*-free` is also off-limits: NVIDIA's trial endpoint 404s mid-stream.

### Add it to a repo

```bash
./add-oc-review.sh <owner/repo>
```

The script writes the stub and opens a PR. An `OPENCODE_GO_API_KEY` secret is
optional. The portable installer uses only an explicit environment variable.
The local installation named `oc-review-onboard` also supports listing and
bare repo names. For a verified `condensed69` GitHub target it retains the
historical fallback to the separate `OPENCODE_ZEN_API_KEY` field via
`~/bin/hl-secrets`. Neither entry reads a Bitwarden session.

### Manual install

1. Copy `stub/opencode.yml` to `.github/workflows/opencode.yml` in the target repo.
2. No API-key secret is required for the current Zen-free models.

## Requirements

- This repo is **public** because GitHub only lets *public* repos call reusable
  workflows from a *public* repository (private repos can call private or public
  reusable workflows, but public repos can only call public ones). No secrets
  live here — only the secret *name* is referenced, and only if a consumer sets it.
