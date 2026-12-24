# Harness LLM 更新日志

## 1.0.0

- 提供 OpenAI Chat Completions、OpenAI Responses、Anthropic Messages 和 Gemini 四种协议适配，支持服务预设、模型发现及连接测试。
- 支持流式回复、图片输入、工具调用提议、用量统计和取消。实际能力取决于模型与所选协议。
- 提供 `ModelRouter` 固定单次任务的模型，支持备用模型及 HTTP 故障分类。凭据由宿主提供。
