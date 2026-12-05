---
name: team-dev
description: Take a claimed piece of work from "go ahead" to a pull request that is ready for merge. BMad v7 does the building and reviewing (bmad-build, bmad-build-auto, or Amelia); this skill adds what BMad stops short of - pushing the branch, waiting for CI, posting the build result on the pull request, and escalating a blocked build where remote teammates can see it. Use right after the operator confirms team-claim's start briefing, or when the user says "开工", "开始干", "implement issue N", "dev issue N", "做 issue X", "build ticket 2.3", "继续干", "publish the build".
license: MIT
metadata:
  version: "0.2.0"
  domain: workflow
  triggers: dev, implement, 开工, 开始干, 做 issue, build ticket, publish build, push and open pr, 收工
  role: workflow
  scope: implementation
---

# team-dev

`{project-root}` is the nearest folder containing `_bmad/`, from the working directory upward (in a linked git worktree, fall back to walking up from the parent of `git rev-parse --path-format=absolute --git-common-dir`).

BMad v7 builds a change end to end: it plans, implements, verifies, reviews, and commits. It then stops on purpose. A build commits locally and never pushes, it ends at status `built`, and BMad has no pull-request step. This skill covers the stretch from that local commit to a pull request an operator can merge.

It does not plan, implement, verify or review. If you find yourself doing any of those here, you are doing BMad's job a second time; go back to the build.

## Where this sits

```
team-claim   start briefing
        |
   operator: go ahead
        |
BMad build        bmad-build / bmad-build-auto / Amelia     (plan, implement, review, local commit)
        |
team-dev     push, CI, result on the PR, ready         (this skill)
        |
   operator: ship it
        |
team-merge
```

## Invariants

1. **Wait for the operator after the start briefing.** `team-claim` ends with a briefing. Build only once the operator has confirmed the scope.
2. **Work in the claim's worktree**, never the main checkout.
3. **Take the build's outcome from its plan file, not from chat.** This is BMad's own rule. The plan's frontmatter `status` says what happened.
4. **Never merge.** This skill ends with the PR ready and a result comment. Merging is the operator's decision, through [[team-merge]].

## Step 1 — Build with BMad

In the worktree, hand the work to BMad. Which entry to use is BMad's guidance, summarized here only so you can pick; Amelia (`bmad-agent-dev`) will choose for you if asked.

| Situation | Entry |
|---|---|
| A person is present, or the ticket sets patterns later tickets will copy | `bmad-build`, given the ticket ref, the issue link, or the request in words |
| A well-specified ticket in the repository store, nobody watching | `bmad-build-auto ticket <ref>` |
| A plain issue outside the ticket tree, nobody watching | `bmad-build-auto` with the issue's text as the request |

A ticket published to a tracker cannot record an unattended run's status, because `tickets.py mark` refuses a tracker store. Build those with `bmad-build`.

Cross-model review, if the project wants it, is a lens inside the build's own review step. [[team-review]] installs it. Nothing extra is run here.

## Step 2 — Read the result

Open the plan the build wrote. For a ticket it is the `plan` path from `tickets.py find <ref>`; for standalone work it is `plan-<slug>.md` in the output folder.

| Plan `status` | What to do |
|---|---|
| `built` | Go to step 3. If the plan says `followup_review_recommended: true`, first run the same ticket through the build once more, which goes straight to a fresh review pass. |
| `ready-for-dev` | The run was asked to halt after planning. A person approves the plan; then run the build again. |
| `blocked` | Go to "A blocked build" below. Do not publish. |

## Step 3 — Publish to the pull request

Keep commits small and incremental on the claim branch while working. If `<base>` has moved ahead and the branch needs to sync before publishing, rebase onto `origin/<base>` and push with `--force-with-lease` (never bare `git push -f`):

```bash
# 1. Push the build's commits (or after rebasing onto origin/<base>: git push --force-with-lease).
git push

# 2. Wait for CI on the pushed commit. This waits for the checks to finish
#    instead of reading the last cached result.
gh pr checks <pr> --watch --interval 30
```

