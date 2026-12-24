# HCastHub 屏幕镜像接收端

`@codelably/hcasthub` 是可独立接入鸿蒙应用的 HAR，兼容 AirPlay 屏幕镜像的部分功能。每个进程可运行一个接收服务，接收单路 H.264 画面和 AAC 伴音。

开发与接入验证使用 OpenHarmony/HarmonyOS 6.1.0（API 23）SDK，原生库架构为 `arm64-v8a`。

[接入指南](https://hcompass.codelably.com/kits/hcasthub.html) · [更新日志](./CHANGELOG.md) · [接收端 API 文档](https://gitcode.com/codelably/HCompass/tree/master/kits/hcasthub/docs/hcasthub-receiver-api.md)

## 接入方式

以下方式任选一种。

### 社区接入

在使用 HCastHub 的 HAP 模块目录（例如 `entry/`）执行以下命令。

```sh
ohpm install @codelably/hcasthub
```

也可以在该模块的 `oh-package.json5` 中手动添加依赖。以下以 `1.0.0` 为例，请使用中心仓已发布的版本。

```json5
{
  "dependencies": {
    "@codelably/hcasthub": "1.0.0"
  }
}
```

手动配置后，在宿主工程根目录执行 `ohpm install --all`。

### 本地接入

已有 HAR 时可跳过构建。自行构建时，在 HCompass 仓库根目录执行以下命令。

```sh
ohpm install --all
hvigorw --mode module -p module=codelably_hcasthub@default -p product=default -p buildMode=release assembleHar
```

将 `kits/hcasthub/build/default/outputs/default/codelably_hcasthub.har` 复制到宿主模块的 `libs/` 目录，例如 `entry/libs/`。在该模块的 `oh-package.json5` 中合并以下依赖。

```json5
{
  "dependencies": {
    "@codelably/hcasthub": "file:./libs/codelably_hcasthub.har"
  }
}
```

在宿主工程根目录执行 `ohpm install --all`。两种方式使用相同的 ArkTS 导入路径。

## 宿主权限

在使用该 HAR 的 HAP 的 `src/main/module.json5` 中声明网络权限。该权限在安装时授予，无需运行时弹框。

```json5
{
  "module": {
    "requestPermissions": [
      { "name": "ohos.permission.INTERNET" }
    ]
  }
}
```

该权限用于 UDP 组播发现、TCP 监听和音视频传输。HAR 使用 native `getifaddrs()` 枚举接口和地址，仅播放收到的音频。若宿主另行调用 NetworkKit 的 `connection.getAllNets()` 展示系统网络列表，该功能还需声明 `ohos.permission.GET_NETWORK_INFO`。镜像接收本身无需 Wi-Fi 扫描、位置、麦克风、录屏或共享存储权限。接收端标识和配对密钥写入宿主的 `filesDir`。

## 可发现范围和网络变化

- 控制服务绑定通配地址和动态端口。发现服务分别在每条可用链路发布 `_airplay._tcp.local.` 和 `_raop._tcp.local.`。多网卡共用设备身份与控制端口，每条链路返回自己的地址。网卡筛选只决定发现范围；通配监听端口也可从其他有路由的接口到达。
- 自动选择已启用、链路运行、支持组播且有可用地址的接口。跳过回环和点对点接口。以太网、WLAN、USB 以太网和符合条件的桥接接口均按相同规则处理。每个接口选一个 IPv4 地址及可用的 IPv6 链路本地地址。IPv4 或 IPv6 的组播还取决于设备网络栈支持。
- 启动时枚举，运行中每 2 秒重新核对接口索引和地址。插入网卡、地址变化或接口消失时只更新相关发现记录。初始离线或所有链路消失时进入 `waitingForNetwork`，可用链路恢复后自动进入 `ready`。原链路断开时，已建立的镜像会话由发送端重新连接。
- 发送端与至少一条接收链路应位于允许 mDNS 的局域网。排查发现问题时检查无线客户端隔离、UDP 5353 组播以及后续到公告端口的 TCP 连通性。多网卡可服务多个局域网，镜像会话仍为单路。

## 接入示例

[完整示例页面](https://gitcode.com/codelably/HCompass/tree/master/kits/hcasthub/example/HCastHubExample.ets) · [接入与试用说明](https://gitcode.com/codelably/HCompass/tree/master/kits/hcasthub/example/README.md)

示例含全部公开方法和监听回调，演示改名重启、会话控制、画面缩放、音量显示、错误处理及页面退出清理。下方代码展示最小启动流程。

接收端名称去除首尾空白后应为 1–50 个 UTF-8 字节，不能含英文句点或 ASCII 控制字符。改名时先等待旧实例释放，再按新名称创建实例。

从 XComponent 的 `onLoad` 取得 Surface ID 后启动接收。页面实现 `HCastHubSinkListener`，用 `onSessionChanged` 切换待机层，用 `onVideoSizeChanged` 更新宽高比。将已保存的名称传入下例，页面离开时调用返回实例的 `release()`。

```typescript
import { common } from '@kit.AbilityKit';
import { HCastHubSink, HCastHubSinkListener } from '@codelably/hcasthub';

async function openReceiver(context: common.UIAbilityContext, surfaceId: string,
  receiverName: string, listener: HCastHubSinkListener): Promise<HCastHubSink> {
  const sink = new HCastHubSink(context, { receiverName: receiverName }, listener);
  try {
    sink.presetSurface(surfaceId);
    await sink.start();
    return sink;
  } catch (error) {
    await sink.release();
    throw error as Error;
  }
}
```

| API / 回调 | 行为 |
| --- | --- |
| `presetSurface(surfaceId)` | 服务停止时绑定 XComponent 的有效 Surface ID。 |
| `start()` / `onServiceStateChanged` | 异步启动监听和网络监测。用 `ready` 或 `waitingForNetwork` 展示实际发现状态。 |
| `onSessionChanged` | 为每次镜像分配新的 `sessionId`。在首帧成功提交后报告 `playing`，结束后报告 `disconnected`。底层无法区分的退出原因返回 `unknown`。 |
| `onVolumeChanged` | 发送端的协议音量已作用在当前音轨上，回调可用于刷新音量显示。 |
| `disconnect(sessionId)` | 断开指定的当前镜像并等待会话结束，接收服务继续运行。 |
| `stop()` / `release()` | 停止服务并撤销发现。停止后可重新启动，释放后应新建实例。宿主在页面退出及 Surface 销毁时负责清理。 |

## 许可

HCastHub 采用 [GPL-3.0](./LICENSE)。集成与分发前请核对[第三方组件及许可说明](./licenses/NOTICE.md)和对应源码交付要求。
