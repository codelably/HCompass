# HCompass 2.1

- 新增可独立接入的 Kits 目录，首个能力库 [HCastHub](kits/hcasthub/README.md) 1.0.0 支持单路屏幕镜像和伴音。
- 脚手架检查支持本地 HAR 和 Native 类型声明包。

# HCompass 2.0.0

本次大版本合并五个阶段的改动。示例应用版本为 2.0.0，核心模块 di、navigation 和 module 同步升级。其余包独立维护版本。

| 方向 | 交付内容 |
| --- | --- |
| 功能包 | 五个示例只保留实际使用的钩子和字段。创建服务或路由包时自动接入标准入口 |
| 生命周期 | 拓扑检查、共享启动任务、失败回滚、销毁后失效、逆序清理、首页等待 |
| 多入口 | ModuleHost 独立容器、路由表、守卫与清理。提供 entry 和 second 联合示例 |
| 工程裁剪 | minimal、multi、full、no-demo 模板，检查本地依赖闭包，固定 API 23 示例依赖 |
| 开发体验 | 启动诊断、服务和路由冲突提示、生成器、Hypium 与 Node 回归、AI 开发向导 |

## 迁移注意事项

- 旧 FeatureModule、BaseModule、ModuleMetadata 仍导出。直接读取五个示例类的 moduleName 或 version 的调用需调整。展示名使用 UI 资源，版本使用包清单。
- 首次 bootstrap 后不能追加模块，调用方必须等待启动完成。失败后保存诊断并销毁宿主，再用新实例重试。销毁顺序为实际初始化顺序的逆序。
- ModuleHost 默认严格。旧注册器保留兼容模式。使用实例路由表时页面也要读取该实例，避免从静态 RouteBuild 查找。
- 清理嵌套安装副本后先运行 ohpm install --all。API 23 工程锁定 IBest UI 1.1.1 和 ORM 2.0.3。
- Windows 开发签名可使用 tools/build.ps1。外部目录需提供 OpenHarmony.p12、OpenHarmonyApplication.pem、UnsgnedReleasedProfileTemplate.json 与含 KeystorePassword、KeyPassword 的 signing.local.json。签名脚本按当前包名生成普通应用 Profile，校验后输出至 .hcompass/signed/。这一流程仅用于兼容该签名的测试环境。IDE 签名仍独立配置。
