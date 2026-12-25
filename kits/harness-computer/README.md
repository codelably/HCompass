# Harness Computer · 鸿蒙 PC 电脑使用

`@codelably/harness-computer` 是面向鸿蒙 PC 的独立 HAR。ArkTS 负责设备检查、画面处理和受控操作，C++ 接入 AVScreenCapture 和 Input Kit。依赖 [Harness LLM](https://hcompass.codelably.com/harness/llm.html)，可独立于完整工作台使用。

## 工作台集成范围

`harness` 和 `harness-agent` 默认包含本库。仅在具备系统取屏能力的鸿蒙 PC 会话输入区显示「电脑使用」。手机、平板保留普通图片附件。工作台要求当前主模型已确认支持图片，已验证官方 Chat Completions 的 `deepseek-flash`。

打开「电脑使用」后，输入框直接面向主屏。打开开关时立即申请主屏共享和窗口核对权限，授权成功后再发送任务。工作台按需取图，最终在会话里保留问题与文字结果。只有宿主传入 `pcTarget` 时，才会额外显示「操作控件」。

[使用指南](https://hcompass.codelably.com/kits/harness-computer.html) · [更新日志](./CHANGELOG.md) · [MIT 许可](./LICENSE)

## 通过 OHPM 接入

以下命令安装 1.0.0。若中心仓尚未提供该版本，可按下方步骤接入本地 HAR。已有 0.1.0 项目可参考兼容章节。

在使用该库的模块目录执行。使用源码或本地 HAR 时跳过此步。

```sh
ohpm install @codelably/harness-computer@1.0.0
ohpm install @codelably/harness-llm@1.0.0
```

## 独立接入

开发环境为 HarmonyOS 6.1.0（API 23），PC 交互已在 MateBook Pro API 24 模拟器上验证，尚未在实体鸿蒙 PC 上验证。库包含 `arm64-v8a` 和 `x86_64` 原生库。手机和平板应隐藏电脑使用入口。只使用工作台模板时无需重复配置。

### 本地 HAR

已有两个 HAR 时可直接复制。在 HCompass 源码仓根目录自行构建时执行以下命令。

```sh
ohpm install --all
hvigorw --mode module -p module=codelably_harness_llm@default -p product=default -p buildMode=release assembleHar
hvigorw --mode module -p module=codelably_harness_computer@default -p product=default -p buildMode=release assembleHar
```

从两个模块各自的 `build/default/outputs/default/` 复制 HAR 到宿主的 `entry/libs/`。在 `entry/oh-package.json5` 合并以下依赖。

```json5
{
  "dependencies": {
    "@codelably/harness-computer": "file:./libs/codelably_harness_computer.har",
    "@codelably/harness-llm": "file:./libs/codelably_harness_llm.har"
  }
}
```

在**工程根目录**的 `oh-package.json5` 中合并以下配置，使间接依赖使用同一份本地 HAR。执行 `ohpm install --all` 后同步工程。

```json5
{
  "overrides": {
    "@codelably/harness-llm": "file:./entry/libs/codelably_harness_llm.har"
  }
}
```

### 源码联调

若直接使用模块源码，保留两个 Kit 的 `src/` 和构建文件，将它们登记到工程。在模块依赖中指向相应源码目录，根工程的 `overrides` 也改用 `"@codelably/harness-llm": "file:./kits/harness-llm"`。HCompass 已提供此映射。需要 Native SDK 构建 `libhcwindow.so`。

### 权限与数据

仅调用在线模型时需要由宿主声明 `ohos.permission.INTERNET` 并提供凭据。对其他应用的窗口进行核对、导航及从应用中心启动时，宿主还需声明下文的 `ohos.permission.CUSTOM_SCREEN_CAPTURE`。主屏共享、窗口截图和系统输入分别获得许可。任务不保存画面，宿主应在用户停止时取消任务并清空预览。

## 采集一帧

`supportsComputer(deviceInfo.deviceType)` 仅识别 `2in1` 和 `pc`。`computerAvailable()` 还检查系统版本及 AVScreenCapture 能力。`captureOwnedWindow(context, signal)` 只读取该 UIContext 所在的自有窗口。隐私窗口、焦点丢失或几何信息变化时中止。读取系统画面须单独授权。默认的 `captureWindow(signal)` 只接受单窗口，选窗不可用时失败。需要共享整个主屏的场景必须提前说明范围并显式传入 `'display'`。禁止用主屏作为单窗失败后的自动回退。

```ts
import { RequestSignal } from '@codelably/harness-llm';
import { captureWindow, computerAvailable } from '@codelably/harness-computer';

// 仅在用户主动发起并知晓主屏范围后调用。页面离开或用户中止时调用 signal.cancel()。
async function previewDisplay(signal: RequestSignal): Promise<string> {
  if (!computerAvailable() || signal.isCancelled()) return '';
  try {
    const frame = await captureWindow(signal, 'display');
    return signal.isCancelled() ? '' : frame.data;
  } catch {
    return ''; // 拒绝、超时或采集失败时结束本轮，不自动重试或发送。
  }
}
```

返回值供内存预览，采集接口本身不调用模型。宿主负责限制预览有效期、显示目标服务和问题、核对授权是否仍有效，并在用户确认后只发送一次。停止、切换会话或模型及进入后台时清空预览。

## 独立宿主的只读指引

工作台统一使用主屏任务。需要自行实现单帧问答或指引的宿主仍可调用下列接口。先在本机让用户核对截图、目标与接收方。确认后发送一次，不附带会话历史和工具。模型只提供位置建议，不申请输入权限。

独立接入时，使用 `captureDesktop(signal)` 取得 `DesktopFrame`。当 `layout` 为空，保留原有预览流程，禁用指引。对同一份已确认的画面创建 `new DesktopGuide(frame, signal)`，调用一次 `suggest(client, goal)`。用户再次同意后调用 `check(captureDesktop)`，成功返回归一化的 `ScreenPoint`，无法核对时返回 `undefined`，获取或解码失败可能抛错。任何情况下都不得自动重试。初始预览 30 秒过期，从发起指引请求起另计 30 秒，包含模型响应和本机复核。离开页面、切换会话或取消时调用 `signal.cancel()` 并清空所有预览与标记。

窗口矩形和相似像素无法证明应用身份，也无法保证操作时界面没有再次变化。此结果仅用于界面提示，不能传给输入执行器。

## 工作台内的多步任务

将 [PcBoardTask.ets](./example/PcBoardTask.ets) 放在宿主页面旁边。示例处理“先切换到卡片视图，再开启紧凑布局”。给三个实际按钮分别设置 `.id('pc-card')`、`.id('pc-compact')` 和 `.id('pc-other')`。对应点击处理函数切换到卡片、紧凑卡片和时间线。每次业务状态、布局或绑定改变都递增版本。控件需在审批期间保持可见、可用且位置稳定。

```ts
// 在页面创建时构造一次，实例保存在页面字段中。切换窗口时更换它，旧任务会中止。
this.target = boardTask({
  context: this.getUIContext(),
  revision: () => this.boardRevision,
  mode: () => this.boardMode,
  available: () => this.boardVisible && !this.covered
});

// 在同一个窗口中，给工作台和上述按钮分别预留空间。
HarnessWorkbench({ pcTarget: this.target, visiblePage: this.active })
```

用户打开「电脑使用」，填写目标后点击「操作控件」提交。常规发送按钮始终用于主屏任务。每一步先展示目标、状态摘要、候选控件和接收服务。用户点「发送本步」后，模型只选择一个控件 ID。用户核对后点「申请授权」，在系统授权返回后仍要点「执行一次」。可在任一步停止并接管。切换会话、模型或页面会清理待审批动作。不要让应用自动代答任何审批。

独立使用时创建 `new PcTask(client, target, maxSteps)`，调用一次 `run(goal, review)`，退出时调用 `stop()` 并关闭自己的审批界面。实现 `PcTaskReview.preview`、`requestInput`、`confirm` 三次交互。每次运行默认最多 5 步，可设 1 至 10 步，总时限 180 秒。工作台每次发送审批保留 30 秒。动作提案的 30 秒包含系统授权和执行确认。

- `observe(goal)` 读取当前状态。用稳定的 `key` 标识业务状态，`revision()` 单调递增。仅把允许发给模型的非敏感信息写入 `summary`（最多 320 字符）和控件 ID、标签。不会发送状态键、组件 ID、坐标、截图或历史。目标不受支持时返回空控件列表，`complete` 为 `false`。
- 每次执行后先撤销本次授权，由控件的 `verify()` 回读实际结果。下一次观察必须确认进展，只有宿主判断 `complete` 才能结束为 `completed`。返回的 `verified` 仅统计通过回读的步数。
- `stalled` 表示状态没有推进或出现循环，`limit` 表示已达步数上限，`handoff` 表示没有可靠的下一步。拒绝、中止、超时、目标失效均会结束运行。若收到 `uncertain`，先人工核对最后一步，禁止自动重试。

## 按任务使用主屏

**打开「电脑使用」即申请共享主屏。** 先核对当前模型并隐藏敏感窗口。按系统提示允许后，输入框下方显示「主屏共享中」。同一前台会话和模型下，第一条和后续任务都直接执行，不再选择授权范围。空闲时系统共享仍在运行，工作台只检查授权状态，不读图、不发图。停止当前任务会保留共享，关闭开关才会结束共享并清除临时任务上下文。切换会话或模型、离开工作台、退到后台和系统撤销也会关闭开关。系统输入控制和具体变更仍有独立的授权或确认。

独立宿主可以在开关打开时创建 `const sharing = new DesktopSharing(onEnded)`，立即 `await sharing.authorize(context)`。只有成功且 `sharing.active` 为真时才允许发送任务。调用本身不会取图或请求模型。把同一个实例传给当前前台会话的 `DesktopOptions.sharing`，保持同一个 `LLM` 实例。每次创建新的 `RequestSignal`、`screenHost` 和 `ScreenTask`，串行执行。关闭开关、切换会话或模型、退到后台和销毁时调用 `sharing.close()`。在 `onEnded` 中重置开关并丢弃旧实例，避免旧回调影响新会话。省略 `sharing` 的独立宿主仍会在单个任务结束时释放共享。

`harness` 和 `harness-agent` 模板使用模型规划。用户打开开关并发送任务后，工作台发送原话、设备当地时间和最多三轮已授权的电脑任务文字。每轮自完成起保留 10 分钟，仅限当前会话和模型。关闭电脑使用即可清除这段临时上下文。独立宿主可通过 `previous` 提供上一轮，通过 `earlier` 按时间顺序提供更早的两轮。请先向用户展示这些内容，不要附带历史截图、文件路径或系统标识。

| 用户的目标 | 执行与核对方式 |
| --- | --- |
| 创建明早九点的会议并准点提醒 | 优先调用系统日历。默认时长 60 分钟，回读新日程的时间和提醒。 |
| “改到十点”或“把刚才的会议取消” | 查询本应用可访问的单次日程。用户核对具体目标后，工作台按系统 ID 再读一次，目标未变才操作，完成后回读。 |
| 打开浏览器搜索开源鸿蒙，告诉我首条结果的标题和来源 | 浏览器访问必应，模型读取结果页。搜索词可包含中文。未直接出现在本次指令中的搜索词需额外确认。 |
| 在指定目录创建、追加或修改文本 | 每次由用户选目录，核对完整内容再写入。已有同名文件不会被新建操作覆盖，替换时要求原文唯一匹配。 |
| 移动窗口或使用标题栏控件 | 例如“把挡住资料的窗口移到右边，再读左上角的日期”。可尝试拖动标题栏、拉伸边框、移开工作台或点击可见的窗口按钮，随后重新看图。关闭窗口不会强制结束进程。 |
| 在只有界面的应用中查找或登记 | 模型可以看主屏、放大、打开应用或 HTTPS 页面、点击、拖动、滚动和填写普通空白框。每步之后根据新画面继续。 |

文件接口处理所选目录内的 UTF-8 `.txt` 或 `.md` 文件。可以新建、追加、精确替换、复制，也可以按给定顺序合并两份文本到一个新文件。合并时在两份原文之间增加一个换行。复制和合并会在确认后再次核对来源，原件不变，目标重名时停止。每段输入最多 800 字，原文与写入后全文各最多 2000 字。文件接口不会把所选目录或原文发给模型。共享主屏时，画面中的信息仍可能发送给模型。

没有适用的系统接口或没有匹配记录时，模型可继续尝试界面。拒绝授权、停止、结果未核实的写入不会触发另一条写入路径。请先隐藏无关窗口、通知和敏感信息。

打开开关时，工作台一并核对窗口截图权限。若系统共享未返回主屏画面，且两项授权均有效，工作台会按主屏位置组合可辨认的窗口。窗口重叠时保留每块可辨认的可见区域，包括露出的标题栏和边框。遮挡下的像素、工作台内容和系统区域留空。多个窗口大小相同且无法区分时，可能仍需手动调整窗口。此时应用中心图标和系统弹框可能不可见，模型不能从空白处推断目标状态。后续取图会再次尝试主屏。日历、浏览器和文件管理可尝试直接启动，其他应用仍可走应用中心。

每个任务最多 16 次模型判断、8 次操作请求、120 秒。一次应用中心启动可能包含两个点击。打开应用中心只查找当前页。部分遮挡时可点击露出的区域置前或拖开遮挡窗口。普通导航不逐步打断。模型标记的填写、保存、删除和提交会先向宿主请求核对，不能用来操作密码、支付或授权弹框。站内搜索可以在回读后单独确认回车，限刚填写的同一窗口、同一落点。

可见的普通空白输入框支持 1 至 40 个汉字、英文字母、数字、空格、点、短横线、下划线及部分中文标点。数字、点、空格和短横线可以逐字按键。含字母或中文的文本优先尝试本机粘贴，需先核对内容。剪贴板有内容时保留原内容，仅含小写英文和上述按键字符时改用按键，其他情况停止。中文输入法可能改写逐字键入的英文，提交前请核对实际文字。

临时粘贴仍在试验中。工作台检查剪贴板空状态和版本，不读取原文。粘贴后仅在版本未改变时尝试清理。其他应用可能读取临时文字，请勿输入敏感信息。能否粘贴取决于系统和目标应用。请以原应用的最终状态为准。

### 使用模型规划（1.0.0）

通过 OHPM 或本地 HAR 接入 1.0.0 后，宿主先检查设备能力、模型图片输入和会话状态，声明窗口核对权限。要让模型创建日程，请配置应用级日历读写权限。在入口模块的 `module.json5` 的 `module.requestPermissions` 数组中追加以下两项。将 `EntryAbility` 换成实际入口名，并在 `resources/base/element/string.json` 中定义 `pc_calendar`，用途可写为“按任务查询、创建、修改或取消本应用的日程，核对时间和提醒。”模板已包含这些声明。

```json5
[
  { "name": "ohos.permission.READ_CALENDAR", "reason": "$string:pc_calendar",
    "usedScene": { "abilities": ["EntryAbility"], "when": "inuse" } },
  { "name": "ohos.permission.WRITE_CALENDAR", "reason": "$string:pc_calendar",
    "usedScene": { "abilities": ["EntryAbility"], "when": "inuse" } }
]
```

```ts
import { common } from '@kit.AbilityKit';
import { UIContext } from '@kit.ArkUI';
import { LLM, RequestSignal } from '@codelably/harness-llm';
import { ScreenTask, screenHost, ClickPreview, DesktopTurn, DesktopOptions, DesktopSharing } from '@codelably/harness-computer';

// 宿主先确认本次目标、模型、历史文字、共享范围、网页搜索、目录写入与日历权限。
// review 展示目标及按钮。若有 preview，按原比例显示并标记归一化落点。用户确认才返回 true。
// 将同一个 signal 绑定到停止按钮。切换会话、模型或退到后台时调用 signal.cancel()。
async function runApproved(context: common.UIAbilityContext, ui: UIContext, client: LLM,
  goal: string, signal: RequestSignal, valid: () => boolean, progress: (label: string) => void,
  review: (title: string, details: string, button: string, preview?: ClickPreview) => Promise<boolean>,
  previous?: DesktopTurn, earlier?: DesktopTurn[], sharing?: DesktopSharing): Promise<DesktopTurn> {
  const host = screenHost(context, signal, ui, 'model');
  const options: DesktopOptions = { previous, earlier, review, sharing };
  const task = new ScreenTask(client, goal, host, signal, options);
  const report = await task.run(valid, progress);
  return { goal, result: report.text };
}
```

每次任务新建一个 `RequestSignal`。开启前应说明主屏共享、打开应用、网页搜索、点击、窗口拖动、滚动、文件与日程写入的范围。`review` 中的文件变更包含本地路径、原文和写入后全文，请允许滚动核对，避免记录这些内容。切勿直接复用旧版只读授权。遇到异常时检查 `task.dispatched`，若为真应提示用户核实结果。

### 兼容 0.1.0 的调用方式

以下说明适用于原有二参或三参 `screenHost`，以及显式传入 `'legacy'` 的本地版本。旧接入仍按原有指令格式和逐步授权约定执行。

使用旧版宿主时，需在开始前列出模型、地址、任务范围和可打开的目标，确认后按系统提示允许共享主屏。请提前隐藏聊天、密码和其他敏感窗口。整个主屏包括工作台自身和系统通知。

- **观察**。工作台在同一采集会话内按需取帧。每次只发一张 JPEG、本次目标和本轮状态（含同帧读数）。不发送其他会话消息、工具列表、历史图片或音频。目标模型及服务地址以审批卡显示为准。
- **执行**。模型可以放大画面、请求打开审批卡已列明的目标、等待页面就绪、回答或交还用户。已打开的其他应用可以参与窗口查找与操作。可从[应用中心](#app-center)按名称打开应用，也可以通过系统直接打开日历、华为官网以及用户明确指定的 HTTPS 站点主页，例如「用浏览器打开 https://example.org」。不让画面内容或模型决定新的 URL、应用包名、鼠标坐标或要执行的脚本。
- **结果**。打开后重新查看主屏确认画面。用户只在对话里看到任务与文字结论。模型可能误读画面，涉及重要信息时请核对原应用。未能看清、页面失败或需要额外操作时，请接管。
- **停止**。普通观察或直接打开日历和网站时最多采集 5 帧，连同裁图共发送不超过 8 张，限时 2 分钟。点击「停止并接管」、系统撤销共享、切换会话、模型或离开工作台都会终止任务。已经打开的窗口不会自动关闭。不要把本次任务授权保存为下次的默认同意。

<a id="app-center"></a>
### 从应用中心启动或切换应用

在鸿蒙 PC 工作台输入「打开浏览器」「从应用中心打开文件管理」或「切换到城市导览」。应用无需特定协议或桌面快捷方式。名称必须在应用中心当前页完整可见。支持情况受字体、主题、缩放和窗口标题影响。

- `ScreenTask.centerApp` 是用户明确写出的应用名。集成方应展示目标，确认后通过 `run` 的 `allowNavigation` 参数授予本次任务操作权限。普通观察、工具栏和指定窗口授权不能复用。
- 仅打开时，任务栏、应用中心和新窗口的画面均留在本机。输入仅限打开应用中心和选择一个图标。目标名称、图标位置和窗口需要逐项核实。没有唯一匹配或窗口不确定时停止。
- 「打开城市导览，查找参观时间」会在同一次授权内继续。核对窗口后才发送目标窗口或控件裁图。模型可以继续进行只读导航，最多 6 步，合计 8 步、16 张图、120 秒。点击图标后只重试观察，禁止重复投递启动动作。
- 「城市导览」是测试应用。当前没有自动翻页、跨应用键入或根据图片文字选择其他应用的能力。名称与图案不能作为应用身份凭证。避免在敏感界面使用。

### 在同一帧内核对多个区域

把两份计划放在主屏上，输入「对比上下两个窗口，活动时间和集合地点有哪些变化？」。模型先看主屏，按需请求放大。明确要求上下或左右对比时，工作台要收到两处的观察结果才接受结论。读数不完整或区域重复时最多纠正两次。放大只读取可见像素，不能切换或操作这些窗口。

默认 `screenHost` 实现可选的 `ScreenHost.detail(frame, region)`。区域为左侧、右侧、上方、下方、四角或中央。每帧最多查看 4 个不同区域。区域相对于整张主屏。调用方必须从传入的 JPEG 取图，不能另行截屏或在裁图失败时改发整屏。刷新时丢弃局部读数，任务结束时不保存过程图片。`ScreenReport.frames` 统计实际发送的图片次数，含局部图。没有提供 `detail` 的宿主仍可使用整屏问答。

<a id="toolbar-click"></a>

### 工具栏点击（PC 试验）

打开「电脑使用」后可直接输入下列指令。操作前会请求确认落点。已验证中文界面的鸿蒙 PC API 24 模拟器，其他应用、其他语言、混合缩放及真实设备仍需独立验证。

- 将已经打开的系统日历和工作台并排，输入「把日历切换到周视图」或「把日历切换到月视图」。
- 将浏览器停在空白新标签页，输入「浏览器新建一个空白标签页」。本机还会检查加号图形，无法识别时不点击。不要在标签栏保留敏感标题。

默认模板在入口模块声明 `ohos.permission.CUSTOM_SCREEN_CAPTURE`，工作台在获得任务授权后按需请求该权限。现有工程要使用此功能，请在入口模块的 `requestPermissions` 添加以下声明，并在字符串资源中提供用途说明。替换为实际 UIAbility 名称。

```json5
{
  "name": "ohos.permission.CUSTOM_SCREEN_CAPTURE",
  "reason": "$string:pc_window_check",
  "usedScene": { "abilities": ["EntryAbility"], "when": "inuse" }
}
```

截屏权限可由用户在系统设置中撤销。该权限与本次主屏共享及一次性系统输入授权相互独立。模型只接收主屏可见的工具栏裁图，最多两张。按窗口 ID 取得的快照仅在本机用于比对。不要在其他宿主中把该权限当成持续读屏授权。

独立宿主创建 `screenHost(context, signal, uiContext)`，使用 `task.action` 区分受限点击与普通观察。点击时为 `task.run(valid, progress, confirm)` 提供 `ConfirmClick`。将 `ClickPreview.data` 按原比例展示，`point` 以图像左上角为原点、宽高各归一到 1000。用户核对应用和落点后才能返回 `true`。模板展示代码见 `HarnessWorkbench.reviewPc`。未传 UIContext 或确认回调时，点击指令会终止。不得自动批准、保存预览或对不确定的输入重试。

框架以窗口 ID、显示器、标题、尺寸、布局和工具栏像素核对同一目标，要求窗口同屏、未旋转、尺寸可唯一匹配。模型无权选择任意窗口或发送键码。窗口标题不能证明应用的包身份，检查与实际投递之间仍有时间差。请勿用于敏感或不可逆操作。

<a id="window-flow"></a>

### 指定窗口的点击和滚动（PC 试验）

目标应用无需接入协议或登记控件。沿用上面的窗口权限声明和 `screenHost(context, signal, uiContext)`。打开「电脑使用」后输入 `在「窗口标题」中点击「控件文字」，再向下滚动`。窗口标题和文字需要替换为屏幕上的实际内容，中文引号可省略。支持单击、向上滚动和向下滚动，每条指令最多三步，最长 120 秒。

- 创建 `ScreenTask` 后先检查 `invalidWindow`。不符合格式的窗口指令应提示修改，禁止自行降级到发送整个主屏。读取 `windowTitle`、`windowSteps` 和 `windowImages`，先展示目标、步骤数、模型接收方和发图上限，再由用户授权本次任务。
- 每步都要实现 `ConfirmClick`，按 `ClickPreview.step`、`title` 和 `wheel` 展示序号、动作及对应的确认按钮。确认落点后按系统提示授权输入。一次授权只派发一次点击或一组竖向滚轮事件，随后立即尝试撤权。拒绝、超时、无法验证、撤权异常或窗口变化时停止，已投递的操作不可重放。
- 窗口快照仅在本地核对。模型为每次点击最多接收两张主屏上该窗口的**完整可见裁图**，分别确认文字控件的位置和操作结果。纯滚动不调用模型，在窗口中心滚动一次，根据前后画面核对方向。混合指令中的后续点击可能发送滚动后的画面。工作台仍需配置支持图片的主模型。
- 以下限制仅适用于旧版指定窗口接口。只支持主屏上完整可见、标题唯一或经过本机辨认的无标题窗口，最小 480 × 400 物理像素，点击点避开顶部 96 像素与其他边缘 16 像素。同尺寸的窗口必须全部可见，最多比较四个候选矩形，只有一个与目标快照匹配时才继续。标题与图像无法证明应用身份。请检查实际窗口，避免在支付、登录、凭据、删除、提交等敏感场景使用。暂不支持通用键盘输入或拖动。

<a id="window-selection"></a>

### 按目标选择一个或两个窗口

在「电脑使用」中输入 `帮我找到集合地点`、`分别查找活动时间和集合地点` 或 `跨窗口对比活动时间`。目标由用户指令限定。前者选择一个窗口，后两者选择两个不同的窗口。对比只报告两处文字是否一致，不推断语义是否相同。

- `ScreenTask.autoWindows` 为 1 或 2 时，应在授权前明确说明模型将接收整个主屏，能在所选窗口内进行导航。此时 `windowTitle` 为空。未经同意不能调用自动查找。授权后调用 `task.run(valid, progress, undefined, undefined, true)`，使用带 UIContext 的 `screenHost`。
- 工作台从主屏同一帧匹配可见窗口。模型只收到整帧和候选范围编号，返回窗口与查找项的对应关系及先后顺序。系统窗口 ID、原生快照留在本机。目标不唯一、遮挡或布局不稳定时停止。候选太多时先收起无关窗口。
- 进入每个目标前重新确认窗口。按目标选择的窗口共享输入授权、8 步、16 张图、3 次纠错及 120 秒的上限。选窗图和文字控件局部图均计入图片数。模型不得扩大范围或派发键盘输入。只有一个目标且希望限制发送范围时，见下方的指定窗口用法。

<a id="window-search"></a>

### 在指定窗口内自动查找（鸿蒙 PC）

用户打开「电脑使用」后输入 `在阅读手记中找到第二章的简介`。将示例名称换为实际窗口与目标，可选「找到」「查找」「找出」「找一下」「定位到」「查看」「看看」「查一查」「查一下」「帮我找」。窗口标题和查找目标分别限 48 和 40 字。窗口需完整可见，权限声明沿用上方配置。

- 指定窗口查找要求 `task.windowTitle` 与 `task.windowSearch` 均非空，且 `task.centerApp` 为空。审批卡须说明接收方、目标窗口、允许的点击与滚动、自动纠错、画面范围及停止方法。审批通过后，宿主使用 `task.run(valid, progress, undefined, identify, true)`。末尾的 `true` 只表示本次任务已获得自动查找许可，缺省关闭。显式操作指令继续走原来的逐步确认回调。
- `identify(image: string): Promise<boolean>` 用于在本地核对系统未返回标题的窗口。没有同名窗口且只有一个可见的无标题候选时才调用。出示完整窗口预览并等待用户辨认。未传回调、用户拒绝、候选不唯一或核对时窗口被替换时停止，不向模型发送候选图。
- `windowSteps` 和 `windowImages` 表示上限。自动查找最多 8 步、16 张图、3 次纠错、120 秒。每次根据当前画面判断下一步。即使用户没有写明目录，也允许进入目录、章节列表或内容索引。点击前另发控件裁图核对文字，核对请求不提供预期答案。滚动后在本机核对位移。模型能修正被拒的建议和错误方向，不能指定其他窗口、任意键码或脚本。
- 首次需要输入时申请系统许可，任务内仅对相同 ID 和位置的窗口复用。完成、停止、取消、失败均尝试撤销。应用应始终保留停止入口。真实模型仍可能误判，自动操作仅用于低风险内容导航。

### 独立使用 ScreenTask

工作台已包含任务审批和进度界面。自建宿主时，先显示本次目标、可打开的应用或网页、主屏共享范围、模型与接收端，再由用户明确批准。下面的 `approve`、`valid` 和 `progress` 由宿主提供。前者展示授权界面，后两者负责核对当前会话、模型和页面是否仍有效，以及更新进度。

```ts
import { common } from '@kit.AbilityKit';
import { LLM, RequestSignal } from '@codelably/harness-llm';
import { ScreenTask, screenHost } from '@codelably/harness-computer';

async function runTask(context: common.UIAbilityContext, client: LLM, goal: string,
  signal: RequestSignal, approve: (details: string) => Promise<boolean>,
  valid: () => boolean, progress: (label: string) => void): Promise<string> {
  const task = new ScreenTask(client, goal, screenHost(context, signal), signal);
  if (task.action) return '此示例只支持观察和直接打开日历或网站。';
  const scope = task.target ? '允许打开 ' + task.target : '仅观察';
  const details = [goal, scope, client.model, client.baseURL,
    '按需发送整个主屏及局部放大图，最多采集 5 帧、发送 8 张，最长 2 分钟。请先隐藏敏感信息。'].join('\n');
  if (!await approve(details) || !valid() || signal.isCancelled()) return '';
  const result = await task.run(valid, progress);
  return valid() && !signal.isCancelled() ? result.text : '';
}
```

每次新指令创建新的 `RequestSignal`。停止、离开页面或切换接收端时调用 `signal.cancel()`。宿主应处理拒绝、超时和模型连接异常。`task.dispatched` 为真仅表示已尝试打开、点击、拖动或滚动，无法确认结果时请用户查看当前窗口，避免自动重发。

## 鸿蒙 PC 自有窗口的单步输入

`PcInputSession` 用于宿主接入。完整示例见 [PcBoardAssistant.ets](./example/PcBoardAssistant.ets)。在控件上设置唯一的 ArkUI `.id()`。宿主传入该页面的 `UIContext`、窗口用途、递增版本和可操作控件列表。会话只接受当前自有窗口。窗口共享、模型看图和系统输入授权相互独立。

| 步骤 | 宿主职责 | 失败处理 |
| --- | --- | --- |
| `propose(goal, preview)` | 展示模型、目标和允许的控件。经同意只发送任务、可选状态摘要和控件 ID、标签。 | 模型只能选择一个 ID。未选择、窗口或控件变化时结束。 |
| `authorize()` | 让用户看清提案并主动申请系统输入授权。系统弹窗关闭后等待窗口重新获得焦点。 | 只有 `ready` 允许继续。`denied`、`unavailable` 和 `stale` 都需要结束本次操作。 |
| `execute(confirm)` | 重新展示目标、动作和控件，单独确认一次。宿主在 `verify` 读取实际变化。 | 提案在 30 秒内有效，包含申请系统授权和最终确认的时间。每次调用只消费一个已授权提案。 |
| `stop()` | 用户中止、页面隐藏、退出或切换任务时调用，同时关闭宿主的确认界面。在 `finally` 中再次调用可安全清理。 | 释放本次权限，失效后新建会话。 |

- 每个 `PcControl` 固定绑定 `id`、`nodeId`、`label` 和 `action`。支持 `click`（左键单击）、`left`、`right`（左右方向键）。不接收模型指定的坐标、键值、文字或快捷键。
- 只登记当前确实可用的可逆控件。所有控件的 `ready()` 必须同步检查当前业务状态、遮挡、布局与绑定。方向键还要确认键盘焦点属于目标控件。任何控件不可用都会中断本轮。确认区请预留位置，避免挤动或覆盖操作目标。
- 系统输入授权属于应用进程。请勿与其他注入会话并用。窗口焦点和布局检查只能降低误操作风险，无法保证系统在检查和事件送达之间不切换焦点。请勿登记隐私窗口、敏感控件、不可逆动作或第三方应用。
- 只有业务回读通过才会得到 `verified`。遇到 `uncertain` 请人工核对结果，不得自动重试。

## 开发验证用的组件定位

给自己的 ArkUI 容器设置唯一的 `.id('board-views')`。采集前核对容器内没有账号、密码或其他不宜外发的内容。预览与发送使用同一个不可变字符串。文件选择器返回的 PNG 或 JPEG 字节可以交给 `prepareScreenshot(data)`，从首帧像素重新编码，不透传原文件。

```ts
import { UIContext } from '@kit.ArkUI';
import { LLM, RequestSignal } from '@codelably/harness-llm';
import { captureComponent, locateScreen, ScreenPoint } from '@codelably/harness-computer';

async function guide(context: UIContext, client: LLM, signal: RequestSignal,
  consent: (preview: string, service: string, model: string, goal: string) => Promise<boolean>
): Promise<ScreenPoint | undefined> {
  if (client.imageInput !== true || signal.isCancelled()) return undefined;
  const frame = await captureComponent(context, 'board-views');
  const goal = '找到绿色按钮';
  if (signal.isCancelled() || !await consent(frame.data, client.baseURL, client.model, goal)) return undefined;
  return locateScreen(client, frame.data, goal, signal);
}
```

- 已验证其他服务的图像能力时，可在 `LLM.create` 的 `capabilities` 中显式设置 `imageInput: true`。函数调用开关独立，定位请求不携带工具、历史或备用模型。
- `captureComponent(context, id, { x, y, width, height })` 的可选裁剪区使用组件物理像素。越界、编码失败或 JPEG 超过 1 MiB 时直接失败。选取图片的源文件上限也为 1 MiB，解码前检查图像不超过 8,388,608 像素。
- `ScreenPoint` 的横纵坐标是 0 至 1000 的整数。以实际图片内容区为基准，绘制在 `left + width * x / 1000`、`top + height * y / 1000`，不要把留白或裁剪偏移当成图像的一部分。坐标仅用于提示。捕获错误并让用户重新选图，禁止自动重试。离开页面或停止时调用 `signal.cancel()`。

## 已登记控件的单步操作

完整接入见 [BoardAssistant.ets](./example/BoardAssistant.ets)。示例只允许切换当前看板视图。审批控件需要放在取图区域之外并预留高度，否则布局变化可能让提案失效。

1. 宿主实现 `Surface`。只登记可逆、低风险控件。失焦、撤权或内容敏感时让 `observe` 返回 `undefined`。每次窗口、绑定、布局或数据变化都要更新 `revision`。
2. 调用 `session.propose(goal, preview)`。预览界面展示真实模型、地址、目标和控件清单。有图片时展示同一帧。用户同意才发送。省略 `Observation.image` 即可走纯控件模式。模型只能从列表选一个 ID。
3. 调用 `session.execute(approve)`，让用户确认宿主提供的目标、控件名和本次操作。提案 30 秒有效，调用即消费。执行前重读画面，宿主在 `activate` 中同步复核绑定并派发一次，在 `verify` 中读取真实业务状态。
4. `verified` 表示已验证，`stale` 表示目标或审批已失效，`denied` 表示未批准。收到 `uncertain` 时应先人工核对，禁止自动重放。用户接管、窗口失焦或退出时调用 `session.stop()` 并关闭宿主自己的审批框。后续任务需新建会话。

不要登记支付、授权、删除、安装、发送消息等敏感动作。不要在日志、会话、分析事件或崩溃报告中记录图片、模型原始回包或包含图片的请求对象。
