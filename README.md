<p align="center">
  <a href="https://gitcode.com/codelably/HCompass"><img alt="GitCode Star" src="https://gitcode.com/codelably/HCompass/star/new_badge.svg"></a>
</p>

<p align="center">
  <img alt="HCompass" src="assets/images/hcompass.svg" width="350">
</p>

<p align="center"><strong>用 ArkTS 和 ArkUI 构建鸿蒙应用，按需接入原生能力与智能体。</strong></p>

<p align="center">
  <a href="https://hcompass.codelably.com/">开发文档</a> ·
  <a href="https://hcompass.codelably.com/harness/#宣传视频">产品演示</a> ·
  <a href="CHANGELOG.md">版本记录</a> ·
  <a href="https://github.com/codelably/HCompass">GitHub</a> ·
  <a href="https://atomgit.com/codelably/HCompass">AtomGit</a>
</p>

## 从构建鸿蒙应用，到接入智能体。

| 产品 | 说明 | 第一步 |
| --- | --- | --- |
| [HCompass Framework](https://hcompass.codelably.com/framework/) | 模块化应用开发框架 | [创建一个最小工程](#framework) |
| [HCompass Kits](https://hcompass.codelably.com/kits/) | 独立能力库 | [选择独立 HAR](#kits) |
| [HCompass Harness](https://hcompass.codelably.com/harness/) | 鸿蒙原生智能体工作台 | [运行工作台](#harness) |

**2.2 版本重点**　新增原生智能体工作台、五个可分别接入的 HAR 和两个工作台模板。鸿蒙 PC 支持「电脑使用」，可以从应用中心打开应用并在目标窗口中查找内容。[查看版本说明](CHANGELOG.md)

<a id="framework"></a>
## HCompass Framework

从一个入口、一个业务包开始。框架提供模块生命周期、依赖注入、页面路由、网络请求、数据存储、设计系统和 IBest-UI V2 组件。可以按业务增加功能包，也可以生成双 HAP 工程。

准备 Node.js 24 和支持 HarmonyOS API 23 的 DevEco Studio 或命令行工具。在源码仓库中选择一个新目录生成项目。

```sh
git clone https://github.com/codelably/HCompass.git
cd HCompass
node tools/hcompass.cjs init ../Shop minimal com.example.shop
cd ../Shop
node tools/hcompass.cjs add order service
node tools/hcompass.cjs add report route
node tools/hcompass.cjs check
ohpm install --all
hvigorw -p product=default assembleHap
```

用 DevEco Studio 打开生成的工程，按实际包名配置本机签名。生成器不会复制仓库的签名材料和本机 SDK 配置。

| 模板 | 适用场景 | 默认包含的 Kit |
| --- | --- | --- |
| `minimal` | 从最小单入口工程开始 | 无 |
| `multi` | 双 HAP，分别管理入口和模块宿主 | 无 |
| `full` | 运行完整业务示例 | 无 |
| `no-demo` | 保留应用结构，移除演示功能包 | 无 |
| `harness` | 独立智能体工作台，API 23 | 五个智能体相关 Kit |
| `harness-agent` | 工作台和系统智能体入口，API 24 | 五个智能体相关 Kit |

入口 `entry/` 创建 `ModuleHost`，业务功能放入 `packages/`，跨包契约放入 `shared/`，通用基础能力位于 `core/`。`FeatureModule` 只要求稳定的 `moduleId`。存在启动顺序要求时再声明 `dependencies`。

[快速开始](https://hcompass.codelably.com/framework/intro/quick-start.html) · [工程模板](https://hcompass.codelably.com/framework/intro/scaffold.html) · [模块启动与诊断](core/module/README.md) · [架构图](assets/images/framework-structure.svg) · [手机端预览](assets/images/preview/mobile.png)

<a id="kits"></a>
## HCompass Kits

已有 Stage 工程可以直接使用 `kits/` 里的 HAR。按需引入依赖，应用的页面和路由可以继续沿用原有实现。

| 能力库 | OHPM 包名 | 用途 |
| --- | --- | --- |
| [HCastHub](kits/hcasthub/README.md) | `@codelably/hcasthub` | 接收局域网屏幕镜像和伴音，支持 ARM64 |
| [Cordis](kits/cordis/README.md) | `@codelably/cordis` | 管理插件启停、依赖、事件和资源清理 |
| [Harness LLM](kits/harness-llm/README.md) | `@codelably/harness-llm` | 用四种协议发起流式对话、图文请求和工具调用提议 |
| [Harness](kits/harness/README.md) | `@codelably/harness` | 管理会话、工具审批、执行预算和中断恢复 |
| [Harness UI](kits/harness-ui/README.md) | `@codelably/harness-ui` | 复用会话、输入栏、代码块和审批组件 |
| [Harness Computer](kits/harness-computer/README.md) | `@codelably/harness-computer` | 在鸿蒙 PC 上规划任务、管理日程、切换应用和操作可见窗口 |

每个库的 README 都列出了接入方法、依赖和示例。只需要模型调用时，单独使用 Harness LLM 即可。

<a id="harness"></a>
## HCompass Harness

在手机上整理会议记录、审阅待办，在鸿蒙 PC 上查找资料、核对文件变更、运行授权的工作站任务。无需工作台账号，首次打开会引导配置模型。应用通过系统文件选择器访问用户选择的文件，可选用鸿蒙关键资产服务保存模型密钥。

从 **HCompass 源码根目录** 生成工作台。

```sh
node tools/hcompass.cjs init ../HarnessApp harness com.example.harnessapp
cd ../HarnessApp
ohpm install --all
node tools/hcompass.cjs check
```

在 DevEco Studio 中运行 `entry`。需要 API 24 系统智能体入口时，在源码根目录使用 `node tools/hcompass.cjs init ../AgentApp harness-agent com.example.agentapp`。[系统入口示例](https://hcompass.codelably.com/harness/agent.html)当前用于本地笔记整理。

- **鸿蒙原生工作台**用 ArkTS 和 ArkUI 实现，无需捆绑 Electron。独立模板在 API 23 下的 Release 未签名 entry HAP 实测为 **5,212,347 字节，约 5.21 MB**。[复测方法与范围](packages/harness-workbench/README.md#复测工作台包体)
- **电脑使用**支持根据目标调用系统日历、观察主屏、填写普通字段、[从应用中心打开应用](https://hcompass.codelably.com/harness/workbench.html#应用中心)和[跨窗口查找](https://hcompass.codelably.com/harness/workbench.html#自动选窗)。打开开关时申请共享主屏，同一前台会话和模型可连续使用。可随时停止任务，关闭开关结束共享。应用中心暂只识别当前可见页。手机和平板保留普通图文对话。
- **扩展与工具**可以通过 Skill、Workflow、原生 HAR 和 MCP 接入。依赖桌面程序或命令的插件需要匹配的运行环境，可将测试与构建交给已授权的工作站。[插件运行条件](https://hcompass.codelably.com/harness/plugins.html#插件运行条件)
- **嵌入已有应用**时，可只接入[智能体运行时](kits/harness/README.md)，或注册[工作台功能包](packages/harness-workbench/README.md)。

[首次使用](https://hcompass.codelably.com/harness/workbench.html) · [配置模型](https://hcompass.codelably.com/harness/llm.html) · [项目工作区](https://hcompass.codelably.com/harness/project.html) · [任务恢复](https://hcompass.codelably.com/harness/jobs.html) · [工作站](https://hcompass.codelably.com/harness/workstation.html)

## 构建与贡献

在源码根目录执行以下命令。原生库需要与 SDK 匹配的 Native 工具链。完整回归涉及本机 SDK 和工作站依赖，具体要求见[发布检查](RELEASE.md)。

```sh
node tools/hcompass.cjs check
node scripts/check-kits.cjs
node --test tests/*.test.cjs
ohpm install --all
hvigorw --mode module -p module=module@default -p product=default test
hvigorw --mode module -p module=entry@default -p product=default default@PackingCheck
```

Windows PowerShell 7 可使用 [tools/build.ps1](tools/build.ps1) 检查并打包。文档站由[独立仓库](https://github.com/codelably/hcompass-docs)维护。欢迎提交 Issue 和 Pull Request，请附复现步骤、SDK 版本和设备类型。

## 许可证

框架及五个智能体相关 Kit 采用 [MIT](LICENSE) 许可。HCastHub 独立采用 [GPL-3.0](kits/hcasthub/LICENSE)，请阅读[第三方组件及许可说明](kits/hcasthub/licenses/NOTICE.md)。
