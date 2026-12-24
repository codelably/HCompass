import { http } from '@kit.NetworkKit';
import { cryptoFramework } from '@kit.CryptoArchitectureKit';
import { util } from '@kit.ArkTS';
import { Cancellation } from './Contracts';

export interface RegistrySource {
  url: string;
  publicKey: string;
}

interface SignedIndex {
  payload: string;
  signature: string;
}

export function verifyIndex(text: string, publicKey: string): string {
  if (!text || text.length > 196608) throw new Error('Invalid envelope');
  const index = JSON.parse(text) as SignedIndex;
  if (typeof index.payload !== 'string' || typeof index.signature !== 'string' ||
    index.payload.length > 49152 || index.signature.length !== 344) throw new Error('Invalid signature');
  try {
    const codec = new util.Base64Helper();
    const key = cryptoFramework.createAsyKeyGenerator('RSA2048').convertKeySync({ data: codec.decodeSync(publicKey) }, null);
    const verify = cryptoFramework.createVerify('RSA2048|PKCS1|SHA256');
    verify.initSync(key.pubKey);
    const data = new util.TextEncoder().encodeInto(index.payload);
    if (!verify.verifySync({ data }, { data: codec.decodeSync(index.signature) })) throw new Error('Untrusted index');
    return index.payload;
  } catch (error) { throw new Error('Untrusted index'); }
}

export interface RemoteResponse {
  status: number;
  body: string;
  session: string;
}

export interface RemoteRequest {
  url: string;
  body: string;
  session: string;
  version: string;
  token: string;
  caData?: string;
}

export interface RemoteTransport {
  exchange(req: RemoteRequest, signal: Cancellation): Promise<RemoteResponse>;
}

export function checkEndpoint(url: string): void {
  if (url.length > 512 || !/^https:\/\/[a-zA-Z0-9-]+(\.[a-zA-Z0-9-]+)+(:[0-9]{1,5})?(\/[a-zA-Z0-9._~/-]*)?$/.test(url) ||
    url.includes('/..')) throw new Error('Expected host-configured HTTPS endpoint');
}

/** 只接收宿主配置的完整 HTTPS 端点，不解析目录内的 URL。 */
export class RemoteHttp implements RemoteTransport {
  async exchange(req: RemoteRequest, signal: Cancellation): Promise<RemoteResponse> {
    checkEndpoint(req.url);
    if (signal.isCancelled() || /[\r\n]/.test(req.token)) throw new Error('Invalid request');
    const client = http.createHttp();
    const off = signal.onCancel(() => client.destroy());
    try {
      const headers: Record<string, string> = {};
      headers['Accept'] = req.body ? 'application/json, text/event-stream' : 'application/json';
      if (req.body) headers['Content-Type'] = 'application/json';
      if (req.version) headers['MCP-Protocol-Version'] = req.version;
      if (req.session) headers['Mcp-Session-Id'] = req.session;
      if (req.token) headers['Authorization'] = 'Bearer ' + req.token;
      const options: http.HttpRequestOptions = {
        method: req.body ? http.RequestMethod.POST : http.RequestMethod.GET, header: headers,
        usingCache: false, expectDataType: http.HttpDataType.STRING, connectTimeout: 8000, readTimeout: 20000,
        maxRedirects: 0, maxLimit: 196608
      };
      if (req.caData) options.caData = req.caData;
      if (req.body) options.extraData = req.body;
      const response = await client.request(req.url, options);
      const map = response.header as Record<string, string>;
      const header = Object.keys(map).find((k: string) => k.toLowerCase() === 'mcp-session-id');
      return { status: response.responseCode, body: response.result as string, session: header ? map[header] : '' };
    } catch (error) {
      throw new Error('Remote request failed');
    } finally {
      off();
      if (!signal.isCancelled()) client.destroy();
    }
  }
}

export async function fetchIndex(source: RegistrySource, signal: Cancellation): Promise<string> {
  const response = await new RemoteHttp().exchange({ url: source.url, body: '', version: '', session: '', token: '' }, signal);
  if (signal.isCancelled() || response.status !== 200) throw new Error('Unavailable registry');
  return response.body;
}
