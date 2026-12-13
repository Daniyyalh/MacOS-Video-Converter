# Video Splitter for Mac

A native, offline Mac app that converts FLV videos to MP4 and splits a video into numbered MP4 files. The default clip length is 20 minutes; enter another length or choose a preset. The final clip contains the remaining video.

## Run

Open **build/Video Splitter.app** or the installed copy in **~/Applications/Video Splitter.app**.

1. Drop a video (including FLV) into the window, or click to choose one.
2. Set the length in minutes. Decimal values are supported.
3. Choose the output folder (Movies by default).
4. Click **Split video**, then **Show in Finder** to access your clips.

Every run creates a separate subfolder. Output files are named `Your video - Part 001.mp4`, `Your video - Part 002.mp4`, and so on. You can upload them directly from Finder; no download is needed.

## Requirements and behavior

- macOS 15 or later, Apple silicon or Intel.
- Uses Apple AVFoundation for splitting and bundled FFmpeg/FFprobe for FLV inspection and conversion. No separate installation or network connection is needed at runtime.
- Accepts FLV, plus video formats and codecs supported by macOS. FLV files are first converted into a temporary H.264/AAC MP4, then split into MP4 clips. The temporary conversion is deleted after completion, cancellation, or failure. Unsupported or unreadable videos show an error.
- Exports high-quality MP4 files using Apple's highest-quality export preset. Video is re-encoded, which takes time and can change file size, codec, and metadata. This is not a lossless archival tool.
- Progress and cancellation are supported. Completed clips remain after cancellation or an export failure; unfinished clips are removed. Keep enough free disk space for the output and, for FLV, a full intermediate MP4.
- The original video is never modified.
- Locally built and ad-hoc signed for use on this Mac; not notarized for public distribution.

## Build and test

Requires Xcode command-line tools with a macOS 26 SDK or newer and Swift 6.

```sh
./scripts/build.sh
./scripts/test.sh
```

The build script downloads pinned FFmpeg/FFprobe builds for Apple silicon and Intel, verifies their archive SHA256 checksums, and bundles them with the app. See `vendor/NOTICE.md` for provenance and licensing. It produces a universal macOS app in `build/`. Tests generate a short video with audio, export it through the same engine as the app, verify durations and decodable frames, and check validation, separate output folders, and cancellation cleanup. FLV tests cover legacy FLV1/MP3 and H.264/AAC, silent video, uppercase extensions, punctuation in paths, corrupt files, and cancelling conversion. Add `--keep-sample` to the test command to keep a sample video in `build/` for manual UI testing.

Source files: `Sources/VideoSplitterApp.swift` (interface), `Sources/SplitEngine.swift` (video processing), and `Sources/VideoTools.swift` (FLV conversion). The runtime helpers are bundled; Python 3 and curl are needed to fetch them during the initial build.
