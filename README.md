# Wh04mAI Skills

Wh04mAI 团队共享的 Claude Code 技能。每个目录是一个独立的技能，可以单独安装。

## 有哪些技能

- **[`priority-tags`](./priority-tags)**：管理 GitHub 仓库的优先级标签。初始化一套 MoSCoW 加紧急事故的标签，打标签时保证同一 issue 只有一个优先级，并做分诊和健康检查。只管优先级标签，不碰状态标签。
- **[`claude-code-hook-design`](./claude-code-hook-design)**：设计和排查 Claude Code 里拦截危险命令的钩子，让它既拦得住，又不误伤正常命令。
- **[`agent-fallback-idempotency`](./agent-fallback-idempotency)**：长任务同时设了完成通知和兜底定时器时，让兜底唤醒先检查工作是否已经做完，避免重复执行。

## team 模块：给 BMAD v7 补上 PR 和交付这一段

[`skills/team/`](./skills/team) 是一个 BMAD v7 模块，模块代号 `team`。BMAD 负责计划、构建和评审，做到本地提交就停下。team 模块接着往后做：

- **`team-claim`**：开工时先用固定分支名（`claim/issue-<N>` 或 `claim/ticket-<ref>`）加 `--force-with-lease` 原子认领，避免多个 agent 撞车，再建 worktree、开草稿 PR，并按 BMAD 的方式记下负责人和状态。新仓库接入时需加一条禁止强推 `claim/**` 的规则集，见 [`team-claim`](./skills/team/team-claim/SKILL.md)。
- **`team-dev`**：BMAD 构建完成后推送分支、等 CI、把构建结果贴到 PR 上；构建卡住时把问题发到 PR 上。
- **`team-review`**：给 BMAD 自己的评审流程加一个评审视角，让另一个模型家族来审这次改动。
- **`team-merge`**：合并前检查，按 BMAD 的位置记下完成状态，压缩合并，清理 worktree、分支和标签。
- **`team-monitor`**：盯着多个 agent 的 PR，回答卡住的构建提出的问题，给做完的 PR 签核。
- **`team-deploy`**：把合并后的分支发布到 k3s 环境。

模块只遵守一条规则：和 BMAD v7 重叠的地方一律用 BMAD 的做法，自己只补 BMAD 没有的部分。分工表和待办见 [`docs/team/charter.md`](./docs/team/charter.md)。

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

team 模块按 BMAD 模块的方式安装。项目要先装好 BMAD v7.1 或更新的版本并跑过 `bmad setup`：

```bash
npx skills add Wh04mAI/skills/skills/team --skill '*'
```

然后让 `bmad` 技能执行 `bmad setup team`。它会问 PR 合并到哪条分支，写入模块的其余默认设置，并把模块的脚本装到项目的 `_bmad/team/scripts/`。

## 许可

MIT。
