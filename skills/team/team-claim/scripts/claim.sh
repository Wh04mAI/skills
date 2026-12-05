#!/usr/bin/env bash
# Atomically claim a GitHub issue or BMad repository-store ticket.
#
# Usage:
#   claim.sh issue  <N>   --agent <agent-id> [--title <title>] [--tracker|--plain] [--base <branch>]
#   claim.sh ticket <ref> --agent <agent-id> [--title <title>] [--base <branch>]
#
# Mutual exclusion is enforced by GitHub's ref-creation check: the branch name
# depends only on the work item (`claim/issue-<N>` or `claim/ticket-<ref>`), and
# the push uses `--force-with-lease=refs/heads/<branch>:` so it succeeds only
# when that branch does not yet exist on origin.
#
# Exit codes:
#   0  Claim succeeded (or recovered incomplete post-lock steps on re-run)
#   2  Already claimed by someone else (prints the current holder to stderr)
#   1  Any other error
set -euo pipefail

die()  { echo "error: $*" >&2; exit 1; }
warn() { echo "warning: $*" >&2; }

usage() {
  cat >&2 <<'EOF'
Usage:
  claim.sh issue  <N>   --agent <agent-id> [--title <title>] [--tracker|--plain] [--base <branch>]
  claim.sh ticket <ref> --agent <agent-id> [--title <title>] [--base <branch>]
EOF
  exit 1
}

[ $# -ge 2 ] || usage
KIND="$1"
TARGET="$2"
shift 2

case "$KIND" in
  issue)
    [[ "$TARGET" =~ ^[0-9]+$ ]] || die "issue number must be numeric, got: $TARGET"
    ;;
  ticket)
    [ -n "$TARGET" ] || die "ticket ref cannot be empty"
    ;;
  *)
    usage
    ;;
esac

AGENT=""
TITLE=""
BASE=""
ISSUE_MODE="auto" # auto | tracker | plain

while [ $# -gt 0 ]; do
  case "$1" in
    --agent)
      [ $# -ge 2 ] || die "--agent requires a value"
      AGENT="$2"
      shift 2
      ;;
    --title)
      [ $# -ge 2 ] || die "--title requires a value"
      TITLE="$2"
      shift 2
      ;;
    --base)
      [ $# -ge 2 ] || die "--base requires a value"
      BASE="$2"
      shift 2
      ;;
    --tracker)
      ISSUE_MODE="tracker"
      shift
      ;;
    --plain)
      ISSUE_MODE="plain"
      shift
      ;;
    -h|--help)
      usage
      ;;
    *)
      die "unknown option: $1"
      ;;
  esac
done

[ -n "$AGENT" ] || die "--agent <agent-id> is required"

# Resolve the main checkout root even when invoked from a linked worktree.
GIT_COMMON_DIR="$(git rev-parse --path-format=absolute --git-common-dir 2>/dev/null)" \
  || die "not inside a git repository"
ROOT="$(dirname "$GIT_COMMON_DIR")"
REPO_NAME="$(basename "$ROOT")"
PARENT_DIR="$(dirname "$ROOT")"

# Find the nearest folder containing _bmad/ from ROOT upward.
PROJECT_ROOT=""
CUR="$ROOT"
while [ "$CUR" != "/" ]; do
  if [ -d "$CUR/_bmad" ]; then
    PROJECT_ROOT="$CUR"
    break
  fi
  CUR="$(dirname "$CUR")"
done

BRANCH="claim/${KIND}-${TARGET}"
git -C "$ROOT" check-ref-format --branch "$BRANCH" >/dev/null 2>&1 \
  || die "invalid branch name derived from target: $BRANCH"

# Deterministic sibling worktree path so re-running after a partial failure
# finds and resumes the same worktree without polluting the repo checkout.
SAFE_TARGET="${TARGET//\//-}"
WT="${PARENT_DIR}/${REPO_NAME}-claim-${KIND}-${SAFE_TARGET}"

# Resolve integration branch: explicit --base > modules.team.base_branch > repo default branch.
if [ -z "$BASE" ] && [ -n "$PROJECT_ROOT" ] && [ -f "$PROJECT_ROOT/_bmad/scripts/resolve_config.py" ]; then
  BASE="$(uv run "$PROJECT_ROOT/_bmad/scripts/resolve_config.py" --project-root "$PROJECT_ROOT" \
      -k modules.team.base_branch 2>/dev/null \
    | jq -r '.["modules.team.base_branch"] // ""' 2>/dev/null || echo "")"
fi
if [ -z "$BASE" ]; then
  BASE="$(gh repo view --json defaultBranchRef --jq .defaultBranchRef.name 2>/dev/null || echo "")"
fi
[ -n "$BASE" ] || die "could not determine base branch; pass --base <branch>"

# Pre-flight validation for issues (read-only; never mutate before acquiring the branch lock).
ISSUE_TITLE=""
ISSUE_LABELS=""
if [ "$KIND" = "issue" ]; then
  ISSUE_JSON="$(gh issue view "$TARGET" --json state,title,labels 2>/dev/null)" \
    || die "issue #${TARGET} not found"
  ISSUE_STATE="$(echo "$ISSUE_JSON" | jq -r '.state')"
  [ "$ISSUE_STATE" = "OPEN" ] || die "issue #${TARGET} is not open (state: ${ISSUE_STATE})"
  ISSUE_TITLE="$(echo "$ISSUE_JSON" | jq -r '.title')"
  ISSUE_LABELS="$(echo "$ISSUE_JSON" | jq -r '[.labels[].name] | join("\n")')"

  if [ "$ISSUE_MODE" = "auto" ]; then
    STORE_CFG="${PROJECT_ROOT:-$ROOT}/_bmad/custom/ticketing-store-config.toml"
    if [ -f "$STORE_CFG" ] && grep -Eq '^[[:space:]]*store[[:space:]]*=[[:space:]]*"github"' "$STORE_CFG"; then
      ISSUE_MODE="tracker"
    else
      ISSUE_MODE="plain"
    fi
  fi
