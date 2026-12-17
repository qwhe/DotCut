# 一起改进 Dot Cut

欢迎用中文或英文提交 Issue 和 Pull Request。复现问题通常只需要应用版本、macOS 版本、编码、帧率、操作步骤和出现问题的时间点。请先隐去用户名、路径和私人信息。请勿上传没有发布权限的视频、歌词或截图。

- 在 Apple 芯片 Mac 上运行 `./build.sh` 和 `./tools/test.sh`。测试会生成合成视频，覆盖两种导出方式、跳过区间、封面和重名保护。
- 涉及交互时，请核对鼠标定位不会误标记，改名时快捷键不会触发，以及重开后标记仍在。
- 新增分段逻辑请提供通用规则和可复现的合成测试。请勿硬编码单个节目的标题、指纹或时间点。
- 安全漏洞请使用仓库的私密安全报告入口（如已启用）。请勿在公开 Issue 中贴凭据或私人文件。

## 代码导航

| 文件 | 职责 |
| --- | --- |
| Source/Main.swift、Editor.swift | 主窗口、时间轴、快捷键、历史和封面选择 |
| Source/Studio.swift | 剪辑状态、导入导出队列与本地记录 |
| Source/Engine.swift、Music.swift | FFmpeg、媒体处理、舞台分段 |
| Source/Cover.swift | 片头选帧和本机文字识别 |
| Source/Brand.swift、Render.swift | 图标绘制与打包 |

To contribute, open an issue or a small PR with reproduction steps and tests. English and Chinese are welcome. Remove private paths and media before posting.
