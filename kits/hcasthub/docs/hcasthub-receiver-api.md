# HCastHub 镜像接收端 API

`@codelably/hcasthub` 提供单路镜像接收服务。宿主 HAP 声明 `ohos.permission.INTERNET`，准备 XComponent Surface，通过 ArkTS 接口接收画面和伴音。一个进程同时运行一个接收服务。

## 创建与启动

| 调用 | 当前行为 |
| --- | --- |
| `new HCastHubSink(context, { receiverName }, listener?)` | 使用宿主 UIAbilityContext 的 filesDir 保存持久配对身份。名称去除首尾空白，须为 1–50 个 UTF-8 字节，不含英文句点或 ASCII 控制字符。 |
| `presetSurface(surfaceId): void` | 在 stopped 状态传入 XComponentController 提供的十进制非零 Surface ID。参数或状态无效时抛出异常。 |
| `start(): Promise<void>` | 异步绑定窗口、启动控制端口和发现服务。成功后根据可用网卡报告 waitingForNetwork 或 ready。无网启动也可等待网络恢复。启动失败会拒绝 Promise，并允许重试。 |
| `disconnect(sessionId): Promise<void>` | 请求结束指定的当前会话。Promise 在接收端观察到会话结束时完成。过期 ID 或重复断开请求会被拒绝。 |
| `stop(): Promise<void>` | 结束现有会话，撤销发现并关闭服务。完成后可重新绑定 Surface 或启动。 |
| `release(): Promise<void>` | 停止服务并释放窗口和监听器。宿主离开时调用。重新接收需要新建实例。 |

## 更改发现名称

`receiverName` 在创建 `HCastHubSink` 时传入。宿主需要改名时，在待机状态等待旧实例的 `release()` 完成，再使用新名称创建实例，重新绑定当前有效的 Surface 并调用 `start()`。新实例在同一宿主沙箱内复用配对身份，发布新的发现服务名称。需要跨启动保留名称时，由宿主保存并在创建实例前读回。

## 服务与会话

`onServiceStateChanged(state)` 报告接收服务。启动经过 `starting`，有可公告链路时进入 `ready`，失去全部可用链路时进入 `waitingForNetwork`。服务按接口分别维护 mDNS 记录，网络恢复后自动发布。停止经过 `stopping` 回到 `stopped`，释放后进入 `released`。

`onSessionChanged(info)` 报告单次镜像。每个新会话获得独立的 `sessionId`，先报告 `connecting`，在解码器成功提交首帧后报告 `playing`。发送端退出或本地断开时报告 `disconnected`。主动请求断开使用 `receiverEnded`，底层无法区分的结束原因使用 `unknown`。当前回调不提供可靠的发送端名称；宿主应按实际收到的可选字段展示。

## 画面、声音与错误

- `onVideoSizeChanged(sessionId, { width, height })` 给出当前画面尺寸。宿主按宽高比居中调整同一个 Surface，在旋转和全屏切换时保持会话。结束会话后用不透明待机层盖住最后一帧。
- `onVolumeChanged(sessionId, { decibels, muted })` 报告发送端协议音量。HAR 负责把音量应用到播放音轨，媒体帧和 PCM 留在 native 层。
- `onError(error)` 通知运行中的音视频解码错误，携带阶段、数值错误码及关联会话。宿主通过会话回调判断画面是否结束，通过命令返回的 Promise 处理启动和控制失败。
- Surface 销毁时释放旧接收端。重新显示页面时等待旧实例清理完成，再绑定新的 Surface 启动。宿主使用当前会话 ID 发起断开操作，可以避免旧弹窗操作到重连后的设备。
