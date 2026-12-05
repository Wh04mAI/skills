---
name: team-claim
description: Atomically claim a piece of work so parallel agents and people on other machines cannot collide. Uses a deterministic claim branch (`claim/issue-<N>` or `claim/ticket-<ref>`) pushed with `--force-with-lease` as a server-side lock, opens a draft pull request with a CLAIM marker, and records the start the way BMad v7 does (assignee and in-progress on a tracker). Use when starting work in a repo that more than one agent (or human plus agent) works in, or when the user says "claim ticket 2.3", "claim issue N", "start work on issue N", "spin up a worktree", "set up a parallel branch".
license: MIT
metadata:
  version: "0.2.0"
  domain: workflow
  triggers: claim ticket, claim issue, claim story, start work, parallel agents, worktree, draft pr
  role: workflow
  scope: setup
---

# team-claim

`{project-root}` is the nearest folder containing `_bmad/`, from the working directory upward (in a linked git worktree, fall back to walking up from the parent of `git rev-parse --path-format=absolute --git-common-dir`).

BMad v7 decides what work exists and what is ready: Sofia (`bmad-agent-po`) keeps the ticket tree, and `tickets.py next` lists what can start. This skill begins after that choice is made. It adds what BMad has no step for:

- An **atomic claim lock** via a deterministic branch (`claim/issue-<N>` or `claim/ticket-<ref>`) pushed with `--force-with-lease=refs/heads/<branch>:`, so two agents claiming the same work at the same moment cannot both succeed.
- An isolated **git worktree** next to the main checkout, which BMad recommends for parallel work but does not create.
- A **draft pull request** with an `ORCHESTRATE:CLAIM` marker, making the claim and agent ID visible from any machine even on BMad's repository store (where starting a ticket writes nothing until the build creates a plan on its branch).

Where BMad already has a way to record a start, this skill uses it and adds nothing parallel.

## Which kind of work is this

| Work | Branch name | How BMad records "started" | What this skill adds |
|---|---|---|---|
| A ticket in the repository store (no `_bmad/custom/ticketing-store-config.toml`, or `store = "repo"`) | `claim/ticket-<ref>` | Nothing at start. The build writes `in-progress` into the plan later, on its branch. | Atomic branch lock, worktree, draft PR. The branch and draft PR are the only cross-machine signals. |
| A ticket published to GitHub Issues (`store = "github"`) | `claim/issue-<N>` | Sofia's Start step: the issue moves to `in-progress` and gets an assignee. | Atomic branch lock, worktree, draft PR linked to the issue. |
| A plain GitHub issue outside the ticket tree | `claim/issue-<N>` | BMad has no record. Assign the issue to yourself, the same signal BMad's GitHub store uses. | Atomic branch lock, worktree, draft PR linked to the issue. |

## Core invariants

1. **Acquire the lock before you work.** Run `claim.sh` before reading or editing code. Never mutate issue assignees or labels before the branch push succeeds.
2. **Append-only on `claim/**`.** Never force-push or rebase a claim branch. Mutual exclusion relies on a branch being created once and never overwritten. Fix mistakes with follow-up commits; to catch up with `<base>`, merge `origin/<base>` in. Squash-merge drops intermediate commits at landing.
3. **One agent, one worktree.** Never two writers in one checkout. BMad's builds need a clean working tree and commit to it.
4. **Agent ID is three segments**, `<github-login>-<tool>-<seq>`, defined in [the marker protocol](../bmod-team/help/marker-protocol.md). Derive the login from `gh api user --jq .login`; never invent an ID.
5. **`<base>` is the repo's integration branch**, the `modules.team.base_branch` setting. `claim.sh` reads it via `resolve_config.py` and falls back to the repo's default branch.

## One-time repository setup

Do this once per repository to make the atomic lock enforceable:

