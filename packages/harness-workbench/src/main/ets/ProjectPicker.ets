import { common } from '@kit.AbilityKit';
import { fileIo, fileUri, picker } from '@kit.CoreFileKit';
import { util } from '@kit.ArkTS';
import { validFolder, validProjectName } from './Project';
import { ArtifactVersion, compareOriginal, firstDifference } from '@codelably/harness';
import { DocumentText, SourceLink, textDigest, byteDigest } from './SessionTools';

export interface ImportCandidate {
  name: string;
  uri: string;
}

export class ProjectPicker {
  private seen: number = 0;
  private candidates: ImportCandidate[] = [];
  skipped: number = 0;
  links: SourceLink[] = [];

  async choose(context: common.UIAbilityContext, directory: boolean): Promise<ImportCandidate[]> {
    const view = new picker.DocumentViewPicker(context);
    if (directory) {
      let selected: string[] = [];
      if (canIUse('SystemCapability.FileManagement.UserFileService.FolderSelection')) {
        selected = await view.select({ selectMode: picker.DocumentSelectMode.FOLDER });
      } else throw new Error('Unavailable');
      if (selected.length === 1) {
        const root = new fileUri.FileUri(selected[0]).path;
        if (!root || root === '/' || !(await fileIo.lstat(root)).isDirectory()) throw new Error('Invalid folder');
        await this.scan(root, '', 0);
      }
    } else {
      const selected = await view.select({ maxSelectNumber: 20 });
      for (const uri of selected) {
        const name = new fileUri.FileUri(uri).name;
        if (validProjectName(name) && !name.includes('/')) this.candidates.push({ name, uri });
        else this.skipped++;
      }
    }
    return this.candidates;
  }

  private async scan(folder: string, prefix: string, depth: number): Promise<void> {
    const entries = await fileIo.listFile(folder, { recursion: false, listNum: 201 });
    for (const entry of entries.sort()) {
      if (++this.seen > 200 || this.candidates.length >= 60) { this.skipped++; break; }
      const name = prefix + entry;
      if (!validFolder(entry) && (!validProjectName(entry) || entry.includes('/'))) { this.skipped++; continue; }
      const path = folder + '/' + entry;
      const info = await fileIo.lstat(path);
      if (info.isDirectory() && depth < 4 && validFolder(entry)) {
        await this.scan(path, name + '/', depth + 1);
      } else if (info.isFile() && validProjectName(name) && info.size > 0 && info.size <= 65536) {
        this.candidates.push({ name, uri: path });
      } else this.skipped++;
    }
  }

  async read(items: ImportCandidate[]): Promise<DocumentText[]> {
    if (!items.length || items.length > 20 || items.some((item: ImportCandidate) => !this.candidates.includes(item))) {
      throw new Error('Unexpected selection');
    }
    this.links = [];
    const docs: DocumentText[] = [];
    for (const item of items) {
      const file = await fileIo.open(item.uri, fileIo.OpenMode.READ_ONLY | fileIo.OpenMode.NOFOLLOW);
      try {
        const info = await fileIo.stat(file.fd);
        if (!info.isFile() || info.size < 1 || info.size > 65536) throw new Error('Invalid file');
        const data = new ArrayBuffer(info.size);
        if (await fileIo.read(file.fd, data) !== info.size) throw new Error('Incomplete file');
        const text = util.TextDecoder.create('utf-8', { fatal: true }).decodeToString(new Uint8Array(data));
        docs.push({ name: item.name, text });
        this.links.push(sourceLink(item.uri, data));
      } finally { await fileIo.close(file); }
    }
    return docs;
  }
}

function originId(uri: string): string {
  const path = uri.startsWith('file://docs/') ? new fileUri.FileUri(uri).path : uri;
  return textDigest(path);
}

export function sourceLink(uri: string, raw: ArrayBuffer): SourceLink {
  return { original: originId(uri), baseline: byteDigest(new Uint8Array(raw)) };
}

export interface OriginalReview {
  uri: string;
  detail: string;
  allowed: boolean;
}

function originalBytes(file: fileIo.File): ArrayBuffer {
  const info = fileIo.statSync(file.fd);
  if (!info.isFile() || info.size < 1 || info.size > 65536) throw new Error('Invalid original');
  const bytes = new ArrayBuffer(info.size);
  if (fileIo.readSync(file.fd, bytes, { offset: 0 }) !== info.size) throw new Error('Partial original');
  return bytes;
}

