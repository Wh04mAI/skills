---
name: team-review
description: Adds a cross-model reviewer to BMad v7's own code review, as one extra review lens. The lens picks a reviewer from a different model family than the one that wrote the change (codex / claude / deepseek, routed by the paths the diff touches) and returns its findings to BMad's review step. Use when setting up cross-model review in a BMad v7 project, when changing which model reviews which paths, or when the user says "cross-model review", "review with a different model", "add the cross-model lens". To review a change, run BMad's bmad-code-review (or the review inside bmad-build); this skill does not run a review loop of its own.
license: MIT
metadata:
  version: "0.2.0"
  domain: workflow
  triggers: cross-model review, different model review, review lens, reviewer routing
  role: workflow
  scope: review
---

# team-review

`{project-root}` is the nearest folder containing `_bmad/`, from the working directory upward (in a linked git worktree, fall back to walking up from the parent of `git rev-parse --path-format=absolute --git-common-dir`).

BMad v7 owns code review. Its review step (inside `bmad-build` and `bmad-build-auto`, and standalone as `bmad-code-review`) sends the diff to several independent reviewers called lenses, then verifies, triages and routes what they found. All of BMad's shipped lenses run on the same model as the session that wrote the code.

This skill adds the one thing that is missing: a lens whose reviewer is a **different model family** from the writer. A model tends to rationalize its own choices, and a second family catches defects the first one reads past.

Everything else about review is BMad's and is not repeated here: whether a change is reviewed and how deep (`workflow.review`), how findings are verified and deduplicated, what is patched, deferred or handed to a person, and when a review loop stops. See BMad's "Review a Change" page.

## What the lens does

BMad stages the diff in a file and runs each lens's instruction. The cross-model lens's instruction runs one command:

```bash
bash "{project-root}/_bmad/team/scripts/run-review.sh" <writer> <diff_file> [plan_file]
```

`bmad setup` installs the scripts there from this skill's `scripts/` folder, so the path is the same wherever the skill itself is installed.

1. `select-reviewer.py` reads the paths in the diff and looks each one up in the mapping. Every file votes for a reviewer; the majority is the primary.
2. The writer's own family is removed. What remains is an ordered list: the primary, then the second opinion its paths name (`co_reviewer`), then the primary's fallback chain.
3. `run-review.sh` runs the first reviewer on that list whose CLI is installed on the host. The reviewer gets the diff, the build plan as intent when one was passed, and read-only access to the repository.
4. The reviewer's findings come back on stdout as a Markdown list with no severity or ranking, which is the form BMad's triage step expects.

If no reviewer other than the writer is installed, or every one fails, the script exits non-zero. BMad records the lens as failed and carries on with its other lenses. The session must not review in the lens's place: that would be the writer reviewing itself under another name.

## Install into a project

1. Install the Team module and run `bmad setup team`. Setup copies the lens scripts into `_bmad/team/scripts/`. The host needs `uv` and `jq`.
2. Merge the entries in this skill's `rules.example.toml` into the project's `_bmad/custom/rules.toml` and commit the file. The `bmad-customize` skill can do the merge. The entries are a cross-skill rule that appends the lens to `bmad-build`, `bmad-build-auto` and `bmad-code-review`.
3. Check the result: ask the BMad Agent what customization is active, or run `uv run "{project-root}/_bmad/scripts/resolve_customization.py" --skill <path to bmad-code-review> --check`.

The example adds the lens to both thorough and quick reviews. Builds review at `quick` by default, so keeping both blocks means every reviewed build gets a second-family reviewer. Delete the quick block to run the lens only when a thorough review was asked for.

## Which model reviews what

The shipped mapping is `scripts/reviewer-mapping.toml`: glob patterns to a reviewer, first match per file. It is tuned for a Go control-plane repository; treat it as a worked example.

| Change domain | Primary reviewer | Why |
|---|---|---|
| Systems, syscall, FFI, data-plane code | codex | Linux internals, fd and socket lifecycle |
| Multi-module state machines, sagas, workflows | claude | Multi-state reasoning across modules |
| Migrations, schema, query layers | codex, then claude | Column and key precision first; contract alignment second |
| API boundary (handlers, responses, contracts) | claude | Contract and route consistency |
| Lint and codegen tooling | codex | Tight, AST-level code |
| Docs, ADRs, specs | claude | Long-form prose and spec-versus-implementation checks |
| CI workflows, Dockerfiles, shell, deploy | claude, then codex | Sequencing and failure modes first; shell and YAML precision second |
| Tests | codex | Test logic is tight code |
| Everything else | codex | General code |

DeepSeek is the last resort in every chain and is never preferred over codex or claude.

A project replaces the whole mapping by committing its own as `_bmad/custom/team-reviewer-mapping.toml`. `select-reviewer.py` prefers that file over the shipped one; the two are not merged. Do not edit the copy under `_bmad/team/scripts/`: setup overwrites it.

## Reviewer commands

| Reviewer | Command the script runs | Available when |
|---|---|---|
| codex | `codex exec --sandbox read-only --ephemeral`, prompt on stdin | `codex` is on the path |
| claude | `claude --model <claude_review_model> --print`, prompt on stdin | `claude` is on the path |
| deepseek | the `deepseek_review_cmd` command, prompt on stdin, findings on stdout | that setting is not empty |

`claude_review_model` (default `opus`) and `deepseek_review_cmd` (default empty) are `modules.team` settings. They differ per person and machine, so set them in the personal layer, `_bmad/custom/config.user.toml`; `bmad-customize` writes it. An environment variable of the upper-case name (`CLAUDE_REVIEW_MODEL`, `DEEPSEEK_REVIEW_CMD`) wins over the setting.

## Reviewing an existing PR

Use BMad's `bmad-code-review` with the PR as its target. Once the rule above is installed, the cross-model lens runs as part of it. In a session nobody is watching, add "don't ask questions" to the invocation, as BMad's own guidance says.

## Related skills

- [[team-dev]] publishes a finished build to its pull request, including which lenses ran.
- [[team-merge]] shows the operator whether the cross-model lens ran before merging.
- The reasoning for building on BMad's review instead of a separate loop is in the [charter](https://github.com/Wh04mAI/skills/blob/main/docs/team/charter.md).
