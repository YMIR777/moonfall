<p align="center">
  <img src="assets/moonfall-icon.png" width="96" height="96" alt="Moonfall 音乐睡眠计时器图标">
</p>

# Moonfall · macOS 网易云音乐睡眠定时器

**让音乐，轻轻落幕。**

Moonfall 是为睡前听歌设计的原生 Mac 小应用。按分钟设置时间，到点后退出网易云音乐，也可以等当前歌曲完整播完。上下拨动时间数字时，Metal 实时流体云雾会随之散开、缓慢回流。

A native macOS sleep timer for NetEase Cloud Music, with a precise inertial minute wheel and interactive GPU fluid clouds built with SwiftUI, AppKit, and Metal.

[下载预览版](https://github.com/YMIR777/moonfall/releases/tag/v1.1.0-preview.1) · [English](#english) · [反馈问题](https://github.com/YMIR777/moonfall/issues)

## 为睡前听歌而做

这个项目起于一个具体需求——在 Mac 上听网易云音乐时，希望 20 分钟后自动结束播放，让电脑恢复正常休眠。随后，它逐渐发展为一个可以反复使用的独立应用。

时间选择本身也成了设计的一部分。滚动数字与冰蓝、紫罗兰云雾联动，把准确设定时间和安静的睡前互动放在同一个界面里。

## 功能

- **精确到每一分钟**。上下拖动或触控板滚动选择时长，支持键盘输入 1–1,440 分钟。
- **有惯性的数字滚轮**。轻拨便于微调，快速拨动后随速度继续滑行，最终停在整分钟。
- **实时流体云雾**。Metal GPU 流体模拟响应时间数字的移动，呈现扩散、卷曲和回流。
- **播完当前歌曲再退出**。到点时可等待当前歌曲结束，暂停状态下直接结束。
- **关闭窗口后继续计时**。后台任务由 macOS `launchd` 托管，重新打开应用可查看计时状态。
- **计时期间防止自动休眠**。屏幕可以熄灭，任务结束或取消后释放防休眠状态。
- **10、15、20、30 分钟快捷选择**，适合常用的睡前时长。

## 下载与使用

当前提供 **Apple Silicon（arm64）预览版**。下载 `Moonfall-v1.1.0-preview.1-macos-arm64.zip`，解压后将 `Moonfall.app` 放入“应用程序”或其他固定位置。应用运行时使用系统框架。

[前往 GitHub Releases 下载](https://github.com/YMIR777/moonfall/releases/tag/v1.1.0-preview.1)

1. 打开网易云音乐并开始播放。
2. 打开 Moonfall，选择时间，按需开启“播完当前歌曲再退出”。
3. 点击“开始睡眠计时”。可以关闭 Moonfall 窗口，后台会继续计时。
4. 需要提前结束时，重新打开 Moonfall，点击“取消计时”。

计时依赖 Mac 保持运行。请保持笔记本开盖，合盖、手动睡眠、关机或断电会影响到点执行。计时开启后，应用会阻止系统自动闲置休眠。

### 当前兼容范围

| 项目 | 当前状态 |
| --- | --- |
| 下载包架构 | Apple Silicon / arm64 |
| 构建最低系统 | macOS 14.0 |
| 实机验证 | Apple Silicon，macOS 26.4 |
| 其他 macOS 版本 | 欢迎反馈实测结果 |
| 界面语言 | 简体中文 |
| 签名 | 本地 ad-hoc 签名，尚未完成 Apple 公证 |

macOS 可能要求确认来源。请使用系统提供的“隐私与安全性”或“打开”选项查看提示。也可以按下方步骤从源码构建。

“播完当前歌曲再退出”通过 macOS 的 MediaRemote 私有接口读取播放进度。其可用性会随 macOS 和网易云音乐版本变化。读取失败时，应用会提示重试或关闭该选项。

## 从源码构建

需要 Apple Silicon Mac、macOS 14+ 和 Xcode Command Line Tools 提供的 Swift 编译器。

```sh
git clone https://github.com/YMIR777/moonfall.git
cd moonfall
./outputs/Build-Moonfall.command
open outputs/Moonfall.app
```

构建脚本会编译主应用和后台计时组件、复制资源并进行本地签名。主应用使用 SwiftUI / AppKit，云雾使用 Metal / MetalKit，防休眠通过 IOKit 实现。

### 代码导航

| 文件 | 用途 |
| --- | --- |
| `outputs/Moonfall-source/MoonfallApp.swift` | 应用窗口、界面与计时状态 |
| `outputs/Moonfall-source/MinuteWheel.swift` | 分钟滚轮、惯性与输入处理 |
| `outputs/Moonfall-source/CloudFluid.swift` | Metal 渲染器与流体管线 |
| `outputs/Moonfall-source/CloudFluid.metal` | 流体求解与云雾着色 |
| `outputs/Moonfall-source/Engine.swift` | 后台计时、持久化与防休眠 |
| `outputs/Moonfall-source/Playback.swift` | 当前歌曲结束判断 |
| `outputs/Moonfall-source/NowPlaying.js` | 播放状态读取 |

已有检查覆盖歌曲切换、暂停、结束、重播、元数据暂时丢失、后台任务持久化、防休眠释放、窗口反复关闭重开及不同刷新率下的滚轮惯性。检查文件位于 `outputs/Moonfall-source/`，使用 `MOONFALL_TEST_ROOT` 指向独立测试目录。

## 作者与致谢

Moonfall 由 **YMIR777** 发起并主导产品需求、交互设计、视觉方向和体验迭代，借助 AI 编程工具完成实现、调试与验证。

流体模拟参考并改编了以下项目中的方法。上游 MIT 许可、作者信息及所用版本保存在对应目录中。

- Stable Fluids 与涡量约束方法。 [FluidDynamicsMetal](https://github.com/andreipitis/FluidDynamicsMetal) · [许可与来源](outputs/Moonfall-source/ThirdParty/FluidDynamicsMetal/NOTICE.md)
- GPU 二维流体与渲染方法。 [WebGL Fluid Simulation](https://github.com/PavelDoGreat/WebGL-Fluid-Simulation) · [许可与来源](outputs/Moonfall-source/ThirdParty/WebGL-Fluid-Simulation/NOTICE.md)

## English

### Moonfall — a macOS sleep timer for NetEase Cloud Music

Set an exact duration, let your music accompany you to sleep, and have Moonfall quit NetEase Cloud Music when the timer ends. Enable **finish the current song** to let the playing track reach its end before quitting.

The SwiftUI and AppKit interface pairs an inertial one-minute wheel with real-time Metal fluid clouds. Moving the numbers pushes the surrounding mist outward, followed by a gradual return. A per-user `launchd` worker keeps the timer running after the window closes. An IOKit power assertion prevents automatic idle system sleep while allowing the display to sleep.

**Download** the Apple Silicon preview from GitHub Releases, unzip it, and move `Moonfall.app` to a stable location before starting a timer. The build targets macOS 14+, with hands-on validation on Apple Silicon running macOS 26.4. The interface is currently in Simplified Chinese. Distribution currently uses local ad-hoc signing. Apple notarization is pending. Keep a laptop's lid open so the timer can run.

The finish-current-song option reads playback metadata through the private MediaRemote framework, so availability depends on the macOS and player version. Compatibility reports are welcome. Include your macOS version, Mac architecture, NetEase Cloud Music version, and steps to reproduce in an issue.

The build commands above generate the app using Apple's Swift compiler and frameworks. Product direction and experience design are led by YMIR777, with AI-assisted implementation. Upstream fluid-simulation credits and MIT notices are linked above.

[Download preview](https://github.com/YMIR777/moonfall/releases/tag/v1.1.0-preview.1) · [Report an issue](https://github.com/YMIR777/moonfall/issues)
