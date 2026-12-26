<p align="center">
  <img src="Assets/AppIcon.icon/Assets/DV%20macOS%20app%20icon.svg" alt="DV Converter logo" width="150">
</p>

<h1 align="center">DV Converter</h1>

<p align="center">
  <a href="README.zh-CN.md">简体中文</a> · English
</p>

## See the difference

These DaVinci Resolve examples show the grading problem and the SDR result from DV Converter.

<table>
  <tr>
    <td align="center"><img src="docs/images/no-tone-mapping.jpg" alt="Dolby Vision Profile 8.4 footage imported directly into a DaVinci Resolve YRGB project, without tone mapping" width="260"></td>
    <td align="center"><img src="docs/images/cst-hlg-to-rec709.jpg" alt="A CST attempt to convert BT.2100 HLG to BT.709" width="260"></td>
    <td align="center"><img src="docs/images/dv-converter-sdr.jpg" alt="The same footage converted to SDR with DV Converter" width="260"></td>
  </tr>
  <tr>
    <td align="center"><b>1 · Direct import, no tone mapping</b></td>
    <td align="center"><b>2 · CST: BT.2100 HLG → BT.709</b></td>
    <td align="center"><b>3 · DV Converter SDR output</b></td>
  </tr>
</table>

iPhone has supported Dolby Vision recording since 2020. Many current phones record HDR video as Dolby Vision Profile 8.4, which combines an HLG-compatible base layer with dynamic metadata. Built-in players can usually present these clips correctly, but some editing and color workflows do not interpret the Profile 8.4 metadata as expected. That can make CST and LUT based grading difficult and lead to unintended colors.

DV Converter is a native macOS queue app that uses Apple's AVFoundation to convert Profile 8.4 footage to **BT.2020 / PQ HDR** or **BT.709 SDR** for post-production. The HDR export is labeled with BT.2020 color primaries and the SMPTE ST 2084 transfer function; Dolby Vision dynamic metadata is not carried into the output.

## Quick start

1. Add videos by dragging them into the queue, or click **添加视频…** (Add Videos).
2. Choose **HDR** or **SDR**, then choose ProRes 422, ProRes 422 LT, or 10-bit HEVC MP4.
3. Choose an output folder and click **开始转换** (Start Conversion).

The queue shows conversion progress and opens Finder with completed files. Source display orientation is retained. Audio is exported as AAC. Existing output files are not overwritten.

## Requirements

- Apple silicon Mac
- macOS 27 or later

## Build from source

The app is written in SwiftUI and uses AVFoundation and VideoToolbox. It has no FFmpeg dependency.

```sh
./scripts/build-app.sh
```

The script builds `build/DV Converter.app` and applies an ad-hoc code signature. This release is not signed with a Developer ID certificate or notarized by Apple, so macOS may ask you to approve opening the downloaded app in **System Settings → Privacy & Security**.

## User guide

See the [English user guide](docs/USER_GUIDE.md) or [简体中文使用说明](docs/使用说明.md).

## License

Source code is licensed under GPL-3.0-only. See [LICENSE](LICENSE). The app uses Apple system frameworks and bundles no third-party runtime libraries; see [OpenSourceNotices.txt](OpenSourceNotices.txt).
