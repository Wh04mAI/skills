---
title: "The ORCHESTRATE Marker Protocol"
when: "Claim, decision, completion and approval markers on pull requests; agent IDs"
tags: [markers, claim, decision, completion, approval, pull-request, agent-id, parallel-agents]
---

# The `ORCHESTRATE:*` Marker Protocol

## What the protocol is for

BMad v7 keeps the record of a piece of work in files: the ticket tree and each ticket's plan. Those files live on a branch. An agent on another machine, or in another tool, cannot see a plan that has not been merged, and cannot be asked a question through it.

The markers carry a few of those facts to a place everyone can reach: the pull request. They say who has taken a piece of work, that a build is stuck and what it is asking, what the answer is, that a build is finished, and that it has been checked.

The markers never replace BMad's record. A plan's `status` is the truth about a build; a marker is how that truth travels.

GitHub is the transport. Draft pull requests and their comments are durable, reachable from any machine, and readable by any tool that can call the GitHub API, so the protocol needs no service of its own.

## Marker syntax

A marker is an HTML comment in a pull request body or comment. It does not show in GitHub's rendered view, and `gh pr list --search` finds it.

```
<!-- ORCHESTRATE:<KIND> key1=value1 key2=value2 ... -->
```

1. **One line.** A wrapped marker is not found by search.
2. **Keys** are lowercase letters, digits and underscore. **Values** are unquoted: any printable ASCII except whitespace, `,` and `=`. So `:`, `#`, `/`, `.` and `-` are fine, which timestamps and `pr=#42` rely on.
3. **The prefix is literally `ORCHESTRATE`.**
4. **The marker comes first on its line.** Prose may follow below it.

There is no JSON, no YAML and no escaping. Anything that needs structure goes in the prose under the marker.

## Naming the work

Every marker except `APPROVAL` names the work it is about with exactly one of:

| Key | Names | Example |
|---|---|---|
| `ticket` | A BMad ticket, by the ref `tickets.py find` resolves: `<epic id>.<entry id>` | `ticket=2.3` |
| `issue` | A GitHub issue number, for a ticket published to GitHub Issues or a plain issue outside the tree | `issue=41` |

Readers also accept `story=<N.M>`, which older pull requests carry. Do not write it.

## The five marker kinds

### `CLAIM`

```html
<!-- ORCHESTRATE:CLAIM agent=<agent-id> ticket=<ref> -->
<!-- ORCHESTRATE:CLAIM agent=<agent-id> issue=<N> -->
```

Written in the **body** of the draft pull request when an agent starts work. It stays for the life of the pull request; closing the pull request and deleting the remote `claim/` branch retires the claim.

Mutual exclusion is enforced by the branch name, not by search alone: every claim uses a deterministic branch (`claim/issue-<N>` or `claim/ticket-<ref>`) pushed with `--force-with-lease=refs/heads/<branch>:`, so GitHub accepts at most one creator under concurrent pushes. The `CLAIM` marker carries the agent ID and work key on the pull request so `gh pr list --search "ORCHESTRATE:CLAIM" --state open` can list every active claim across machines.

A claim does not stand in for BMad's own record of a start. On a tracker, the issue also gets its `in-progress` state and an assignee after the branch lock is acquired. On the repository store BMad writes nothing at start, and the claim branch plus draft pull request are the only signals there are.

### `DECISION`

```html
<!-- ORCHESTRATE:DECISION agent=<agent-id> ticket=<ref> timestamp=<ISO 8601 UTC> -->
```

Written as a pull request **comment** when a build cannot continue and the person who can unblock it is not in the session. In BMad's terms the plan is `blocked`, and the question is its `blocked_reason`. Below the marker:

```
**Question**: <one sentence>
**Options**: <comma-separated options, when the block is a choice>
**Context**: <the facts the responder needs>
```

The asking agent waits for a `RESPONSE`. If none comes within the project's response time (the `modules.team.decision_response_minutes` setting, 30 by default), the agent stays blocked and tells its operator. It does not pick an answer.

### `RESPONSE`

```html
<!-- ORCHESTRATE:RESPONSE agent=<responder-id> decision=<option> in_reply_to=<comment-id> -->
```

