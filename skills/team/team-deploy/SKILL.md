---
name: team-deploy
description: Deploy the current branch to a target k3s environment (dev / staging / etc.) via jump host using kustomize. Reads each environment's settings (host, repo path, namespace, deployments, overlay, smoke URL) from the project's _bmad/custom/team-deploy-envs.yaml. Use when the user says "deploy to dev", "deploy to staging", "ship this to <env>".
license: MIT
metadata:
  version: "0.2.0"
  domain: workflow
  triggers: deploy, ship, deploy to dev, deploy to staging, kustomize apply, rollout
  role: workflow
  scope: delivery
---

# team-deploy

`{project-root}` is the nearest folder containing `_bmad/`, from the working directory upward (in a linked git worktree, fall back to walking up from the parent of `git rev-parse --path-format=absolute --git-common-dir`).

BMad's record of a ticket ends at `done`. This skill is the step after: it rolls a merged branch out to a k3s environment with kustomize, through a jump host. It is generic delivery glue. Every environment-specific value comes from the project; the skill hard-codes nothing.

## Usage

```
/team-deploy <env>
```

`<env>` is a key under `envs` in the project's `_bmad/custom/team-deploy-envs.yaml`. Common values are `dev` and `staging`.

## Required project file

The project commits `_bmad/custom/team-deploy-envs.yaml`. Copy `deploy-envs.example.yaml` from beside this file and fill it in. Each environment needs:

| Key | Meaning |
|---|---|
| `jump_host`, `jump_user` | Where to ssh |
| `remote_repo` | Path of the repository checkout on the jump host |
| `kubeconfig` | Path of the kubeconfig on the jump host |
| `overlay` | Kustomize overlay path inside `remote_repo` |
| `namespace` | Kubernetes namespace |
| `deployments` | Deployments to restart. Required, and must not be empty |
| `smoke_url` | URL that must answer HTTP 200 after the rollout |
| `timeout` | Rollout timeout, such as `120s` |
| `notes` | Optional text printed after the deploy |

## Prerequisites

- SSH access to `jump_host` as `jump_user` (key already configured).
- Repo checked out at `remote_repo` on the jump host.
- `kubectl` available on the jump host, pointed at `kubeconfig`.

## Steps

The skill expands `${VARS}` from the chosen environment's block in
`_bmad/custom/team-deploy-envs.yaml` and runs:

### 1. Determine current branch locally

```bash
BRANCH=$(git rev-parse --abbrev-ref HEAD)
```

### 2. Push branch to origin (idempotent)

```bash
git push origin "$BRANCH"
```

### 3. Update repo on jump host and checkout the branch

```bash
ssh -o StrictHostKeyChecking=accept-new ${jump_user}@${jump_host} \
  "cd ${remote_repo} && git fetch origin && git checkout ${BRANCH} && git pull origin ${BRANCH}"
```

### 4. Apply the kustomize overlay

```bash
ssh ${jump_user}@${jump_host} \
  "cd ${remote_repo} && KUBECONFIG=${kubeconfig} kubectl apply -k ${overlay}"
```

### 5. Restart deployments (force re-pull of rolling branch tags)

**Pre-condition**: `${deployments}` must be a non-empty list. With an empty list the command below expands to `kubectl rollout restart -n <ns>` and exits with `required resource not specified`. If your env genuinely has nothing to rollout-restart (rare), define `pre_rollout_only: true` in the env block and skip this step — but the current schema requires at least one deployment.

```bash
ssh ${jump_user}@${jump_host} \
  "KUBECONFIG=${kubeconfig} kubectl rollout restart ${deployments[@]/#/deploy/} -n ${namespace}"
```

### 6. Wait for rollout

```bash
ssh ${jump_user}@${jump_host} \
  "KUBECONFIG=${kubeconfig} kubectl rollout status ${deployments[@]/#/deploy/} -n ${namespace} --timeout=${timeout}"
```

### 7. Verify pod health

```bash
ssh ${jump_user}@${jump_host} \
  "KUBECONFIG=${kubeconfig} kubectl get pods -n ${namespace}"
```

### 8. Smoke check

```bash
ssh ${jump_user}@${jump_host} \
  "curl -s -o /dev/null -w '%{http_code}' ${smoke_url}"
```

Pass = HTTP `200`. Anything else → report the code, do not declare success.

### 9. Print env-specific notes

If `envs.<env>.notes` is set, print it after the smoke check
so the operator sees env-specific gotchas (e.g. "dev does not deploy
pipelines CronJob").

## Output

A compact status block:

```
deploy:<env>
  branch: <BRANCH>
  rollout: ok (durations per deployment)
  smoke:   200
  notes:   <env notes, if any>
```

## Notes

- Images are expected to use rolling branch tags (`dev`, `staging`,
  …) so `imagePullPolicy: Always` + `rollout restart` pulls the
  latest. If your project uses immutable tags, the skill should be
  invoked after a build step that produces a new tag, and the
  overlay should reference the new tag.
- API migrations: if the API auto-runs migrations on startup, no
  explicit migration step is needed; the rollout-restart triggers it.
  If your project requires a separate migration job, run it between
  step 4 and step 5.

## Anti-patterns

- ❌ Hard-coding a real jump host or repo path in this skill. Every host-specific value comes from the project's environments file.
- ❌ Deploying without a PR being merged. This skill ships **the current branch**; deploy from the integration branch (the `modules.team.base_branch` setting), not from your feature branch.
- ❌ Deploying to staging without first verifying on dev. The integration branch should already have green CI; staging is the production rehearsal.

## Related skills

- [[team-merge]] runs before this skill. Deploy acts only on merged work.
