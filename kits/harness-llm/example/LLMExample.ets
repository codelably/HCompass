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
