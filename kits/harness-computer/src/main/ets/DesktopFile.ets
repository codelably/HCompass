import { common } from '@kit.AbilityKit';
import { picker, fileUri, fileIo } from '@kit.CoreFileKit';
import { util } from '@kit.ArkTS';
import nativeWindow from 'libhcwindow.so';
import type { DocumentEdit } from './DesktopAgent';

function bytesOf(value: string): ArrayBuffer {
  return new util.TextEncoder().encodeInto(value).buffer as ArrayBuffer;
}

function readOriginal(path: string): ArrayBuffer {
  const file = fileIo.openSync(path, fileIo.OpenMode.READ_ONLY | fileIo.OpenMode.NOFOLLOW | fileIo.OpenMode.NONBLOCK);
  try {
    const info = fileIo.statSync(file.fd);
    if (!info.isFile() || info.size > 8192) throw new Error('Unsupported file');
    const data = new ArrayBuffer(info.size);
    if (info.size && fileIo.readSync(file.fd, data) !== info.size) throw new Error('Incomplete read');
    return data;
  } finally {
    fileIo.closeSync(file);
  }
}

function checkedText(original: ArrayBuffer): string {
  const value = util.TextDecoder.create('utf-8', { fatal: true, ignoreBOM: true }).decodeToString(new Uint8Array(original));
  if (value.length > 2000 || /[\x00-\x08\x0b\x0c\x0e-\x1f\x7f\u202a-\u202e\u2066-\u2069]/.test(value) ||
    bytesOf(value).byteLength !== original.byteLength) throw new Error('Invalid source');
  return value;
}

function nextText(edit: DocumentEdit, old: string): string {
  if (edit.mode === 'create') return edit.text;
  if (edit.mode === 'append') return old + edit.text;
  const from = edit.before ?? '';
  const index = old.indexOf(from);
  if (!from || index < 0 || index !== old.lastIndexOf(from)) throw new Error('Ambiguous');
  return old.slice(0, index) + edit.text + old.slice(index + from.length);
}

// The picker owns the directory choice. No listing, old contents, URI or descriptor enters the model loop.
export async function editDocument(context: common.UIAbilityContext, edit: DocumentEdit,
  check: () => void, submitted: () => void, review: (title: string, detail: string, button: string) => Promise<boolean>): Promise<string> {
  check();
  if (!canIUse('SystemCapability.FileManagement.UserFileService.FolderSelection')) {
    return '当前系统不支持选择文件夹，未写入。';
  }
  let folders: string[];
  try {
    folders = await new picker.DocumentViewPicker(context).select({
      selectMode: picker.DocumentSelectMode.FOLDER, maxSelectNumber: 1
    });
  } catch (error) {
    check();
    return '未获得所选目录的访问权限，未写入。';
  }
  check();
  if (folders.length !== 1) return '未选择目录，未写入文件。';
  let directory: string;
  let folder: fileIo.File;
  try {
    directory = new fileUri.FileUri(folders[0]).path;
    if (!directory || directory === '/' || !fileIo.lstatSync(directory).isDirectory() ||
      /[\x00-\x1f\x7f\u202a-\u202e\u2066-\u2069]/.test(directory)) throw new Error('Invalid folder');
    folder = fileIo.openSync(directory, fileIo.OpenMode.READ_ONLY | fileIo.OpenMode.DIR | fileIo.OpenMode.NOFOLLOW);
  } catch (error) {
    return '无法打开目标目录，请重新选择可访问的文件夹。未写入。';
  }
  try {
    const path = directory + '/' + edit.name;
    const copy = edit.mode === 'copy' || edit.mode === 'merge';
    const create = edit.mode === 'create' || copy;
    const label = edit.mode === 'merge' ? '合并另存' : copy ? '复制' : create ? '新建' : edit.mode === 'append' ? '追加' : '替换';
    const sources: string[] = copy ? (edit.second ? [edit.source!, edit.second] : [edit.source!]) : [];
    const inputs: string[] = [];
    let original = new ArrayBuffer(0);
    let old = '';
    let next: string;
    try {
      if (!create) {
        original = readOriginal(path);
        old = checkedText(original);
      }
      for (const source of sources) inputs.push(checkedText(readOriginal(directory + '/' + source)));
      next = copy ? inputs.join('\n') : nextText(edit, old);
    } catch (err) {
      return (err as Error).message === 'Ambiguous' ? '原文没有唯一匹配，请提供更完整的原文。未修改文件。' :
        '无法读取该文件。请在所选目录核对文件名、权限和 UTF-8 格式，原文最多 2000 字。未写入。';
    }
    if (next === old) return '内容没有变化，未写入文件。';
    if (next.length > 2000) return '修改后超过 2000 字，未写入文件。';
    const data = bytesOf(next);
    const detail = (copy ? '来源　' + sources.join('、') + '\n另存为　' : '') + path + (create ? '\n已有同名文件时不会覆盖。' : '\n原文\n' + old) + '\n写入后全文\n' + next;
    check();
    if (!await review(label + '文件内容？', detail, '确认写入')) return '未确认写入，文件保持不变。';
    check();
    try {
      for (let i = 0; i < sources.length; i++) {
        if (checkedText(readOriginal(directory + '/' + sources[i])) !== inputs[i]) return '来源文件已改变，未创建副本。';
      }
      const expected = fileIo.statSync(folder.fd);
      const current = fileIo.lstatSync(directory);
      if (!current.isDirectory() || current.ino !== expected.ino) return '所选目录已改变，未写入。';
    } catch (error) {
      return '无法再次核对所选目录，未写入。';
    }
    submitted();
    const status = nativeWindow.writeDocument(folder.fd, edit.name, create, original, data);
    if (status === 0) return '已' + label + '并回读核对「' + edit.name + '」，共 ' + data.byteLength + ' 字节。';
    if (status === 1) return '同名文件已存在，未覆盖。';
    if (status === 2) return '原文已变化或文件不可安全修改，未写入。';
    if (status === 3) return '系统不允许在此目录写入，请核对目录权限。未写入。';
    if (status === 4) return '写入失败，已回读核对原文恢复成功。';
    return '无法核实写入结果，请检查「' + edit.name + '」。未自动重试。';
  } finally { fileIo.closeSync(folder); }
}
