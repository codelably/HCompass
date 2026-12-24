import { common } from '@kit.AbilityKit';
import { relationalStore } from '@kit.ArkData';
import { util } from '@kit.ArkTS';
import { cryptoFramework } from '@kit.CryptoArchitectureKit';

function digest(code: string): string {
  const hash = cryptoFramework.createMd('SHA256');
  hash.updateSync({ data: new util.TextEncoder().encodeInto(code) });
  return new util.Base64Helper().encodeToStringSync(hash.digestSync().data);
}

/** 仅供本地开发配对。跨进程使用本应用的独立数据库，不复用账号、工作台或模型授权。 */
export class AgentAccess {
  private db: relationalStore.RdbStore;
  private constructor(db: relationalStore.RdbStore) {
    this.db = db;
    db.executeSync('CREATE TABLE IF NOT EXISTS agent_grant (slot INTEGER PRIMARY KEY, proof TEXT, lease TEXT, expiry INTEGER)');
  }

  static async open(context: common.Context): Promise<AgentAccess> {
    const db = await relationalStore.getRdbStore(context, { name: 'harness_agent_access.db',
      securityLevel: relationalStore.SecurityLevel.S3 });
    try { return new AgentAccess(db); }
    catch (error) {
      await db.close();
      throw new Error('Cannot open agent grants');
    }
  }

  async close(): Promise<void> {
    try { await this.db.close(); } catch (error) { /* 连接可能已随宿主关闭 */ }
  }

  issue(): string {
    const code = util.generateRandomUUID(true);
    this.db.executeSync('INSERT OR REPLACE INTO agent_grant VALUES(1,?,?,?)', [digest(code), '', Date.now() + 60000]);
    return code;
  }

  claim(code: string): string {
    if (!/^[a-f0-9-]{36}$/i.test(code)) return '';
    const lease = util.generateRandomUUID(true);
    const now = Date.now();
    this.db.executeSync("UPDATE agent_grant SET proof='',lease=?,expiry=? WHERE slot=1 AND proof=? AND expiry>?",
      [lease, now + 180000, digest(code), now]);
    return this.valid(lease) ? lease : '';
  }

  valid(lease: string): boolean {
    if (!lease) return false;
    try {
      const rows = this.db.querySqlSync('SELECT slot FROM agent_grant WHERE slot=1 AND lease=? AND expiry>?',
        [lease, Date.now()]);
      try { return rows.goToNextRow(); } finally { rows.close(); }
    } catch (err) { return false; }
  }

  revoke(): void { this.db.executeSync('DELETE FROM agent_grant WHERE slot=1'); }
}
