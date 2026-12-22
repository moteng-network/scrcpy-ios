# 架构与协议

## 数据流

`SwiftUI / CanvasView → AppModel → ScrcpySession → AdbConnection → Android adbd`

视频反向流经 `ScrcpySession → VideoRenderer → VideoToolbox → AVSampleBufferDisplayLayer`；远端声音流经 `AACDecoder → AudioBridge → AVAudioEngine`。麦克风从本机音频引擎采集，转换为 16 kHz 单声道 PCM 后发送给 Android 麦克风服务。

本项目不链接 FFmpeg 或 SDL，不包含 scrcpy-mobile 的代码。无线配对使用固定版本 BoringSSL 提供 TLS 1.3、SPAKE2 和 AES-GCM。C 层使用内存 BIO，Swift 将所有 SSL 操作及输出记录串行执行；网络等待不持有 SSL 锁，因此视频读取不会阻塞控制写入。

网络和协议层也可作为 Swift Package 在 macOS 上运行，使探针与 iOS 客户端复用相同的 ADB、AAC 和会话实现。

## 主要入口

| 文件 | 职责 |
| --- | --- |
| `Sources/Core/AdbIdentity.swift` | Keychain 中的 RSA 2048 身份、Android 公钥格式、AUTH 签名 |
| `Sources/Core/AdbConnection.swift` | NWConnection TCP、握手、校验、逻辑流复用与 ACK 背压 |
| `Sources/Core/ScrcpySession.swift` | 服务上传、视频 / 控制 / 音频 / 麦克风通道、运行时设置 |
| `Sources/Core/RemoteSettings.swift` | 独立 shell 保存并恢复方向 / 唤醒设置，清理会话文件 |
| `Sources/Core/Binary.swift` | 控制消息布局、配置、键码和 Annex B 数据拆分 |
| `Sources/App/AppModel.swift` | 连接状态、配置持久化、权限、UI 回调代际检查、画中画与自动重连 |
| `Sources/App/VideoRenderer.swift` | H.264 / HEVC 参数集、格式变更、原生解码与显示 |
| `Sources/App/AudioBridge.swift` | 播放 / 录音图、AAC 播放、16 kHz PCM 采集 |
| `Sources/App/FloatingTray.swift` | 独立托盘状态、固定坐标系拖动、实际尺寸边界与快捷操作 |
| `Sources/App/RemoteCanvas.swift` | 画面缩放坐标、触点、多点与四边手势、硬件键盘 |
| `Sources/App/VirtualKeyboard.swift` | 六行键盘、滑动字符、修饰键、长按重复 |

无线调试配对先通过 TLS 导出 64 字节密钥材料，与配对秘密一起传入 SPAKE2，再交换 AES-GCM 加密的 8192 字节 PeerInfo。本机 RSA Keychain 身份在配对与后续 STLS 中复用。服务发现只浏览声明的 `_adb-tls-pairing._tcp` 和 `_adb-tls-connect._tcp`，二维码只匹配本次随机生成的服务名。

Android 使用自签名服务证书，证书接收规则按 AOSP ADB 实现；Android 端验证本机已配对的 RSA 身份。这里不使用 Web PKI，也不将此验证方式扩展到其他网络请求。

## 会话生命周期

1. 校验配置，加载或生成 ADB 身份，连接并等待 Android 授权。
2. 启动设置 shell，保存原方向与唤醒值；上传固定版本服务。
3. 启动官方 scrcpy 5.0.1，连接视频与控制 socket；音频和麦克风使用独立服务与通道。
4. 读取尺寸、编码参数和视频帧，首个**解码后的像素帧**到达后界面才显示已连接。
5. 运行时切换用独立串行队列与版本号丢弃过期任务；AppModel 用会话 UUID 阻止旧连接更新新界面。
6. 断开先释放触点 / 修饰键、停止音频，再让设置 shell 恢复原值并删去本会话 JAR，最后关闭 ADB。

服务和远端文件使用随机会话标识；不会安装 Android App，不会杀死其他 scrcpy 会话。异常断网也会使 shell 的退出清理生效，但不能保证远端操作系统崩溃时完成恢复。

## 缩放、平移与画中画

缩放和平移只改变本机显示：`CanvasView` 以「适应屏幕」矩形为基准，缩放并平移后得到实际显示矩形，`AVSampleBufferDisplayLayer` 的 frame 与触摸坐标都基于同一矩形。地图复用同一解码器输出，通过独立显示层呈现完整画面，展开时才向该显示层送帧。视野框由实际画面和可视区的交集计算。地图手势只调整本机视野，主画面的单指和双指事件按缩放后的坐标发送给远端。画中画用 `AVPictureInPictureController` 呈现同一个 `AVSampleBufferDisplayLayer`，需要 `audio` 后台模式；无声音转发时进入画中画会临时激活播放音频会话以维持后台解码。iOS 的 SampleBuffer 画中画不支持可靠的切后台自动进入，改为由托盘按钮手动进入；切后台（未在画中画中）则断开并在回前台时用原配置自动重连。

