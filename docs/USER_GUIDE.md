# DV Converter User Guide

## Convert a queue

1. Drag one or more video files into the queue, or click **Add Videos…**.
2. Select **HDR** or **SDR**. When **HDR** is selected, use the menu next to it to choose **BT.2020 PQ** or **Apple Log**.
3. Select an output format:
   - **ProRes 422** — MOV
   - **ProRes 422 LT** — MOV
   - **MOV · HEVC 10-bit** — MOV
4. Click **Choose…** and select an output folder. The folder panel includes **New Folder**.
5. Click **Start Conversion**. The progress bar reports the current queue progress.

While converting, **Start Conversion** becomes **Stop Conversion**. Stopping deletes the partially written output file and keeps files that already finished.

## Queue management

Finished items remain in the queue: completed items show a green check, failed items show a red X, the current item shows a spinner, and pending items show a gray circle. Click to select one item, or ⌘-click / Shift-click to select multiple items. Right-click selected items and choose **Reset Conversion Status** to reset their status; right-click an unselected item to reset just that item. Choose **Clear All** to clear the queue, or press Backspace to remove selected items. Starting conversion again processes pending and failed items and skips completed ones.

When the queue finishes, Finder selects the generated files. Files with an existing output name are not replaced; the queue stops at that item.

## Interface language and appearance

The interface is displayed in Simplified Chinese only when the primary system language is Simplified Chinese. Every other primary language (including English, Japanese, French, and Traditional Chinese) shows the interface in English.

The app follows the macOS system appearance and switches automatically between light and dark mode.

## Output color

- **HDR — BT.2020 PQ** writes BT.2020 color primaries, the SMPTE ST 2084 (PQ) transfer function, and the BT.2020 matrix.
- **HDR — Apple Log** converts the HLG base layer to scene-linear light and encodes Apple Log at 10-bit with BT.2020 primaries and the `com.apple.rec2020.apple-log` tag.
- **SDR** writes BT.709 color primaries, transfer function, and matrix.

Dolby Vision dynamic metadata is not retained. The source display orientation is retained. Audio is converted to AAC, 48 kHz, stereo.

## Install the release build

Open the DMG and drag `DV Converter.app` to Applications. This build has an ad-hoc signature and is not notarized. If macOS blocks it, use Finder's **Open** command from the app's context menu, or approve it under **System Settings → Privacy & Security**.

## Build from source

Requirements: Apple silicon Mac, macOS 13 or later, and the macOS SDK from Xcode.

```sh
./scripts/build-app.sh
```

The app is built at `build/DV Converter.app`.
