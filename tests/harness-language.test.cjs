const {test}=require('node:test');
const assert=require('node:assert/strict');
const path=require('node:path');
const fs=require('node:fs');
const {validArgs}=require('../tools/workstation-queue.cjs');
const {projectProfile}=require('../tools/harness-projects.cjs');
const {digest}=require('../tools/workstation-files.cjs');

const revision='a'.repeat(64);
const base={revision,action:'diagnostics'};
const location={revision,action:'definition',name:'src/view.ts',line:2,column:32};
test('language tool only permits a fixed operation, snapshot and bounded single-line edits',()=>{
  const allow=args=>validArgs('hcompass_language',args);
  assert.ok(allow(base));
  assert.ok(allow(location));
  const preview={...location,action:'preview',replacement:'const a = 1;'};
  assert.ok(allow(preview));
  for(const args of [{...base,path:'.'},{...base,revision:'old'},{...location,line:0},{...location,action:'execute'},
    {...preview,action:'hover'},{...preview,replacement:'test\nx'},{...preview,replacement:'a'.repeat(513)},
    {...preview,replacement:'\u202e'},{...preview,exe:'node'}])assert.equal(allow(args),false);
});
function setup(t){
  const root=fs.mkdtempSync(path.join(require('node:os').tmpdir(),'station-ts-'));
  t.after(()=>fs.rmSync(root,{recursive:true,force:true,maxRetries:4}));
  fs.mkdirSync(root+'/src');
  fs.writeFileSync(root+'/src/view.ts',"import { release } from './config';\r\nexport const version: number = release;\r\n");
  fs.writeFileSync(root+'/src/config.ts',"export const release: string = '2.1';");
  fs.writeFileSync(root+'/hidden.ts','export const release = 42;');
  return {root,id:'app',folders:[{path:'src',extensions:['ts']}],commands:[{id:'test',title:'测试',executable:'node',
    timeoutMs:1000,variants:[{id:'one',title:'版本',args:['--version']}]}]};
}
test('project language provider is opt-in and rejects relative compiler paths',t=>{
  const config=setup(t);
  assert.equal(projectProfile(config).language,undefined);
  assert.throws(()=>projectProfile({...config,typescript:'typescript.js'}));
});

const typescript=process.env.HCOMPASS_TYPESCRIPT;
test('SDK service resolves authorized symbols, previews a repair without writing and discards stale replies',
  {skip:!typescript && 'Set HCOMPASS_TYPESCRIPT to an absolute typescript.js path'},async t=>{
    const config=setup(t);
    const profile=projectProfile({...config,typescript});
    const {revision}=JSON.parse(profile.manifest());
    const request=async params=>JSON.parse(await profile.language({...params,revision}));
    const report=await request(base);
    assert.deepEqual(report.items.map(i=>[i.code,i.line,i.column]),[[2322,2,14]]);
    const def=await request(location);
    assert.equal(def.items[0].name,'src/config.ts');
    const refs=await request({...location,action:'references'});
    assert.equal(refs.total,3);
    assert.match((await request({...location,action:'hover'})).items[0].label,/string/);
    const file=config.root+'/src/view.ts',body=fs.readFileSync(file,'utf8');
    const preview=await request({...location,action:'preview',replacement:'export const version: string = release;'});
    assert.equal(preview.digest,digest(body.replace('number','string')));
    assert.equal(preview.total,0);
    assert.equal(fs.readFileSync(file,'utf8'),body);
    await assert.rejects(request({...location,name:'../hidden.ts'}));
    await assert.rejects(request({...location,line:10}));
    const running=request(base);
    await assert.rejects(request(base));
    fs.writeFileSync(file,"import { release } from '../hidden';");
    await assert.rejects(running);
    await assert.rejects(request(base));
    const next=JSON.parse(profile.manifest()).revision;
    const fresh=JSON.parse(await profile.language({...base,revision:next}));
    assert.equal(fresh.items[0].code,2307);
    fs.writeFileSync(file,"interface Service { run(): void; }\nclass App implements Service { run() {} }");
    const impl=JSON.parse(await profile.language({...location,action:'implementation',revision:JSON.parse(profile.manifest()).revision,line:1,column:12}));
    assert.equal(impl.items[0].line,2);
  });

