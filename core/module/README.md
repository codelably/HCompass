# 功能模块与启动诊断

一个入口只需要一个 `ModuleHost`。它持有独立的 `ServiceContainer`、`ScopedRouteRegistry` 和 `ModuleRegistry`。下面的例子不使用导航，可以放进独立宿主的启动方法。

```typescript
import { Container } from '@core/di';
import { FeatureModule, ModuleHost } from '@core/module';

class OrderModule implements FeatureModule {
  readonly moduleId: string = 'order';

  registerServices(container: Container): void {
    container.register<string>('order.title', () => '订单');
  }
}

async function start(host: ModuleHost): Promise<string> {
  host.registry.register(new OrderModule());
  await host.registry.bootstrap();
  return host.container.resolve<string>('order.title');
}
```

宿主创建时保存 `new ModuleHost()`，销毁时调用 `host.destroy()`。同一模块类可以为多个宿主分别实例化。不要把实例或容器缓存在跨窗口共用的静态变量里。

## 先决定需要哪些字段

| 字段 | 使用规则 |
| --- | --- |
| moduleId | 当前注册器内唯一的非空稳定标识。改名时同步依赖声明和状态查询 |
| dependencies | 可选。仅列出必须先完成初始化的模块 ID。没有时直接省略 |
| moduleName、version | 兼容旧代码的可选属性。展示名由 UI 管理，包版本维护在 oh-package.json5 |

例如个人资料由认证守卫保护，示例里的 user 保留 `readonly dependencies: string[] = ['auth']`。只有点击卡片才需要的可选模块，先用 `container.has(key)` 判断是否显示入口。包编译依赖仍在清单中声明。模块依赖只在当前注册器内排序，不跨 HAP 启动 Ability。

## 一次启动的顺序

1. 用 `register` 或 `registerAll` 显式装配。需要守卫时先调用 `host.bindNavigation(stack)`，将返回的服务与页面实际使用的栈绑定。同一宿主只绑定一次。
2. 调用 `bootstrap()` 立即关闭注册。先检查整张依赖图并排序，随后逐模块执行 `registerServices → registerRoutes → registerGuards → onInit`。无依赖约束的同级模块按注册顺序遍历。
3. 当前模块的 `onInit` 完成后才开始下一个模块。等待整次启动成功后再挂载依赖其他模块的首页。并发调用同一注册器的 `bootstrap()` 共享一次任务和结果。
4. 出错后逆序调用已经开始初始化的模块的 `onDestroy`，包括部分初始化的失败模块。尚未开始的模块不执行清理。宿主应读取诊断，调用 `host.destroy()`，重试时重新创建宿主和模块。
5. 正常销毁同样逆序释放。重复销毁不会重复调用钩子。仅销毁注册器无法清空外部注入的容器和路由表，使用 `ModuleHost` 时应销毁整个宿主。

### 异步任务

`destroy()` 无法强制停止业务 Promise。模块启动了订阅、计时器或网络请求时，在 `onDestroy` 取消，并在每个可能晚到的异步回调里检查有效性。

```typescript
async onInit(context: ModuleContext): Promise<void> {
  const result = await this.repository.load();
  if (context.isActive?.() === false) {
    return;
  }
  this.state.update(result);
}
```

## 定位失败

```typescript
try {
  await host.registry.bootstrap();
} catch (error) {
  for (const item of host.registry.getDiagnostics()) {
    if (item.state === ModuleState.FAILED) {
      console.error(item.moduleId, item.phase, item.elapsedMs, item.error);
    }
  }
  host.destroy();
}
```

从 `@core/module` 导入 `ModuleState`。快照记录各模块最近一次启动状态和阶段，耗时单位为毫秒，依赖检查阶段尚未执行初始化，耗时为零。销毁后清空记录。生产日志避免输出用户数据和凭据。

| 现象 | 排查位置 |
| --- | --- |
| Duplicate module / Empty moduleId | 核对宿主清单，注册阶段同步抛错，尚未进入启动任务 |
| Missing dependency / Circular dependency | 按错误给出的依赖链调整装配。不要用修改注册顺序掩盖环 |
| Duplicate service / Duplicate route | 查找同一宿主内重复的 Key 或路由名。子容器可以覆盖父容器 |
| Missing NavigationService | 在启动前创建导航栈并绑定。纯服务包不要生成空守卫 |
| Module registration closed | 把注册移至首次启动之前。动态热插拔不在本版本范围内 |

## 兼容模式

`new ModuleHost()` 默认严格。用 `new ModuleHost(false)` 可暂时允许重复模块保留首个、重复服务和路由覆盖、缺依赖或缺导航服务时记日志继续。循环依赖、空 ID、启动后追加和销毁后重启始终拒绝。

直接使用 `new ModuleRegistry()` 仍默认使用全局容器和静态路由表。传入 `strict: true` 只约束注册器本身。服务与路由冲突检查取决于注入的容器和路由表。新项目推荐直接使用宿主。