export async function reviewOriginal(context: common.UIAbilityContext, version: ArtifactVersion,
  body: string): Promise<OriginalReview | undefined> {
  const paths = await new picker.DocumentViewPicker(context).select({ maxSelectNumber: 1 });
  if (paths.length !== 1) return undefined;
  const uri = paths[0];
  if (originId(uri) !== version.original) return { uri: '', detail: '所选文件并非原件。请选择原路径或另存。', allowed: false };
  const file = await fileIo.open(uri, fileIo.OpenMode.READ_ONLY | fileIo.OpenMode.NOFOLLOW);
  try {
    const raw = originalBytes(file);
    const link = sourceLink(uri, raw);
    const reason = compareOriginal(version, link.original, link.baseline);
    const before = util.TextDecoder.create('utf-8', { fatal: true }).decodeToString(new Uint8Array(raw));
    const difference = firstDifference(before, body);
    const allowed = !reason && before !== body && textDigest(before) === link.baseline &&
      new util.TextEncoder().encodeInto(body).byteLength <= 65536;
    const header = reason ? reason + '，已阻止写回。可另存副本。' : before === body ? '与原件一致，无需写回。' :
      allowed ? '原件未变 · 确认后替换 ' + file.name + ' 全文' : '编码或大小不支持写回，请另存。';
    return { uri: allowed ? uri : '', detail: header + '\n' + difference, allowed };
  } finally { await fileIo.close(file); }
}

function replaceBytes(file: fileIo.File, data: ArrayBuffer): void {
  if (fileIo.writeSync(file.fd, data, { offset: 0 }) !== data.byteLength) throw new Error('Short write');
  fileIo.truncateSync(file.fd, data.byteLength);
  fileIo.fdatasyncSync(file.fd);
  if (byteDigest(new Uint8Array(originalBytes(file))) !== byteDigest(new Uint8Array(data))) throw new Error('Verify failed');
}

// 不持久化 URI。确认后在同一个文件描述符上加锁、复核、写入并回读。
export function writeOriginal(uri: string, version: ArtifactVersion, body: string): string {
  const bytes = new util.TextEncoder().encodeInto(body);
  if (!version.original || originId(uri) !== version.original || textDigest(body) !== version.digest ||
    !bytes.length || bytes.byteLength > 65536) throw new Error('Invalid request');
  const file = fileIo.openSync(uri, fileIo.OpenMode.READ_WRITE | fileIo.OpenMode.NOFOLLOW);
  try {
    file.tryLock(true);
    const before = originalBytes(file);
    if (compareOriginal(version, originId(uri), byteDigest(new Uint8Array(before))) ||
      textDigest(util.TextDecoder.create('utf-8', { fatal: true }).decodeToString(new Uint8Array(before))) !== version.baseline) {
      throw new Error('Original changed');
    }
    try { replaceBytes(file, bytes.buffer as ArrayBuffer); }
    catch (err) {
      try { replaceBytes(file, before); } catch (restore) { throw new Error('Check original'); }
      throw new Error('Restored');
    }
    return file.name;
  } finally { fileIo.closeSync(file); }
}

export async function saveCopy(context: common.UIAbilityContext, name: string, text: string,
  check: () => void, original: string): Promise<string> {
  const pickerView = new picker.DocumentViewPicker(context);
  const leaf = name.split('/').pop() ?? name;
  const dot = leaf.lastIndexOf('.');
  const suffix = '-' + Date.now();
  const fresh = dot > 0 ? leaf.slice(0, dot) + suffix + leaf.slice(dot) : leaf + suffix;
  const paths = await pickerView.save({ newFileNames: [fresh] });
  if (!paths.length) return '';
  if (original && originId(paths[0]) === original) throw new Error('Original selected');
  const file = await fileIo.open(paths[0], fileIo.OpenMode.WRITE_ONLY | fileIo.OpenMode.NOFOLLOW);
  try {
    check();
    const info = fileIo.statSync(file.fd);
    if (!info.isFile() || info.size !== 0) throw new Error('Nonempty target');
    const data = new util.TextEncoder().encodeInto(text);
    if (fileIo.writeSync(file.fd, data.buffer) !== data.byteLength) throw new Error('Incomplete write');
    return file.name;
  } finally { await fileIo.close(file); }
}

export async function exportDocument(context: common.UIAbilityContext, name: string, text: string): Promise<boolean> {
  return !!(await saveCopy(context, name, text, () => {}, ''));
}

export async function pickManifest(context: common.UIAbilityContext): Promise<string> {
  const pickerView = new picker.DocumentViewPicker(context);
  const paths = await pickerView.select({ maxSelectNumber: 1, fileSuffixFilters: ['项目清单|.json'] });
  if (!paths.length) return '';
  const file = await fileIo.open(paths[0], fileIo.OpenMode.READ_ONLY);
  try {
    const size = (await fileIo.stat(file.fd)).size;
    if (size < 1 || size > 8192) throw new Error('Bad file');
    const data = new ArrayBuffer(size);
    if (await fileIo.read(file.fd, data) !== size) throw new Error('Incomplete read');
    return util.TextDecoder.create('utf-8', { fatal: true }).decodeToString(new Uint8Array(data));
  } finally { await fileIo.close(file); }
}
