const {test}=require('node:test');
const assert=require('node:assert/strict');
const fs=require('node:fs');
const {stripTypeScriptTypes}=require('node:module');
const source=fs.readFileSync(__dirname+'/../packages/harness-workbench/src/main/ets/DocumentReader.ets','utf8')
  .replace(/^import [^;]+;/gm,'').replace(/^export /gm,'');
const z=require('node:zlib');
function zipEntry(xml){
 const name=Buffer.from('word/document.xml'),data=Buffer.from(xml),packed=z.deflateRawSync(data);
 const l=Buffer.alloc(30),c=Buffer.alloc(46),e=Buffer.alloc(22);
 l.writeUInt32LE(0x04034b50);l.writeUInt16LE(20,4);l.writeUInt16LE(8,8);
 l.writeUInt32LE(z.crc32(data),14);l.writeUInt32LE(packed.length,18);l.writeUInt32LE(data.length,22);l.writeUInt16LE(name.length,26);
 c.writeUInt32LE(0x02014b50);c.writeUInt16LE(20,4);l.copy(c,6,4,30);
 e.writeUInt32LE(0x06054b50);e.writeUInt16LE(1,8);e.writeUInt16LE(1,10);e.writeUInt32LE(c.length+name.length,12);e.writeUInt32LE(l.length+name.length+packed.length,16);
 return Buffer.concat([l,name,packed,c,name,e]);
}
const docx=zipEntry('<w:document xmlns:w="http://schemas.openxmlformats.org/wordprocessingml/2006/main"><w:body><w:p><w:r><w:t>测试记录 &amp; HX417</w:t></w:r></w:p></w:body></w:document>');

const zlib={
  ReturnStatus:{OK:0,STREAM_END:1},CompressFlushMode:{FINISH:4},
  async createChecksum(){return {crc32:(seed,body)=>z.crc32(new Uint8Array(body),seed)}},
  async createZip(){
    let state;
    return {
      async inflateInit2(s,bits){assert.equal(bits,-15);return 0},
      async inflate(s){
        const bytes=z.inflateRawSync(new Uint8Array(s.nextIn),{maxOutputLength:s.availableOut});
        new Uint8Array(s.nextOut).set(bytes);state={totalOut:bytes.length,totalIn:s.availableIn};return 1
      },
      async getZStream(){return state},async inflateEnd(){}
    }
  }
};
const util={TextDecoder:{create:()=>({decodeToString:x=>new TextDecoder('utf-8',{fatal:true}).decode(x)})}};
const {docxText,pdfText}=new Function('zlib','util','canIUse',stripTypeScriptTypes(source,{mode:'transform'})+
  '\nreturn {docxText,pdfText}')(zlib,util,()=>false);
const data=b=>new Uint8Array(b).buffer;
test('DOCX 提取正文并校验 CRC、长度和条目，拒绝外部实体与损坏的目录',async()=>{
  assert.equal(await docxText(data(docx)),'测试记录 & HX417');
  const bad=Buffer.from(docx);bad[bad.indexOf(Buffer.from('504b0102','hex'))+16]^=1;
  const big=Buffer.from(docx);big.writeUInt32LE(2000000,big.indexOf(Buffer.from('504b0102','hex'))+24);
  for(const bytes of [bad,big,docx.subarray(0,30),zipEntry('<!DOCTYPE foo><w:body><w:t>hello</w:t></w:body>'),
    zipEntry('<w:body><w:t>'+'a'.repeat(65537)+'</w:t></w:body>')])await assert.rejects(docxText(data(bytes)));
});
test('缺少 PDF 系统能力时不会创建临时文件',async()=>{
  await assert.rejects(pdfText(new ArrayBuffer(1),''),/PDF unavailable/);
});
