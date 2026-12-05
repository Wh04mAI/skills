#!/usr/bin/env bash
# monitor.sh — One-shot poll: discover pending events on claimed PRs.
# Output: JSON lines, one per event. Empty = nothing to do.
# Intended to be called repeatedly by the orchestrator (Claude session).
#
# Events:
#   {"event":"decision","pr":88,"work":"ticket=2.3","agent":"manyu-claude","comment_id":"IC_...","question":"...","count":1}
#   {"event":"ready","pr":88,"work":"issue=41","head":"<sha>"}
#
# `work` is the ticket or issue named by the CLAIM marker in the PR body.
#
# The monitor does not build or review; BMad's builds do. It watches for:
#   1. DECISION markers that no trusted RESPONSE answers yet (matched by
#      in_reply_to = the DECISION comment's id)
#   2. PRs that are finished: ready, a COMPLETION whose ci= commit is the PR
#      head, CI green, and no pending decision
# The monitor keeps no state, so it reports the same event on every poll until
# the PR changes. A person always does the merge.

set -euo pipefail

# `bmad setup` installs this script at <project>/_bmad/team/scripts/.
SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
PROJECT_ROOT="$(cd "$SCRIPT_DIR/../../.." && pwd)"

# A modules.team.<key> setting from BMad's config; empty when unreadable.
setting() {
  local resolver="$PROJECT_ROOT/_bmad/scripts/resolve_config.py"
  [ -f "$resolver" ] || return 0
  uv run "$resolver" --project-root "$PROJECT_ROOT" -k "modules.team.$1" 2>/dev/null \
    | jq -r --arg k "modules.team.$1" '.[$k] // ""' 2>/dev/null || true
}

csv_to_json() {
  jq -cn --arg s "$1" '$s | split(",") | map(gsub("^\\s+|\\s+$"; "")) | map(select(length > 0))'
}

# CI checks that must be green: empty means every check that was not skipped.
REQUIRED_CHECKS_JSON="$(csv_to_json "$(setting monitor_required_checks)")"

# Logins whose RESPONSE counts: empty means the login gh is authenticated as.
TRUSTED_JSON="$(csv_to_json "$(setting trusted_responders)")"
if [ "$(jq 'length' <<<"$TRUSTED_JSON")" -eq 0 ]; then
  TRUSTED_JSON="$(jq -cn --arg me "$(gh api user --jq .login)" '[$me]')"
fi

PRS="$(gh pr list --author @me --state open --json number,isDraft,body,headRefOid)"

jq -c '.[]' <<<"$PRS" | while read -r pr; do
  PR_NUMBER="$(jq -r '.number' <<<"$pr")"
  HEAD="$(jq -r '.headRefOid' <<<"$pr")"
  COMMENTS="$(gh pr view "$PR_NUMBER" --json comments)"

  # What the PR is for: the ticket, issue (or legacy story) key of the CLAIM
  # marker in the PR body.
  WORK="$(jq -r '(.body // "") | [capture("ORCHESTRATE:CLAIM[^>]*?\\b(?<w>(ticket|issue|story)=[^ >]+)") | .w] | first // ""' <<<"$pr")"

  # DECISION comments with no RESPONSE from a trusted login pointing at them.
  PENDING="$(jq -c --argjson trusted "$TRUSTED_JSON" '
    .comments as $all
    | [ $all[]
        | select(.body | test("<!-- ORCHESTRATE:RESPONSE "))
        | select(.author.login as $l | $trusted | index($l))
        | (.body | capture("ORCHESTRATE:RESPONSE[^>]*\\bin_reply_to=(?<id>[^ >]+)") | .id) ] as $answered
    | [ $all[]
        | select(.body | test("<!-- ORCHESTRATE:DECISION "))
        | select(.id as $id | $answered | index($id) | not) ]
  ' <<<"$COMMENTS")"
  PENDING_COUNT="$(jq 'length' <<<"$PENDING")"

  if [ "$PENDING_COUNT" -gt 0 ]; then
    jq -c --argjson pr "$PR_NUMBER" --arg work "$WORK" --argjson count "$PENDING_COUNT" '
      .[0] as $d
      | {event: "decision", pr: $pr, work: $work,
         agent: ([$d.body | capture("ORCHESTRATE:DECISION[^>]*\\bagent=(?<a>[^ >]+)") | .a] | first // "unknown"),
         comment_id: $d.id,
         question: ([$d.body | capture("\\*\\*Question\\*\\*:\\s*(?<q>[^\\n]+)") | .q] | first // "pending decision"),
         count: $count}
    ' <<<"$PENDING"
    continue
  fi

  [ "$(jq -r '.isDraft' <<<"$pr")" = "false" ] || continue

  # The latest COMPLETION must name the current head; anything pushed after it
  # has not been published as a build result.
  CI_SHA="$(jq -r '[.comments[].body | select(test("<!-- ORCHESTRATE:COMPLETION "))
      | capture("ORCHESTRATE:COMPLETION[^>]*\\bci=(?<s>[^ >]+)") | .s] | last // ""' <<<"$COMMENTS")"
  [ -n "$CI_SHA" ] && [[ "$HEAD" == "$CI_SHA"* ]] || continue

  STATUS="$(gh pr view "$PR_NUMBER" --json statusCheckRollup)"
  # A check run has .name/.conclusion; a commit status has .context/.state.
  CI_GREEN="$(jq --argjson req "$REQUIRED_CHECKS_JSON" '
    [.statusCheckRollup[] | {name: (.name // .context), result: (.conclusion // .state)}] as $checks
    | if ($req | length) > 0 then
        [$checks[] | select(.name as $n | $req | index($n))] as $sel
        | ($sel | length) == ($req | length) and all($sel[]; .result == "SUCCESS")
      else
        [$checks[] | select(.result != "SKIPPED")] as $sel
        | ($sel | length) > 0 and all($sel[]; .result == "SUCCESS")
      end
  ' <<<"$STATUS")"

  if [ "$CI_GREEN" = "true" ]; then
    jq -cn --argjson pr "$PR_NUMBER" --arg work "$WORK" --arg head "$HEAD" \
      '{event: "ready", pr: $pr, work: $work, head: $head}'
  fi
done
