# Wh04mAI Skills

Wh04mAI 团队共享的 Claude Code 技能。每个目录是一个独立的技能，可以单独安装。

## 有哪些技能

- **[`priority-tags`](./priority-tags)**：管理 GitHub 仓库的优先级标签。初始化一套 MoSCoW 加紧急事故的标签，打标签时保证同一 issue 只有一个优先级，并做分诊和健康检查。只管优先级标签，不碰状态标签。
- **[`claude-code-hook-design`](./claude-code-hook-design)**：设计和排查 Claude Code 里拦截危险命令的钩子，让它既拦得住，又不误伤正常命令。
- **[`agent-fallback-idempotency`](./agent-fallback-idempotency)**：长任务同时设了完成通知和兜底定时器时，让兜底唤醒先检查工作是否已经做完，避免重复执行。

## team 模块：给 BMAD v7 补上 PR 和交付这一段

[`skills/team/`](./skills/team) 是一个 BMAD v7 模块，模块代号 `team`。BMAD 负责计划、构建和评审，做到本地提交就停下。team 模块接着往后做，一共六个技能：

- **`team-claim`**：开工时认领一个工单或 issue。它推送一条名字固定的认领分支，比如 `claim/issue-<N>`，分支已经存在就推不上去，所以两个 agent 不会同时拿到同一份工作。认领成功后，它建好 worktree，开一个草稿 PR，并按 BMAD 的方式记下负责人和状态。
- **`team-dev`**：BMAD 构建完成后，它推送分支、等 CI 跑完，再把构建结果贴到 PR 上。构建卡在一个需要人拍板的问题上时，它把问题发到 PR 上，让其他机器上的人也能看到并回答。
- **`team-review`**：给 BMAD 自己的代码评审加一个视角，让一个和写代码的模型不同家族的模型来审这次改动。用哪个模型来审，按改动涉及的文件路径决定。
- **`team-merge`**：合并前逐项检查 PR 是否可以合，按 BMAD 记录状态的方式把工单标成完成，然后压缩合并，最后清理 worktree、本地和远端分支以及状态标签。
- **`team-monitor`**：盯着多个 agent 开的 PR。有构建提出问题时，它按项目的决策规则作答，规则答不了的转给你；有 PR 已经构建完成、CI 全绿、没有待回答的问题时，它告诉你可以合并了。它只回答问题，不会替你批准或合并任何 PR。
- **`team-deploy`**：通过跳板机，用 kustomize 把当前分支发布到 k3s 环境。

分支的用法是：开发期间在特性分支上小步提交，同步上游时用 `rebase`，推送时用 `--force-with-lease`；合并时一律压缩合并（squash merge），让主干保持一条直线。

模块只遵守一条规则：和 BMAD v7 重叠的地方一律用 BMAD 的做法，自己只补 BMAD 没有的部分。分工表和待办见 [`docs/team/charter.md`](./docs/team/charter.md)，agent 之间在 PR 评论里传递信息的格式见 [`marker-protocol.md`](./skills/team/bmod-team/help/marker-protocol.md)。

这个模块还没有在真实的 v7 项目里完整跑过一遍。

## 安装

单个技能用 skills 命令行安装：

```bash
npx skills add Wh04mAI/skills@<技能名>
```

也可以克隆本仓库，把技能目录软链接到 Claude Code 的技能目录：

```bash
ln -s "$PWD/<技能名>" ~/.claude/skills/<技能名>
```

### 安装 team 模块

team 模块按 BMAD 模块的方式安装。项目要先装好 BMAD v7.1 或更新的版本，并跑过 `bmad setup`：

```bash
npx skills add Wh04mAI/skills/skills/team --skill '*'
```

然后让 `bmad` 技能执行 `bmad setup team`。它会问 PR 合并到哪条分支，写入模块的其余默认设置，并把模块的脚本装到项目的 `_bmad/team/scripts/`。各项设置的含义和默认值写在 [`bmod-team/bmod.toml`](./skills/team/bmod-team/bmod.toml) 里，要改就用 `bmad-customize` 技能。

下面几个文件按需由项目自己提交到 `_bmad/custom/` 下。每个技能目录里都有对应的示例文件可以照着改：

- `rules.toml`：要启用跨模型评审，就把 `team-review` 里 `rules.example.toml` 的条目合并进来。
- `team-reviewer-mapping.toml`：想改哪类文件由哪个模型审，就提交这个文件。它会整个替换模块自带的默认路由。
- `team-decision-rules.yaml`：想让 `team-monitor` 自动回答一部分问题，就提交这个文件。没有它的话，所有问题都转给你。
- `team-deploy-envs.yaml`：要用 `team-deploy`，就在这里写清每个环境的跳板机、仓库路径、命名空间和冒烟检查地址。

不要直接改 `_bmad/team/scripts/` 下的文件，每次执行 `bmad setup team` 都会覆盖它们。

### 升级 team 模块

拉取新版本之后，在每个装了这个模块的项目里重新执行一次 `bmad setup team`，项目里的脚本才会换成新版。

## 许可

MIT。
