---
name: creative-gpt-studio
description: >-
  Creative director and production workflow uniting Antigravity (requirements
  discovery, 2-3 divergent creative directions, saved `creative-brief.md`,
  and automated QA/revision loop) with GPT/Codex execution (or optional VM
  Antigravity execution). Supports video production, PPT/proposals, and
  code/automation tools. Trigger when the user says "反重力策划GPT制作",
  "创意策划交给GPT做", "用创意制作流", "creative-gpt-studio", or wants
  end-to-end creative briefing, execution handoff, and quality-check revisions.
---

# Creative GPT Studio（创意策划 × 执行制作协作流）

分工定位：
- **Antigravity（创意总监 / 制片验收官）**：盘点需求与素材、发散 2–3 个创意方向、沉淀《创意策划与制作工单》（`creative-brief.md`）、逐项质检并组织返修。
- **GPT / Codex（执行制作官，默认本机）**：严格按工单落地制作（写脚本、生成/整理文件、批处理、构建产物）。仅在需要隔离环境时切换至虚拟机执行端（`-Target vm`）。

统一调度脚本：
[dispatch-production.ps1](./scripts/dispatch-production.ps1)

内置三套工单模板（按任务场景读取对应模板）：
- 视频制作：[brief-video.md](./references/brief-video.md)
- PPT / 商业提案：[brief-ppt.md](./references/brief-ppt.md)
- 代码 / 网页 / 自动化工具：[brief-code.md](./references/brief-code.md)

## 标准 5 步协作流程

### 1. 需求摸底与素材盘点

- 判断任务类型（视频 / PPT / 代码工具），读取对应模板 `references/brief-*.md`。
- 确认项目目录 `<ProjectDir>`、已有素材/品牌规范路径（标记为只读）、目标受众、平台/格式、关键约束与禁忌。
- 盘点现有文件但**不要**提前修改业务文件，也**不要**提前调用调度脚本。

### 2. 创意发散（固定输出 2–3 个差异化方向）

- 在动手写正式工单前，先给出 **2–3 个明显不同风格/路线**的备选方向对比表（核心概念、亮点、适用场景、制作成本/风险），并附 1 个明确推荐项。
- 停下来等用户拍板选定（或融合调整）方向。

### 3. 工单落盘与确认闸门（必须）

- 根据用户拍板的方向，按对应模板生成完整工单并保存到 **`<ProjectDir>\creative-brief.md`**（UTF-8 无 BOM），方便复用、留档与多人协作。
- 向用户展示工单核心摘要、执行端（默认 `host-gpt` / `-Sandbox workspace-write`）以及**可核验的验收清单**。
- 明确等待用户确认（例如“可以 / 开工 / 交给 GPT 制作”）后，才能进入第 4 步。

### 4. 交办执行制作

调用 [dispatch-production.ps1](./scripts/dispatch-production.ps1) 派出本轮制作：

```powershell
# 默认：交给本机 Codex (GPT) 执行制作
powershell -NoProfile -ExecutionPolicy Bypass -File "$HOME\.gemini\config\skills\creative-gpt-studio\scripts\dispatch-production.ps1" `
  -ProjectDir "<ProjectDir>" `
  -Target host-gpt `
  -Sandbox workspace-write

# 按需：切换到虚拟机 Antigravity（隔离环境）
powershell -NoProfile -ExecutionPolicy Bypass -File "$HOME\.gemini\config\skills\creative-gpt-studio\scripts\dispatch-production.ps1" `
  -ProjectDir "<ProjectDir>" `
  -Target vm `
  -VmWorkDir "<vm-dir>" `
  -VmMode auto
```

说明：
- 若本技能安装在项目目录 `.agents\skills\creative-gpt-studio\` 下，请改用该目录下的 `scripts\dispatch-production.ps1`。
- 每次调用会自动在 `<ProjectDir>\.creative-studio\` 下生成：
  - `round-XX-reply.md`：GPT 最终回复
  - `round-XX-transcript.md`：干净可读的完整中文对话与工具动作记录（自动过滤大段 base64 图片噪点）
  - `resume-gpt.cmd`：双击即可直接进入 Codex 交互式终端继续与 GPT 聊天
  - `state.json`：轮次、状态、会话 ID 与 `ResumeCommand`
- 如希望任务直接落在 **Codex 桌面端已有会话** 里继续执行，可在桌面端新建会话后把 Session ID 传给 `-CodexSessionId <id>`。
- 制作类任务耗时较长，运行命令时设置充足的 `NotificationTimeoutSeconds`（如 `180` 到 `600`）。

### 5. 自动质检与返修闭环（最多自动返修 2 轮）

1. 读取 `<ProjectDir>\.creative-studio\round-XX-reply.md` 并核对退出码。
2. **亲自核验真实产物**（检查磁盘文件是否存在、内容/编码/尺寸/脚本运行结果是否满足 `creative-brief.md` 里的每一项验收清单；不可仅凭执行端回复判断达标）。
3. **若有缺陷（不达标）**：
   - 将具体缺陷、文件路径、期望修正和重新校验标准写入 `<ProjectDir>\.creative-studio\round-XX-feedback.md`（UTF-8 无 BOM）。
   - 自动发起返修（不越界扩展需求）：
     ```powershell
     powershell -NoProfile -ExecutionPolicy Bypass -File "$HOME\.gemini\config\skills\creative-gpt-studio\scripts\dispatch-production.ps1" `
       -ProjectDir "<ProjectDir>" `
       -FeedbackFile "<ProjectDir>\.creative-studio\round-XX-feedback.md" `
       -Target host-gpt `
       -ResumeLast
     ```
   - 最多自动返修 **2 轮**；若 2 轮后仍未达标，立即停止并向用户如实汇报卡点与剩余差异，由用户决策。
4. **若全部通过**：向用户输出简洁的《交付验收报告》（完成摘要、验收清单逐项结果、关键产物链接、`round-XX-transcript.md` 对话记录链接、`resume-gpt.cmd` 一键续聊启动器链接以及 `ResumeCommand`）。

## 自检与排查

```powershell
powershell -NoProfile -ExecutionPolicy Bypass -File "$HOME\.gemini\config\skills\creative-gpt-studio\scripts\dispatch-production.ps1" -Doctor
```

- 依赖本机 `gpt-delegate`（主执行端，必选）；`vm-agy-delegate` 为可选隔离执行端。
