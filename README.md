![Dot Cut — 剪长视频，从标记两端开始。F 标开头，J 标结尾。](docs/banner.png)

# Dot Cut ✌︎

**把一场演出、一堂课或一段长录像，拆成想留下的那几段。** 一边看，一边按 `F` 和 `J`。每段都能单独取名、挑封面，最后一次导出多个 MP4。

[**下载 Mac 版 ↓**](https://github.com/qwhe/DotCut/releases/latest)　·　[English](README.en.md)　·　[更新日志](CHANGELOG.md)　·　[反馈问题](https://github.com/qwhe/DotCut/issues/new/choose)

**macOS 14+ · Apple 芯片 · 中文界面 · MIT**
SwiftUI 原生应用。视频分析和文字识别在 Mac 上完成，无需账号、无需上传原片。

[Dot Cut 的爱发电主页](https://ifdian.net/a/qwhe123)（创作者 qwhe）。赞助完全自愿，所有功能均可免费使用。

## 第一次打开

1. 安装 [FFmpeg](https://ffmpeg.org/)。已有 [Homebrew](https://brew.sh/) 的用户在终端运行 `brew install ffmpeg`，其中包含 ffprobe。Dot Cut 在 `/opt/homebrew/bin`、`/usr/local/bin` 和 `/usr/bin` 查找这两个工具。
2. 到 [Releases](https://github.com/qwhe/DotCut/releases/latest) 下载文件名以 **-Mac.zip** 结尾的安装包。解压后将 **Dot Cut.app** 拖到「应用程序」。
3. 打开应用，把本地视频拖入窗口。第一次建议选 **手动分段**。

当前发行包使用本地临时签名，尚未经过 Apple 公证。可用同一版本的 `.sha256` 校验下载内容。如系统阻止打开，建议从下方源码构建。FFmpeg 单独安装，不随发行包分发。

## 剪第一段

| 想做什么 | 操作 |
| --- | --- |
| 找到要保留的画面 | 点击或拖动时间轴，空格播放或暂停 |
| 标记一段 | 按 **F** 标开头，按 **J** 标结尾。先找到结尾也可以反过来按 |
| 边看边剪 | 继续按下一组 F、J。手动片段自动勾选 |
| 细调位置 | 点「10 秒」放大，← → 逐帧，⇧ ← → 前后 5 秒，再点「重设开头」或「重设结尾」 |
| 取名、选封面 | 回车改名。按 C 用当前画面，或点「选封面」挑一张 |
| 取消或找回 | Esc 取消单个标记，⌘Z 撤销。重新打开后可查最近 20 个历史版本 |
| 导出 | 勾选片段，按 ⌘E。多份素材中勾选的片段会一起导出 |

不用记快捷键也行。先点「标记这里」，换个位置再点「完成片段」。

## 怎么选导出方式？

- **智能快剪**适合在本机整理长录像。兼容时复用原始音画，失败后自动尝试精确导出。某些播放器或编辑器会显示播放范围外的隐藏帧。
- **精确**会重新编码为 H.264。要严格裁掉首尾、向他人分享或移除敏感内容，请选此模式并检查成片。跳过中间一段时自动使用精确模式。
- 在「选项」里可勾选完整音画检查和同名 JPG 封面。封面时间独立保存，修剪后请核对封面。

## 什么时候用自动分段？

多个舞台与访谈交替、开场动画重复时，试试「自动分段」。先试看候选片段，检查开头和结尾，再勾选。连续演唱、串烧、单声道录音或包装变化较大时可能漏检。识别不到可以直接手剪。艺术字识别需要人工核对。

兼容性取决于视频编码和系统支持。部分 MKV、HEVC 需要临时转封装，请预留接近原片大小的磁盘空间。剪辑记录保存在 `~/Library/Application Support/Dot Cut/Edits`，请保留原片。

## 从源码构建

需要 Apple 芯片 Mac、Xcode Command Line Tools 和 FFmpeg。在仓库根目录运行以下命令。

```bash
git clone https://github.com/qwhe/DotCut.git
cd DotCut
./build.sh
./tools/test.sh
open "build/Dot Cut.app"
```

测试使用本机合成的 8 秒视频。构建和测试不会发布文件。欢迎提交 [问题和改进建议](CONTRIBUTING.md)。代码采用 [MIT 许可](LICENSE)。
