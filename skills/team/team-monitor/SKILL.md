---
name: team-monitor
description: Watch the open pull requests of parallel agents and act on the two things that need someone - a blocked BMad build that asked a question (DECISION marker), and a finished pull request waiting for approval. Claude becomes the orchestrator in this session, polls GitHub, answers from decision rules or asks the user, and posts APPROVAL. It does not pick or dispatch work; BMad v7 does that. Use when the user says "monitor the PRs", "watch for decisions", "watch the agents", "盯一下 PR".
license: MIT
metadata:
  version: "0.2.0"
---

# team-monitor

`{project-root}` is the nearest folder containing `_bmad/`, from the working directory upward (in a linked git worktree, fall back to walking up from the parent of `git rev-parse --path-format=absolute --git-common-dir`).

Several agents are building in their own worktrees, some on other machines. Each one talks to the team through its pull request. This skill is the other end of that conversation: it watches those pull requests and reacts.

Choosing what to build next is not this skill's job. BMad v7 owns that: `tickets.py next` lists what is ready, Amelia (`bmad-agent-dev`) runs ready tickets unattended one at a time, and `bmad-loop` drives a whole backlog. To start work in parallel, give each agent a ticket from `next` and have it run [[team-claim]].

## Running the monitor

When the user asks to monitor, you become the orchestrator for this session. No daemon is started.

1. Start the Monitor tool on `bash "{project-root}/_bmad/team/scripts/monitor.sh"`, repeated every `modules.team.monitor_poll_seconds` seconds (60 by default). Each run of the script is one poll: it looks at the open PRs of the configured author and prints one JSON line per event.
2. Events arrive in the conversation as notifications.
3. Handle each event, then keep monitoring. Stop when the user says so.

The script needs `gh`, `jq` and `uv`. `bmad setup` installs it from this skill's `scripts/` folder.

## Events

| Event | Meaning | What to do |
|---|---|---|
| `decision` | A PR has an `ORCHESTRATE:DECISION` comment with no `RESPONSE` after it. A BMad build halted `blocked` and its agent put the question on the PR. | Answer it, below. |
| `approval_needed` | The PR is ready, carries a `COMPLETION` comment, CI is green, there is no pending decision, and nobody has posted `APPROVAL`. | Check it, below. |

Each event names the PR and the work it is for (`ticket=<ref>` or `issue=<N>`, from the `CLAIM` marker in the PR body).

### Answering a decision

Read the question, options and context in the comment. The underlying fact is the build plan's `blocked_reason`; the plan is on the PR branch if you need more.

- Match the question against the project's decision rules, `_bmad/custom/team-decision-rules.yaml`. A matching rule lets you answer without asking the user. Anything under `escalate`, anything that matches no rule, and every question in a project with no rules file, goes to the user.
- Never auto-answer a question about what the product should do. An `unclear intent` or `intent gap` block means the ticket is missing a decision, and BMad's rule is that the user answers and Sofia writes the answer into the ticket.
- Post the answer as a PR comment that starts with the `RESPONSE` marker, with `in_reply_to` set to the decision comment's id.

The agent that asked then clears the block the way BMad prescribes and runs the build again. That part is described in [[team-dev]].

### Checking a finished PR

Before posting `APPROVAL`, confirm:

- the build result comment says the plan is `built`, and its `ci=` commit is the PR head;
- the change matches what the `CLAIM` said it was for;
- every `DECISION` has a `RESPONSE`.

Then post `<!-- ORCHESTRATE:APPROVAL agent=<your id> pr=#<N> -->` and tell the user the PR is ready to merge. `APPROVAL` means everything that can be checked automatically has been checked. A person still decides to merge, and [[team-merge]] does it.

## Configuration

| What | Where |
|---|---|
| Seconds between polls | `modules.team.monitor_poll_seconds` |
| CI checks that must be green before approval, comma-separated; empty means every check that was not skipped | `modules.team.monitor_required_checks` |
| Logins whose answers and approvals agents honor, comma-separated; empty means only the login `gh` is authenticated as | `modules.team.trusted_responders` |
| Decision rules | `_bmad/custom/team-decision-rules.yaml`, written by the project |

The settings are seeded by `bmad setup team` and changed through `bmad-customize`. `decision-rules.example.yaml` beside this file shows the form of a rules file; it was written for one Go control-plane project, so start your own instead of copying it.

The monitor watches the pull requests of the person running it (`gh pr list --author @me`), so two people running a monitor do not both answer the same question.

## State

The monitor keeps no state between polls. GitHub is the record: open PRs with a `CLAIM` marker are the work in flight, a `DECISION` without a later `RESPONSE` is a pending question, and a `COMPLETION` without an `APPROVAL` is a PR waiting for sign-off.
