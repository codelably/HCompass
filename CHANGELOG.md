# HCompass 2.2.0（候选版本）

## 版本概览

- **HCompass Framework** 保留四种通用模板，新增 `harness` 和 `harness-agent` 两个独立入口。新工程使用自己的应用标识和初始版本，按所选模板保留本地依赖映射。
- **HCompass Kits** 新增 [Cordis](kits/cordis/CHANGELOG.md)、[Harness LLM](kits/harness-llm/CHANGELOG.md)、[Harness](kits/harness/CHANGELOG.md)、[Harness UI](kits/harness-ui/CHANGELOG.md) 和 [Harness Computer](kits/harness-computer/CHANGELOG.md)。HCastHub 保持 1.0.0。具体 HAR 版本及上架顺序见[发布检查](RELEASE.md)。
- **HCompass Harness** 提供鸿蒙原生智能体工作台。首次使用时引导配置模型，默认隐藏本地演示。支持从文件和会话提取资料、分解任务、审批工具、委派复核、恢复任务及连接工作站。
- 鸿蒙 PC 的「电脑使用」支持按任务共享主屏、局部放大、跨窗口查找、自动纠错和从应用中心当前页启动应用。手机和平板继续使用普通图文附件。
- 三个产品共用[文档站](https://hcompass.codelably.com/)，补充独立接入、权限说明、双端截图及演示视频。

## 工作台与开发接口明细

- Harness HAR 新增摘要要点绑定、文字核对和人工修订接口。工作台支持定位原文、提示疑似冲突和保留草稿，修订版本可独立恢复。
- 支持分段整理长会话、合并交接摘要、按事件序号回看依据和对照版本。恢复旧版本或原始对话时保留后续消息。分段处理不开放工具，失败或取消时沿用原版本。
- 新增本轮上下文预览，支持按来源估算输入、检索带入的历史、单轮停用工具或历史，优先为交接摘要保留空间。普通文本请求超过本地估算上限时在调用模型前拦截。
- 支持跨会话引用已选交付、保存项目资料组和草稿、核对来源变化。文件检索和 MCP 长结果可逐次授权保留并分段引用。
- 新增任务执行树。动态规划、目标验收和批次委派可从已完成步骤创建分支，选择模型和策略，核对用量、终稿与验收依据，再选定交付。
- 新增同一修复检查点的双方案并行生成、独立送验、用量对比和整组合并。可回看最近五组记录并撤销本轮修订。
- 支持分角色模型和副本权限、会审绑定变更集、暂停恢复、执行时间线、跨轮对比和一次性修订建议。
- 新增并行会审、角色追问、请求预算、多文件三方合并、隔离失败复跑和工作站 HTTPS 预检。
- 新增按诊断定位源码、授权上下文、跨片段修复、草稿追问与三方合并导出。
- 新增单测与 ArkTS 构建诊断提取、修复建议预览恢复、逐文件审批、按轮回退和同一 Git 基线复验。
- 支持按步骤授权只读副本、引用其他任务交付、重排分支统计及重复终稿检测。开发机可在独立 Git 工作树运行已审阅变更的测试和构建，设备支持关联回执、生成排查草稿。
- 新增动态规划预览、请求与 Token 预算、逐项引文验收和根据反馈重排。工作站支持 Git 版本采样、指定文件摘要核对与手动暂存变更集。
- 新增可选的必含词检查与自动补写、任务执行记录、副本版本与工作站回执关联、基于草稿的记忆推荐和变更集导入。
- 新增本地记忆建议、分类记忆库和历史 Token 估算预算。工作台可按验收条件并行分析与起草，自动复核、修订并恢复中断步骤。
- 新增副本 JSON 格式、合并冲突标记和待办行检查，支持手动和预约执行。
- 新增持久化任务队列、前台到期执行和可选系统提醒。工作站支持按请求标识去重、取消排队、查询编号与追踪产物。
- 开发者工作区可保存 JSON 变更集，按完整文本摘要核对原目录并定位冲突。
- 新增开发者工作区，支持目录与多文件导入、跨文件检索、批量差异审阅、冲突检测及整组撤销。
- 新增可选工作站 MCP 服务，按配置开放 Git 状态统计、工作台单测和 Release HAR 构建。

- 工作台新增 @ 引用入口，支持从本地文件、记忆和会话消息选择摘录，发送前核对出处与目标模型。

- 工作台新增任务进度和中断恢复，按会话记录最近十组委派，支持确认后继续未完成步骤和结果加入草稿。
- 统一 Framework、Kits 与 Harness 文档入口，保留旧地址，补充手机与笔记本操作截图并更新品牌图标。

- 新增精确编辑与十次回退、DOCX 正文提取、按系统能力提取 PDF、单轮图文输入、会话目标、正文搜索、自动摘要、用户追问和有依赖的并行子任务。Microsoft Learn 示例扩展到正文读取和代码检索。
- 工作台新增会话文件、只读命令、独立分析和复核、主动摘要、工作区记忆、Token 用量与 Markdown 表格预览。支持有限 SSE 响应与 Microsoft Learn 检索示例。
- 工作台可选用系统关键资产保存模型配置，新增设备直连验证、历史摘录、跨服务发送确认、模型行动计划、远程 MCP 参数预览和结果核对。
- 新增独立的 `harness-agent` API 24 模板，支持 AgentCard、开发配对、本地笔记任务和撤权。新增可选的 DeepSeek 真实模型测试。
- 新增 [Harness 扩展管理](packages/harness-workbench/README.md)，支持声明式 Skill 和 Workflow、本地原生 HAR 登记、签名目录刷新与远程 MCP 手动调用。
- 新增 [Harness UI](kits/harness-ui/README.md)、[工作台](packages/harness-workbench/README.md) 和可选的 `harness` 模板。支持响应式会话、工具审批、模型服务设置和本地待办。

- 新增 [Cordis 插件内核](kits/cordis/README.md) 开发者预览，支持依赖解析、服务注入、事件订阅、插件替换与异步清理。
- 新增 [Harness 智能体运行时](kits/harness/README.md) 和可独立使用的 [Harness LLM](kits/harness-llm/README.md)，支持本地回放、四种模型协议、流式工具提议、编辑审批和持久化恢复。
- 生成工程时移除仅在开发仓可用的 Kits 本地依赖映射。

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
