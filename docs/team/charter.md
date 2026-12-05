# Team module — Charter

**Status**: module version 0.2.0 (internal). Built against BMad Method v7.2.

## What it is

Team is a BMad module: a small set of skills that sit on top of [BMad Method](https://github.com/bmad-code-org/BMAD-METHOD) v7 and cover the stretch BMad leaves open: getting a change from a local commit, through a pull request shared by several agents and people, to a deployed environment.

BMad v7 plans work as a ticket tree, builds one ticket at a time, reviews it, and commits it locally. It then stops on purpose. A build never pushes, it ends at status `built`, and BMad has no pull-request step, no merge step, and nothing after `done`. Team starts where that stops.

## The rule this project follows

**BMad v7 is the authority. Team only fills what BMad does not cover, and fills it the way BMad would.**

In practice:

- Where BMad has a mechanism, we use it as it is and add nothing parallel. We do not keep our own work registry, build loop, review loop, severity scale or status vocabulary.
- Where BMad offers an extension point, we plug into it instead of wrapping BMad from outside. The cross-model reviewer is a review lens added through BMad's customization files, not a second review workflow.
- Where BMad has nothing, we add the smallest thing that works and keep BMad's words for everything it touches.
- When a BMad release starts covering something we do, we delete our version.

The reasoning behind this rule is recorded in [the decision record](../decisions/2026-12-05-bmad-v7-is-the-authority.md).

## Who owns what

This table is the one place the split is written down. The skills link here instead of repeating it.

| Concern | BMad v7 owns | Team adds |
|---|---|---|
| What work exists and what is ready | The ticket tree, Sofia (`bmad-agent-po`), `tickets.py next` | Nothing |
| Status of a piece of work | The plan file's `status` (`draft` through `built`, then `done`); on a tracker, the board state | Two states BMad has no word for: `approved` (checked, waiting for a person to merge) and `deployed-<env>` (past `done`) |
| Marking work as started | On a tracker: the `in-progress` state and an assignee. On the repository store: nothing is written at start | A deterministic `claim/` branch pushed with `--force-with-lease` as an atomic lock, a worktree, and a draft pull request visible from any machine |
| Building a change | `bmad-build`, `bmad-build-auto`, Amelia (`bmad-agent-dev`) | Nothing |
| Reviewing a change | The review step inside a build, and `bmad-code-review`: lenses, verification, triage, routing, loop limit | One extra lens whose reviewer is a different model family from the writer, chosen by the paths the diff touches |
| Running many tickets | Amelia's unattended loop; `bmad-loop` for a whole backlog | Nothing. Parallel agents each take one ticket from `next` |
| A build that cannot continue | Plan `status: blocked` with a `blocked_reason`, for a person to resolve | A way to ask that person when they are not in the session: a question on the pull request, and a monitor that answers or escalates |
| Getting the change off the machine | Nothing. Builds commit locally and never push | Push, CI wait, the build result posted on the pull request |
| Accepting and landing | Only a person, or an orchestrator on a person's word, marks `done` | The merge itself, cleanup of worktree, branches and labels, and recording `done` in BMad's own place at that moment |
| After `done` | Nothing | Deploying to an environment |
| Configuration and customization | `_bmad/config.toml`, `_bmad/custom/`, cross-skill `rules.toml`, module records | Nothing of our own. Our settings are `modules.team` keys in BMad's config, the lens is a `rules.toml` entry, and project-written files sit in `_bmad/custom/` |

## Skill inventory

| Skill | What it does |
|---|---|
| [team-claim](../../skills/team/team-claim/SKILL.md) | Atomically locks work via a deterministic `claim/` branch, creates the worktree and draft pull request, and records the start the BMad way |
| [team-dev](../../skills/team/team-dev/SKILL.md) | After a BMad build: push, wait for CI, post the build result on the pull request; put a blocked build's question on the pull request |
| [team-review](../../skills/team/team-review/SKILL.md) | Provides the cross-model review lens and the path-to-reviewer mapping |
| [team-merge](../../skills/team/team-merge/SKILL.md) | Checks, records `done`, squash-merges, and cleans up worktree, branches, labels and issue |
| [team-monitor](../../skills/team/team-monitor/SKILL.md) | Watches open pull requests for questions from blocked builds and for finished work awaiting approval |
| [team-deploy](../../skills/team/team-deploy/SKILL.md) | Ships a merged branch to a k3s environment. Generic delivery glue, kept for our own projects |

## Lifecycle

```
BMad   plan            Sofia: ticket tree, `tickets.py next`
Team   claim           start recorded, worktree, branch, draft PR
        -- operator confirms scope --
BMad   build           bmad-build / bmad-build-auto: plan, implement, review (with the cross-model lens), local commit; ends at `built`
Team   publish         push, CI, build result on the PR, PR ready
Team   monitor         answers questions from blocked builds; posts APPROVAL
        -- operator says ship --
Team   merge           `done` recorded, squash-merge, cleanup
Team   deploy          environment rollout
```

Parallel agents each run this path in their own worktree. The paths meet only at the merge.

## The pull request as message bus

Agents on different machines and tools coordinate without talking to each other, by reading and writing HTML comments on pull requests:

```
<!-- ORCHESTRATE:CLAIM agent=manyu-claude-1 ticket=2.3 -->
<!-- ORCHESTRATE:DECISION agent=manyu-claude-1 ticket=2.3 timestamp=2026-12-05T09:11:03Z -->
<!-- ORCHESTRATE:RESPONSE agent=orchestrator decision=keep_current in_reply_to=2113456789 -->
<!-- ORCHESTRATE:COMPLETION agent=manyu-claude-1 ticket=2.3 ci=a1b2c3d -->
<!-- ORCHESTRATE:APPROVAL agent=orchestrator pr=#42 -->
```

GitHub is the daemon: the comments are durable, visible from anywhere, and need no service of ours. The markers carry BMad's facts to where a remote teammate can see them. They do not replace the plan file, which stays the record of a build. The full specification is the module's [marker protocol help topic](../../skills/team/bmod-team/help/marker-protocol.md).

## How it is packaged

Team is distributed the way BMad distributes every add-on, as a module with the code `team`:

- `skills/team/bmod-team/` is the module record: version, member skills, the skills it requires from BMad, setup questions and defaults, help routing, and the list of retired skill names.
- Each member skill is prefixed `team-`, because BMad reserves the `bmad-` prefix for its official repositories.
- Settings are `modules.team` keys in BMad's layered config. `bmad setup team` asks for the integration branch and seeds the rest.
- Scripts the skills run are declared in the member records, and `bmad setup` installs them into `_bmad/team/scripts/`.
- Files a project writes for Team live beside BMad's other project-owned files, in `_bmad/custom/`: `team-reviewer-mapping.toml`, `team-decision-rules.yaml`, `team-deploy-envs.yaml`.

## Per-project setup

1. Install BMad v7.1 or later and run `bmad setup`. The host needs `uv`, `gh` and `jq`.
2. Install the module: `npx skills add Wh04mAI/skills/skills/team --skill '*'`, then ask the `bmad` skill to run `bmad setup team`.
3. Add a branch ruleset forbidding force-pushes on `refs/heads/claim/**` (with an empty bypass list) so the atomic claim lock cannot be overwritten. See [team-claim](../../skills/team/team-claim/SKILL.md).
4. For cross-model review, merge the lens rule into `_bmad/custom/rules.toml`. See [team-review](../../skills/team/team-review/SKILL.md).
5. For deployment, write `_bmad/custom/team-deploy-envs.yaml`. See [team-deploy](../../skills/team/team-deploy/SKILL.md).

Skills must not hard-code project-specific paths or hosts.

## Open work

- **Try the full path on a real v7 project.** The module passes BMad's manifest validator, sets up cleanly in a scratch v7.2 project, and its lens rule passes BMad's customization checker. The scripts have been exercised with stand-in reviewers. A build that runs the lens with real reviewer CLIs, end to end through merge, has not been done yet.
- **Make the skills customizable the BMad way.** They are plain skills today. Giving them a `customize.toml` would let teams adjust them through `_bmad/custom/team-<skill>.toml` like any BMad skill.
- **`team-verify`.** Running integration tests on a shared remote environment before approval. Not designed yet.
- **Publish the marker protocol** on its own, once the above has settled.

## What to watch upstream

- **Parallel execution in `bmad-loop`.** Its `max_parallel` setting is still held at 1. When that lifts, check whether claim and merge should become `bmad-loop` hooks.
- **`bmad-loop` and tracker stores.** Its v7 ticket mode accepts only the repository store. Projects that publish tickets to GitHub Issues cannot use it yet.
- **A pull-request step in BMad.** `bmad-build` already offers to open a pull request at the end of an interactive build. If BMad grows a real PR flow, most of `team-dev` goes away.
- **Central model configuration.** BMad has a `core.models` setting with per-tier model lists that its shipped skills do not read yet. If review lenses start honoring it, the cross-model lens may become a setting instead of a script.
- **GitHub-native claims.** If GitHub ships a first-class way to claim an issue for an agent, the `CLAIM` marker becomes redundant.

## Maintenance

- Review this charter and the marker protocol at every BMad minor release, against the "Who owns what" table.
- Each skill has its own `SKILL.md`; this charter is the map, not a per-skill specification.
- Issues against this repository: file under `Wh04mAI/skills`.