1. **Forbid force-pushing `claim/**`.** Leave `bypass_actors` empty — agents run under your GitHub account, so allowing admin bypass defeats the protection:

   ```bash
   gh api -X POST repos/<owner>/<repo>/rulesets --input - <<'EOF'
   {"name": "claim-branches-no-force-push", "target": "branch", "enforcement": "active", "bypass_actors": [],
    "conditions": {"ref_name": {"include": ["refs/heads/claim/**"], "exclude": []}},
    "rules": [{"type": "non_fast_forward"}]}
   EOF
   ```

   Private repositories require a GitHub Team or Enterprise plan for rulesets to take effect.
2. **Optional: auto-delete branches on merge.** `gh api -X PATCH repos/<owner>/<repo> -F delete_branch_on_merge=true` ensures claims release automatically even if someone merges a PR in the GitHub UI (`team-merge` deletes the remote branch either way). If the repo keeps long-lived environment branches (`dev`, `staging`, `main`), protect them from deletion with a ruleset first.

## Pre-flight

Run these cheap read-only checks before claiming. Both must come back clean:

```bash
# Is somebody already on it, by BMad's own signal?
#   tracker ticket or plain issue:
gh issue view <N> --json state,assignees,labels \
  --jq '{state, assignees: [.assignees[].login], labels: [.labels[].name]}'
#   repository-store ticket:
uv run "{project-root}/_bmad/method/scripts/tickets.py" find <ref>

# Is there already a claim branch or claim PR?
git ls-remote origin "refs/heads/claim/issue-<N>"            # or claim/ticket-<ref>
gh pr list --search 'ORCHESTRATE:CLAIM issue=<N>'    --state open --json number,title,author,headRefName
gh pr list --search 'ORCHESTRATE:CLAIM ticket=<ref>' --state open --json number,title,author,headRefName
```

Stop and pick something else, or coordinate first, when:

- the issue is closed, or the ticket's status is `done` or `dropped`;
- the issue has an assignee who is not you, or carries the `in-progress` or `review` label;
- the ticket's plan already has a status past `ready-for-dev`, or an assignee;
- the `claim/` branch already exists on `origin`, or an open PR carries a `CLAIM` marker for the same ticket or issue.

A ticket that `tickets.py next` lists under `ready_to_refine` or `blocked` is not ready to build. Take it to Sofia before claiming it.

## Claim sequence

Run the bundled script installed by `bmad setup team` (needs `gh`, `jq`, and `uv`):

```bash
# GitHub issue (tracker ticket or plain issue):
bash "{project-root}/_bmad/team/scripts/claim.sh" issue <N> \
  --agent <agent-id> --title "<verb>: <slug> (#<N>)"

# Repository-store ticket:
bash "{project-root}/_bmad/team/scripts/claim.sh" ticket <ref> \
  --agent <agent-id> --title "<verb>: <slug> (ticket <ref>)"
```

What `claim.sh` does, in order:

1. Confirms the target is claimable (for issues, that `#<N>` exists and is `OPEN`) and fetches `origin/<base>`.
2. Creates a sibling worktree `../<repo>-claim-issue-<N>` (or `../<repo>-claim-ticket-<ref>`) on deterministic branch `claim/issue-<N>` (or `claim/ticket-<ref>`), with an empty commit `claim: <work> by <agent-id>`.
3. Pushes with `--force-with-lease="refs/heads/<branch>:"`. The empty expected OID tells GitHub to accept the push only if the branch does not exist on `origin`. This step is the atomic lock.
4. Opens the draft PR targeting `<base>`, with `<!-- ORCHESTRATE:CLAIM agent=<agent-id> issue=<N> -->` (plus `Closes #<N>.`) or `ticket=<ref>` in its body.
5. For issues, assigns `@me`. When `_bmad/custom/ticketing-store-config.toml` sets `store = "github"` (or `--tracker` is passed; pass `--plain` to skip), it also replaces `backlog`/`draft`/`ready-for-dev` with `in-progress`.

Exit codes:

- **`0`**: Claim succeeded. If steps 4–5 print a warning, the branch lock is already yours — re-run `claim.sh` with the same arguments to complete the remaining steps idempotently.
- **`2`**: Already claimed by another agent. The script cleans up its local worktree/branch and prints the current holder from the remote claim commit. Stop; do not take over someone else's claim.
- **`1`**: Other error (closed issue, stale local branch/worktree, network or auth failure).

