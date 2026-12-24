export interface ProjectEdit {
  name: string;
  oldText: string;
  newText: string;
}

export interface PatchPlan {
  edits: ProjectEdit[];
}

export interface PatchRecord {
  operation: string;
  edits: ProjectEdit[];
}

export interface ProjectNode {
  path: string;
  folder: boolean;
  depth: number;
  label: string;
}

export function validFolder(name: string): boolean {
  return /^[a-zA-Z0-9_\u3400-\u9fff][a-zA-Z0-9_. \u3400-\u9fff-]{0,63}$/.test(name) &&
    !name.includes('..') && !/[. ]$/.test(name) &&
    !['node_modules', 'oh_modules', 'build', 'dist', 'target', 'signature'].includes(name.toLowerCase());
}

// 仅作为会话数据库的逻辑键，绝不把模型提供的名字传入系统文件 API。
export function validProjectName(name: string): boolean {
  if (typeof name !== 'string' || name.length > 180) return false;
  const parts = name.split('/');
  const deepSource = /(^|\/)src\/(main|test|ohosTest)\/ets\//.test(name);
  if (parts.length > (deepSource ? 10 : 5)) return false;
  const leaf = parts.pop() ?? '';
  return parts.every((part: string) => validFolder(part)) &&
    /^[a-zA-Z0-9_\u3400-\u9fff][a-zA-Z0-9_. \u3400-\u9fff-]{0,66}\.(txt|md|csv|json|json5|log|ets|ts|js|css|html|xml|yaml|yml)$/i.test(leaf) &&
    !leaf.includes('..');
}

export function projectNodes(names: string[], folded: string[]): ProjectNode[] {
  const nodes: ProjectNode[] = [];
  const seen = new Set<string>();
  for (const name of names.slice().sort()) {
    const path = name.split('/');
    let parent = '';
    for (let i = 0; i < path.length; i++) {
      parent = (parent ? parent + '/' : '') + path[i];
      const folder = i < path.length - 1;
      if (!seen.has(parent)) {
        nodes.push({ path: parent, label: path[i], depth: i, folder });
        seen.add(parent);
      }
      if (folder && folded.includes(parent)) break;
    }
  }
  return nodes;
}

export function parsePatch(input: string): ProjectEdit[] {
  const plan = JSON.parse(input) as PatchPlan;
  if (!plan || Object.keys(plan).length !== 1 || !Array.isArray(plan.edits) ||
    plan.edits.length < 2 || plan.edits.length > 6 || input.length > 16000) throw new Error('Invalid patch');
  const seen = new Set<string>();
  for (const item of plan.edits) {
    if (!item || Object.keys(item).length !== 3 || !validProjectName(item.name) || seen.has(item.name) ||
      typeof item.oldText !== 'string' || typeof item.newText !== 'string' || !item.oldText.trim() ||
      item.oldText.length > 2000 || item.newText.length > 4000 || item.oldText === item.newText ||
      /[\u0000-\u0008\u000b\u000c\u000e-\u001f\u202a-\u202e\u2066-\u2069]/.test(item.oldText + item.newText)) {
      throw new Error('Invalid patch item');
    }
    seen.add(item.name);
  }
  return plan.edits;
}

export function diffLines(text: string, prefix: string): string {
  if (!text) return '（删除片段）';
  return text.split('\n').map((line: string) => prefix + line.replace(/\r/g, '␍').replace(/\t/g, '⇥')).join('\n');
}

export const demoPatch: PatchPlan = {
  edits: [
    { name: 'src/Release.ets', oldText: "const stage = 'preview';", newText: "const stage = 'stable';" },
    { name: 'docs/release.md', oldText: '发布渠道：preview', newText: '发布渠道：stable' }
  ]
};

/** 只诊断导入的副本，不读取外部路径、不执行源代码。 */
export function diagnoseDocument(name: string, text: string): string[] {
  const findings: string[] = [];
  if (/\.json$/i.test(name)) {
    try { JSON.parse(text); }
    catch (err) { findings.push(name + ' · JSON 格式无效'); }
  }
  const lines = text.split(/\r\n?|\n/);
  for (let index = 0; index < lines.length; index++) {
    if (/^(<{7}|>{7}|\|{7})(\s|$)/.test(lines[index])) {
      findings.push(name + ' · 第 ' + (index + 1) + ' 行 · 疑似合并冲突标记');
      if (findings.length >= 6) break;
    }
  }
  return findings;
}
