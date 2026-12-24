import { zlib } from '@kit.BasicServicesKit';
import { util } from '@kit.ArkTS';
import { fileIo } from '@kit.CoreFileKit';
import { pdfService } from '@kit.PDFKit';

function decode(bytes: ArrayBuffer): string {
  return util.TextDecoder.create('utf-8', { fatal: true }).decodeToString(new Uint8Array(bytes));
}

async function inflate(data: ArrayBuffer, length: number): Promise<ArrayBuffer> {
  const zip = await zlib.createZip();
  const stream: zlib.ZStream = {};
  if (await zip.inflateInit2(stream, -15) !== zlib.ReturnStatus.OK) throw new Error('Invalid compressed document');
  try {
    stream.nextIn = data;
    stream.availableIn = data.byteLength;
    stream.nextOut = new ArrayBuffer(length + 1);
    stream.availableOut = length + 1;
    const state = await zip.inflate(stream, zlib.CompressFlushMode.FINISH);
    const result = await zip.getZStream();
    if (state !== zlib.ReturnStatus.STREAM_END || result.totalOut !== length || result.totalIn !== data.byteLength) throw new Error('Invalid stream');
    return stream.nextOut.slice(0, length);
  } finally { await zip.inflateEnd(stream); }
}

// 只在内存内查找 word/document.xml，从不展开整个归档或解析外部关系。
async function documentPart(data: ArrayBuffer): Promise<string> {
  const view = new DataView(data);
  const end = data.byteLength - 22;
  if (end < 0 || end > 4194304 || view.getUint32(end, true) !== 0x06054b50 ||
    view.getUint32(end + 4, true) !== 0 || view.getUint16(end + 20, true) !== 0) throw new Error('Unsupported ZIP');
  const count = view.getUint16(end + 10, true);
  let pos = view.getUint32(end + 16, true);
  const central = pos;
  if (count > 1024 || count !== view.getUint16(end + 8, true) ||
    central + view.getUint32(end + 12, true) !== end) throw new Error('Invalid directory');
  let result = '';
  for (let i = 0; i < count; i++) {
    if (view.getUint32(pos, true) !== 0x02014b50) throw new Error('Invalid entry');
    const nameSize = view.getUint16(pos + 28, true);
    const next = pos + 46 + nameSize + view.getUint16(pos + 30, true) + view.getUint16(pos + 32, true);
    if (next > end) throw new Error('Invalid length');
    const name = decode(data.slice(pos + 46, pos + 46 + nameSize));
    if (name === 'word/document.xml') {
      const offset = view.getUint32(pos + 42, true);
      const method = view.getUint16(pos + 10, true);
      const packed = view.getUint32(pos + 20, true);
      const size = view.getUint32(pos + 24, true);
      const start = offset + 30 + view.getUint16(offset + 26, true) + view.getUint16(offset + 28, true);
      if (result || size < 1 || size > 1048576 || (method !== 0 && method !== 8) || start + packed > central ||
        (view.getUint16(pos + 8, true) & 1) || view.getUint32(offset, true) !== 0x04034b50 ||
        view.getUint16(offset + 8, true) !== method || (view.getUint16(offset + 6, true) & 1) ||
        view.getUint16(offset + 26, true) !== nameSize ||
        decode(data.slice(offset + 30, offset + 30 + nameSize)) !== name) throw new Error('Unsupported document');
      const bytes = data.slice(start, start + packed);
      const body = method === 8 ? await inflate(bytes, size) : bytes;
      const checksum = await zlib.createChecksum();
      if (body.byteLength !== size || ((await checksum.crc32(0, body)) >>> 0) !== view.getUint32(pos + 16, true)) {
        throw new Error('Bad document CRC');
      }
      result = decode(body);
    }
    pos = next;
  }
  if (pos !== end || !result) throw new Error('Missing document');
  return result;
}

export async function docxText(data: ArrayBuffer): Promise<string> {
  const xml = await documentPart(data);
  if (/<!DOCTYPE|<!ENTITY|<!\[CDATA\[/i.test(xml) || !xml.includes('<w:body')) throw new Error('Unsupported XML');
  // 仅取正文文本节点，不解释字段代码、宏、脚本、外链或嵌入对象。
  const rows = xml.replace(/<!--[\s\S]*?-->/g, '').match(/<w:t(?:\s[^<>]*)?>[^<]*<\/w:t>|<\/w:p>|<w:(?:br|tab)(?:\s[^<>]*)?\/>/g) ?? [];
  const text = rows.map((row: string) => {
    if (row === '</w:p>' || row.startsWith('<w:br')) return '\n';
    if (row.startsWith('<w:tab')) return '\t';
    return row.slice(row.indexOf('>') + 1, -6).replace(/&lt;/g, '<').replace(/&gt;/g, '>').replace(/&quot;/g, '"')
      .replace(/&apos;/g, "'").replace(/&amp;/g, '&');
  }).join('').trim();
  if (!text || text.length > 65536) throw new Error('Unsupported length');
  return text;
}

export async function pdfText(data: ArrayBuffer, cache: string): Promise<string> {
  if (!canIUse('SystemCapability.OfficeService.PDFService.Core')) throw new Error('PDF unavailable');
  const path = cache + '/harness-' + util.generateRandomUUID(true) + '.pdf';
  const file = await fileIo.open(path, fileIo.OpenMode.CREATE | fileIo.OpenMode.WRITE_ONLY | fileIo.OpenMode.TRUNC);
  try {
    try {
      if (await fileIo.write(file.fd, data) !== data.byteLength) throw new Error('Incomplete PDF');
    } finally { await fileIo.close(file); }
    let doc: pdfService.PdfDocument;
    try { doc = new pdfService.PdfDocument(); }
    catch (err) { throw new Error('PDF unavailable'); }
    try {
      if (doc.loadDocument(path) !== pdfService.ParseResult.PARSE_SUCCESS) throw new Error('Invalid PDF');
      const count = doc.getPageCount();
      if (count > 100) throw new Error('Too many pages');
      let result = '';
      for (let i = 0; i < count; i++) {
        const page = doc.getPage(i);
        try {
          const text = page.getTextContent().trim();
          if (text) result += '[第 ' + (i + 1) + ' 页]\n' + text + '\n';
          if (result.length > 65536) throw new Error('Document too long');
        } finally { page.release(); }
        if (i % 5 === 4) await new Promise<void>((done) => { setTimeout(done, 0); });
      }
      if (!result) throw new Error('No PDF text layer');
      return result.trim();
    } finally { doc.releaseDocument(); }
  } finally { await fileIo.unlink(path); }
}