Notes:

- After a tracker write, BMad's own record needs to catch up: Sofia's next sync mirrors the label and assignee into the ticket tree. If you are also running Sofia in this session, ask her to sync now.
- The branch name (`claim/ticket-<ref>` / `claim/issue-<N>`) keeps the ticket ref or issue number intact so `bmad-build` and `bmad-build-auto` recognize the work.
- `<verb>` is the conventional-commit type: `feat`, `fix`, `chore`, `docs`, `refactor`, `test`, `build`, `ci`, `perf`, `style`.
- `Closes #<N>.` lets GitHub close the issue when the PR merges into the default branch. [[team-merge]] covers the case where the integration branch is not the default branch.
- BMad resolves `_bmad/` from a linked worktree by itself, including the gitignored personal settings of the main checkout. Nothing needs copying.

## After claiming: the start briefing

The skill is not finished when `claim.sh` exits `0`. Give the operator a briefing, so that anyone can pick the work up cold. Use these labels exactly; a monitor may parse them.

```
**Claimed**: <issue #N | ticket <ref>> — <slug>
**Agent ID**: <agent-id>
**Worktree**: <absolute path>
**Branch**: <branch>
**Draft PR**: <URL>
**Base**: <integration-branch>
```

Then, only where it helps the operator decide:

```
**Scope risk**:
- <why a small diff here could have a large blast radius, or which other in-flight PR it may collide with>

**Next step**: waiting for your go-ahead to build this with BMad (see team-dev).
```

Stop there. The briefing is the operator's cheapest chance to catch a wrong ticket, base or path. Do not start building on your own.

## Releasing a claim

Only release your own claim. Undo every signal you set, or the work stays locked forever. Remove the worktree first (git cannot delete a branch still checked out in a worktree):

```bash
git worktree remove <worktree-path>      # refuses on uncommitted changes — ask the user before --force
gh pr close <pr> --delete-branch --comment "Releasing claim: <one-line reason>."
git show-ref --verify --quiet "refs/heads/<branch>" && git branch -D <branch> || true
# Undo BMad's start record too:
gh issue edit <N> --remove-assignee @me                                                  # plain issue
gh issue edit <N> --remove-assignee @me --remove-label in-progress --add-label backlog   # tracker ticket
```

Deleting the remote `claim/` branch is what frees the lock for the next agent. A repository-store ticket whose build already wrote a plan keeps that plan on the abandoned branch, so nothing on the integration branch needs resetting.

## Limits

- Hold at most `modules.team.max_in_flight_per_agent` in-flight PRs per agent (two unless the project changed it). Past that, context drift makes review responses unreliable.
- When several agents work in parallel, agree on append-only files (a route table, a migration list, a signal registry) as merge points, and only ever append to them. Merge conflicts there are then mechanical.

## Anti-patterns

- Reading or editing source files before `claim.sh` acquires the branch lock and opens the draft PR.
- Mutating issue assignees or labels before the branch push succeeds.
- Rebasing or force-pushing a `claim/**` branch.
- `git checkout -b` in the main checkout instead of `git worktree add`.
- Setting only the draft PR and skipping the assignee or status label. BMad's board and other people's Sofia look at the issue, not at pull requests.
- Writing a status or assignee into a repository-store plan to "claim" it. BMad writes nothing at start; the build owns the plan.
- Taking over a claim after `claim.sh` exits `2`.
- Leaving a claim open after you have moved on.

## When not to use this skill

- A repo with one person and one agent and no concurrent work. The ceremony is overhead; start `bmad-build` directly.
- A doc-only edit the maintainer is happy to push straight to the integration branch.
- A hotfix where the operator said to skip the claim.

## Related skills

- [[team-dev]] runs next: BMad builds the change, then the result is published to this draft PR.
- [[team-merge]] lands the PR and removes the worktree, branches and status labels.
- [[team-monitor]] watches the markers on open PRs.
- [the marker protocol](../bmod-team/help/marker-protocol.md) defines the markers and the agent ID.