fi

if [ "$KIND" = "issue" ]; then
  WORK_LABEL="issue #${TARGET}"
  MARKER_KEY="issue=${TARGET}"
  [ -n "$TITLE" ] || TITLE="${ISSUE_TITLE} (#${TARGET})"
  PR_BODY="$(printf 'Closes #%s.\n\n<!-- ORCHESTRATE:CLAIM agent=%s %s -->\nClaimed by %s.' \
    "$TARGET" "$AGENT" "$MARKER_KEY" "$AGENT")"
else
  WORK_LABEL="ticket ${TARGET}"
  MARKER_KEY="ticket=${TARGET}"
  [ -n "$TITLE" ] || TITLE="chore: ticket ${TARGET} (ticket ${TARGET})"
  PR_BODY="$(printf '<!-- ORCHESTRATE:CLAIM agent=%s %s -->\nClaimed by %s.' \
    "$AGENT" "$MARKER_KEY" "$AGENT")"
fi

git -C "$ROOT" fetch -q origin "$BASE" || die "failed to fetch origin/${BASE}"

# --- Step 1: Acquire atomic lock on origin via deterministic branch creation ---
if [ -d "$WT" ]; then
  REMOTE_SHA="$(git -C "$ROOT" ls-remote origin "refs/heads/${BRANCH}" | awk '{print $1}')"
  [ -n "$REMOTE_SHA" ] \
    || die "local worktree ${WT} exists, but origin/${BRANCH} does not; inspect and remove the stale worktree first"
  git -C "$WT" merge-base --is-ancestor "$REMOTE_SHA" HEAD 2>/dev/null \
    || die "local worktree ${WT} does not match origin/${BRANCH}; it may belong to another claim"
  echo "Resuming incomplete claim for ${WORK_LABEL}"
else
  if git -C "$ROOT" show-ref --verify --quiet "refs/heads/${BRANCH}"; then
    die "local branch ${BRANCH} already exists without worktree ${WT}; inspect and delete it before claiming"
  fi

  git -C "$ROOT" worktree add -q -b "$BRANCH" "$WT" "origin/${BASE}"
  git -C "$WT" commit -q --allow-empty -m "claim: ${WORK_LABEL} by ${AGENT}"

  # Empty expected OID after ':' asserts the remote ref does not exist.
  # Under concurrent pushes, the remote accepts at most one creator.
  PUSH_ERR=""
  if ! PUSH_ERR="$(git -C "$WT" push -u --force-with-lease="refs/heads/${BRANCH}:" origin "HEAD:refs/heads/${BRANCH}" 2>&1)"; then
    git -C "$ROOT" worktree remove --force "$WT" >/dev/null 2>&1 || true
    git -C "$ROOT" branch -q -D "$BRANCH" >/dev/null 2>&1 || true

    if git -C "$ROOT" ls-remote --exit-code origin "refs/heads/${BRANCH}" >/dev/null 2>&1; then
      HOLDER="$(git -C "$ROOT" fetch -q origin "$BRANCH" 2>/dev/null \
        && git -C "$ROOT" log -1 --format='%s (%an, %ar)' FETCH_HEAD || echo 'unknown')"
      echo "${WORK_LABEL} is already claimed: ${HOLDER}" >&2
      exit 2
    fi

    die "failed to push ${BRANCH}: ${PUSH_ERR}"
  fi
fi

# --- Step 2: Open draft PR with CLAIM marker (idempotent on re-run) ---
PR_URL="$(gh pr list --head "$BRANCH" --state open --json url --jq '.[0].url // ""' 2>/dev/null || echo "")"
if [ -z "$PR_URL" ]; then
  if PR_URL="$(gh pr create --draft --base "$BASE" --head "$BRANCH" --title "$TITLE" --body "$PR_BODY")"; then
    :
  else
    warn "draft PR was not created; re-run this script with the same arguments to complete it"
    PR_URL=""
  fi
fi

# --- Step 3: Record start on GitHub issue after the lock is held ---
if [ "$KIND" = "issue" ]; then
  EDIT_ARGS=(--add-assignee @me)
  if [ "$ISSUE_MODE" = "tracker" ]; then
    for lbl in backlog draft ready-for-dev; do
      if printf '%s\n' "$ISSUE_LABELS" | grep -Fxq "$lbl"; then
        EDIT_ARGS+=(--remove-label "$lbl")
      fi
    done
    EDIT_ARGS+=(--add-label in-progress)
  fi
  gh issue edit "$TARGET" "${EDIT_ARGS[@]}" >/dev/null \
    || warn "failed to update issue #${TARGET} assignee/labels; re-run this script to complete it"
fi

echo "Claimed:  ${WORK_LABEL}"
echo "Agent ID: ${AGENT}"
echo "Worktree: ${WT}"
echo "Branch:   ${BRANCH}"
echo "Base:     ${BASE}"
echo "Draft PR: ${PR_URL:-<pending — re-run to create>}"
