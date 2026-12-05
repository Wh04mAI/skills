#!/usr/bin/env bash
# Cross-model review lens for BMad's review step.
#
# Usage:
#   run-review.sh <writer> <diff_file> [plan_file]
#
# writer:     model family that wrote the change (claude | codex | deepseek | other)
# diff_file:  the unified diff BMad staged for its review lenses
# plan_file:  optional; the build plan, given to the reviewer as the intent
#
# stdout: the reviewer's findings, a Markdown list (the lens result).
# stderr: progress.
# Exit:   0 a reviewer of a different family ran and answered
#         2 no such reviewer is installed on this host, or every one failed
#
# Settings (modules.team in BMad's config; an environment variable of the
# upper-case name wins): claude_review_model, deepseek_review_cmd.
#
# The reviewer only inspects. Fixing, severity and routing belong to the
# BMad workflow that called this lens.

set -euo pipefail

WRITER="${1:?usage: run-review.sh <writer> <diff_file> [plan_file]}"
DIFF_FILE="${2:?usage: run-review.sh <writer> <diff_file> [plan_file]}"
PLAN_FILE="${3:-}"

if [[ ! -s "$DIFF_FILE" ]]; then
    echo "ERROR: diff file is missing or empty: $DIFF_FILE" >&2
    exit 2
fi

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# `bmad setup` installs this script at <project>/_bmad/team/scripts/.
PROJECT_ROOT="$(cd "$SCRIPT_DIR/../../.." && pwd)"

# A modules.team.<key> setting from BMad's config. Empty when the config
# cannot be read, for example when the script runs from the module's source.
setting() {
    local resolver="$PROJECT_ROOT/_bmad/scripts/resolve_config.py"
    [[ -f "$resolver" ]] || return 0
    uv run "$resolver" --project-root "$PROJECT_ROOT" -k "modules.team.$1" 2>/dev/null \
        | jq -r --arg k "modules.team.$1" '.[$k] // ""' 2>/dev/null || true
}

# An environment variable wins over the saved setting.
CLAUDE_REVIEW_MODEL="${CLAUDE_REVIEW_MODEL:-$(setting claude_review_model)}"
DEEPSEEK_REVIEW_CMD="${DEEPSEEK_REVIEW_CMD:-$(setting deepseek_review_cmd)}"

# uv picks a Python new enough for the script (3.11+), as BMad's own scripts do.
SELECTION="$(uv run --no-project "$SCRIPT_DIR/select-reviewer.py" "$WRITER" "$DIFF_FILE")"
CANDIDATES="$(jq -r '.candidates | join(" ")' <<<"$SELECTION")"
REASONING="$(jq -r '.reasoning' <<<"$SELECTION")"

WORK="$(mktemp -d)"
trap 'rm -rf "$WORK"' EXIT
PROMPT_FILE="$WORK/prompt.md"
OUT="$WORK/findings.md"

{
    cat <<'EOF'
You are an independent code reviewer. A different model wrote this change,
and you have no other context about how it was produced.

Review the unified diff below. You may read the surrounding code in this
repository to check a suspicion. The agent instruction files (AGENTS.md,
CLAUDE.md or equivalents) at the repository root and in the directories the
diff touches are the rules the change must follow.

Report bugs, broken rules, contract violations, unmet requirements and
missing edge cases. For each finding give the location, what goes wrong, and
the evidence you checked against the surrounding code. Do not invent issues
to fill space.

Output a Markdown list of findings only — no severity, priority, or ranking.
If you find nothing, say so in one line.

Review by inspection only. Do not modify code, run builds or tests.
EOF
    if [[ -n "$PLAN_FILE" && -s "$PLAN_FILE" ]]; then
        printf '\n## Intent (the build plan)\n\n'
        cat "$PLAN_FILE"
    fi
    printf '\n## Diff\n\n'
    cat "$DIFF_FILE"
} > "$PROMPT_FILE"

available() {
    case "$1" in
        codex)    command -v codex >/dev/null 2>&1 ;;
        claude)   command -v claude >/dev/null 2>&1 ;;
        deepseek) [[ -n "${DEEPSEEK_REVIEW_CMD:-}" ]] ;;
        *)        return 1 ;;
    esac
}

run_reviewer() {
    : > "$OUT"
    case "$1" in
        codex)
            # Read-only sandbox: the reviewer can read the repo, not change it.
            codex exec --sandbox read-only --ephemeral \
                --output-last-message "$OUT" - < "$PROMPT_FILE" >&2
            ;;
        claude)
            # "opus" is the CLI alias for the latest Opus.
            claude --model "${CLAUDE_REVIEW_MODEL:-opus}" \
                --print --no-session-persistence < "$PROMPT_FILE" > "$OUT"
            ;;
        deepseek)
            # Host-specific. The command reads the prompt on stdin and writes
            # its findings on stdout.
            # shellcheck disable=SC2086
            $DEEPSEEK_REVIEW_CMD < "$PROMPT_FILE" > "$OUT"
            ;;
    esac
}

for REVIEWER in $CANDIDATES; do
    if ! available "$REVIEWER"; then
        echo "[cross-model lens] $REVIEWER is not installed on this host; trying the next reviewer" >&2
        continue
    fi
    echo "[cross-model lens] reviewer: $REVIEWER (writer: $WRITER) — $REASONING" >&2
    if run_reviewer "$REVIEWER" && [[ -s "$OUT" ]]; then
        echo "Reviewer: $REVIEWER (writer: $WRITER)"
        echo
        cat "$OUT"
        exit 0
    fi
    echo "[cross-model lens] $REVIEWER failed or returned nothing; trying the next reviewer" >&2
done

echo "ERROR: no reviewer other than '$WRITER' is available on this host" >&2
exit 2
