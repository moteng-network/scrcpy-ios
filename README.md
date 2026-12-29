# scrcpy-ios

[English](README.en.md) · [项目主页](https://scrcpy.oh-my-term.cn/) · [文档](docs/README.md) · [Android 版](https://github.com/moteng-network/scrcpy-apk)

用 iPhone 或 iPad 直接查看和控制 Android 手机。纯原生 SwiftUI 界面，通过网络 ADB 直连被控设备，视频走系统 VideoToolbox 硬件解码，无需电脑中转，也无需在 Android 端安装常驻应用。

## 核心亮点

- **原生直连、低延迟、无中转**：基于官方 scrcpy 协议与系统 VideoToolbox（H.264 / H.265）硬解，音视频与控制都在两台设备间直连传输，无开发者中转服务器，无广告或统计 SDK。
- **无线调试开箱即用**：支持 Android 11+ 二维码 / 6 位配对码配对与 TLS 1.3 加密连接，也兼容传统 TCP ADB 与 `altdb`；支持多主机配置及按连接独立的 HTTP(S) / SOCKS5 代理，跨网络也能顺畅使用。
- **为小屏与触控打磨的操控体验**：六行 QWERTY 虚拟键盘（Ctrl / Alt / Shift / Win / Fn，上滑符号、下滑大写）、可自由拖动缩放的边缘快捷托盘、黑边缩放滑块与全景放大地图、画中画、可选边缘手势、横竖屏自适应以及远端亮屏 / 熄屏 / 电源键控制。
- **双向独立音频**：远端系统声音播放与本机麦克风转发分别开关，默认播放远端声音、关闭麦克风转发，按需开启，不重建视频连接。
- **实验性 AI 控制（无额外内购）**：默认关闭，可在「设置」按需开启并接入自己的 OpenAI 兼容或 Anthropic API 密钥，用自然语言操作 Android；支持内置工具、Skills、MCP 外部工具、多会话搜索、中断续聊、自动重试与 Markdown 排版复制。App 不收取额外内购费用（模型提供商可能按用量计费）。
- **完全开源、一次买断、多端协同**：GPL-3.0 开源可自行从源码编译；[App Store](https://apps.apple.com/app/id6832577723) 一次购买 **US$0.99**，支持 iPhone、iPad 与 Apple 芯片 Mac，并配套开源的 [Android 控制端](https://github.com/moteng-network/scrcpy-apk)。

## 版本与下载

当前正式版本已更新至 **1.3.0**，已在 [App Store](https://apps.apple.com/app/id6832577723) 发布，一次购买 **US$0.99**，支持 iOS / iPadOS 16 及以上。

- **1.3.0**：新增实验性 AI 控制（默认关闭、自备密钥、无内购）、多会话与 Markdown 富文本/原文复制、ADB 兼容与触控/键盘响应优化，详见 [1.3.0 更新说明](appstore/releases/1.3.0.json)。
- **1.2.0**：新增可拖动缩放和钉住的放大全景地图、边缘把手贴合投屏区域、本机 IP 选择及按连接保存代理，详见 [1.2.0 更新说明](appstore/releases/1.2.0.json)。
- **1.1.0**：新增快捷托盘、缩放、画中画、完整设置页与远端唤醒控制，详见 [1.1.0 更新说明](appstore/releases/1.1.0.json)。

Apple 芯片 Mac（M1 或更新、macOS 13+）也可从同一 App Store 入口安装此 iOS 版，按 iPad App 运行；Mac 的完整功能尚未实机验收。安装和购买说明见[支持页面](https://scrcpy.oh-my-term.cn/support.html)。

## 主要功能

- Android 11+ 无线调试：二维码 / 6 位配对码，配对后通过 TLS 1.3 加密连接；本机名称可自定义。
- 多主机连接配置，保存主机、端口、画质与控制选项，以及可选 HTTP(S) / SOCKS5 代理。
- H.264 / H.265 视频、触摸、多点触控、返回 / Home / 最近任务、快捷托盘、缩放滑块、放大地图与画中画。
- 六行 QWERTY 键盘：两行控制键、三行字母及符号、含空格与回车的底行；支持 Ctrl / Alt / Shift / Win / Fn、上滑符号、下滑大写。
- 实验性 AI 控制默认关闭，可在「设置」手动开启。App 不额外收费，需自备模型 API 密钥。任务指令和界面内容会发给所选提供商，可能产生调用费。详见[使用说明](docs/usage.md#ai-控制)。
- 可关闭的边缘滑动：左右返回、底部 Home、顶部控制中心；支持横竖屏布局、可选方向同步和手动旋转。
- 远端系统声音播放与本机麦克风转发分别开关；默认播放远端声音，麦克风默认关闭。
- 运行时设置、仅观看、保持唤醒、断开二次确认，中英文界面跟随系统或手动选择。

<img src="docs/assets/keyboard.png" width="260" alt="Six-row keyboard">

<img src="docs/assets/landscape.png" width="700" alt="Landscape remote control">

## 连接

1. Android 11+ 开启开发者选项中的「无线调试」，App 点击「无线调试配对」：让 Android 扫描 iOS 显示的二维码，或输入 Android 配对弹框的地址、端口和 6 位配对码。两台设备需网络互通；二维码发现需要同一局域网。
2. 配对成功后自动发现连接端口；也可填写 Android 无线调试主页面的连接端口，然后点击「连接设备」。连接端口与配对端口不同。
3. iOS 上允许本地网络访问。在「设置」修改本机名称，可让 Android 的已配对设备列表更容易识别本机。

也支持经典 TCP ADB：用电脑执行 `adb tcpip 5555` 后填写设备地址和端口，首次连接在 Android 允许调试。iOS 版暂不提供 USB 直连。详见 [使用说明](docs/usage.md)。

## 构建

在 Mac 安装 Xcode 和 [XcodeGen](https://github.com/yonaskolb/XcodeGen)，然后：

```sh
scripts/build-ios.sh simulator  # 生成工程并构建模拟器 App
scripts/build-ios.sh device     # 生成未签名设备 IPA
```

脚本下载固定版本的 Android 服务并校验 SHA-256。JAR、Xcode 工程、构建产物及签名材料均不提交。真机安装需自己的 Apple 签名；已注册设备可用 `scripts/sign-ios.py` 生成 Ad Hoc 签名包，见 [构建与签名](docs/building.md)。

## 许可

客户端使用 [GPL-3.0](LICENSE)。随包的官方 scrcpy 服务为 Apache-2.0，麦克风服务来自 GPL-3.0 的 Android 版；具体版本、许可证和源码见 [开源与分发](docs/licensing.md)。
