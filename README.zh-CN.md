<p align="center">
  <img src="Assets/dv-converter-icon.png" alt="DV Converter 标志" width="150">
</p>

<h1 align="center">DV Converter</h1>

<p align="center">
  简体中文 · <a href="README.md">English</a>
</p>

## 先看转换效果

每组三张图依次对比 Profile 8.4 素材直接导入（未做色调映射）、尝试用 CST 将 BT.2100 HLG 转换为 BT.709，以及 DV Converter 输出的 SDR 效果。排列顺序是 Color Chart、Sky and Leaves，最后是 Shinjuku。

<table>
  <tr><th colspan="3" align="center">Color Chart</th></tr>
  <tr>
    <td align="center"><img src="docs/images/color-chart-no-tone-mapping.jpg" alt="Color Chart 杜比视界 Profile 8.4 素材直接导入，未做色调映射" width="300"></td>
    <td align="center"><img src="docs/images/color-chart-cst.jpg" alt="Color Chart 使用 CST 从 BT.2100 HLG 转换为 BT.709" width="300"></td>
    <td align="center"><img src="docs/images/color-chart-dv-converter.jpg" alt="Color Chart 使用 DV Converter 转换得到的 SDR 效果" width="300"></td>
  </tr>
  <tr>
    <td align="center"><b>直接导入，未做色调映射</b></td>
    <td align="center"><b>CST：BT.2100 HLG → BT.709</b></td>
    <td align="center"><b>DV Converter SDR 输出</b></td>
  </tr>
  <tr><th colspan="3" align="center">Sky and Leaves</th></tr>
  <tr>
    <td align="center"><img src="docs/images/sky-and-leaves-no-tone-mapping.jpg" alt="Sky and Leaves 杜比视界 Profile 8.4 素材直接导入，未做色调映射" width="300"></td>
    <td align="center"><img src="docs/images/sky-and-leaves-cst.jpg" alt="Sky and Leaves 使用 CST 从 BT.2100 HLG 转换为 BT.709" width="300"></td>
    <td align="center"><img src="docs/images/sky-and-leaves-dv-converter.jpg" alt="Sky and Leaves 使用 DV Converter 转换得到的 SDR 效果" width="300"></td>
  </tr>
  <tr>
    <td align="center"><b>直接导入，未做色调映射</b></td>
    <td align="center"><b>CST：BT.2100 HLG → BT.709</b></td>
    <td align="center"><b>DV Converter SDR 输出</b></td>
  </tr>
  <tr><th colspan="3" align="center">Shinjuku</th></tr>
  <tr>
    <td align="center"><img src="docs/images/no-tone-mapping.jpg" alt="Shinjuku 素材直接导入杜比视界 Profile 8.4，未做色调映射" width="300"></td>
    <td align="center"><img src="docs/images/cst-hlg-to-rec709.jpg" alt="Shinjuku 素材使用 CST 从 BT.2100 HLG 转换为 BT.709" width="300"></td>
    <td align="center"><img src="docs/images/dv-converter-sdr.jpg" alt="Shinjuku 素材使用 DV Converter 转换得到的 SDR 效果" width="300"></td>
  </tr>
  <tr>
    <td align="center"><b>直接导入，未做色调映射</b></td>
    <td align="center"><b>CST：BT.2100 HLG → BT.709</b></td>
    <td align="center"><b>DV Converter SDR 输出</b></td>
  </tr>
</table>

从 2020 年起，iPhone 已支持杜比视界视频录制。许多手机拍摄的 HDR 视频会采用 Dolby Vision Profile 8.4：它包含兼容 HLG 的基础画面和动态元数据。系统播放器通常可以正确呈现这类视频，但部分剪辑软件和调色流程未必能按预期读取 Profile 8.4 元数据。这样会让 CST 和 LUT 调色难以得到稳定、准确的颜色。

DV Converter 是一款 macOS 原生视频队列工具，使用 Apple AVFoundation 将 Profile 8.4 素材转换为便于后期使用的 **BT.2020 / PQ HDR** 或 **BT.709 SDR**。HDR 输出写入 BT.2020 色彩原色和 SMPTE ST 2084 传递函数标记；源视频的杜比视界动态元数据不会保留在输出文件中。

## 快速开始

1. 将视频拖入队列，或点击“添加视频”。
2. 选择 **HDR** 或 **SDR**，再选择 ProRes 422、ProRes 422 LT 或 10-bit HEVC MP4。
3. 选择输出文件夹，然后点击“开始转换”。

转换时会显示队列进度；完成后会在 Finder 中选中输出文件。输出会保留源视频的显示方向，音频编码为 AAC。若目标文件已存在，程序不会覆盖它。

## 系统要求

- Apple 芯片 Mac
- macOS 27 或更新版本

## 从源码构建

本应用使用 SwiftUI、AVFoundation 和 VideoToolbox 编写，不依赖 FFmpeg。

```sh
./scripts/build-app.sh
```

脚本会生成 `build/DV Converter.app`，并使用临时 ad-hoc 签名。当前发布版没有 Developer ID 签名，也未经过 Apple 公证；首次打开从网上下载的应用时，macOS 可能需要你在“系统设置 → 隐私与安全性”中确认打开。

## 使用说明

详见[简体中文使用说明](docs/使用说明.md)或[English user guide](docs/USER_GUIDE.md)。

## 许可证

源码采用 GPL-3.0-only 许可证，详见 [LICENSE](LICENSE)。应用使用 Apple 随 macOS 提供的系统框架，不包含第三方运行库；详见 [OpenSourceNotices.txt](OpenSourceNotices.txt)。
