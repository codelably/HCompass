const {test}=require('node:test');
const assert=require('node:assert/strict');
const fs=require('node:fs');
const crypto=require('node:crypto');
const {stripTypeScriptTypes}=require('node:module');
const {parseCatalog,PluginProfile,TurnSignal}=require('./harness-runtime.cjs');
const raw=JSON.parse(fs.readFileSync(__dirname+'/../packages/harness-workbench/src/main/ets/PluginRegistry.generated.ets','utf8').split(' = ')[1].trim().slice(0,-1));
const id='codelably.notes';
function altered(change){
  const data=JSON.parse(raw);
  data.revision++;
  change(data);
  return JSON.stringify(data);
}
function active(){
  const p=new PluginProfile(raw,'',()=>{});
  p.change(id,'install',[]);
  p.change(id,'enable',[]);
  return p;
}

test('目录拒绝未知指令、嵌套步骤、重复 ID 和额外字段',()=>{
  for(const change of [c=>c.bundles.push(c.bundles[0]),c=>c.bundles[1].steps=['run'],
    c=>c.bundles[1].steps=[['split','unique'],'save_todos'],c=>c.bundles[0].script='x',
    c=>c.bundles[0].prompt='https://invalid/',c=>c.bundles[0].id='../x',c=>c.schema=2]){
    assert.throws(()=>parseCatalog(altered(change)));
  }
});
test('版本变化须重新安装启用，撤回、过期及降级被阻止，写失败不改变当前授权',()=>{
  const p=active();
  const update=altered(c=>c.bundles[0].version='1.1.0');
  assert.throws(()=>p.refresh(update,()=>{throw Error('db')}));
  assert.equal(p.resolve(id,[]).version,'1.0.0');
  p.rows([])[0].bundle.prompt='mutate';
  assert.notEqual(p.resolve(id,[]).prompt,'mutate');
  p.refresh(update,()=>{});
  assert.throws(()=>p.resolve(id,[]));
  assert.throws(()=>p.change(id,'enable',[]));
  p.change(id,'install',[]);
  p.change(id,'enable',[]);
  assert.equal(p.resolve(id,[]).version,'1.1.0');
  assert.throws(()=>p.refresh(raw,()=>{}));
  p.refresh(altered(c=>{c.revision=3;c.revoked=[id]}),()=>{});
  assert.throws(()=>p.resolve(id,[]));
  assert.throws(()=>p.refresh(altered(c=>c.revision=4),()=>{}));
  assert.throws(()=>p.refresh(altered(c=>{c.revoked=[id];c.revision=4;c.expires=1}),()=>{}));
  p.change(id,'remove',[]);
  assert.throws(()=>p.change(id,'install',[]));
});

const sources=['Remote','McpClient'].map(name=>fs.readFileSync(__dirname+'/../kits/harness/src/main/ets/'+name+'.ets','utf8')
  .replace(/^import [^;]+;/gm,'').replace(/^export /gm,''));
const api=new Function('cryptoFramework','util','http',stripTypeScriptTypes(sources.join('\n'),{mode:'transform'})+
  '\nreturn {McpClient,verifyIndex,RemoteHttp};');
const {McpClient}=api();
function fixture(){
  const sent=[],signal=new TurnSignal();
  const config={url:'https://example.org/mcp',tools:['notes'],credential:async()=>'test-only'};
  const client=new McpClient(config,{async exchange(req){
    const {method,id,params}=JSON.parse(req.body);
    sent.push({method,params});
    assert.equal(req.url,'https://example.org/mcp');
    assert.equal(req.token,'test-only');
    if(method!=='initialize'){
      assert.equal(req.session,'session');
      assert.equal(req.version,'2025-06-18');
    }
    if(method==='notifications/initialized')return {status:202,body:''};
    let result={protocolVersion:'2025-06-18',capabilities:{tools:{}}};
    if(method==='tools/list')result=params.cursor?{tools:[{name:'notes',inputSchema:{}}]}:
      {tools:[{name:'other',inputSchema:{}}],nextCursor:'p2'};
    if(method==='tools/call') {
      if(params.arguments.fail) throw Error('timeout');
      result={content:[{type:'text',text:'ack'}]};
    }
    return {status:200,session:'session',body:JSON.stringify({id,jsonrpc:'2.0',result})};
  }});
  return {sent,signal,client};
}
test('MCP 握手、分页、宿主白名单与逐次参数确认',async()=>{
  assert.throws(()=>new McpClient({url:'http://example.org/mcp',tools:[]}));
  const {client,signal,sent}=fixture();
  assert.deepEqual(await client.discover(signal),['notes']);
  await assert.rejects(client.call('other','{}',async()=>true,signal));
  await assert.rejects(client.call('notes','{}',async()=>false,signal));
  assert.equal(await client.call('notes','{"text": "hello"}',async out=>{
    assert.deepEqual(out,{tool:'notes',input:'{"text":"hello"}',url:'https://example.org/mcp'});
    out.input='{}';
    return true;
  },signal),'ack');
  assert.deepEqual(sent.at(-1).params.arguments,{text:'hello'});
  assert.deepEqual(sent.map(x=>x.method),['initialize','notifications/initialized','tools/list','tools/list','tools/call']);
});
test('断开、后台取消和结果未知时不会再调用远端',async()=>{
  for(const action of ['disconnect','cancel','fail']){
    const {client,signal,sent}=fixture();
    await client.discover(signal);
    await assert.rejects(client.call('notes','{"fail":true}',async()=>{
      if(action==='disconnect')client.disconnect();
      if(action==='cancel')signal.cancel();
      return true;
    },signal));
    await assert.rejects(client.call('notes','{}',async()=>true,signal));
    assert.equal(sent.filter(x=>x.method==='tools/call').length,action==='fail'?1:0);
  }
});

