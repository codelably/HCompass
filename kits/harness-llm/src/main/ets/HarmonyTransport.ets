import { util } from '@kit.ArkTS';
import { HttpStatusError, contextOverflow } from './HttpStatusError';
import { http } from '@kit.NetworkKit';
import { Cancellation, StreamTransport, WireRequest } from './Contracts';

interface Headers {
  'Content-Type': string;
  Accept: string;
  Authorization?: string;
  'x-api-key'?: string;
  'anthropic-version'?: string;
  'x-goog-api-key'?: string;
}

export class HarmonyTransport implements StreamTransport {
  private credential: () => Promise<string>;
  private baseURL: string;
  constructor(baseURL: string, credential: () => Promise<string>) {
    this.baseURL = baseURL;
    this.credential = credential;
  }

  async send(wire: WireRequest, receive: (chunk: Uint8Array) => void, signal: Cancellation): Promise<void> {
    if (!wire.url.startsWith(this.baseURL + '/') || !this.baseURL.startsWith('https://')) {
      throw new Error('Untrusted endpoint');
    }
    if (signal.isCancelled()) throw new Error('Cancelled');
    const token = await this.credential();
    if (!token || signal.isCancelled()) throw new Error('Credential unavailable');
    const accept = wire.method === 'GET' ? 'application/json' : 'text/event-stream';
    let header: Headers;
    if (wire.protocol === 'anthropic-messages') {
      header = { 'Content-Type': 'application/json', Accept: accept, 'x-api-key': token,
        'anthropic-version': '2023-06-01' };
    } else if (wire.protocol === 'google-generative-ai') {
      header = { 'Content-Type': 'application/json', Accept: accept, 'x-goog-api-key': token };
    } else {
      header = { 'Content-Type': 'application/json', Accept: accept, Authorization: 'Bearer ' + token };
    }
    const request = http.createHttp();
    let faultTimer = -1;
    let off: () => void = (): void => {};
    try {
      await new Promise<void>((resolve, reject) => {
        let status = 0;
        let buffered: Uint8Array[] = [];
        let size = 0;
        const rejectHttp = (): void => {
          if (settled) return;
          let overflow = false;
          if (size > 0 && size <= 8192 && (status === 400 || status === 413 || status === 422)) {
            const body = new Uint8Array(size);
            let cursor = 0;
            for (const chunk of buffered) { body.set(chunk, cursor); cursor += chunk.length; }
            overflow = contextOverflow(util.TextDecoder.create('utf-8').decodeToString(body));
          }
          settled = true;
          reject(new HttpStatusError(status, overflow));
        };
        let ended = false;
        let settled = false;
        const fail = (): void => {
          if (settled) return;
          settled = true;
          reject(new Error('Stream failed'));
        };
        const complete = (): void => {
          if (status && ended && !settled) {
            if (status !== 200) { rejectHttp(); return; }
            settled = true;
            resolve();
          }
        };
        off = signal.onCancel(fail);
        if (settled) return;
        request.on('dataReceive', (data: ArrayBuffer) => {
          if (settled) return;
          if (status === 200) {
            try { receive(new Uint8Array(data)); } catch (error) { fail(); }
            return;
          }
          // 回调顺序因系统版本而异，状态码确认前不把错误响应送入 SSE 解码器。
          size += data.byteLength;
          if (!status && size > 1048576) { fail(); return; }
          if (data.byteLength && (!status || size <= 8192)) buffered.push(new Uint8Array(data));
        });
        request.on('dataEnd', () => { ended = true; complete(); });
        const options: http.HttpRequestOptions = {
          method: wire.method === 'GET' ? http.RequestMethod.GET : http.RequestMethod.POST, header, usingCache: false,
          connectTimeout: 10000, readTimeout: 60000, maxRedirects: 0
        };
        if (wire.method === 'POST') options.extraData = wire.body;
        request.requestInStream(wire.url, options).then((code: number) => {
          if (settled) return;
          status = code;
          if (code === 200) {
            for (const bytes of buffered) {
              if (settled) return;
              receive(bytes);
            }
            buffered = [];
          } else if (code !== 400 && code !== 413 && code !== 422) {
            rejectHttp();
            return;
          }
          if (code !== 200 && !ended) faultTimer = setTimeout(rejectHttp, 1000);
          complete();
        }).catch(fail);
      });
    } finally {
      clearTimeout(faultTimer);
      off();
      request.destroy();
    }
  }
}
