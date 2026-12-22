![Dot Cut for Apple Silicon. F marks in, J marks out.](docs/banner.png)

# Dot Cut

**Keep the parts you came for.** Mark a performance, a lecture segment or a highlight while you watch. Rename each clip, pick its cover and export your selections as separate MP4 files.

[Download for Mac](https://github.com/qwhe/DotCut/releases/latest) · [中文](README.md) · [Contribute](CONTRIBUTING.md) · [MIT](LICENSE)

Native SwiftUI app for **macOS 14+ on Apple Silicon**. The interface is currently in Simplified Chinese. Analysis and text recognition run on your Mac. No account or media upload required.

## Install

> **0.4.7 is ad hoc signed and has no Apple notarization.** It failed local Gatekeeper assessment and may be blocked at launch. Installation on a second Mac is unverified. Do not bypass macOS security checks.

The 0.4.7 release includes ffmpeg and ffprobe. Check the version and SHA-256, extract the archive and move Dot Cut.app to Applications. Local builds use ad hoc signatures and have no Apple notarization. Stop if Gatekeeper blocks installation.

## Your first clip

Drop a compatible video and edit while analysis runs in the background. Click or drag to seek. Use **重新识别标题** on a clip or **识别当前画面** on a selected frame. Review the suggestion before accepting. Space plays and pauses. Press **F** to mark the start and **J** for the end, in either order. Keep marking pairs to create more clips.

- Zoom to a 10-second window and use the arrow keys to step frames. Shift + arrow jumps five seconds. Use the reset start/end controls to apply a new boundary.
- Return renames a clip. C sets its cover. Esc cancels a pending mark. ⌘Z undoes an edit. **历史版本** lists up to 20 previous versions.
- ⌘E exports all checked clips across loaded videos. **选项** includes optional JPEG covers and a full decode check.

**原码快剪** reuses compatible streams via MP4 edit lists. Some tools may expose hidden media outside the visible range. Use **精确** (H.264 re-encode) for sensitive material or strict cuts. Review the video and the separate cover before sharing. Skipping a section always uses precise mode.

**自动分段** suggests segments based on stereo changes and recurring visuals. Review before exporting. Continuous concerts, medleys and unfamiliar layouts can yield few or no suggestions. Some source formats require a temporary preview copy as large as the input. Edits live in `~/Library/Application Support/Dot Cut Preview 1222/Edits`. Keep your original files.

## Build and test

Install Xcode Command Line Tools and pkg-config, then run on an Apple Silicon Mac.

```bash
git clone https://github.com/qwhe/DotCut.git
cd DotCut
./build.sh
./tools/test.sh
open "build/Dot Cut.app"
```

Tests generate their own video locally. Building and testing never publish files.

The app is MIT licensed. Separate FFmpeg executables include x264 and are distributed under GPL v2 or later. See [notices](NOTICE.txt).
