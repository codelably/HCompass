# HCompass Harness · 鸿蒙原生智能体工作台

在手机上选取文件、核对待办，在鸿蒙电脑上分栏查看会话和任务。工作台使用 ArkTS 和 ArkUI，无需捆绑 Electron。**独立模板的 Release 未签名 HAP 实测约 5.21 MB**，[查看测量方法](#复测工作台包体)。

`@package/harness-workbench` 是 HCompass 的可选业务包，组装 Cordis、Harness、Harness LLM、Harness UI 和 [Harness Computer](../../kits/harness-computer/README.md)。首次启动时跟随引导配置模型。选择记住密钥时，工作台调用[系统关键资产服务](src/main/ets/ModelVault.ets)。导入项目时，通过[系统文件选择器](src/main/ets/ProjectPicker.ets)选定目录。

工作台的会话交互参考 [DeepSeek Harness 使用指南](https://github.com/deepseek-ai/deepseek-harness/blob/master/docs/user/guide/index.md)，模型设置参考 [上游服务配置](https://github.com/deepseek-ai/deepseek-harness/blob/master/docs/user/guide/providers.md)。

### 桌面插件在鸿蒙上能用吗？

要看它依赖什么。参考 DeepSeek Harness 的交互和扩展设计，不代表兼容其整个插件市场。为 Windows、Linux 或 macOS 编写的扩展若要求特定命令、原生二进制或系统接口，缺少相应环境就可能无法执行。工作台不在设备上直接加载任意桌面插件代码。

| 想完成的任务 | 适合的接入方式 |
| --- | --- |
| 从笔记中提取行动项 | 把整理规则写成受支持的 Skill，发送给当前模型。若要按固定步骤去重并保存待办，使用 Workflow 并确认保存 |
| 复用鸿蒙系统能力 | 由宿主审核 ArkTS 实现，登记原生 HAR 并重新构建 |
| 在已有工具链上执行项目测试 | 在开发机配置工作站，按授权调用预设任务并查看结果。工作站不会自动接管桌面插件 |

[观看工作台演示](https://hcompass.codelably.com/harness/#宣传视频) · [扩展适配指南](https://hcompass.codelably.com/harness/plugins.html#插件运行条件) · [工作站接入](https://hcompass.codelably.com/harness/workstation.html)

## 工作区导航

输入 / 选择操作，使用 @关键词 查找引用。点击 + 后可在文件、记忆、上下文与子任务间切换。会话内通过对话和轨迹切换查看回复与工具调用。详见[界面与交互](https://hcompass.codelably.com/harness/interaction.html)。

## 项目空间与消息检索

侧栏的[项目空间](https://hcompass.codelably.com/harness/project.html#项目空间)支持新建、切换、修改相对根目录和映射宿主登记的工作站。工作台启动后先回到默认工作区。新项目分别保存模型、记忆、会话和任务。清单可导出为 JSON，导入时只恢复名称与相对目录，请重新配置服务和导入文件。

在项目内打开[项目指令](https://hcompass.codelably.com/harness/context.html#项目指令)，核对当前会话中的 AGENTS.md、预计 Token 和排除项后加入本轮。[消息检索](https://hcompass.codelably.com/harness/interaction.html#消息定位)可定位原文、关联空白子会话、选择并保存 Markdown。首次检索会在本机分批建立索引，删除会话时一并清理。

## 通用智能体

在侧栏选择「智能体」或输入 `/agents`。任务、团队、技能、预设和服务共用当前会话，支持手机独立页面与桌面分栏。应用离开前台时中断独立任务并撤销临时授权。模型默认没有新增工具的调用权限。

传入 `services: McpEndpoint[]` 增加服务。内置 Microsoft Learn 连接需用户主动发起，搜索后可读取指定网页或把来源添加到草稿。原有单服务入口继续支持。宿主控制目录、工具契约和凭据。详见[智能体工作台](https://hcompass.codelably.com/harness/agent-center.html)和[独立 HAR 与 SDK](https://hcompass.codelably.com/harness/agent-host.html)。

## 运行独立工作台

在完整 HCompass 工程根目录执行以下命令。目标目录需为新目录。

```sh
node tools/hcompass.cjs init ../HarnessApp harness com.example.harnessapp
cd ../HarnessApp
ohpm install --all
node tools/hcompass.cjs check
```

用 DevEco Studio 打开新工程，选择 entry 运行。五个 Harness 相关 Kit 直接使用本地模块，IBest-UI V2 及工程已有公共依赖由 OHPM 安装。模板不复制签名、密钥、构建目录或 HCastHub。普通 minimal、multi、full 和 no-demo 模板不引入这些功能。

### 复测工作台包体

在上一步新建的 `HarnessApp` 中，使用 HarmonyOS 6.1.0（API 23）工具链，保留模板默认依赖，不配置签名。执行以下命令。

```sh
hvigorw --mode module -p module=entry@default -p product=default -p buildMode=release assembleHap
node -p "require('node:fs').statSync('entry/build/default/outputs/default/entry-default-unsigned.hap').size"
```

本次测得 **5,212,347 字节**，按每 MB 一百万字节折算约 5.21 MB。该数值仅对应这次独立工作台的 entry HAP，不代表单个 HAR、签名后的分发包或安装后的磁盘占用。依赖、功能和资源变化都会影响结果。

## 扩展管理

从侧栏进入「插件」，安装并启用笔记整理 Skill 或会议行动清单 Workflow。选中“使用”后回到对话，输入内容并发送。离线演练可在开发宿主中[启用本地演示](#开发时启用本地演示)。详情见[扩展开发](https://hcompass.codelably.com/harness/plugins.html)。

打开[运行检查](https://hcompass.codelably.com/harness/plugins.html#运行检查)，可在发送前核对执行位置、工作区授权、会话限制和已连接的服务。检查只读取本机状态。通过 `HarnessWorkbench({ requiredNative: ['example.text'] })` 指定希望检查的 Cordis 插件 ID，无需为检查打包示例代码。复制摘要只输出时间、版本和分类计数。

工作区授权及修订号在同一个数据库事务内保存。其他窗口变更后，旧窗口不能覆盖新授权或用旧审批执行。点「重新检查」重新读取本地目录，新版本需要重新选择。

## 在线模型与多步任务

[接入和验证教程](https://hcompass.codelably.com/harness/tasks.html) 介绍关键资产、跨模型确认、历史摘录、行动计划以及远程操作对账。

## 首次配置模型

工作台读取当前工作区的主模型配置。没有配置时直接打开「配置模型」，用 [IBestGuide](https://ibestui-v2.ibestservices.com/components/guide/) 引导填写参数。已保存可用配置时直接进入会话，不会自动测试连接。设备未解锁等原因导致读取失败时，先解锁设备，再点「重新读取本机配置」。

1. 选择提供 API Key 的服务商。使用「自定义」时，选择兼容的请求协议并填写 HTTPS API 根地址。
2. 输入 API Key 和模型 ID。可选的「获取模型」和「测试连接」会访问所选服务，测试可能计费。
3. 默认只在本次使用凭据。打开「在本机记住模型和密钥」后，应用通过系统关键资产服务保存配置。点「使用此模型并新建会话」进入工作台。保存配置不会自动发出对话请求。

点「跳过」直接填写表单。尚未输入密钥时，可点「查看引导」重看步骤。返回首页后，点「配置模型」可以重新进入设置。模型配置完成后，新会话首页保留标志、问候语与输入框，可直接写下任务。

## 在鸿蒙 PC 使用主屏

普通工作台与系统智能体模板都默认集成 [Harness Computer](../../kits/harness-computer/README.md#按任务使用主屏)。连接支持图片输入的模型后，在会话里打开「电脑使用」，直接输入「用日历应用看看本周五是几号」或「用浏览器打开华为官网」。系统日历和浏览器无需安装扩展。

请先隐藏敏感窗口。核对接收方和目标，授权本次任务，再允许系统共享主屏。模型按需获取当前画面，工作台按批准的范围打开目标并复核结果，最终在对话里保留问题和文字答案。任务期间可点「停止并接管」。另可试用[工具栏点击](../../kits/harness-computer/README.md#toolbar-click)。在已打开的系统日历切换月、周视图，或在浏览器的新标签页上再建一个空白标签。操作前核对红圈，点击后自动回读。

应用未启动或被其他窗口遮挡时，可直接输入「打开浏览器」或「切换到文件管理」。工作台会从[应用中心](../../kits/harness-computer/README.md#app-center)当前页按完整名称查找，启动时图像留在本机。也可以一次说出应用名和查找目标，例如「打开城市导览，查找参观时间」。请替换为实际应用名。核对窗口后，只有查找内容所需的窗口和控件裁图会发给模型。

要比较两处内容，把两个窗口放到主屏上，输入「对比上下两个窗口中的活动时间和集合地点」。模型可自行选择放大区域，使用同一帧的局部图核对。刷新画面时清空上一帧读数。整个任务最多取 5 帧，含裁图最多发送 8 张，限时 2 分钟。

可以省略应用名，例如「帮我找到集合地点」或「分别查找活动时间和集合地点」。[自动选窗](../../kits/harness-computer/README.md#window-selection)需要发送整张主屏来选择窗口，随后只在一到两个选定窗口内导航。两个窗口共用一次任务授权。

如需限定范围，输入「在阅读手记中找到第二章的简介」。请把阅读手记换成实际窗口标题。点「授权自动查找」后，模型根据窗口画面决定是否先进入目录、切换栏目、展开内容或滚动。任务可自动纠错，中间无需逐步审批。请参阅[自动查找与授权](../../kits/harness-computer/README.md#window-search)。

也可以直接[指定可见窗口和文字控件](../../kits/harness-computer/README.md#window-flow)。例如输入「在阅读手记中点击第二章，再向下滚动」，把示例名称换为实际窗口和控件。一次最多三步，每步均需核对落点并确认。点击会向模型发送该窗口的完整可见裁图，纯滚动的画面留在本机。暂不支持跨应用键入。

## 开发时启用本地演示

普通宿主默认关闭本地演示。需要复现教程中的离线场景时，在开发版入口显式传入 `enableDemo: true`。建议使用单独的测试工作区，避免示例记录进入常用会话。

```ts
HarnessWorkbench({ workspace: 'demo', enableDemo: true })
```

如果测试工作区已有模型配置，仍会优先恢复它。开发版可通过「模型与工具 → 模型服务 → 使用本地演示」切换。发布时移除该参数。关闭演示不会自动删除已有会话。

## 体验会议待办

1. 在开发版启用本地演示后，手动输入“提取待办：整理会议纪要；通知参会人”并发送。演示模式按换行、分号和句号分段。在线模型需要支持并选择调用待办工具，结果可能有所不同。
2. 可直接拒绝，也可编辑后点击“复核修改”。修改会生成新的审批请求。只有点“确认保存”才写入本地数据库。审批在 60 秒后失效。停止或切到后台会取消当前操作。
3. 点会话顶部的「管理待办」勾选进度。点「整理清单 → 预览差异」确认新增和移除的项目。同名待办保留完成状态，清单在其他窗口被改动后需要[重新预览](https://hcompass.codelably.com/harness/jobs.html#待办进度)。窗口宽度达到 740 vp 时保留会话侧栏，达到 1060 vp 且存在待办时展开右侧结果栏。
4. 从会话列表搜索、切换或删除记录。确认删除会同时删除该会话的日志和待办。在执行中先停止任务再切换会话。重启会恢复最近一次已发送的会话。
5. 在“模型与工具 → 工具授权”中切换会议助手。在“模型服务”中选择预设或自定义 HTTPS 网关。默认只在本次使用凭据。可选择通过系统关键资产服务记住模型和密钥。重启恢复已保存的配置。普通宿主没有可用配置时会提示连接模型。

测试连接会发出一条可能计费的模型请求。使用在线服务会传输输入、已选会话的历史、工具定义和工具结果。请先确认地址、共享范围和权限。只支持文本的模型请关闭工具调用。本地写入和模型建议的 MCP 调用分别审批，不能代替向模型发送数据前的用户授权。

## 嵌入已有 HCompass 工程

引入 `@package/harness-workbench` 本地模块，按模板保留五个 Kit 和本地 overrides。在应用启动时注册 `new HarnessWorkbenchModule()`，路由名为 `harness/workbench`。也可以在已有页面中直接放置组件。

```ts
import { HarnessWorkbench } from '@package/harness-workbench';

@Entry
@ComponentV2
struct WorkbenchPage {
  @Local active: boolean = true;
  onPageShow(): void { this.active = true; }
  onPageHide(): void { this.active = false; }
  build() {
    Column() {
      HarnessWorkbench({ account: 'local', workspace: 'personal', visiblePage: this.active })
    }.width('100%').height('100%')
  }
}
```

工作台无须登录。宿主可通过 account 和 workspace 指定本地分区与工作区。NavDestination 容器还应把可见状态同步给 visiblePage。每个工作区使用一个活动控制器，避免多个窗口同时恢复同一份未完成任务。宿主使用在线模型时需在模块清单里声明 `ohos.permission.INTERNET`。

当前工作台用关系型数据库保存输入、最终答复、审批结果和已确认事项。演示工具用操作编号去重，进程中断后按本地事务核对。接入远程写入工具时需改用服务端对账。图片接入取决于模型能力，扩展目录由宿主提供。


## 可选工具

从“文件与记忆”启用按会话隔离的文本文件和只读命令，在线模式可另行启用独立复核。所有调用逐次审批。发送 `/summary` 生成无工具的交接摘要。工作台模板启用可选 Microsoft Learn 示例，组件默认关闭。详见[使用说明](https://hcompass.codelably.com/harness/files.html)。


## 任务协作与附件

支持 `edit_file` 精确替换及最近十次变更回退、`ask_user` 追问与 `delegate_tasks` 批次委派。工作区可提取 DOCX 正文，PDF 需系统提供 PDF Kit。在线模型支持单轮 PNG/JPEG 输入，须核对服务能力。使用说明见[文件、附件与命令](https://hcompass.codelably.com/harness/files.html)。

## 本机文件交付

「文件与记忆」可在未开启模型文件工具时定位 CSV 单元格、提取页和文本段。选择「引用此段」只附上所见摘录。单文件导入按来源和内容识别重复副本，重名而内容不同时自动编号。解除原件关联会使旧引用失效。

在副本中「核对原件」时重新选择文件，版本一致并确认后才写回。可将最近回答保存为 Markdown，另存新文件或打开系统分享面板。每份副本最多保留 12 条[交付记录](https://hcompass.codelably.com/harness/files.html#本机交付)。分享记录只表明面板已打开。仅当次授权的[工具长结果](https://hcompass.codelably.com/harness/references.html#长结果)分段保存 7 天，每会话最多 8 份，每份最多 262144 个 UTF-16 码元。

## 任务进度与恢复

动态规划可以给一个步骤指定已保存的角色模型。审批前核对服务地址、依赖、文件授权和预算。中断后重新启用委派，成功分支会保留。若终稿缺少证据，在「任务进度 → 核对验收」中[退回一个步骤](https://hcompass.codelably.com/harness/planning.html#局部修订)。批准前可看哪些结果会复用、需要重跑哪些步骤，累计最多 8 次请求。修订不沿用旧的读取授权，所有条件都有终稿引文后才可人工确认。

在[任务执行树](https://hcompass.codelably.com/harness/planning.html#任务执行树与分支交付)里，从已完成步骤分支。可以更换策略或模型，复用先前结果，比较每个节点的新增请求、已上报用量与验收引文。每棵树可以选定一份交付，加入草稿后再决定是否发送。

在本地演示的「文件与记忆」中启用独立子任务，选择「演示发布检查」并发送。审批后可查看各步的进度、依赖和结果。中断后切回原模型并重新启用委派，确认继续时仅重试未完成步骤。每个会话在本机保留最近十组任务，删除会话时同步清除。详见[带截图的恢复示例](https://hcompass.codelably.com/harness/jobs.html)。

## 检索与引用资料

[摘要核对与人工修订](https://hcompass.codelably.com/harness/summaries.html#摘要核对与人工修订)可从原文标记关键表述，检查后续摘要中的遗漏或疑似冲突。自动压缩发现待核对项时保留草稿，暂停本轮后续发送。工作台仅负责本地保存和交互，通用能力可独立接入 HAR。

进入「文件与记忆 → [分段摘要与版本](https://hcompass.codelably.com/harness/summaries.html)」，核对原文和请求次数后分批生成交接摘要。版本可对照、回看依据或恢复。恢复不会删除后来的普通对话。在线模式可能发送被当前历史预算省略的消息，请先确认服务地址和内容。

从输入框下方打开[本轮上下文](https://hcompass.codelably.com/harness/context.html#本轮上下文与输入预算)，核对普通文本首个请求的草稿、目标、工具定义、引用和历史开销。支持单轮输入预算、关闭工具、搜索已纳入的历史和移除重复引用。应用后本轮跳过自动摘要，手动发送时重新计算预算。

点击输入框旁的 @，从当前会话文件、工作区记忆、历史消息、已选交付和本次保留的工具结果中选择最多四条摘录。可通过[项目资料组](https://hcompass.codelably.com/harness/references.html#项目资料组与任务续接)跨会话复用引用位置、核对来源变化，并按需保存和恢复草稿。提交时复核来源，在线发送需确认。参见[引用教程](https://hcompass.codelably.com/harness/references.html)。

## 开发者工作区

从「文件与记忆」进入工作区，选择目录或多选文件，按相对路径浏览本会话副本。启用文件工具后可审阅 `apply_patch` 提议并成组撤销、导出 JSON 变更集。在支持目录选择的设备上，可按完整文本摘要核对原目录。见[工作区教程](https://hcompass.codelably.com/harness/project.html)。可选的 [workstationEndpoint](https://hcompass.codelably.com/harness/workstation.html) 连接开发机上的预设任务，不自动上传会话副本。

多项目可向 `HarnessWorkbench` 传入 `projects: StationProject[]`，从「插件 → 项目工作站」选择工程、确认受控命令、查看分段日志、停止任务和监听授权文件。每个端点单独配置令牌，开发机通过 `node tools/harness-projects.cjs <projects.json>` 启动。详见[项目工作站接入与操作](https://hcompass.codelably.com/harness/project-station.html)。

开发机项目配置可增加 `typescript` 字段，指向可信的 TypeScript 编译器模块绝对路径。在「代码」中检查已授权源码、查找符号和复查单行修订。支持的项目还可[预览跨文件重命名](https://hcompass.codelably.com/harness/language.html#重命名预览)，源码保持不变。开发机可单独启动 [LSP stdio 服务](https://hcompass.codelably.com/harness/language.html#标准语言服务)，或通过 [VS Code 扩展](https://hcompass.codelably.com/harness/agent-host.html#vscode接入)连接本机对话宿主。详见[代码诊断与符号导航](https://hcompass.codelably.com/harness/language.html)。设置 `HCOMPASS_TYPESCRIPT` 后运行 `node --test tests/harness-language.test.cjs` 可验证真实语言服务。

在开发机配置可选的 `terminal` 和本地 node-pty 模块后，工作台支持[持久终端](https://hcompass.codelably.com/harness/terminal.html)、逐次确认输入与断线重连。将 `HCOMPASS_PTY` 设置为本机 node-pty 模块目录的绝对路径，执行 `node --test tests/harness-terminal.test.cjs` 可验收真实 PTY。

「命令」页区分[本机和工作站](https://hcompass.codelably.com/harness/project-station.html#执行位置)。本机 `run_command` 的 `runtime` 预设只读系统 API 版本与设备类型。工作站可在每条命令和终端上声明 `requires`，不满足时禁止启动。终端支持[人工接管和归还](https://hcompass.codelably.com/harness/terminal.html#人工接管)，接管使宿主等待中的输入审批失效。

Windows x64 项目工作站可通过 `isolation` 为可信 Node 脚本启用[临时副本、文件权限和资源限额](https://hcompass.codelably.com/harness/terminal.html#执行隔离与资源限额)。命令和终端共用策略，网络未隔离。执行 `node --test tests/harness-isolation.test.cjs` 验证，终端用例需配置 `HCOMPASS_PTY`。

## 任务队列

从侧栏打开[任务队列](https://hcompass.codelably.com/harness/jobs.html#任务队列与定时执行)，预约本机检查或在线模型分析。打开[按此间隔重复](https://hcompass.codelably.com/harness/jobs.html#周期任务)后，错过多次只需决定补跑一次或跳过，在线周期任务每次发送前都要确认。工作台仅在前台执行。单次预约可选系统提醒，需声明 `ohos.permission.PUBLISH_AGENT_REMINDER`，取得可用额度并允许通知。开发机任务通过工作站独立调度，支持[内网 HTTPS 连接、文件清单和断线恢复](https://hcompass.codelably.com/harness/workstation.html)。最近提交按会话和工作站地址保存，查询结果时可取消排队或请求在当前子进程结束后停止。

## 记忆与验收

「文件与记忆 → 记忆库」支持审核偏好、约束、决定和事实，在同一工作区按需引用，并调整历史预算。详见[记忆与上下文](https://hcompass.codelably.com/harness/context.html)。开启独立子任务后可从「任务进度」发起[四步目标验收](https://hcompass.codelably.com/harness/jobs.html)，复核和修订仅处理文本。工作区副本可立即或预约检查 JSON 格式、合并冲突标记和待办行。

## 自动修订与证据

[目标验收](https://hcompass.codelably.com/harness/planning.html#自动修订与验收证据)可以按必含词追加最多两次修订。执行记录展示步骤尝试、耗时和可用的 Token 上报，支持留存工作站回执和会话副本摘要。开发者工作区可以整组导入变更集，记忆推荐仍需手动选用。

[动态规划与逐项验收](https://hcompass.codelably.com/harness/planning.html)支持先审批计划，再按依赖执行文本任务、核对终稿引文和根据反馈重排。每轮最多 6 或 8 次模型请求。可选[工作站版本核对与变更集暂存](https://hcompass.codelably.com/harness/workstation.html)，仅人工可提交待审变更集。

[任务协作](https://hcompass.codelably.com/harness/roundtable.html#共享资料与任务结果)支持单步只读授权和引用已完成任务。开发机可在审阅后使用[独立 Git 工作树验证变更](https://hcompass.codelably.com/harness/delivery.html#从变更集到隔离验证)，设备按变更集 ID 查询结果。

[修复建议与多轮复验](https://hcompass.codelably.com/harness/repair.html)在独立的修复会话中生成片段修订。开发者按文件审阅和采用，仍基于原提交复验，最多三轮。离线体验可在空白会话打开文件工具，选择「工作区 → 准备修复示例」。

[源码定位与三方合并](https://hcompass.codelably.com/harness/repair.html#源码定位与三方合并)支持按行授权、跨片段修复、每轮最多三版草稿和多份文件换基线。外部文件由用户选取，合并变更集另存为 JSON。

[并行修复与方案对比](https://hcompass.codelably.com/harness/repair.html#并行修复与方案对比)支持从同一次失败生成两种修复。可为方案 B 启用复核模型，在原工作站分别验证，核对结果后整组合并到会话副本。

[并行会审与独立追问](https://hcompass.codelably.com/harness/roundtable.html)让分析员和复核员独立作答。支持给分析员和复核员分别授予一次只读权限、单独停止和追问，确认后才汇总。

[分角色模型与会审证据](https://hcompass.codelably.com/harness/roundtable.html#分角色模型与会审证据)支持独立模型配置、检查点恢复、执行时间线、变更集绑定和跨轮对比。修订后可为下一次复验授权生成一次待审建议。

## 会话管理与返回键

通过会话标题旁的更多按钮、长按或右键管理名称、分组和置顶。轨迹按轮展示执行结果、用量和相对耗时。输入区按光标位置识别命令，支持逐条移除引用。切换模型会开启新会话。

模板将 `HarnessWorkbench` 的 `bindBack` 回调接到页面 `onBackPress`，仅在宿主导航栈为空时调用。返回 true 表示工作台已关闭临时菜单、抽屉、轨迹或窄屏待办。

## 运行保护与请求恢复

在「模型与工具 → 运行保护」配置自动重试和上下文超限恢复。默认开启，两项均可能产生额外的模型请求。工作台只重试失败的那次模型请求，工具执行超时后必须先核对结果。使用本地演示即可测试等待、取消和恢复。详见[运行保护与请求恢复](https://hcompass.codelably.com/harness/permissions.html#运行保护与请求恢复)。

## 会话权限

点击输入框中的模型名，选「会话权限」，或进入「模型与工具 → 工具授权」。默认按工具策略逐次确认。「只读」仅提供副本查询工具，仍需审批。「会话读取授权」经单独确认后允许当前模型多次列出、读取、搜索现有及后续加入的副本。写入、命令、远程和委派调用仍需确认。

可在输入区上方撤销授权。切换会话、切换模型、关闭文件工具或应用转入后台也会撤销临时授权。预设仅控制当前会话中的模型工具，手动操作与独立任务遵循各自的权限检查。

[Agent 代码分析](https://hcompass.codelably.com/harness/language.html#模型辅助代码分析)使用同一项目配置。在「代码 → 授权分析」核对模型、项目版本和诊断行选项，为当前前台会话启用 `lsp` 诊断和符号导航。宿主需传递 `visiblePage` 的可见状态以便退到后台时撤权。默认不附加源码行，不授权执行或写入。

[从诊断到单行修复](https://hcompass.codelably.com/harness/line-repair.html)支持从对话或工作站定位诊断，逐次确认将要发送的原文行。建议请求不带历史和工具。审阅后由工作站在内存中复查，零错误时可确认导入会话副本，不覆盖同名文件。

[多文件联合修复](https://hcompass.codelably.com/harness/line-repair.html#多文件联合修复)允许一次选取 2 至 6 处不同源码行。更新并重启工作站后，项目清单通过 `batchPreview` 声明支持。工作台在用户确认后请求 `hcompass_language` 的 `previewBatch` 操作，不扩展模型的 `lsp` 权限。整组复查通过后再次确认才导入副本，同名或超出容量会回滚整组。

[工程变更交付](https://hcompass.codelably.com/harness/delivery.html)将最近一次导入的复查副本绑定到会话、工作站、工程版本和内容摘要。项目可选配置 `deliveryFiles` 开启手动暂存和回执查询。开发机通过 `tools/harness-review.cjs --root <绝对路径>` 审阅、拒绝、验证或写回，默认不开放远程写回。

[项目验证方案](https://hcompass.codelably.com/harness/pipeline.html)通过 `verification` 为不同项目登记 TAP 测试、可选安装和 HAR/HAP 构建。`--project <登记表> <id> check <HEAD>` 验证 Git 提交，`verify` 验证单独的变更集，写回必须核对对应方案的测试与构建回执。工作台在命令页展示基线状态。

[鸿蒙原生测试与失败定位](https://hcompass.codelably.com/harness/hypium.html)使用 `verification.hypium` 登记模块与本机工具链。开发机在隔离工作树中运行 Hvigor 本地测试或指定模拟器的设备测试。工作台核对授权文件摘要后定位首次失败行，用户可将该行加入对话草稿。

[用例历史与回归对比](https://hcompass.codelably.com/harness/hypium.html#用例历史与回归对比)按提交和验证方案保存原生用例结果。支持分页查看全部失败、逐项定位、跨页选择最多 6 项生成联合分析草稿。历史查询仅由工作台手动调用，保留开发机审批。

[从断言追踪被测实现](https://hcompass.codelably.com/harness/trace-repair.html)需要同时登记 Hypium 和 SDK 语言服务。清单通过 `trace` 声明支持。工作台手动调用 `hcompass_language` 的 `trace` 和 `previewMain` 操作，定位直接调用、预览断言和实现范围、逐行审阅并复查主源码。原生测试仍由开发机操作者批准。

[多断言联合修复](https://hcompass.codelably.com/harness/trace-repair.html#多断言联合修复)支持简单常量、同文件单返回值辅助函数和 2 至 6 条断言的联合追踪。工作站通过 `caseRepair` 声明支持。选中的断言按实现位置合并，预览确认后才请求模型。通过 `previewMainBatch` 在同一快照上复查授权主源码，保留人工审阅和原生复验。

[选择修复目标](https://hcompass.codelably.com/harness/trace-repair.html#选择修复目标)支持逐项选择候选函数、修改替换行和片段范围，排除不需要发送的用例。相同目标行取共同范围。核对后仍需显式确认发送，原生复验覆盖全部用例。

[工作站操作台](https://hcompass.codelably.com/harness/operators.html)通过 `HarnessWorkbench({ services })` 接入 `operatorEndpoint`。在「智能体 → 服务」连接后打开，选择已登记资源、核对参数并确认。可用能力由工作站配置决定，模型调用还需在当前会话授权连接器。
