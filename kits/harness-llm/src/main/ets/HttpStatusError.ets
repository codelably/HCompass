/** 只保留可用于决策的分类，不把响应正文带入异常或事件日志。 */
export class HttpStatusError extends Error {
  readonly status: number;
  readonly contextOverflow: boolean;
  constructor(status: number, contextOverflow: boolean = false) {
    super('Model API HTTP ' + status);
    this.status = status;
    this.contextOverflow = contextOverflow && (status === 400 || status === 413 || status === 422);
  }
}

interface FaultDetail {
  code?: string;
  type?: string;
  message?: string;
}

interface FaultBody {
  error?: FaultDetail;
}

export function contextOverflow(body: string): boolean {
  try {
    const fault = (JSON.parse(body) as FaultBody).error;
    if (!fault) return false;
    const codes = ['context_length_exceeded', 'context_window_exceeded', 'prompt_too_long', 'input_too_long'];
    if (codes.includes(fault.code ?? '') || codes.includes(fault.type ?? '')) return true;
    return typeof fault.message === 'string' &&
      /(?:maximum context length is \d+ tokens|prompt is too long|input token count .{0,80}exceeds the maximum|exceeds the context window)/i.test(fault.message);
  } catch (err) { return false; }
}
