/** 每个条目是完整数据包。所有字段均为数据，不解析路径、脚本或表达式。 */
export interface Bundle {
  id: string;
  version: string;
  title: string;
  summary: string;
  kind: string;
  prompt: string;
  steps: string[];
}

export interface Catalog {
  schema: number;
  revision: number;
  expires: number;
  bundles: Bundle[];
  revoked: string[];
}

interface Grant {
  bundle: Bundle;
  enabled: boolean;
}

export interface PluginRow {
  bundle: Bundle;
  installed: boolean;
  enabled: boolean;
  update: boolean;
  blocked: string;
}

function fields(value: Object, allowed: string[]): void {
  if (!value || typeof value !== 'object' || Array.isArray(value) ||
    Object.keys(value).length !== allowed.length || Object.keys(value).some((k: string) => !allowed.includes(k))) {
    throw new Error('Unexpected fields');
  }
}

function validId(id: string): boolean {
  return typeof id === 'string' && /^[a-z][a-z0-9-]{0,30}(\.[a-z][a-z0-9-]{0,30}){1,3}$/.test(id);
}

function plain(text: string, max: number): boolean {
  return typeof text === 'string' && !!text.trim() && text.length <= max &&
    !/[\u0000-\u001f\u007f\u202a-\u202e\u2066-\u2069]|[{}<>]|:\/\//.test(text);
}

function validateBundle(b: Bundle): void {
  fields(b, ['id','version','title','summary','kind','prompt','steps']);
  if (!validId(b.id) || typeof b.version !== 'string' || !/^\d{1,5}\.\d{1,5}\.\d{1,5}$/.test(b.version) ||
    !plain(b.title, 36) || !plain(b.summary, 160) || !Array.isArray(b.steps)) throw new Error('Invalid bundle');
  if (b.kind === 'skill' && plain(b.prompt, 1500) && b.steps.length === 0) return;
  if (b.kind === 'workflow' && b.prompt === '' &&
    ['split,save_todos', 'split,unique,save_todos'].includes(b.steps.join(',')) &&
    b.steps.every((step: string) => typeof step === 'string' && !step.includes(','))) return;
  throw new Error('Unsupported bundle');
}

export function parseCatalog(raw: string): Catalog {
  if (!raw || raw.length > 49152) throw new Error('Catalog size');
  const c = JSON.parse(raw) as Catalog;
  fields(c, ['schema','revision','expires','bundles','revoked']);
  if (c.schema !== 1 || !Number.isSafeInteger(c.revision) || c.revision < 1 ||
    !Number.isSafeInteger(c.expires) || c.expires < 1 || !Array.isArray(c.bundles) || c.bundles.length > 32 ||
    !Array.isArray(c.revoked) || c.revoked.length > 128 || !c.revoked.every(validId)) throw new Error('Invalid catalog');
  const seen = new Set<string>();
  for (const b of c.bundles) {
    validateBundle(b);
    if (seen.has(b.id)) throw new Error('Duplicate bundle');
    seen.add(b.id);
  }
  return c;
}

/** 宿主负责先验证目录来源。每次变更先持久化，成功后才替换当前授权。 */
export class PluginProfile {
  private catalog: Catalog;
  private epoch: number = 0;
  private current: () => boolean;
  private grants: Grant[] = [];
  private save: (state: string) => void;

  constructor(trusted: string, state: string, save: (state: string) => void, current: () => boolean = () => true) {
    this.current = current;
    this.catalog = parseCatalog(trusted);
    this.save = save;
    if (!state) return;
    const grants = JSON.parse(state) as Grant[];
    if (!Array.isArray(grants) || grants.length > 64) throw new Error('Invalid profile');
    const ids = new Set<string>();
    for (const grant of grants) {
      fields(grant, ['bundle', 'enabled']);
      validateBundle(grant.bundle);
      if (typeof grant.enabled !== 'boolean' || ids.has(grant.bundle.id)) throw new Error('Invalid grant');
      ids.add(grant.bundle.id);
    }
    this.grants = grants;
  }

  /** 同一版本先停用再启用也需要重新取得批准。 */
  generation(): number { return this.epoch; }

  revision(): number { return this.catalog.revision; }

  /** 缓存和授权必须在宿主的同一个事务内提交。撤回清单只增不减。 */
  refresh(trusted: string, commit: (state: string) => void): void {
    if (!this.current()) throw new Error('Stale profile');
    const next = parseCatalog(trusted);
    if (next.revision <= this.revision() || next.expires <= Date.now() ||
      this.catalog.revoked.some((id: string) => !next.revoked.includes(id))) throw new Error('Stale catalog');
    const grants: Grant[] = this.grants.map((g: Grant): Grant => {
      const current = next.bundles.find((b: Bundle) => b.id === g.bundle.id);
      return { bundle: g.bundle, enabled: g.enabled && !next.revoked.includes(g.bundle.id) &&
        JSON.stringify(current) === JSON.stringify(g.bundle) };
    });
    commit(JSON.stringify(grants));
    this.epoch++;
    this.catalog = next;
    this.grants = grants;
  }

  rows(tools: string[]): PluginRow[] {
    const current = this.current();
    const entries = this.catalog.bundles.slice();
    for (const g of this.grants) {
      if (!entries.some((b: Bundle) => b.id === g.bundle.id)) entries.push(g.bundle);
    }
    return entries.map((b: Bundle): PluginRow => {
      const grant = this.grants.find((g: Grant) => g.bundle.id === b.id);
      let reason = '';
      if (!current) reason = '工作区已变化';
      else if (this.catalog.revoked.includes(b.id)) reason = '已撤回';
      else if (!this.catalog.bundles.includes(b)) reason = '已下架';
      else if (this.catalog.expires <= Date.now()) reason = '目录已过期';
      else if (b.steps.includes('save_todos') && !tools.includes('save_todos')) reason = '需启用会议助手';
      const update = !!grant && JSON.stringify(grant.bundle) !== JSON.stringify(b);
      return { bundle: JSON.parse(JSON.stringify(b)) as Bundle, installed: !!grant,
        enabled: !!grant?.enabled && !update, update, blocked: reason };
    });
  }

  change(id: string, action: string, tools: string[]): void {
    if (!this.current()) throw new Error('Stale profile');
    const row = this.rows(tools).find((r: PluginRow) => r.bundle.id === id);
    if (!row) throw new Error('Unknown bundle');
    const next = this.grants.filter((g: Grant) => g.bundle.id !== id);
    const previous = this.grants.find((g: Grant) => g.bundle.id === id);
    if (action === 'install' && !row.blocked && (!previous || row.update)) {
      next.push({ bundle: row.bundle, enabled: false });
    } else if (action === 'enable' && previous && !row.update && !row.blocked) {
      next.push({ bundle: previous.bundle, enabled: true });
    } else if (action === 'disable' && previous) {
      next.push({ bundle: previous.bundle, enabled: false });
    } else if (action !== 'remove' || !previous) throw new Error('Unavailable action');
    if (next.length > 64) throw new Error('Profile full');
    this.save(JSON.stringify(next));
    this.epoch++;
    this.grants = next;
  }

  resolve(id: string, tools: string[]): Bundle {
    const row = this.rows(tools).find((r: PluginRow) => r.bundle.id === id);
    if (!row || !row.enabled || row.blocked) throw new Error('Bundle unavailable');
    return row.bundle;
  }
}
