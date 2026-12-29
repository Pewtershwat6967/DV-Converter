# Changelog

## 1.0.2

- Add HDR output format selection: BT.2020 PQ or Apple Log.
- Add Apple Log output for ProRes 422, ProRes 422 LT, and 10-bit HEVC.
- Use MOV containers for all output formats, including 10-bit HEVC.
- Add Stop Conversion, which removes the partial output file.
- Keep finished queue items with status icons; add multi-selection, context-menu reset/clear, and Backspace removal.
- Allow creating new folders from the output folder chooser.
- Lower the minimum supported macOS version from 27 to 13.

## 1.0.1

- Add an English UI. The app shows Simplified Chinese when the primary system language is Simplified Chinese; every other system language shows English.
- Follow the macOS system appearance, including dark mode.

## 1.0.0

- First public release of the native macOS DV Converter app.
- Convert Dolby Vision Profile 8.4 video to BT.2020 / PQ HDR or BT.709 SDR with AVFoundation.
- Add a video queue, conversion progress, ProRes 422, ProRes 422 LT, and 10-bit HEVC MP4 output.
- Publish source under GPL-3.0-only and provide English and Simplified Chinese documentation.