| Field | Meaning |
|---|---|
| `agent` | Who decided: an orchestrator's agent ID, or a person's GitHub login |
| `decision` | One of the options, or a short token naming the answer |
| `in_reply_to` | The numeric REST API id of the `DECISION` comment, the `id` that `gh pr view <N> --json comments` returns. Not the GraphQL node id and not the URL anchor |

Written as a new comment. The asking agent honors it only when its author is one of the project's trusted logins (the `modules.team.trusted_responders` setting; when that is empty, the login `gh` is authenticated as), then clears the block the way BMad prescribes and runs the build again.

### `COMPLETION`

```html
<!-- ORCHESTRATE:COMPLETION agent=<agent-id> ticket=<ref> ci=<sha> -->
```

| Field | Meaning |
|---|---|
| `agent` | The agent that ran the build |
| `ci` | The commit that CI passed on |

Written as a comment when the build's plan is `built`, the branch is pushed, and CI is green. The build result follows below the marker, copied from the plan. The pull request is ready for review from this point.

Older comments also carry `reviewer=` and `rounds=`. Readers ignore them; the review's depth and lenses are in the build result text.

### `APPROVAL`

```html
<!-- ORCHESTRATE:APPROVAL agent=<orchestrator-id> pr=#<N> -->
```

Written by the orchestrator after checking that the build result says `built`, its `ci=` commit is the head, the change matches the claim, and no `DECISION` is unanswered. It means everything that can be checked automatically has been checked. A person still decides to merge.

## Agent ID

Three lowercase segments joined by hyphens:

```
<github-login>-<tool>-<seq>
```

| Segment | Rule | Example |
|---|---|---|
| `<github-login>` | The operator's GitHub login from `gh api user --jq .login`, reduced to `[a-z0-9]`, at most 12 characters | `manyu` |
| `<tool>` | `claude`, `codex`, `cursor`, or `human` for work done by hand | `claude` |
| `<seq>` | The lowest free slot for that login and tool, found by scanning open draft pull requests | `1` |

Two people never share a login, so IDs from different machines cannot collide.

Two agents with the same login and tool can pick the same `<seq>` if they start at the same moment on different tickets; because branch names depend only on the work item (`claim/issue-<N>` or `claim/ticket-<ref>`), they still cannot collide on branches. If two agents race for the **same** work item, the `--force-with-lease` branch push settles it atomically: the loser exits and picks different work. Never force-push another agent's branch.

## How pull request state maps to BMad's states

BMad's plan status and board state are the record. This table says what a pull request looks like at each one, and names the two states BMad has no word for.

| BMad plan status | BMad board state | The pull request |
|---|---|---|
| no plan yet | `backlog` | Draft, only the empty claim commit |
| `draft`, `ready-for-dev`, `in-progress` | `backlog`, then `in-progress` | Draft, with commits |
| `blocked` | `in-progress` | Draft, with an unanswered `DECISION` |
| `built` | `review` | Ready, with `COMPLETION` |
| `built` | `review` | Ready, with `APPROVAL`: **approved**, a Team state |
| `done` | `done` | Merged |
| `done` | `done` | Merged and rolled out: **deployed-`<env>`**, a Team state |

## Rules

- Acquire the `claim/` branch lock and push the draft pull request before reading or editing code.
- One agent, one worktree.
- Close the pull request and delete the remote `claim/` branch when you give the work up, and undo the assignee and status label you set.
- Keep markers to one line with flat keys.
- Derive the agent ID; never make one up.
- Never force-push another agent's branch. When rebasing your own branch onto the integration branch, always use `git push --force-with-lease` (never bare `git push -f`).

## Reserved kinds

`CLAIM`, `DECISION`, `RESPONSE`, `COMPLETION` and `APPROVAL` are in use. `BLOCKED`, `REASSIGN`, `DEPLOY` and `ROLLBACK` are reserved. A project that needs a marker of its own uses a different prefix, not `ORCHESTRATE:`.

## Versioning

This is v0, and the version is stated only in this document. Changes so far have been additive: new keys, and old keys that readers still accept. If a breaking change is ever needed, markers gain a `proto=` key from that version on.

## Why HTML comments

- They do not show in GitHub's rendered view, so they add no noise for human reviewers.
- They survive edits to the description, unlike reactions.
- `gh pr list --search` finds them.
- They are plain text that any tool able to post a comment can write.
- GitLab and Bitbucket accept the same comments in merge request bodies. Only the `gh` commands in the skills are GitHub-specific.
