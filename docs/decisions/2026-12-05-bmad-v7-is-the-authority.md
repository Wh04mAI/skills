# BMad v7 is the authority; the Team module fills only what it leaves open

**Date**: 2026-12-05. **Decided by**: the repository owner.

## What was decided

This repository ships a BMad module named `team`. Wherever one of its mechanisms would overlap a BMad v7 mechanism, BMad's is used and ours is not built. The module keeps only what BMad does not cover, and does those things in a way that matches upstream practice.

## Background

An earlier set of skills, `bmad-team-*`, covered the same ground and was removed from this repository in November 2026. The reason given then was that BMad's official skills had taken over its development loop, its cross-model review and its multi-agent dispatch. `gh-board` was added at the same time for claiming an issue and cleaning up after a merge.

BMad v7 (released 2026-11-29) then changed the picture again:

- The ticket tree replaced `sprint-status.yaml`, `epics.md` and story files.
- Builds end at `built` and leave `done` to a person or an orchestrator. They commit locally and never push.
- Review became a set of configurable lenses with BMad's own verification, triage and loop limit. Every shipped lens runs on the writer's own model.
- On a tracker, BMad marks a started ticket with an assignee and an `in-progress` state.
- Add-ons are distributed as modules, with their own name prefix, settings in BMad's config, and scripts installed by `bmad setup`.

That left a clear list of things v7 does not do: a pull-request step, a reviewer from a different model family, a way to ask a remote person about a blocked build, the merge, and deployment.

## Why this rule

A parallel mechanism has to be re-aligned at every upstream release, and it leaves two records of the same fact that can disagree. Using BMad's mechanism directly, and plugging into its extension points where it has them, removes both problems.

## How the module differs from the old `bmad-team-*` skills

For anyone coming from a copy of the old skills:

- There is no story dispatcher. `tickets.py next`, Amelia and `bmad-loop` choose and drive work.
- `team-dev` does not implement, verify or review. It starts after a BMad build and publishes the result to the pull request.
- `team-review` is not a review workflow. It supplies one review lens, installed through `_bmad/custom/rules.toml`, and BMad's review step does the rest. The old rules that skipped review below 50 changed lines and doubled it for large changes are gone; how much review a change gets is BMad's `workflow.review` setting.
- `team-claim` locks work atomically via a deterministic `claim/` branch pushed with `--force-with-lease`, opens the draft pull request with a `CLAIM` marker, and records the start the way BMad's tracker store does.
- `team-merge` records `done` in BMad's own place: the plan file on the repository store, the closed issue on a tracker.
- The skills are named `team-*`, since BMad reserves the `bmad-` prefix for its official repositories. The old orchestrator, now only a monitor, is `team-monitor`. The module's `retired.toml` lets `bmad setup` offer to remove folders installed under the old names.
- Settings are `modules.team` keys in BMad's config instead of a YAML file under `_bmad/team/`.
- Codex reviews call `codex exec` on the staged diff. They no longer go through the `codex-plugin-cc` companion's `review` command, which takes a base branch, so the run does not show up under `/codex:status`.
- The monitor ships no project's decision rules or CI check names as defaults. A project with no rules file gets every question escalated to a person.
- A project still on BMad v6 cannot use the module.

## Retiring `gh-board`

`gh-board` covered two things: turning v6 `epics.md` files into GitHub issues (now replaced by BMad v7's ticket tree and GitHub store), and claiming an issue with a race-free branch lock. Keeping both `gh-board` and `team-claim`/`team-merge` in one repository would leave two incompatible claim conventions side by side.

`team-claim` absorbed `gh-board`'s deterministic branch name (`claim/issue-<N>` and `claim/ticket-<ref>`) and `--force-with-lease` creation check (`scripts/claim.sh`), and `gh-board` was removed. We intentionally did **not** carry over `gh-board`'s `non_fast_forward` ruleset on `claim/**`: in normal teams where work is assigned rather than fought over by unattended workers, feature branches need to stay free for `git rebase origin/<base>` + `git push --force-with-lease`, with squash merge archiving a clean linear commit onto the integration branch.
