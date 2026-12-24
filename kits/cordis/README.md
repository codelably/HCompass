# @codelably/cordis

Cordis 是基于 ArkTS 的插件内核，适用于需要动态启停一组已随应用交付的插件、管理服务依赖和资源释放的鸿蒙应用。每个窗口或工作区可以创建独立的宿主。无外部依赖，无需引入 HCompass Core、ArkUI 或大模型。

[使用指南](https://hcompass.codelably.com/kits/cordis.html) · [更新日志](./CHANGELOG.md) · [MIT 许可](./LICENSE)

## 通过 OHPM 接入

中心仓可查到目标版本后，在使用该库的模块目录执行以下命令。使用源码或本地 HAR 时跳过此步。

```sh
ohpm install @codelably/cordis@1.0.0
```

## 接入本地 HAR

开发环境使用 HarmonyOS 6.1.0（API 23）。在 HCompass 仓库根目录执行

```sh
ohpm install --all
hvigorw --mode module -p module=codelably_cordis@default -p product=default -p buildMode=release assembleHar
```

将 `kits/cordis/build/default/outputs/default/codelably_cordis.har` 复制到目标模块的 `libs/`。在模块的 `oh-package.json5` 中合并以下依赖，再同步工程。

```json5
{
  "dependencies": {
    "@codelably/cordis": "file:./libs/codelably_cordis.har"
  }
}
```

将 [CordisExample.ets](./example/CordisExample.ets) 复制到页面同级目录。在页面方法中调用 `await runCordisExample()`，预期返回 `你好，小明 / 欢迎，小明`。示例将消费者写在提供者之前，再替换提供者，验证新服务生效且旧监听已撤销。

## 插件约定

- 每个插件有唯一的 `id`。在 `requires` 声明直接依赖的插件 ID。在 `apply(ctx)` 初始化，插件重挂会再次调用该方法。
- 由双方共享同一个 `ServiceKey<T>` 对象，通过 `ctx.provide` 和 `ctx.inject` 交换服务。同名新对象不能访问原服务。请勿跨宿主复用带状态的插件对象。
- 用 `EventKey<T>` 和 `ctx.on` 订阅同步通知。返回值可提前退订。等待整批挂载完成后再调用 `ctx.emit`，其返回值为监听器抛出的错误列表。异步操作通过服务显式调用。
- 在 `ctx.onCancel` 同步发出中止信号，用 `ctx.defer` 登记可等待的清理函数。异步操作自行设置超时，返回后检查 `ctx.isActive()` 再写回结果。清理仅覆盖已登记的资源。
- 宿主串行处理生命周期命令。请勿在同一宿主的初始化或清理中等待新的生命周期命令，以免互相等待。

## 宿主接口

| 接口 | 行为 |
| --- | --- |
| `mount(plugins)` | 先校验依赖和 ID。初始化失败时逆序回收本批，保留先前批次。 |
| `list()` | 已就绪插件的 ID、代次和依赖快照。 |
| `unmount(id, cascade)` | 默认保护依赖方。传入 true 先停用下游，返回清理错误列表。 |
| `reload(plugin)` | 用同 ID 的已内置插件替换并重建下游。初始化失败且清理成功时尝试重建旧定义。捕获 LifecycleError 后检查 restored 与 issues。 |
| `close()` | 立即请求取消，等待在途初始化退出并逆序清理。重复调用返回同一任务。关闭后需新建宿主。 |

`EffectScope` 也可单独使用，调用 `cancel()` 通知取消，调用 `close()` 同时触发取消并按注册逆序逐项等待清理。单项清理失败会记入返回的错误数组。

## 适用范围与许可

参考 [Cordis 4.0.0-rc.16](https://github.com/cordiverse/cordis/tree/8dece7f6eaa8ee464ac62a2982476056f635cecf) 的插件与作用域思想，采用显式键、显式依赖、同步通知和异步释放。此实现没有 npm 插件兼容层、动态脚本加载或权限沙箱。只挂载经过审查的可信代码。重建旧定义无法撤销外部副作用，也不会还原未持久化的内存状态。

许可见 [MIT LICENSE](./LICENSE)。