test('联合复查仅接受 2 至 6 条互异的单行替换',()=>{
  const a={name:'src/view.ts',line:1,column:1,replacement:'const a = 1;'};
  const b={...a,line:2};
  const query={action:'previewBatch',revision,edits:[a,b]};
  const ok=edits=>validArgs('hcompass_language',{...query,edits});
  assert.ok(ok(query.edits));
  for(const edits of [[],[a],[a,a],[a,{...b,column:0}],[a,{...b,other:1}],
    [a,{...b,replacement:'x\ny'}],[a,{...b,replacement:'\ud800'}],Array.from({length:7},(_,i)=>({...a,line:i+1}))])
    assert.equal(ok(edits),false);
  assert.equal(validArgs('hcompass_language',{...query,action:'diagnostics'}),false);
  assert.equal(validArgs('hcompass_language',{...query,name:'override'}),false);
});

test('联合复查在同一快照检查跨文件类型和同文件多行，保留换行和原工程',
  {skip:!process.env.HCOMPASS_TYPESCRIPT},async t=>{
    const config=setup(t);
    const first="export const release: number = '2.1';\n";
    const second="import { release } from './config';\r\nexport const version: boolean = release;\r\nexport const label: number = 'beta';\r\n";
    fs.writeFileSync(config.root+'/src/config.ts',first);
    fs.writeFileSync(config.root+'/src/view.ts',second);
    const profile=projectProfile({...config,typescript:process.env.HCOMPASS_TYPESCRIPT});
    const manifest=JSON.parse(profile.manifest());
    assert.equal(manifest.batchPreview,true);
    const edits=[
      {name:'src/config.ts',line:1,column:1,replacement:"export const release: string = '2.1';"},
      {name:'src/view.ts',line:2,column:1,replacement:'export const version: string = release;'},
      {name:'src/view.ts',line:3,column:1,replacement:"export const label: string = 'beta';"}
    ];
    const request=async changes=>JSON.parse(await profile.language({action:'previewBatch',revision:manifest.revision,edits:changes}));
    assert.equal((await request(edits.slice(0,2))).total,1);
    const report=await request(edits);
    assert.equal(report.total,0);
    assert.equal(report.digest,digest(JSON.stringify([['src/config.ts',digest(first.replace('number','string'))],
      ['src/view.ts',digest(second.replace('boolean','string').replace('number','string'))]])));
    for(const other of [{name:'hidden.ts'},{line:40},{replacement:'one\nextra'}])
      await assert.rejects(request([edits[0],{...edits[1],...other}]));
    assert.equal(fs.readFileSync(config.root+'/src/config.ts','utf8'),first);
    assert.equal(fs.readFileSync(config.root+'/src/view.ts','utf8'),second);
  });

test('trace is read only, and main previews require exactly one edit',()=>{
  const allow=args=>validArgs('hcompass_language',args);
  const trace={...location,action:'trace'};
  assert.ok(allow(trace));
  assert.ok(!allow({...trace,replacement:'x'}));
  assert.ok(!allow({...trace,action:'previewMain'}));
  assert.ok(allow({...trace,action:'previewMain',replacement:'x'}));
});

test('trace resolves nested imported calls at the matcher and checks all main sources in memory',
  {skip:!typescript},async t=>{
    const config=setup(t);
    const name='src/test/sum.test.ts',main='src/main/ets/math.ts';
    const body="import {sum as add, MathTools} from '../main/ets/math';\r\n"+
      "expect(\r\n  MathTools.double(add(2, 3))\r\n).assertEqual(10); expect(0).assertEqual(1);\r\n";
    const code="export function sum(a:number,b:number) {\n  return a-b;\n}\n"+
      "export class MathTools { static double(x:number) {return 2*x;} }\n";
    for(const [file,text] of [[name,body],[main,code]]) {
      fs.mkdirSync(path.dirname(config.root+'/'+file),{recursive:true});
      fs.writeFileSync(config.root+'/'+file,text);
    }
    config.folders=[{path:'src/test',extensions:['ts']},{path:'src/main/ets',extensions:['ts']}];
    const profile=projectProfile({...config,typescript});
    const {revision}=JSON.parse(profile.manifest());
    const request=async params=>JSON.parse(await profile.language({revision,name,line:4,column:4,action:'trace',...params}));
    const trace=await request({});
    assert.equal(body.slice(trace.start,trace.end),"expect(\r\n  MathTools.double(add(2, 3))\r\n).assertEqual(10)");
    assert.deepEqual(trace.items.map(x=>[x.name,x.line,x.first,x.last]),[[main,4,4,4],[main,2,1,3]]);
    assert.ok(!JSON.stringify(trace).includes('return a-b'));
    assert.equal((await request({column:34})).total,0);
    const edit={action:'previewMain',name:main,line:2,column:3,replacement:'  return a+b;'};
    const preview=await request(edit);
    assert.equal(preview.total,0);
    assert.equal(preview.digest,digest(code.replace('a-b','a+b')));
    assert.ok((await request({...edit,replacement:'  return missing;'})).total>0);
    assert.ok((await request({...edit,action:'preview'})).total>0);
    await assert.rejects(request({...edit,name}));
    assert.equal(fs.readFileSync(config.root+'/'+main,'utf8'),code);
  });

