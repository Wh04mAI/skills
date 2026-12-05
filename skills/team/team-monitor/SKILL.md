---
name: team-monitor
description: Watch the open pull requests of parallel agents and act on the two things that need someone - a blocked BMad build that asked a question (DECISION marker), and a finished pull request a person can now merge. Claude becomes the orchestrator in this session, polls GitHub, answers questions from decision rules or asks the user, and tells the user which pull requests are ready. It does not pick or dispatch work; BMad v7 does that. Use when the user says "monitor the PRs", "watch for decisions", "watch the agents", "盯一下 PR".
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
| `decision` | A PR has an `ORCHESTRATE:DECISION` comment that no trusted `RESPONSE` names in its `in_reply_to`. A BMad build halted `blocked` and its agent put the question on the PR. The event carries the comment's id. | Answer it, below. |
| `ready` | The PR is out of draft, its latest `COMPLETION` names the current head commit, CI is green, and no decision is pending. The event carries the head commit. | Tell the user, below. |

Each event names the PR and the work it is for (`ticket=<ref>` or `issue=<N>`, from the `CLAIM` marker in the PR body).

The script keeps no state, so an event repeats on every poll until the PR changes. Report a `ready` PR once per head commit, and do not answer the same decision twice.

### Answering a decision

Read the question, options and context in the comment. The underlying fact is the build plan's `blocked_reason`; the plan is on the PR branch if you need more.

- Match the question against the project's decision rules, `_bmad/custom/team-decision-rules.yaml`. Check `escalate` first: a match there goes to the user. Otherwise the first rule whose pattern matches gives the answer, and its `answer` is the `decision=` value of the `RESPONSE`. A question that matches no rule, and every question in a project with no rules file, goes to the user.
- Never auto-answer a question about what the product should do. An `unclear intent` or `intent gap` block means the ticket is missing a decision, and BMad's rule is that the user answers and Sofia writes the answer into the ticket.
- Post the answer as a PR comment that starts with the `RESPONSE` marker, with `in_reply_to` set to the event's `comment_id`.

The agent that asked then clears the block the way BMad prescribes and runs the build again. That part is described in [[team-dev]].

### A ready PR

The script has already checked what can be checked mechanically. Read the build result in the `COMPLETION` comment, confirm the change matches what the `CLAIM` said it was for, and tell the user the PR can be merged, with what the result says about review depth and open questions. A person decides to merge, and [[team-merge]] does it. The monitor writes nothing on the PR.

## Configuration

| What | Where |
|---|---|
| Seconds between polls | `modules.team.monitor_poll_seconds` |
| CI checks that must be green before a PR counts as ready, comma-separated; empty means every check that was not skipped | `modules.team.monitor_required_checks` |
| Logins whose answers agents honor, comma-separated; empty means only the login `gh` is authenticated as | `modules.team.trusted_responders` |
| Decision rules | `_bmad/custom/team-decision-rules.yaml`, written by the project |

The settings are seeded by `bmad setup team` and changed through `bmad-customize`. `decision-rules.example.yaml` beside this file shows the form of a rules file.

The monitor watches the pull requests of the person running it (`gh pr list --author @me`), so two people running a monitor do not both answer the same question.

## State

The monitor keeps no state between polls. GitHub is the record: open PRs with a `CLAIM` marker are the work in flight, a `DECISION` that no trusted `RESPONSE` answers is a pending question, and a `COMPLETION` at the head commit is a PR ready to merge.
