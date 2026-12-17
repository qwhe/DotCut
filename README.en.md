![Dot Cut for Apple Silicon. F marks in, J marks out.](docs/banner.png)

# Dot Cut

**Keep the parts you came for.** Mark a performance, a lecture segment or a highlight while you watch. Rename each clip, pick its cover and export your selections as separate MP4 files.

[Download for Mac](https://github.com/qwhe/DotCut/releases/latest) · [中文](README.md) · [Contribute](CONTRIBUTING.md) · [MIT](LICENSE)

Native SwiftUI app for **macOS 14+ on Apple Silicon**. The interface is currently in Simplified Chinese. Analysis and text recognition run on your Mac. No account or media upload required.

## Install

1. Install [FFmpeg](https://ffmpeg.org/) and ffprobe. With [Homebrew](https://brew.sh/), run `brew install ffmpeg`. The app checks `/opt/homebrew/bin`, `/usr/local/bin` and `/usr/bin`.
2. Download the **-Mac.zip** asset from [Releases](https://github.com/qwhe/DotCut/releases/latest). The adjacent SHA-256 file lets you check the download. Unzip and move Dot Cut.app to Applications.
3. Builds are ad-hoc signed and have not been notarized by Apple. If macOS blocks the app, build from source below. FFmpeg is a separate dependency.

## Your first clip

Drop a video, choose **手动分段** (manual), then click or drag to seek. Space plays and pauses. Press **F** to mark the start and **J** for the end, in either order. Keep marking pairs to create more clips.

- Zoom to a 10-second window and use the arrow keys to step frames. Shift + arrow jumps five seconds. Use the reset start/end controls to apply a new boundary.
- Return renames a clip. C sets its cover. Esc cancels a pending mark. ⌘Z undoes an edit. **历史版本** lists up to 20 previous versions.
- ⌘E exports all checked clips across loaded videos. **选项** includes optional JPEG covers and a full decode check.

**智能快剪** reuses compatible streams via MP4 edit lists. Some tools may expose hidden media outside the visible range. Use **精确** (H.264 re-encode) for sensitive material or strict cuts. Review the video and the separate cover before sharing. Skipping a section always uses precise mode.

**自动分段** suggests segments based on stereo changes and recurring visuals. Review before exporting. Continuous concerts, medleys and unfamiliar layouts can yield few or no suggestions. Some source formats require a temporary preview copy as large as the input. Edits live in `~/Library/Application Support/Dot Cut/Edits`. Keep your original files.

## Build and test

Install Xcode Command Line Tools and FFmpeg, then run on an Apple Silicon Mac.

```bash
git clone https://github.com/qwhe/DotCut.git
cd DotCut
./build.sh
./tools/test.sh
open "build/Dot Cut.app"
```

Tests generate their own video locally. Building and testing never publish files.