test('trace follows immutable bindings and a return helper without exposing adjacent statements',
  {skip:!typescript},async t=>{
    const config=setup(t);
    const name='src/test/math.test.ts',main='src/main/ets/math.ts';
    const code='export function sum(a:number,b:number) {\n  return a-b;\n}\n';
    const body=["import {sum} from '../main/ets/math';",
      "function helper(a:number) { return sum(a,3); }",
      "const hidden='private';",
      "const actual=helper(2);",
      "const value=actual;",
      "expect(value).assertEqual(5);",
      "let mutable=sum(2,3);",
      "mutable=0; expect(mutable).assertEqual(5);",
      "function cycle(x:number):number{return cycle(x);}",
      "expect(cycle(1)).assertEqual(3);"].join('\r\n');
    for(const [file,text] of [[name,body],[main,code]]) {
      fs.mkdirSync(path.dirname(config.root+'/'+file),{recursive:true});
      fs.writeFileSync(config.root+'/'+file,text);
    }
    config.folders=[{path:'src/test',extensions:['ts']},{path:'src/main/ets',extensions:['ts']}];
    const profile=projectProfile({...config,typescript});
    const {revision}=JSON.parse(profile.manifest());
    const trace=async line=>JSON.parse(await profile.language({revision,name,line,column:line===8?32:17,action:'trace'}));
    const result=await trace(6);
    assert.equal(result.total,1);
    assert.equal(result.items[0].name,main);
    const links=result.links.map(l=>body.slice(l.start,l.end)).join('\n');
    assert.match(links,/return sum\(a,3\)/);
    assert.match(links,/actual=helper\(2\)/);
    assert.match(links,/value=actual/);
    assert.doesNotMatch(links,/hidden|private/);
    assert.equal((await trace(8)).total,0);
    assert.equal((await trace(10)).total,0);
    const edit={name:main,line:2,column:3,replacement:'  return a+b;'};
    const request={revision,action:'previewMainBatch',edits:[edit]};
    assert.ok(validArgs('hcompass_language',request));
    assert.ok(!validArgs('hcompass_language',{...request,edits:[edit,edit]}));
    assert.ok(!validArgs('hcompass_language',{...request,action:'previewBatch'}));
    const report=JSON.parse(await profile.language(request));
    assert.equal(report.total,0);
    assert.equal(report.digest,digest(JSON.stringify([[main,digest(code.replace('a-b','a+b'))]])));
    await assert.rejects(profile.language({...request,edits:[{...edit,name}]}));
    assert.equal(fs.readFileSync(config.root+'/'+main,'utf8'),code);
  });

test('重命名只返回当前快照中完整、受限的跨文件预览，拒绝关键字与原地修改',
 {skip:!typescript},async t=>{
  const config=setup(t),profile=projectProfile({...config,typescript});
  const manifest=JSON.parse(profile.manifest());
  assert.equal(manifest.renamePreview,true);
  const query={...location,revision:manifest.revision,action:'rename',replacement:'releaseLabel'};
  assert.ok(validArgs('hcompass_language',query));
  for(const replacement of ['','a.b','1bad','name\nx','a'.repeat(65)])
    assert.equal(validArgs('hcompass_language',{...query,replacement}),false);
  const result=JSON.parse(await profile.language(query));
  assert.equal(result.total,3);
  assert.deepEqual(new Set(result.items.map(i=>i.name)),new Set(['src/config.ts','src/view.ts']));
  assert.ok(result.items.every(i=>i.label==='release → releaseLabel'));
  assert.equal(profile.manifest(),JSON.stringify(manifest));
  assert.equal(JSON.parse(await profile.language({...query,replacement:'return'})).blocked,'name');
  assert.equal(JSON.parse(await profile.language({...query,line:1,column:1})).blocked,'symbol');
  await assert.rejects(profile.language({...query,name:'hidden.ts'}));
});