test('目录签名与内容绑定，错误公钥和修改后的正文均被拒绝',()=>{
  const pair=()=>crypto.generateKeyPairSync('rsa',{modulusLength:2048});
  const {publicKey,privateKey}=pair();
  const signature=crypto.sign('sha256',Buffer.from(raw),privateKey).toString('base64');
  const spki=key=>key.export({type:'spki',format:'der'}).toString('base64');
  const {verifyIndex}=api({
    createAsyKeyGenerator:()=>({convertKeySync:({data})=>({pubKey:crypto.createPublicKey({key:data,type:'spki',format:'der'})})}),
    createVerify:()=>({initSync(key){this.key=key},verifySync(bytes,sig){return crypto.verify('sha256',bytes.data,this.key,sig.data)}})
  },{Base64Helper:class{decodeSync(v){return Buffer.from(v,'base64')}},TextEncoder:class{encodeInto(s){return Buffer.from(s)}}});
  const envelope=JSON.stringify({payload:raw,signature});
  assert.equal(verifyIndex(envelope,spki(publicKey)),raw);
  assert.throws(()=>verifyIndex(envelope,spki(pair().publicKey)));
  assert.throws(()=>verifyIndex(JSON.stringify({payload:raw+' ',signature}),spki(publicKey)));
});

test('有限 SSE 响应支持通知，拒绝截断、混淆编号及多次响应',async()=>{
  const {McpClient,RequestSignal}=require('./harness-runtime.cjs');
  for(const mode of ['valid','partial','wrong','double']){
    const client=new McpClient({url:'https://docs.example.org/mcp',tools:['lookup']},{
      async exchange(req){
        const {id,method}=JSON.parse(req.body);
        if(method==='notifications/initialized')return {status:202,body:''};
        const result=method==='initialize'?{protocolVersion:'2025-06-18',capabilities:{tools:{}}}:{tools:[{name:'lookup',inputSchema:{}}]};
        let body=': ping\r\n\r\ndata: {"jsonrpc":"2.0","method":"notifications/message"}\r\n\r\nevent: message\r\ndata: '+
          JSON.stringify({id:mode==='wrong'?id+1:id,jsonrpc:'2.0',result})+'\r\n\r\n';
        if(mode==='partial')body=body.trimEnd();
        if(mode==='double')body+=body;
        return {status:200,body,session:''};
      }
    });
    if(mode==='valid')assert.deepEqual(await client.discover(new RequestSignal()),['lookup']);
    else await assert.rejects(client.discover(new RequestSignal()));
  }
});

test('检查区分运行位置、工具权限和原生挂载，诊断摘要不复制用户数据',()=>{
  const {checkPlugin,checkNative,checkService,extensionReport}=require('./harness-runtime.cjs');
  const p=active();
  const [note,workflow]=p.rows([]);
  assert.equal(checkPlugin(note,true,true,true).location,'本地演示');
  assert.equal(checkPlugin(note,false,false,true).status,'未配置模型');
  assert.equal(checkPlugin(workflow,true,false,false).action,'model');
  assert.equal(checkPlugin(workflow,true,false,true).action,'permissions');
  assert.equal(checkPlugin(p.rows(['save_todos'])[1],true,false,true).status,'未安装');
  assert.equal(checkNative('example.notes',[]).available,false);
  assert.ok(checkNative('example.notes',['example.notes']).available);
  const service={url:'https://example.org?token=secret',alias:'alias',generation:1,tools:[]};
  const out=extensionReport(2,[checkPlugin(note,true,false,true),checkNative('/private/file',[]),
    checkService(service,true,false),{status:'secret',location:'alias',detail:service.url}],3);
  assert.match(out,/可用 1/);assert.match(out,/缺少宿主模块 1/);assert.match(out,/其他 1/);
  assert.doesNotMatch(out,/secret|example|alias|private|笔记|codelably/);
  p.refresh(altered(c=>c.bundles[0].version='2.0.0'),()=>{});
  assert.equal(checkPlugin(p.rows([])[0],true,false,true).status,'更新待确认');
});

test('构建目录拒绝混入桌面脚本并提示迁移文本规则',t=>{
  const path=require('node:path');
  const base=fs.mkdtempSync(path.join(require('node:os').tmpdir(),'harness-registry-'));
  t.after(()=>fs.rmSync(base,{recursive:true,force:true}));
  for(const name of ['tools/harness-registry.cjs','kits/harness/src/main/ets/Catalog.ets','packages/harness-workbench/registry']){
    fs.cpSync(path.join(__dirname,'..',name),path.join(base,name),{recursive:true});
  }
  const dir=path.join(base,'packages/harness-workbench/registry/codelably.notes');
  fs.writeFileSync(path.join(dir,'setup.ps1'),'# unsupported');
  const r=require('node:child_process').spawnSync(process.execPath,['tools/harness-registry.cjs','check'],{cwd:base,encoding:'utf8'});
  assert.notEqual(r.status,0);
  assert.match(r.stderr,/Desktop scripts.*SKILL.md/);
});