## 边界与背压

ADB 包最大 1 MiB、视频帧最大 16 MiB、文字最大 64 KiB。流 ACK 随消费推进，视频解码等待异步帧完成，控制通道等待上一包的 OKAY 后，将等待期间积累的消息按原顺序合并写入，按协商的最大包长分片，最多排队 256 条消息，麦克风最多排队四段，播放最多排队十二个 buffer。超过实时音频队列容量会丢弃后续音频，防止延迟持续增长。

配置以 JSON 保存在应用 Application Support，原子写入且不参与 iCloud 备份；ADB 私钥独立存 Keychain。配置文件不包含 ADB 私钥。

快捷托盘的拖动状态保存在 `FloatingTray`，不会通过 `MirrorView` 反复更新画布。手势使用未移动的祖先容器坐标系；面板用实际宽高和可用安全区域计算边界，拖动过程中关闭位置动画，结束时保存右上角位置。展开、收起和图钉切换沿用这个位置；内容超出可用高度时只滚动按钮区，标题拖动区保持可用。

远端屏幕开关使用 scrcpy 5.0.1 的控制类型 10 和单字节布尔值。视频服务启用官方 cleanup，以便正常断开或连接丢失后请求恢复本会话关闭的显示。cleanup 会提前删除自己加载的 JAR，因此视频使用独立会话文件，声音继续从保留的服务文件启动；设置 shell 退出时清理本会话的全部路径。部分 ROM 会在接口返回成功后仍保持黑屏（上游 [#6570](https://github.com/Genymobile/scrcpy/issues/6570) 有同类记录），不能以电源状态枚举代替实体验收。协议没有屏幕开关成功回执，界面表示已发送的请求，不将其当作硬件状态回读。熄屏、亮屏分别发送明确目标值，亮屏可重复执行，不从上次请求反推当前硬件状态。

亮屏与电源键分别使用 `Control.wakeDisplay()` / `Control.powerKey()`。前者发送 type 10 的 true，再发送 KEYCODE_WAKEUP (224) 的按下与松开；后者把唤醒键替换为 KEYCODE_POWER (26)。每组数据一次入队，先解除服务保留的强制关闭显示标记，避免按键松开触发服务重新关闭显示。恢复实体显示和唤醒 Android 属于不同操作，单独发送 type 10 不能唤醒已休眠的系统。

## 可选会话代理

`ProxySettings` 随 Profile 编解码，旧配置缺失时默认禁用。`SocketTransport` 先连接代理，HTTPS 使用 Network.framework 默认 TLS 与系统证书验证，再完成 CONNECT 或 SOCKS5 认证；`ProxyHandshake` 只读取代理响应本身，保留紧随其后的 ADB 字节。随后仍由同一通道完成 ADB 授权与原有内存 BIO STLS，不重写声音、触控或文件上传路径。代理握手有独立超时，关闭会话取消 NWConnection，不直连回退；可选凭据只保存在本地受保护配置中，不写日志。

## 边缘把手与外部点击

浮动面板与边缘把手分开定位，分别保存归一化位置；把手在左右安全边缘间切换，用中线附近的滞回区避免左右闪动。点击范围直接使用当前定位与尺寸计算，避免 SwiftUI 位移后沿用旧的测量坐标。窗口级点击观察器只在点击位于面板和把手之外且未钉住时收起面板，允许同时识别，并且不取消、延迟原按钮或远端触摸；视图移除时注销观察器。

视频和音频的转发连接在收到首字节 0 后才算建立。兼容 altdb 先确认打开、随后关闭的行为，首字节前关闭会重试，收到其他值或等待超过 3 秒则报错。ADB 接收时检查命令魔数、长度与大小上限，允许对端省略校验和，发送时仍计算校验和。

## AI 控制

[AIControlTray](../Sources/App/AIControlTray.swift) 在控制端运行任务。浮层从当前控件和实际执行的操作生成进度文案。每轮通过当前 ADB 会话读取 UI Automator 的控件列表，把任务、可用动作和近期结果发送给用户所选的模型。投屏帧从本机已经解码的画面获取，是否发送由模型的图像设置和投屏帧工具开关共同决定。任务历史按连接配置保存在本机，失败重试沿用同一条历史里的执行进度。每轮读取 Android 的唤醒状态，休眠时跳过界面和投屏帧读取，模型仍可发送亮屏或电源键。打开设置的内置工具只支持系统设置主页和存储设置，通过 Android 标准 Intent 打开目标页面。界面未变化时限制同一导航动作的重复次数。

执行器按已启用的动作清单检查模型返回的 JSON。按键复用现有的按下 / 释放协议，旋转、息屏 / 亮屏和电源键复用托盘的远控入口。模型不能传入 Shell 字符串。Skill 给任务补充步骤，不改变动作权限。

MCP 客户端按配置发现工具。执行前展示实参并征求确认，再核对最新的工具定义是否仍与已授权版本相同。服务器只收到该调用的参数。执行器将工具的文本或结构化结果交给模型。任务停止或离开连接时取消待执行动作。