function languageClient(t,config){
  const {spawn}=require('node:child_process');
  const {pathToFileURL}=require('node:url');
  const profile=path.join(config.root,'lsp.json');
  fs.writeFileSync(profile,JSON.stringify({root:config.root,files:['src/config.ts','src/view.ts'],typescript:config.typescript}));
  const child=spawn(process.execPath,[require.resolve('../tools/harness-lsp.cjs'),profile],{windowsHide:true,stdio:['pipe','pipe','inherit']});
  const pending=new Map();
  let id=0,buf=Buffer.alloc(0);
  child.stdout.on('data',chunk=>{
    buf=Buffer.concat([buf,chunk]);
    for(;;){
      const i=buf.indexOf('\r\n\r\n');if(i<0)return;
      const size=Number(buf.subarray(0,i).toString().split(':')[1]);
      if(buf.length<i+4+size)return;
      const frame=JSON.parse(buf.subarray(i+4,i+4+size));buf=buf.subarray(i+4+size);
      const callback=pending.get(frame.id);
      if(callback){pending.delete(frame.id);callback(frame);}
    }
  });
  const exit=require('node:events').once(child,'exit');
  t.after(async()=>{
    child.stdin.end();
    const timer=setTimeout(()=>child.kill(),3000);
    try{assert.equal((await exit)[0],0);}finally{clearTimeout(timer);}
  });
  function send(method,params,requestId){
    const payload=JSON.stringify({jsonrpc:'2.0',method,params,id:requestId});
    const packet=Buffer.from('Content-Length: '+Buffer.byteLength(payload)+'\r\n\r\n'+payload);
    child.stdin.write(packet.subarray(0,12));child.stdin.write(packet.subarray(12));
  }
  const request=(method,params)=>new Promise(resolve=>{pending.set(++id,resolve);send(method,params,id);});
  const init=async edit=>{
    const hello=await request('initialize',{capabilities:{workspace:{workspaceEdit:{documentChanges:edit}}}});
    send('initialized',{});
    return hello.result.capabilities;
  };
  return {request,send,init,cancel:()=>send('$/cancelRequest',{id}),uri:name=>pathToFileURL(path.join(config.root,name)).href};
}

test('LSP stdio 版本化重命名与未保存缓冲区，过期诊断和取消均不发布旧结果',
 {skip:!typescript,timeout:30000},async t=>{
  const config=setup(t),client=languageClient(t,{...config,typescript});
  const {request,send,uri}=client;
  const caps=await client.init(true);
  assert.equal(caps.renameProvider,true);assert.equal(caps.positionEncoding,'utf-16');
  const textDocument={uri:uri('src/view.ts')},position={line:1,character:31};
  const text=fs.readFileSync(config.root+'/src/view.ts','utf8');
  send('textDocument/didOpen',{textDocument:{...textDocument,version:1,text,languageId:'typescript'}});
  const initial=await request('textDocument/diagnostic',{textDocument});
  assert.equal(initial.result.items[0].code,2322);
  const rename=await request('textDocument/rename',{textDocument,position,newName:'nextRelease'});
  const edits=rename.result.documentChanges;
  assert.equal(edits.length,2);
  assert.equal(edits.find(f=>f.textDocument.uri===textDocument.uri).textDocument.version,1);
  assert.equal(edits.flatMap(f=>f.edits).length,3);
  assert.ok(edits.flatMap(f=>f.edits).every(e=>e.newText==='nextRelease'));
  const late=request('textDocument/diagnostic',{textDocument});
  send('textDocument/didChange',{textDocument:{...textDocument,version:2},contentChanges:[{text:text.replace('number','string')+'// 复核'}]});
  assert.equal((await late).error.code,-32801);
  const fresh=await request('textDocument/diagnostic',{textDocument});
  assert.deepEqual(fresh.result.items,[]);
  assert.notEqual(fresh.result.resultId,initial.result.resultId);
  assert.equal(fs.readFileSync(config.root+'/src/view.ts','utf8'),text);
  const nav=await request('textDocument/definition',{textDocument,position});
  assert.equal(nav.result[0].uri,uri('src/config.ts'));
  const waiting=request('textDocument/references',{textDocument,position});client.cancel();
  assert.equal((await waiting).error.code,-32800);
  assert.equal((await request('textDocument/hover',{textDocument:{uri:uri('hidden.ts')},position})).error.code,-32602);
  send('textDocument/didChange',{textDocument:{...textDocument,version:1},contentChanges:[{text}]});
  assert.equal((await request('textDocument/diagnostic',{textDocument})).error.code,-32602);
  send('textDocument/didClose',{textDocument});
  assert.equal((await request('shutdown',null)).result,null);send('exit');
});

test('未接入编译器时 LSP 仅声明只读降级，不宣称可重命名',{timeout:6000},async t=>{
  const client=languageClient(t,setup(t));
  assert.deepEqual(await client.init(true),{textDocumentSync:0});
  assert.equal((await client.request('textDocument/rename',{})).error.code,-32601);
});
