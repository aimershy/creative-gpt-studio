# Creative GPT Studio（创意策划 × 执行制作协作流）

把 **Antigravity（创意策划总监 / 制片验收官）** 与 **OpenAI Codex / GPT（执行制作官）** 组合成一套完整的 5 步协作工作流：先发散 2–3 个创意方向对比，拍板后自动落盘 `creative-brief.md` 制作工单，确认后派发执行，并在完成后按验收清单自动质检与返修（最多自动返修 2 轮）。

[打开 creative-gpt-studio Skill](skills/creative-gpt-studio/SKILL.md) · [依赖：gpt-delegate](https://github.com/aimershy/gpt-delegate)

## 5 步工作流

1. **需求摸底与素材盘点**：识别场景（视频 / PPT / 代码工具），读取对应模板并盘点已有素材。
2. **创意发散**：固定给出 2–3 个差异化方向对比与推荐项，等你拍板。
3. **工单落盘与确认闸门**：生成并保存 `<项目目录>\creative-brief.md`，展示摘要与验收清单，确认后开工。
4. **交办执行制作**：默认派发本机 Codex（`-Target host-gpt`），需隔离环境时可切到可选的虚拟机执行端（`-Target vm`）。
5. **自动质检与返修闭环**：亲自核验真实磁盘产物，不达标时写入 `round-XX-feedback.md` 自动打回返修（最多 2 轮），达标后输出《交付验收报告》。

## 内置三套工单模板

| 场景 | 模板文件 | 涵盖要点 |
| --- | --- | --- |
| 视频制作 | [brief-video.md](skills/creative-gpt-studio/references/brief-video.md) | 平台画幅、视觉/声音规范、分镜表、素材只读约束、成片验收项 |
| PPT / 商业提案 | [brief-ppt.md](skills/creative-gpt-studio/references/brief-ppt.md) | 叙事主线、配色排版、逐页大纲表、数据真实性约束、演示验收项 |
| 代码 / 网页 / 工具 | [brief-code.md](skills/creative-gpt-studio/references/brief-code.md) | 产品定位、架构接口、任务拆解、依赖/安全边界、构建测试验收项 |

## 项目留档结构

执行后，项目目录下会自动保留：

```text
<ProjectDir>/
├── creative-brief.md              # 已确认的正式创意策划与制作工单
└── .creative-studio/
    ├── state.json                 # 轮次、执行端、状态、会话 ID 与 ResumeCommand
    ├── round-01-reply.md          # 第 1 轮最终回复
    ├── round-01-transcript.md     # 干净可读的完整中文对话与工具摘要（已过滤 base64）
    ├── resume-gpt.cmd             # 双击直接打开 Codex 交互聊天并续上 GPT 对话
    └── round-01-feedback.md       #（如有）质检打回返修单
```

> **提示**：由于 Codex 桌面端默认不显示无头 `codex exec` 创建的会话，推荐直接查看 `round-XX-transcript.md` 或双击 `resume-gpt.cmd` 续聊；如果希望某次执行直接出现在 Codex 桌面端侧边栏，可先在桌面端新建会话并把其 Session ID 通过 `-CodexSessionId <id>` 传入。

## 其他设备一键安装（Windows PowerShell）

无需安装 `git`，会自动一并安装依赖 [`gpt-delegate`](https://github.com/aimershy/gpt-delegate) 并运行自检：

```powershell
irm https://raw.githubusercontent.com/aimershy/creative-gpt-studio/main/install.ps1 | iex
```

## 常用触发话术

- 「反重力策划 GPT 制作：帮我做一条 30 秒产品宣传片，素材在 `D:\projects\demo`。」
- 「用创意制作流做一个 8 页客户提案 PPT。」
- 「创意策划交给 GPT 做，帮我想 3 个方案。」

## 单独运行自检

```powershell
powershell -NoProfile -ExecutionPolicy Bypass -File "$HOME\.gemini\config\skills\creative-gpt-studio\scripts\dispatch-production.ps1" -Doctor
```
