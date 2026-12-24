# Harness UI 会话组件

`@codelably/harness-ui` 是基于 ArkUI 和 IBest-UI V2 的会话组件库，开发环境为 HarmonyOS 6.1.0（API 23）。仅负责展示数据和传递用户操作，宿主掌握模型凭据、工具执行、审批和存储。可以在普通 Stage 应用单独使用。

[使用指南](https://hcompass.codelably.com/harness/ui.html) · [更新日志](./CHANGELOG.md) · [MIT 许可](./LICENSE)

## 通过 OHPM 接入

中心仓可查到目标版本后，在使用该库的模块目录执行以下命令。使用源码或本地 HAR 时跳过此步。

```sh
ohpm install @codelably/harness-ui@1.0.0
ohpm install @ibestservices/ibest-ui-v2@1.1.1
```

使用任一接入方式都需要初始化 IBest-UI，代码见下文。

## 接入本地 HAR

在 HCompass 仓库根目录构建。

```sh
ohpm install --all
hvigorw --mode module -p module=codelably_harness_ui@default -p product=default -p buildMode=release assembleHar
```

将 `kits/harness-ui/build/default/outputs/default/codelably_harness_ui.har` 复制到业务模块的 `libs/`。合并模块的 `oh-package.json5` 依赖并同步工程。

```json5
{
  "dependencies": {
    "@codelably/harness-ui": "file:./libs/codelably_harness_ui.har",
    "@ibestservices/ibest-ui-v2": "1.1.1"
  }
}
```

独立 HAP 在窗口页面加载完成后初始化 IBest-UI，确保图标字体正确注册。HCompass 已有 `IBestUIInitializer` 的入口沿用原本的初始化。

```ts
import { UIAbility } from '@kit.AbilityKit';
import { window } from '@kit.ArkUI';
import { IBestInit } from '@ibestservices/ibest-ui-v2';

export default class EntryAbility extends UIAbility {
  async onWindowStageCreate(stage: window.WindowStage): Promise<void> {
    await stage.loadContent('pages/Index');
    IBestInit(stage, this.context);
  }
}
```

## 页面示例

将下列示例保存为 `entry/src/main/ets/pages/Index.ets` 并注册到页面清单。这里只更新本地会话，运行示例无需模型或网络权限。

```ts
import { ChatState, HarnessComposer, HarnessTranscript } from '@codelably/harness-ui';

// 仅演示独立组件接入，页面可将 submit、cancel 和 models 改接宿主回调。
@Entry
@ComponentV2
struct Index {
  @Local private chat: ChatState = new ChatState();
  private sequence: number = 0;

  aboutToAppear(): void {
    this.chat.reset('demo', [{ id: 'intro', kind: 'answer', text: '**你好！** 这是本地组件示例。' }]);
  }

  private submit(): void {
    const input = this.chat.draft.trim();
    if (!input) return;
    this.chat.draft = '';
    this.chat.append({ id: 'user-' + (++this.sequence), kind: 'user', text: input });
    this.chat.append({ id: 'answer-' + this.sequence, kind: 'answer', text: '收到。此示例不发送网络请求。' });
  }

  build() {
    Column({ space: 16 }) {
      HarnessTranscript({ state: this.chat }).layoutWeight(1)
      HarnessComposer({
        state: this.chat, submit: () => this.submit(),
        models: () => {
          this.chat.append({ id: 'hint-' + (++this.sequence), kind: 'status', text: '当前使用本地演示。' });
        }
      })
    }.width('100%').height('100%').padding(20)
  }
}
```

## 交互与宿主回调

HarnessComposer 通过 showTools 与 tools 提供添加入口。传入 suggestions 并处理 pick 可以显示快捷操作菜单，选择候选时不触发 submit。宿主决定可展示的操作与授权范围。HarnessTranscript 会合并相邻工具记录，点击可展开，向上阅读后可以回到最新。

## 组件与状态

| 导出 | 用途 |
| --- | --- |
| `ChatState`、`LineSource` | 用 reset 切换会话，append 追加稳定 ID 的消息。live 保存临时流式文本，完成后用正式消息替换。 |
| `HarnessTranscript` | 惰性渲染历史、工具动作与回答，手动上滚时暂停自动跟随。 |
| `HarnessComposer` | 多行输入、Ctrl+Enter 发送、停止与模型入口。宿主处理 submit、cancel、models。设置 `showReferences: true` 后显示 @ 按钮，点击触发 `references` 回调，由宿主检索、预览和发送摘录。 |
| `HarnessMarkdown` | 标题、粗体、列表、行内代码与代码块的基础展示。仅显示文本，不执行脚本或打开链接。 |
| `ApprovalPanel` | 展示可信来源和待办内容，回调 token、是否同意和编辑后的条目。宿主负责校验和换票。 |
| `ToolCard`、`ArtifactView` | 显示公开的工具进度和已保存的待办列表。 |
| `HarnessIconButton`、`HarnessMark` | 带无障碍描述的图标按钮与工作台标识。 |

聊天记录使用 LazyForEach。不同会话或消息请提供不同 ID。界面只应接收可公开的摘要，不应持有模型密钥、工具对象或允许外部内容替换审批面板。

[独立示例](./example/Index.ets) · [MIT 许可](./LICENSE)

## 接入消息操作

`HarnessTranscript` 默认提供本机复制。启用 `allowActions` 后，通过 `edit(id, again)` 接收用户操作。`again` 为 true 时，宿主根据回答 ID 查找同一轮的问题。设置 `ChatLine.reusable = false` 可隐藏不允许复用的入口。宿主仍须检查会话状态、草稿和工具记录，先回填输入框，等待用户主动发送。外部审批期间设 `suspended` 为 true，隐藏生成指示。

`ChatState.caret` 记录 UTF-16 光标位置。−1 表示以文本末尾为准，−2 表示有选区。宿主可用该位置生成 `suggestions`。代码片段可直接使用 `HarnessCodeBlock({ source: text })`，只做文本高亮，不执行代码。
