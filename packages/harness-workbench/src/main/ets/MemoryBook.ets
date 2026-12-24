import { relationalStore } from '@kit.ArkData';
import { util } from '@kit.ArkTS';

export interface MemoryCard {
  id: string;
  category: string;
  body: string;
  origin: string;
}

export const memoryTypes: string[] = ['偏好', '约束', '决定', '事实'];

export function suggestMemory(input: string, origin: string): MemoryCard | undefined {
  // 只从用户明确表态的单行文字提取。排除工作台拼装的引用、目标、附件和工具结果。
  const text = input.trim();
  if (text.length < 5 || text.length > 300 || /[\r\n\u0000]|【|参考资料|密码|口令|密钥|令牌|私钥|token|password|secret|api[ _-]?key|bearer|sk-/i.test(text)) return undefined;
  let category = '';
  if (/^(我喜欢|我习惯|我偏好|以后请|优先使用|偏好[：:])/.test(text)) category = '偏好';
  else if (/^(不要|禁止|必须|约束[：:])/.test(text)) category = '约束';
  else if (/^(决定|已确定|我们采用|采用方案)/.test(text)) category = '决定';
  else if (/^(请记住|记住[：:]|项目使用|项目基于)/.test(text)) category = '事实';
  if (!category || /[?？]$/.test(text)) return undefined;
  return { id: '', category, body: text, origin };
}

/** 条目独立于会话存放。编辑时换新标识，旧引用和旧窗口无法误用新内容。 */
export class MemoryBook {
  private db: relationalStore.RdbStore;
  private owner: string;

  constructor(db: relationalStore.RdbStore, owner: string) {
    this.db = db;
    this.owner = owner;
    db.executeSync('CREATE TABLE IF NOT EXISTS hh_cards (owner TEXT NOT NULL,id TEXT PRIMARY KEY,' +
      'category TEXT NOT NULL,body TEXT NOT NULL,origin TEXT NOT NULL,UNIQUE(owner,body))');
    db.executeSync('CREATE TABLE IF NOT EXISTS hh_context_settings (owner TEXT PRIMARY KEY,budget TEXT NOT NULL)');
  }

  budget(): number {
    const rows = this.db.querySqlSync('SELECT budget FROM hh_context_settings WHERE owner=?', [this.owner]);
    try { return rows.goToNextRow() ? Number(rows.getString(0)) : 8192; }
    finally { rows.close(); }
  }

  setBudget(value: number): void {
    if (![2048, 4096, 8192, 16384].includes(value)) throw new Error('Invalid budget');
    this.db.executeSync('INSERT OR REPLACE INTO hh_context_settings VALUES(?,?)', [this.owner, value.toString()]);
  }

  list(): MemoryCard[] {
    const rows = this.db.querySqlSync('SELECT id,category,body,origin FROM hh_cards WHERE owner=? ORDER BY rowid DESC', [this.owner]);
    const result: MemoryCard[] = [];
    try {
      while (rows.goToNextRow()) {
        result.push({ id: rows.getString(0), category: rows.getString(1), body: rows.getString(2), origin: rows.getString(3) });
      }
      return result;
    } finally { rows.close(); }
  }

  change(before: MemoryCard, category: string, value: string, remove: boolean): void {
    const text = value.trim();
    if (!remove && (!text || text.length > 400 || !memoryTypes.includes(category) || text.includes('\u0000'))) {
      throw new Error('Invalid memory');
    }
    this.db.beginTransaction();
    try {
      const cards = this.list();
      const previous = cards.find((card: MemoryCard) => card.id === before.id);
      if (remove || before.id) {
        if (!previous || previous.body !== before.body || previous.category !== before.category) throw new Error('Stale card');
        this.db.executeSync('DELETE FROM hh_cards WHERE owner=? AND id=?', [this.owner, previous.id]);
      } else if (cards.length >= 60) throw new Error('Limit');
      if (!remove) {
        const origin = previous?.origin ?? (before.origin.startsWith('用户消息 #') ? before.origin : '手动添加');
        this.db.executeSync('INSERT INTO hh_cards VALUES(?,?,?,?,?)', [this.owner, util.generateRandomUUID(), category, text, origin]);
      }
      this.db.commit();
    } catch (err) {
      this.db.rollBack();
      throw new Error('Memory conflict');
    }
  }
}

function memoryWords(value: string): Set<string> {
  const words = new Set<string>();
  const pieces = value.toLowerCase().match(/[a-z0-9_]{2,}|[\u3400-\u9fff]{2,}/g) ?? [];
  for (const piece of pieces) {
    if (/^[a-z0-9_]/.test(piece)) words.add(piece);
    else {
      for (let i = 1; i < piece.length; i++) {
        const word = piece.slice(i - 1, i + 1);
        if (!['请用', '请帮', '需要', '我们', '可以', '必须', '不要', '一个', '进行', '我的'].includes(word)) words.add(word);
      }
    }
  }
  return words;
}

interface MemoryRank {
  card: MemoryCard;
  score: number;
}

export function recommendCards(cards: MemoryCard[], input: string): MemoryCard[] {
  const terms = memoryWords(input.slice(0, 2000));
  if (!terms.size) return [];
  const hits: MemoryRank[] = [];
  for (const card of cards) {
    const words = memoryWords(card.body);
    let score = 0;
    words.forEach((word: string) => { if (terms.has(word)) score++; });
    if (score) hits.push({ card, score });
  }
  hits.sort((a: MemoryRank, b: MemoryRank) => b.score - a.score);
  return hits.slice(0, 3).map((hit: MemoryRank) => hit.card);
}