If CI fails, that is a defect in the change. Give the failure to the build (run `bmad-build` on the same plan with the CI output as the reason) and come back here when the plan is `built` again. Do not patch around it in this skill, and do not use `--no-verify` to get past a hook.

When CI is green:

```bash
# 3. Flip the draft to ready.
gh pr ready <pr>

# 4. Tracker ticket only: move the issue to the board state BMad gives a built ticket.
gh issue edit <N> --remove-label in-progress --add-label review

# 5. Post the result, with the COMPLETION marker, as a PR comment.
gh pr comment <pr> --body-file <file>
```

The comment is the build's own result carried to where the team can read it. Copy it from the plan; do not write a second account of the work from memory.

```
<!-- ORCHESTRATE:COMPLETION agent=<agent-id> issue=<N> ci=<sha> -->
## Build result

**Scope**: <issue #N | ticket <ref>> — <one line on what shipped>
**Plan**: `<repo-relative plan path>`, status `built`
**Review**: <none | quick | thorough>; lenses that ran: <the plan's lenses_ran>
**Cross-model reviewer**: <model that reviewed, from the lens's first line | not run | lens failed>
**Verification**: <what the plan records as run, and the outcome>
**Deferred findings**: <count, and one line each from the plan's `deferred` list>
**CI**: green at <sha>
**Open questions for the operator**: <from the plan's residual risks; write "none" if there are none>
```

Use `ticket=<ref>` in place of `issue=<N>` for a repository-store ticket. For an unattended build the facts come from the plan's `## Auto Run Result` section and its frontmatter; for an interactive build, from the plan's review log and the build's closing summary.

Then tell the operator the PR is ready and stop. The next word is theirs.

## A blocked build

`bmad-build-auto` writes `status: blocked` with a `blocked_reason` when it cannot continue safely. BMad treats that as a signal for a person, not as a crash. On a shared repo the person may be on another machine, so put the question on the PR:

```
<!-- ORCHESTRATE:DECISION agent=<agent-id> issue=<N> timestamp=<ISO 8601 UTC> -->

**Question**: <the plan's blocked_reason, as one sentence a person can answer>
**Options**: <comma-separated options, when the block is a choice>
**Context**: <the detail under the plan's `## Auto Run Result`; the path of the saved patch if review halted on an intent gap>
```

Push the branch first so the plan is readable from the PR. Then wait for a `RESPONSE` marker (see [the marker protocol](../bmod-team/help/marker-protocol.md)) whose `in_reply_to` is your `DECISION` comment's id, as `gh pr view <pr> --json comments` returns it. Honor only a response whose author is listed in the `modules.team.trusted_responders` setting or, when that is empty, is the login `gh` is authenticated as. If none arrives within `modules.team.decision_response_minutes`, tell the operator the build is still blocked.

Once answered, clear the block the way BMad prescribes and run the build again:

- an unclear or missing intent: the answer goes into the ticket (Sofia writes it), then `tickets.py mark <ref> draft`;
- an intent gap where the built reading was right: `git apply` the saved patch, then `tickets.py mark <ref> in-review`;
- a review loop that did not converge after five rounds: a person builds the ticket with `bmad-build`;
- anything else: fix the cause, then `tickets.py mark <ref> <status to resume from>`.

An interactive `bmad-build` stops and asks its question in the session. Use the `DECISION` marker for it only when the person who can answer is not in that session.

## Anti-patterns

- Building before the operator confirmed the start briefing.
- Editing code in this skill to fix a review finding or a CI failure. That is the build's job, and the build's review must see the fix.
- Writing the result comment from memory instead of from the plan.
- Posting `COMPLETION` while the plan is not `built` or CI is not green.
- Marking the ticket `done`. A build ends at `built`; `done` is set at merge, on the operator's word.
- Merging on your own after posting the result.

## When not to use this skill

- The repo takes direct pushes and the operator asked to skip the PR.
- Exploration that will not produce a PR.

## Related skills

- [[team-claim]] runs before this skill and sets up the worktree and draft PR.
- [[team-review]] adds the cross-model lens to BMad's review.
- [[team-merge]] runs after the operator says to ship.
- [[team-monitor]] watches for `DECISION` and `COMPLETION` markers across open PRs.
