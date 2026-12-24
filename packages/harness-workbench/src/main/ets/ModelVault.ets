import { asset } from '@kit.AssetStoreKit';
import { BusinessError } from '@kit.BasicServicesKit';
import { util } from '@kit.ArkTS';
import { cryptoFramework } from '@kit.CryptoArchitectureKit';
import { LLM, Protocol } from '@codelably/harness-llm';

export interface ModelRoute {
  provider: string;
  protocol: Protocol;
  baseURL: string;
  model: string;
  tools: boolean;
  meeting?: boolean;
}

interface StoredModel {
  route: ModelRoute;
  token: string;
}

export function routeKey(route: ModelRoute): string {
  return JSON.stringify([route.provider, route.protocol, route.baseURL, route.model, route.tools]);
}

/** 一个账号和工作区对应一个原子记录。地址和密钥一起更新，避免向新地址发送旧凭据。 */
export class ModelVault {
  private owner: string;

  constructor(owner: string) { this.owner = owner; }

  private query(): asset.AssetMap {
    const hash = cryptoFramework.createMd('SHA256');
    hash.updateSync({ data: new util.TextEncoder().encodeInto('harness.model.v1/' + this.owner) });
    const map: asset.AssetMap = new Map();
    map.set(asset.Tag.ALIAS, hash.digestSync().data);
    return map;
  }

  private async read(): Promise<StoredModel | undefined> {
    const query = this.query();
    query.set(asset.Tag.RETURN_TYPE, asset.ReturnType.ALL);
    let rows: asset.AssetMap[];
    try { rows = await asset.query(query); }
    catch (err) {
      if ((err as BusinessError).code === asset.ErrorCode.NOT_FOUND) return undefined;
      throw new Error('Model credential unavailable');
    }
    if (!rows.length) return undefined;
    const bytes = rows[0].get(asset.Tag.SECRET) as Uint8Array;
    try {
      const item = JSON.parse(util.TextDecoder.create('utf-8', { fatal: true }).decodeToString(bytes)) as StoredModel;
      if (!item.token || typeof item.token !== 'string' || typeof item.route.tools !== 'boolean') throw new Error('Invalid record');
      return item;
    } finally { bytes.fill(0); }
  }

  async route(): Promise<ModelRoute | undefined> {
    const item = await this.read();
    return item?.route;
  }

  client(route: ModelRoute): LLM {
    const expected = routeKey(route);
    return LLM.create({ provider: route.provider, protocol: route.protocol, baseURL: route.baseURL, model: route.model,
      capabilities: { toolCalling: route.tools }, credential: async (): Promise<string> => {
        const current = await this.read();
        if (!current || routeKey(current.route) !== expected) throw new Error('Model credential changed');
        return current.token;
      } });
  }

  async save(route: ModelRoute, token: string): Promise<void> {
    if (!token.trim() || /[\r\n]/.test(token)) throw new Error('Invalid credential');
    const client = this.client(route);
    if (route.baseURL !== client.baseURL) throw new Error('Use normalized endpoint');
    const item: StoredModel = { route, token };
    const bytes = new util.TextEncoder().encodeInto(JSON.stringify(item));
    try {
      if (bytes.length > 1024) throw new Error('Model profile too large');
      const row = this.query();
      row.set(asset.Tag.SECRET, bytes);
      row.set(asset.Tag.ACCESSIBILITY, asset.Accessibility.DEVICE_UNLOCKED);
      row.set(asset.Tag.SYNC_TYPE, asset.SyncType.NEVER);
      // 不申请卸载后保留资产的权限，沿用系统默认行为。
      row.set(asset.Tag.CONFLICT_RESOLUTION, asset.ConflictResolution.OVERWRITE);
      await asset.add(row);
    } finally { bytes.fill(0); }
  }

  async forget(): Promise<void> {
    try { await asset.remove(this.query()); }
    catch (err) {
      if ((err as BusinessError).code !== asset.ErrorCode.NOT_FOUND) throw new Error('Could not remove credential');
    }
  }
}
