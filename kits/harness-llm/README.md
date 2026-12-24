# Harness LLM 多模型客户端

`@codelably/harness-llm` 是可单独使用的 ArkTS 模型客户端。普通对话只需一个 HAR。需要审批、工具执行和会话恢复时，再把客户端交给 Harness。开发环境为 HarmonyOS 6.1.0（API 23）。

[使用指南](https://hcompass.codelably.com/harness/llm.html) · [更新日志](./CHANGELOG.md) · [MIT 许可](./LICENSE)

## 通过 OHPM 接入

中心仓可查到目标版本后，在使用该库的模块目录执行以下命令。使用源码或本地 HAR 时跳过此步。

```sh
ohpm install @codelably/harness-llm@1.0.0
```

## 接入本地 HAR

在 HCompass 根目录执行以下命令。

```sh
ohpm install --all
hvigorw --mode module -p module=codelably_harness_llm@default -p product=default -p buildMode=release assembleHar
```

复制 `kits/harness-llm/build/default/outputs/default/codelably_harness_llm.har` 到业务模块的 `libs/` 目录。在模块的 `oh-package.json5` 合并以下依赖，同步工程即可。此方式无需 Cordis、Harness 或 HCompass Core。

```json5
{
  "dependencies": {
    "@codelably/harness-llm": "file:./libs/codelably_harness_llm.har"
  }
}
```

使用鸿蒙网络传输时，在宿主 HAP 的 `module.json5` 的 `module.requestPermissions` 里添加 `{ "name": "ohos.permission.INTERNET" }`。先取得用户同意，再把数据发给选定的服务。

```ts
import { LLM, RequestSignal } from '@codelably/harness-llm';

// 独立使用。凭据由应用在每次请求时解析，避免将密钥写入源码。
export async function summarize(input: string, credential: () => Promise<string>,
  signal: RequestSignal): Promise<string> {
  const model = LLM.create({ provider: 'deepseek', model: 'deepseek-flash', credential });
  return model.chat('请概括以下内容。\n' + input, signal);
}

// 自定义兼容网关使用单独的凭据解析器。baseURL 应指向 API 根目录。
export function gateway(baseURL: string, model: string, credential: () => Promise<string>): LLM {
  return LLM.create({ provider: 'team', protocol: 'openai-completions',
    baseURL, model, credential, capabilities: { toolCalling: false } });
}
```

调用 `summarize` 时传入由宿主管理的凭据解析器和 `new RequestSignal()`。调用 `signal.cancel()` 可以停止等待。取消后下一次请求需新建信号。需要逐段更新 UI 时使用 `model.stream(request, delta, signal)`。当返回值含工具提议时，客户端只交付参数，不会执行任何工具。

## 服务、协议与模型

服务 ID 标识一组地址、协议和凭据。一个服务可以配置多个模型。同一网关若同时提供两种协议，请使用不同的服务 ID。设计参考 [DeepSeek Harness 模型配置](https://github.com/deepseek-ai/deepseek-harness/blob/master/docs/user/guide/providers.md) 和 [llm-pi-ai 路由实现](https://github.com/deepseek-ai/deepseek-harness/blob/master/packages/llm/llm-pi-ai/src/provider.ts)，客户端由 ArkTS 实现。

| 协议 | 内置服务 ID | 请求路径 | 凭据头 |
| --- | --- | --- | --- |
| `openai-completions` | `deepseek`、`moonshotai`、`zai` | `/chat/completions` | Authorization Bearer |
| `openai-responses` | `openai` | `/responses` | Authorization Bearer |
| `anthropic-messages` | `anthropic` | `/messages` | x-api-key |
| `google-generative-ai` | `google` | `/models/{model}:streamGenerateContent?alt=sse` | x-goog-api-key |

- `LLM.presets()` 返回内置服务的地址和协议副本。预设不保证账号一定具有模型访问权。自定义服务填写独立 ID、HTTPS API 根地址、协议和模型 ID，不要把完整请求路径或密钥写进地址。按地域或工作区分配的地址请使用服务商实际提供的入口。
- 未选择模型时可用 `LLM.discover({ provider: 'deepseek', credential })`，已创建客户端可调用 `model.listModels()`。仅解析 `GET /models` 返回的第一页，支持 `data[].id` 和 `models[].name`。未提供目录的网关可以手动填写模型 ID。
- `model.testConnection()` 会发送一条简短的真实模型请求，可能计费。此检查不验证工具调用能力。
- `capabilities.toolCalling` 默认为 true。对仅支持对话的模型设为 false，包含工具的请求会在联网前被拒绝。工具注册方还须校验参数和权限。可传 `maxOutputTokens` 指定输出预算，`contextWindow` 供宿主展示，未实现精确 token 计算。

## 在任务之间切换模型

```ts
import { LLM, ModelRouter } from '@codelably/harness-llm';

export function configure(first: LLM, second: LLM): ModelRouter {
  const router = new ModelRouter(first);
  router.register(second);
  router.select(second.provider, second.model);
  return router;
}
```

把 router 作为 Harness 的 Provider。用 `router.models()` 获取不含凭据的选择列表。Harness 启动每个任务时调用 `forTurn()`，所以正在等待审批的任务仍会把工具结果返回给原服务。直接调用客户端自建多步循环时，也应为每轮任务只获取一次 `forTurn()`。切换服务后下一轮可能携带已有对话历史，宿主须重新确认数据分享范围，必要时新建会话。

默认不降级。显式指定同一服务下的 `fallbackModel` 后，`forTurn()` 仅在首个请求遇到 HTTP 429 或 503、尚无文本输出且没有图片或工具结果时尝试一次备用模型。后续步骤固定在备用模型。直接调用 `chat`、`stream` 不会自动重试。

## 图片输入

`client.imageInput` 表示当前服务、协议与具体模型的图像能力。DeepSeek 官方端点的 `openai-completions` 配合 `deepseek-flash` 已通过在线图片定位测试。代理服务和其他型号不会继承这项判断。若已自行验证模型服务，宿主可在 `LLM.create` 中指定 `capabilities: { toolCalling: false, imageInput: true }`。支持图片和支持函数调用是两个独立条件。

宿主应明确图片的用途和接收方，单独控制每次请求允许的工具。

## 接入边界

- 每次请求由宿主解析凭据。为不同服务分别绑定可信地址和对应凭据，不向用户提供的任意地址转发原服务密钥。直连禁用重定向和缓存。生产环境可通过 `LLM.create(config, transport)` 接入自有代理，在服务端保管主密钥。
- 首版覆盖 SSE 文本和函数调用。按协议聚合参数、检查结束标记并校验工具名。DeepSeek Chat 使用非思考模式。Gemini 的函数调用签名仅在该轮回填。可在用户消息的 `image` 字段提供 PNG 或 JPEG 的 base64 data URL。图文编码支持四种协议，模型本身必须支持视觉输入。暂不支持音视频、完整思考模式、厂商托管工具和 OAuth 登录。
- 单次 SSE 最多 1 MiB，文本最多 65536 个字符。原生传输连接超时 10 秒、读取超时 60 秒。测试覆盖四种协议的回放，真实接口验证范围包括 DeepSeek 的 Chat 工具调用、图片输入和 Messages 兼容文本流，其他服务仍需按目标模型实测。

示例见 [LLMExample.ets](./example/LLMExample.ets)。本库采用 [MIT 许可](./LICENSE)。

## 向运行时报告故障

`HttpStatusError.status` 保留 HTTP 状态码。对于 400、413、422，HarmonyTransport 从有限长度的结构化响应中识别上下文超限标记，设置 `contextOverflow`，不回传错误正文。仅有 413 状态码不能确定超限原因。普通网络异常和流式解析失败不会自动改判为可重试错误。模型请求的有限重试由 @codelably/harness 的 RecoveryPolicy 配置。
