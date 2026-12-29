<p align="center">
  <img src="Assets/dv-converter-icon.png" alt="DV Converter 标志" width="150">
</p>

<h1 align="center">DV Converter</h1>

<p align="center">
  简体中文 · <a href="README.md">English</a>
</p>

## 先看转换效果

每组三张图依次对比 Profile 8.4 素材直接导入（未做色调映射）、尝试用 CST 将 BT.2100 HLG 转换为 BT.709，以及 DV Converter 输出的 SDR 效果。排列顺序是色卡、天空与树叶，最后是涩谷。

<table>
  <tr><th colspan="3" align="center">色卡</th></tr>
  <tr>
    <td align="center"><img src="docs/images/color-chart-no-tone-mapping.jpg" alt="色卡：杜比视界 Profile 8.4 素材直接导入，未做色调映射" width="300"></td>
    <td align="center"><img src="docs/images/color-chart-cst.jpg" alt="色卡：使用 CST 从 BT.2100 HLG 转换为 BT.709" width="300"></td>
    <td align="center"><img src="docs/images/color-chart-dv-converter.jpg" alt="色卡：使用 DV Converter 转换得到的 SDR 效果" width="300"></td>
  </tr>
  <tr>
    <td align="center"><b>直接导入，未做色调映射</b></td>
    <td align="center"><b>CST：BT.2100 HLG → BT.709</b></td>
    <td align="center"><b>DV Converter SDR 输出</b></td>
  </tr>
  <tr><th colspan="3" align="center">天空与树叶</th></tr>
  <tr>
    <td align="center"><img src="docs/images/sky-and-leaves-no-tone-mapping.jpg" alt="天空与树叶：杜比视界 Profile 8.4 素材直接导入，未做色调映射" width="300"></td>
    <td align="center"><img src="docs/images/sky-and-leaves-cst.jpg" alt="天空与树叶：使用 CST 从 BT.2100 HLG 转换为 BT.709" width="300"></td>
    <td align="center"><img src="docs/images/sky-and-leaves-dv-converter.jpg" alt="天空与树叶：使用 DV Converter 转换得到的 SDR 效果" width="300"></td>
  </tr>
  <tr>
    <td align="center"><b>直接导入，未做色调映射</b></td>
    <td align="center"><b>CST：BT.2100 HLG → BT.709</b></td>
    <td align="center"><b>DV Converter SDR 输出</b></td>
  </tr>
  <tr><th colspan="3" align="center">涩谷</th></tr>
  <tr>
    <td align="center"><img src="docs/images/no-tone-mapping.jpg" alt="涩谷素材直接导入杜比视界 Profile 8.4，未做色调映射" width="300"></td>
    <td align="center"><img src="docs/images/cst-hlg-to-rec709.jpg" alt="涩谷素材使用 CST 从 BT.2100 HLG 转换为 BT.709" width="300"></td>
    <td align="center"><img src="docs/images/dv-converter-sdr.jpg" alt="涩谷素材使用 DV Converter 转换得到的 SDR 效果" width="300"></td>
  </tr>
  <tr>
    <td align="center"><b>直接导入，未做色调映射</b></td>
    <td align="center"><b>CST：BT.2100 HLG → BT.709</b></td>
    <td align="center"><b>DV Converter SDR 输出</b></td>
  </tr>
</table>

从 2020 年起，iPhone 已支持杜比视界视频录制。许多手机拍摄的 HDR 视频会采用 Dolby Vision Profile 8.4：它包含兼容 HLG 的基础画面和动态元数据。系统播放器通常可以正确呈现这类视频，但部分剪辑软件和调色流程未必能按预期读取 Profile 8.4 元数据。这样会让 CST 和 LUT 调色难以得到稳定、准确的颜色。

DV Converter 是一款 macOS 原生视频队列工具，使用 Apple AVFoundation 将 Profile 8.4 素材转换为便于后期使用的 **BT.2020 / PQ HDR**、**Apple Log HDR** 或 **BT.709 SDR**。所有输出均使用 MOV 容器，可选 ProRes 422、ProRes 422 LT 或 10-bit HEVC。BT.2020 PQ 输出写入 BT.2020 色彩原色和 SMPTE ST 2084 传递函数标记；Apple Log 输出是 10-bit 场景参考对数编码，使用 BT.2020 原色和 `com.apple.rec2020.apple-log` 标签。输出文件不保留源视频的杜比视界动态元数据。

## 快速开始

1. 将视频拖入队列，或点击“添加视频”。
2. 选择 **HDR** 或 **SDR**。选择 HDR 时，可在旁边的下拉菜单中选用 **BT.2020 PQ** 或 **Apple Log**。
3. 选择 ProRes 422、ProRes 422 LT 或 10-bit HEVC（均为 MOV 容器）。
4. 点击“选择…”并指定输出文件夹（选择面板支持左下角的“新建文件夹”），然后点击“开始转换”。

转换中“开始转换”会变为“停止转换”。停止会删除当前未写完的输出文件，已完成的文件会保留。

转换时会显示队列进度；完成后会在 Finder 中选中输出文件。输出会保留源视频的显示方向，音频编码为 AAC。若目标文件已存在，程序不会覆盖它。

## 队列管理

转换完成后，队列项会保留：成功项显示绿色勾，失败项显示红色叉，当前项显示进度转圈，等待项显示灰色圆圈。单击可选择一项，按住 ⌘ 或 Shift 点击可多选。右键选中的项目可选择“重置转换状态”；右键未选中的项目只重置该项。选择“清空全部”可清空整个队列，或按 Backspace 移除选中项。再次开始转换时只处理待转换和失败的项，已完成的项会跳过。

## 界面语言与外观

只有当系统首选语言为简体中文时，界面才显示简体中文；其他任何首选语言（包括英语、日语、法语、繁体中文等）均显示英文。

应用会跟随 macOS 系统外观，在浅色与深色模式之间自动切换。

## 系统要求

- Apple 芯片 Mac
- macOS 13 或更新版本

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
