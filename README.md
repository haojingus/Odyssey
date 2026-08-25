# 奥德赛 / Odyssey

Apple 平台横版清版格斗游戏。SpriteKit + Swift。

- **AI agent 从 `AGENTS.md` 开始。**
- 人类先读 `docs/02-实现规格书.md`。

## 目录

| 路径 | 内容 |
|---|---|
| `AGENTS.md` | 编码 agent 的入口：环境约束、硬规则、任务卡 |
| `docs/` | 六份规格文档（Markdown） |
| `assets/config/` | 全局常量、角色帧数据、关卡定义（JSON） |
| `assets/placeholder/` | 110 帧占位精灵 + 110 张 OpenPose 骨架 |
| `Sources/OdysseyCore/` | 核心逻辑层，**零 Apple 框架依赖，Linux 可测** |
| `.github/workflows/ci.yml` | Linux 跑 Core，macOS runner 跑全量 |

## 快速开始

```bash
swift build && swift test        # Linux / macOS 均可
```

## 已知状态

- 工程骨架**未经编译验证**（作者环境无 Swift 工具链）。第一张任务卡 M0-0 就是修它。
- 渲染层与 App 层尚未创建，需要 macOS。
