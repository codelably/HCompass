# HCastHub 全接口示例

[HCastHubExample.ets](./HCastHubExample.ets) 是一个完整的 ArkUI 页面，包含接收窗口、服务控制、会话状态和错误提示。可复制到已有的 Stage 模型 HAP 中，不需要 HCompass 的容器或路由。

## 接入页面

1. 按[模块 README](../README.md) 在宿主 HAP 中引入 `@codelably/hcasthub`。当前原生库架构为 `arm64-v8a`。
2. 在宿主 `src/main/module.json5` 的 `module.requestPermissions` 数组中加入 `{ "name": "ohos.permission.INTERNET" }`。
3. 将本目录的 `HCastHubExample.ets` 复制到宿主的 `src/main/ets/pages/`，在 `src/main/resources/base/profile/main_pages.json` 的 `src` 数组中追加 `"pages/HCastHubExample"`。如果宿主使用其他页面配置文件，请修改 `module.pages` 指向的文件。
4. 从宿主打开该页面。临时作为首页验证时，可在已有的 `onWindowStageCreate` 中将 `windowStage.loadContent` 的页面路径改为 `'pages/HCastHubExample'`。

## 试用流程

在可信局域网内操作，确保发送端和接收端能通过 mDNS 互相发现。

| 操作 | 页面表现与调用 |
| --- | --- |
| 输入接收端名称，点击「启动接收」 | 创建 `HCastHubSink`，在窗口就绪后调用 `presetSurface()` 和 `start()`。`onServiceStateChanged` 显示服务状态。无可用网络时显示 `waitingForNetwork`，网络恢复后自动进入 `ready`。 |
| 在发送端的屏幕镜像列表选择该名称 | `onSessionChanged` 显示会话 ID、状态及可用的设备名。收到 `playing` 后显示首帧。 |
| 旋转发送端、调整音量 | `onVideoSizeChanged` 更新分辨率和预览比例，`onVolumeChanged` 显示分贝和静音状态。 |
| 点击「断开会话」 | `disconnect(sessionId)` 仅断开当前会话。页面保留结束原因，接收服务可以继续接受连接。 |
| 点击「停止服务」，再启动 | `stop()` 停止发现。同名时复用原实例，改名后先释放再创建新实例。 |
| 点击「释放实例」或离开页面 | `release()` 释放窗口与监听器。再次启动会新建实例。切回前台需手动启动。 |
| 输入含英文句点的名称并启动 | 页面显示名称校验错误。命令异常由 `catch` 处理，运行中的媒体错误由 `onError` 显示阶段、错误码、消息和可选会话 ID。 |

名称只保存在当前页面。实际业务若需要跨启动记忆名称，可由宿主负责持久化。各接口的状态约束见[接收端 API](../docs/hcasthub-receiver-api.md)。
