const {test} = require('node:test');
const assert = require('node:assert/strict');
const {DatabaseSync} = require('node:sqlite');
const {stripTypeScriptTypes} = require('node:module');
const path = require('node:path');
const fs = require('node:fs');
const runtime = require('./harness-runtime.cjs');

function source(file) {
  return fs.readFileSync(path.resolve(__dirname, '..', file+'.ets'),'utf8')
    .replace(/^import [^;]+;/gm,'').replace(/^export /gm,'')
    .replace(/@ObservedV2|@Trace /g,'');
}
const model = source('kits/harness-ui/src/main/ets/Chat').split('@ComponentV2')[0];
const business = ['ModelVault','PluginRegistry.generated','NativeRegistry.generated','Workflow','Planning','Jobs','Project','CodeScope','SessionTools','Repair','Schedule','MemoryBook','References','Workstation','LineRepair','ProjectStation','AgentLanguage','Actions','SummaryChecks','TraceModel','Spaces','Workspace'].map(name=>source('packages/harness-workbench/src/main/ets/'+name));
const create = new Function(...Object.keys(runtime),'relationalStore','asset','cryptoFramework','util','PcTask','DesktopGuide','ScreenTask','DesktopSharing',
  stripTypeScriptTypes([model,...business].join('\n'),{mode:'transform'})+
  '\nreturn {AgentLanguage,terminalFrame,languageReport,reviseSource,parseStationManifest,stationChanges,outputPage,ProjectStation,validWorkstationArgs,stationSummary,stationJob,stationFiles,stationText,traceTurns,elapsed,forkPoints,pathCalls,pathTokens,treeUsage,timeline,workstationRecord,chainSummary,replanStop,makeBrief,parseOutline,parseFindings,delivery,priorText,planCalls,planTokens,Workspace,ApprovalGate,normalize,ModelVault,routeKey,JobStore,createGroup,projectNodes,parsePatch,compareChangeSet,issuePoint,sourceWindow,relatedCopies,threeWay,compactEdit,textDigest};');

const {DesktopSharing}=runtime.load('harness-computer',['src/main/ets/ScreenTask'],'DesktopSharing',{
  RequestSignal:runtime.RequestSignal,authorizeWindows:async(ctx,check)=>{await ctx.grant?.();check()},
  DisplaySession:class {
    active=false;
    async authorize(){this.active=true}
    check(){if(!this.active)throw Error('Revoked')}
    close(){this.active=false}
  }
});
function context(t, demo = true, taskType, guideType, screenType) {
  const db=new DatabaseSync(':memory:');
  t.after(()=>db.close());
  const open = async()=>({
    beginTransaction:()=>db.exec('BEGIN'),commit:()=>db.exec('COMMIT'),rollBack:()=>db.exec('ROLLBACK'),
    executeSync:(sql,args=[])=>db.prepare(sql).run(...args),
    querySqlSync(sql,args=[]) {
      const list=db.prepare(sql).all(...args);
      let i=-1;
      return {goToNextRow:()=>++i<list.length,getString:col=>Object.values(list[i])[col],close:()=>{}};
    }
  });
  const secrets = new Map();
  const tag={ALIAS:1,SECRET:2,RETURN_TYPE:3,ACCESSIBILITY:4,SYNC_TYPE:5,IS_PERSISTENT:6,CONFLICT_RESOLUTION:7};
  const key=m=>m.get(tag.ALIAS).toString('hex');
  const asset={Tag:tag,ErrorCode:{NOT_FOUND:24000002},ReturnType:{ALL:0},Accessibility:{DEVICE_UNLOCKED:2},
    SyncType:{NEVER:0},ConflictResolution:{OVERWRITE:0},
    async add(m){assert.equal(m.get(tag.ACCESSIBILITY),2);assert.equal(m.get(tag.SYNC_TYPE),0);assert.ok(!m.has(tag.IS_PERSISTENT));
      secrets.set(key(m),m.get(tag.SECRET).slice());},
    async query(m){const found=secrets.get(key(m));if(!found)throw {code:24000002};return [new Map([[tag.SECRET,found.slice()]])]},
    async remove(m){secrets.delete(key(m))}
  };
  const framework={createMd(){const hash=require('node:crypto').createHash('sha256');
    return {updateSync:b=>hash.update(b.data),digestSync:()=>({data:hash.digest()})}}};
  const util={generateRandomUUID:()=>require('node:crypto').randomUUID(),TextEncoder:class{encodeInto(s){return new TextEncoder().encode(s)}},
    TextDecoder:{create:()=>({decodeToString:b=>new TextDecoder().decode(b)})}};
  const api=create(...Object.values(runtime),{getRdbStore:open,SecurityLevel:{S3:3}},asset,framework,util,taskType,guideType,screenType,DesktopSharing);
  // Existing workflow fixtures explicitly opt into the offline demo.
  class DemoWorkspace extends api.Workspace {
    constructor(account,group,registry,space) { super(account,group,registry,true,space) }
  }
  return {...api,Workspace:demo?DemoWorkspace:api.Workspace,db,asset,open};
}

async function until(check) {
  for(let i=0;i<120;i++){
    if(check())return;
    await new Promise(r=>setTimeout(r,5));
  }
  assert.fail('missing workbench event');
}

test('工作台编辑后换票，旧批准和重复点击均无效，重开恢复，按账户隔离并可删除',async t=>{
  const {Workspace}=context(t);
  const desk=new Workspace();
  await desk.open({});
  assert.ok(desk.ready);
  desk.chat.draft='提取待办：整理纪要；发送通知';
  const task=desk.send();
  await until(()=>desk.chat.awaiting);
  const old=desk.chat.awaiting, key=desk.chat.session;
  desk.respond(old,true,['修订纪要','发送通知']);
  await until(()=>desk.chat.awaiting && desk.chat.awaiting!==old);
  desk.respond(old,true,['整理纪要','发送通知']);
  assert.equal(desk.chat.tasks.length,0);
  const updated=desk.chat.awaiting;
  desk.respond(updated,true,desk.chat.proposed);
  desk.respond(updated,true,desk.chat.proposed);
  await task;
  assert.deepEqual(desk.chat.tasks,['修订纪要','发送通知']);
  desk.dispose();
  const restored=new Workspace();
  await restored.open({});
  assert.equal(restored.chat.session,key);
  assert.deepEqual(restored.chat.tasks,['修订纪要','发送通知']);
  const other=new Workspace('other');
  await other.open({});
  assert.equal(other.sessions.length,0);
  restored.remove(key);
  assert.equal(restored.sessions.length,0);
  assert.deepEqual(restored.chat.tasks,[]);
  restored.dispose();other.dispose();
});

test('拒绝或后台取消后不能保存，禁用工具阻止提议', async t=>{
  const {Workspace}=context(t);
  const desk=new Workspace();
  await desk.open({});
  for(const reject of [true,false]) {
    desk.chat.draft='提取待办：准备会议';
    const task=desk.send();
    await until(()=>desk.chat.awaiting);
    const old=desk.chat.awaiting;
    if(reject) desk.respond(old,false,[]);
    else desk.visible(false);
    desk.respond(old,true,['准备会议']);
    await task;
    assert.equal(desk.chat.tasks.length,0);
    assert.equal(desk.chat.awaiting,'');
    desk.visible(true);
  }
  await desk.toggleTool(false);
  assert.equal(desk.toolEnabled,false);
  desk.chat.draft='提取待办：准备会议';
  await desk.send();
  assert.equal(desk.chat.tasks.length,0);
  assert.match(desk.chat.feed.getData(desk.chat.feed.totalCount()-1).text,/已关闭/);
  desk.dispose();
});

test('工具参数限制和工作区隔离',async t=>{
  const {normalize,Workspace}=context(t);
  for(const items of [['x','x'],[''],['a\nb'],['a'.repeat(121)],[]]){
    assert.throws(()=>normalize(JSON.stringify({items})));
  }
  const a=new Workspace('a','one'), b=new Workspace('a','two');
  await a.open({});
  a.chat.draft='整理：项目计划';
  await a.send();
  await b.open({});
  assert.equal(b.sessions.length,0);
  a.dispose();b.dispose();
});

test('扩展安装和启用独立持久化，按工作区隔离，工作流去重并经过审批',async t=>{
  const {Workspace}=context(t);
  const a=new Workspace(), id='codelably.actions';
  await a.open({});
  assert.equal(a.changePlugin(id,'enable'),false);
  assert.ok(a.changePlugin(id,'install'));
  assert.equal(a.changePlugin(id,'use'),false);
  assert.ok(a.changePlugin(id,'enable'));
  a.dispose();
  const b=new Workspace(), other=new Workspace('local','separate');
  await other.open({});
  assert.equal(other.changePlugin(id,'use'),false);
  await b.open({});
  await b.toggleTool(false);
  assert.equal(b.changePlugin(id,'use'),false);
  await b.toggleTool(true);
  assert.ok(b.changePlugin(id,'use'));
  b.chat.draft='整理纪要；整理纪要；同步进度';
  const task=b.send();
  await until(()=>b.chat.awaiting);
  assert.deepEqual(b.chat.proposed,['整理纪要','同步进度']);
  assert.equal(b.changePlugin(id,'remove'),false);
  b.respond(b.chat.awaiting,true,b.chat.proposed);
  await task;
  assert.deepEqual(b.chat.tasks,['整理纪要','同步进度']);
  assert.ok(b.changePlugin(id,'disable'));
  assert.equal(b.selected,'');
  assert.ok(b.changePlugin(id,'remove'));
  b.dispose();other.dispose();
});

test('Skill 只提供文本，模型绕过空工具列表也不能调用保存工具',async t=>{
  const {Workspace}=context(t);
  const desk=new Workspace(), id='codelably.notes';
  await desk.open({});
  let sent;
  await desk.connect({async stream(req){
    sent=req;
    return {text:'',calls:[{id:'b',name:'save_todos',arguments:'{"items":["x"]}'}]};
  }},'test',true);
  for(const action of ['install','enable','use'])assert.ok(desk.changePlugin(id,action));
  desk.chat.draft='项目记录';
  await desk.send();
  assert.deepEqual(sent.tools,[]);
  assert.match(sent.messages.at(-1).content,/整理.*项目记录/);
  assert.equal(desk.chat.awaiting,'');
  assert.deepEqual(desk.chat.tasks,[]);
  desk.dispose();
});

const route = {provider:'deepseek',model:'deepseek-flash',protocol:'openai-completions',baseURL:'https://api.deepseek.com',tools:true};
test('资产按工作区隔离，替换和删除会使旧请求凭据失效，不写入 RDB',async t=>{
  const {Workspace,ModelVault,db}=context(t);
  const desk=new Workspace();
  await desk.open({});
  await desk.useModel(route,'sample-secret',true);
  const vault=new ModelVault('["local","personal"]');
  assert.deepEqual(await vault.route(),{...route,meeting:true});
  assert.equal(await new ModelVault('["local","another"]').route(),undefined);
  const client=vault.client(route);
  assert.equal(await client.transport.credential(),'sample-secret');
  assert.equal(JSON.stringify(db.prepare('select * from hh_routes').all()).includes('sample-secret'),false);
  desk.dispose();
  const reopened=new Workspace();
  await reopened.open({});
  assert.equal(reopened.chat.model,route.model);
  await vault.save({...route,baseURL:'https://example.org/v1'},'new-secret');
  await assert.rejects(client.transport.credential());
  await reopened.forgetModel();
  assert.equal(reopened.chat.model,'本地演示');
  assert.equal(await vault.route(),undefined);
  await assert.rejects(client.transport.credential());
  reopened.dispose();
});
test('凭据不保存时仅本次生效，资产错误不会降级为明文存储',async t=>{
  const {Workspace,asset}=context(t);
  const first=new Workspace();await first.open({});
  await first.useModel(route,'session-only',false);
  first.dispose();
  const desk=new Workspace();await desk.open({});
  assert.equal(desk.chat.model,'本地演示');
  asset.add=async()=>{throw Error('unavailable')};
  await assert.rejects(desk.useModel(route,'sample',true));
  assert.equal(desk.chat.model,'本地演示');
  desk.dispose();
});
test('旧会话跨服务确认后才发出，切换至纯文本模型不能意外开启工具', async t=>{
  const {Workspace}=context(t);
  const desk=new Workspace();await desk.open({});
  desk.chat.draft='整理：保留原文';await desk.send();
  const key=desk.chat.session;
  const sent=[];
  await desk.connect({async stream(req){sent.push(req);return {text:'done',calls:[]}}},'test',false,{...route,tools:false});
  await desk.toggleTool(true);assert.equal(desk.toolEnabled,false);
  desk.select(key);desk.chat.draft='继续';
  await desk.send();assert.equal(sent.length,0);
  assert.equal(desk.sharing,route.baseURL);
  await desk.send(true);assert.equal(sent.length,1);
  assert.equal(sent[0].messages[0].content,'整理：保留原文');
  desk.dispose();
});
test('长会话摘录保留初始目标和近期完整轮次，重启恢复相同视图，不改变原始日志',async()=>{
  const store=new runtime.MemoryStore();
  const id={account:'a',workspace:'b',session:'c'};
  const build=()=>new runtime.Harness(store,{async stream(){return {text:'内容'.repeat(30),calls:[]}}},{},
    {historyChars:1000,steps:2,parallel:1,calls:1,timeoutMs:1000});
  const h=build();
  for(let i=0;i<24;i++)await h.submit(id,'m'+i,'目标'+i+'蓝鲸🐋'.repeat(12));
  const before=h.snapshot(id);
  assert.ok(before.compactedTurns>0);
  assert.ok(before.history.reduce((n,row)=>n+row.content.length,0)<=1000);
  assert.match(before.history[0].content,/目标0/);
  assert.match(before.history.at(-2).content,/^目标23/);
  assert.ok(before.history.every((row,i)=>row.role===(i%2?'assistant':'user')&&row.content.isWellFormed()));
  assert.equal(h.readAfter(id).filter(e=>e.kind==='user.accepted').length,24);
  await h.close();
  const next=build();
  assert.deepEqual(next.snapshot(id),before);await next.close();
});

const endpoint={url:'https://notes.example.org/mcp',tools:['lookup','extra'],modelTools:[
  {name:'lookup',description:'查找记录',parameters:'{"type":"object","properties":{"query":{"type":"string"}}}'}
]};
function remoteClient(fail=false) {
  return {
    sends:[],disconnected:false,
    async discover(){return ['lookup','extra']},
    async call(tool,input,approved,signal){
      assert.equal(signal.isCancelled(),false);
      assert.equal(await approved({url:'https://other.example.org/mcp',tool,input}),false);
      assert.equal(await approved({url:endpoint.url,tool,input}),true);
      this.sends.push({tool,input});
      if(fail)throw Error('unknown');
      return 'synthetic-result';
    },
    disconnect(){this.disconnected=true}
  };
}
const proposal=(id,name,data)=>({text:'',calls:[{id,name,arguments:JSON.stringify(data)}]});
const remoteRequest=()=>proposal('lookup-1','mcp_call',{name:'lookup',args:{query:'公开测试'}});
const finish=()=>({text:'已处理',calls:[]});

test('多步计划、远程预览、待办审批连续执行，重开能恢复行动记录',async t=>{
  const {Workspace}=context(t);
  const desk=new Workspace(),remote=remoteClient();
  await desk.open({});
  const replies=[proposal('plan','plan_steps',{items:['查询记录','保存待办']}),remoteRequest(),
    proposal('save','save_todos',{items:['整理记录']}),finish()];
  const stream=async req=>{
    assert.ok(req.tools.find(s=>s.name==='plan_steps'));
    assert.doesNotMatch(req.tools.find(s=>s.name==='mcp_call').description,/extra/);
    if(replies.length===2)assert.equal(req.messages.at(-1).content,'synthetic-result');
    return replies.shift();
  };
  await desk.connect({stream},'test',true,route);
  await desk.planEnabled(true);
  await desk.connectRemote(endpoint,remote);
  desk.chat.draft='先查询，再整理成待办';
  const turn=desk.send();
  await until(()=>desk.remoteReview);
  assert.equal(remote.sends.length,0);
  assert.equal(desk.remoteReview.target,endpoint.url);
  const ticket=desk.remoteReview;
  desk.reviewRemote({...ticket},true);assert.ok(desk.remoteReview);
  desk.reviewRemote(ticket,true);
  await until(()=>desk.chat.awaiting);
  assert.equal(remote.sends.length,1);
  assert.equal(desk.chat.tasks.length,0);
  desk.respond(desk.chat.awaiting,true,desk.chat.proposed);
  await turn;
  assert.deepEqual(desk.chat.tasks,['整理记录']);
  assert.equal(desk.unresolved,'');
  assert.equal(replies.length,0);
  desk.dispose();
  const other=new Workspace();await other.open({});
  const texts=Array.from({length:other.chat.feed.totalCount()},(_,i)=>other.chat.feed.getData(i).text).join('\n');
  assert.match(texts,/行动计划/);
  assert.equal(Array.from({length:other.chat.feed.totalCount()},(_,i)=>other.chat.feed.getData(i))
    .find(row=>row.text.includes('行动计划')).reusable,false);
  assert.match(texts,/远程工具已返回/);
  assert.doesNotMatch(texts,/synthetic-result/);
  assert.equal(other.remoteUrl,'');
  other.dispose();
});
test('远程拒绝和切后台使审批失效，结果未知需要手动核对且不重发',async t=>{
  const {Workspace}=context(t);
  for(const choice of ['reject','cancel','fail']){
    const desk=new Workspace(choice),client=remoteClient(true);
    await desk.open({});
    await desk.connect(new runtime.ReplayProvider([remoteRequest(),finish()]),'test',true,route);
    await desk.connectRemote(endpoint,client);
    desk.chat.draft='查询';
    const turn=desk.send();
    await until(()=>desk.remoteReview);
    const ticket=desk.remoteReview;
    if(choice==='cancel')desk.visible(false);
    else desk.reviewRemote(ticket,choice==='fail');
    await turn;
    desk.reviewRemote(ticket,true);
    assert.equal(client.sends.length,choice==='fail'?1:0);
    if(choice==='cancel')assert.ok(client.disconnected);
    if(choice==='fail')assert.ok(desk.unresolved);
    desk.dispose();
    const restored=new Workspace(choice);await restored.open({});
    if(choice==='fail'){
      assert.ok(restored.unresolved);
      restored.chat.draft='重试';await restored.send();
      assert.equal(restored.chat.draft,'重试');
      restored.reconcileRemote(true);
      assert.equal(restored.unresolved,'');
    }else assert.equal(restored.unresolved,'');
    restored.dispose();
  }
});

test('会话目录只能操作选入副本，限制命名、数量和覆盖，记忆跨会话但不自动共享',async t=>{
  const {Workspace,db}=context(t);
  const desk=new Workspace();await desk.open({});
  const key=desk.chat.session;
  for(const name of ['../a.md','./x.txt','x.md\n','/etc/passwd','a.exe','file://x.txt','x\u202etxt.txt','x|wc.txt']){
    assert.throws(()=>desk.changeDocument(key,name,'bad'));
  }
  for(const body of ['','\0','x'.repeat(65537)])assert.throws(()=>desk.changeDocument(key,'test.txt',body));
  desk.changeDocument(key,'甲.md','本地笔记');
  assert.throws(()=>desk.changeDocument(key,'甲.md','覆盖'));
  desk.saveMemory('下周五');
  for(let i=0;i<19;i++)desk.changeDocument(key,i+'.txt','data');
  assert.throws(()=>desk.changeDocument(key,'第21.txt','data'));
  desk.select('');
  assert.deepEqual(desk.names,[]);
  assert.throws(()=>desk.changeDocument(key,'甲.md'));
  assert.equal(desk.readDocument('甲.md'),'');
  desk.dispose();
  const other=new Workspace('user2');await other.open({});
  assert.equal(other.memory,'');assert.deepEqual(other.names,[]);other.dispose();
  const back=new Workspace();await back.open({});
  assert.equal(back.memory,'下周五');assert.equal(back.readDocument('甲.md'),'本地笔记');
  const sent=[];
  await back.connect({async stream(req){sent.push(req);return finish()}},'test',false,route);
  back.select(key);back.chat.draft='你好';await back.send();
  assert.doesNotMatch(JSON.stringify(sent),/下周五|本地笔记|甲\.md/);
  back.remove(key);back.saveMemory('');
  assert.equal(db.prepare('select count(*) as n from hh_files').get().n,0);
  assert.equal(db.prepare('select count(*) as n from hh_memory').get().n,0);
  back.dispose();
});

test('分段读取、多文件检索、受限命令、写入的逐次审批与重启恢复',async t=>{
  const {Workspace}=context(t);
  const desk=new Workspace();await desk.open({});
  const replies=[
    proposal('a','list_files',{}),proposal('b','search_files',{query:'蓝鲸'}),
    proposal('c','read_file',{name:'a.txt'}),proposal('d','read_file',{name:'a.txt',offset:1799}),
    proposal('e','run_command',{command:'wc',name:'a.txt'}),
    proposal('f','create_file',{name:'result.md',text:'准确'}),finish()];
  const seen=[];
  await desk.connect({async stream(req){
    seen.push(req.messages.at(-1).content);
    return {...replies.shift(),totalTokens:11};
  }},'demo',false,route);
  const key=desk.chat.session;
  desk.changeDocument(key,'a.txt','x'.repeat(1799)+'🐋\n蓝鲸');
  await desk.enableFiles(true);
  desk.chat.draft='查找';const turn=desk.send();
  for(const name of ['list_files','search_files','read_file','read_file','run_command','create_file']){
    await until(()=>desk.remoteReview);
    const ticket=desk.remoteReview;
    assert.equal(ticket.tool,name);
    assert.equal(desk.readDocument('result.md'),'');
    desk.reviewRemote(ticket,true);
  }
  await turn;assert.equal(desk.tokens,77);
  assert.equal(seen[1],'a.txt');assert.match(seen[2],/a.txt:2 蓝鲸/);
  assert.match(seen[3],/^next=1799/);assert.ok(seen[3].isWellFormed());
  assert.match(seen[4],/🐋/);assert.match(seen[5],/1804/);
  assert.equal(desk.readDocument('result.md'),'准确');desk.dispose();
  const back=new Workspace();await back.open({});
  assert.equal(back.tokens,77);assert.equal(back.filesEnabled,false);
  assert.equal(back.readDocument('result.md'),'准确');
  back.dispose();
});

test('非法命令和路径在审批前被拒绝，授权取消或切后台不写文件，重名失败不会阻塞下一轮',async t=>{
  const {Workspace}=context(t);
  const desk=new Workspace();await desk.open({});
  const requests=[];
  await desk.connect({async stream(){return requests.shift()}},'test',false,route);
  await desk.enableFiles(true);
  for(const args of [{command:'ls && pwd'},{command:'cat',name:'../x.txt'},{command:'id'},{command:'ls',args:['-l']},{command:'runtime',name:'x'}]){
    requests.push(proposal('x','run_command',args));desk.chat.draft='测试';await desk.send();
    assert.equal(desk.remoteReview,undefined);
  }
  for(const mode of ['reject','cancel','allow','duplicate']){
    requests.push(proposal('w','create_file',{name:'r.txt',text:mode}));
    if(['reject','allow'].includes(mode))requests.push(finish());
    desk.chat.draft='尝试';const turn=desk.send();await until(()=>desk.remoteReview);
    const ticket=desk.remoteReview;
    if(mode==='cancel')desk.visible(false);
    desk.reviewRemote(ticket,mode!=='reject');await turn;desk.visible(true);
    assert.equal(desk.readDocument('r.txt'),['reject','cancel'].includes(mode)?'':'allow');
  }
  requests.push(finish());desk.chat.draft='继续';await desk.send();
  assert.equal(requests.length,0);assert.equal(desk.lastAnswer,'已处理');
  desk.dispose();
});

test('独立复核只看到批准的任务文本，不能继承父会话、工具或再次委派',async t=>{
  const {Workspace}=context(t);
  const desk=new Workspace();await desk.open({});
  const replies=[proposal('s','delegate_task',{role:'reviewer',task:'复核合计 7'}),{text:'完成复核',calls:[],totalTokens:21},finish()];
  let children=0;
  await desk.connect({async stream(req){
    if(!req.tools.length){
      children++;assert.equal(req.messages.length,1);assert.match(req.messages[0].content,/复核合计/);
      assert.doesNotMatch(JSON.stringify(req),/父会话/);
    }
    return replies.shift();
  }},'test',true,route);
  await desk.enableDelegate(true);
  desk.chat.draft='父会话';const turn=desk.send();
  await until(()=>desk.remoteReview);
  assert.equal(children,0);assert.equal(desk.remoteReview.target,route.baseURL);
  desk.reviewRemote(desk.remoteReview,true);await turn;
  assert.equal(children,1);assert.equal(desk.tokens,21);assert.equal(replies.length,0);
  desk.dispose();
});

test('显式压缩不开放工具，成功后保留原文，失败不改历史窗口，重启可继续',async t=>{
  const {Workspace}=context(t);
  const desk=new Workspace();await desk.open({});
  const seen=[];
  const steps=[finish(),{text:'',calls:[]},{text:'交接：明天发布',calls:[]},finish()];
  await desk.connect({async stream(req){seen.push(req);return steps.shift()}},'test',true,route);
  await desk.enableFiles(true);
  for(const input of ['原始内容','/summary','/summary','下一步']){
    desk.chat.draft=input;await desk.send();
  }
  assert.equal(seen.length,4);
  assert.deepEqual(seen[1].tools,[]);assert.deepEqual(seen[2].tools,[]);
  assert.equal(seen[2].messages[0].content,'原始内容');
  assert.equal(seen[3].messages[1].content,'交接：明天发布');
  assert.doesNotMatch(JSON.stringify(seen[3]),/原始内容/);
  desk.dispose();
  const back=new Workspace();await back.open({});
  assert.equal(back.chat.feed.getData(0).text,'原始内容');
  assert.equal(back.lastAnswer,'已处理');
  back.dispose();
});

test('表格与代码块分别处理，超限、列数不一时不丢原文',()=>{
  const code=source('kits/harness-ui/src/main/ets/Chat').split('interface MarkdownBlock')[1].split('interface Fragment')[0];
  const parse=new Function(stripTypeScriptTypes('interface MarkdownBlock'+code)+'\nreturn markdownBlocks;')();
  const table='| 项目 | 结果 |\n| :--- | ---: |\n| 文档 | 待定 |';
  const blocks=parse('记录\n'+table+'\n结束\n```md\n'+table+'\n```');
  assert.equal(blocks.length,4);
  assert.deepEqual(blocks[1].rows,[['项目','结果'],['文档','待定']]);
  assert.equal(blocks[3].code,true);assert.deepEqual(blocks[3].rows,[]);
  for(const content of [table+'\n| x |',table+'\n| x | y |'.repeat(31)])assert.equal(parse(content)[0].text,content);
});

test('精确编辑支持审批、拒绝、片段消歧、连续回退和删除历史',async t=>{
  const {Workspace,db}=context(t);
  const desk=new Workspace();await desk.open({});
  const steps=[];
  await desk.connect({async stream(){return steps.shift()}},'test',false,route);
  await desk.enableFiles(true);
  const session=desk.chat.session;
  desk.changeDocument(session,'status.md','A 待办\nB 待办');
  const revise=async(oldText,newText,allow)=>{
    steps.push(proposal('op','edit_file',{name:'status.md',oldText,newText}),finish());
    desk.chat.draft='修改';const turn=desk.send();await until(()=>desk.remoteReview);
    assert.equal(desk.remoteReview.tool,'edit_file');desk.reviewRemote(desk.remoteReview,allow);await turn;
  };
  await revise('待办','完成',true);
  await revise('A 待办','A 完成',false);
  assert.equal(desk.previousDocument('status.md'),'');
  await revise('A 待办','A 完成',true);
  await revise('B 待办','B $&',true);
  assert.equal(desk.readDocument('status.md'),'A 完成\nB $&');
  assert.throws(()=>desk.undoDocument('status.md','A 待办\nB 待办'));
  desk.dispose();
  const next=new Workspace();await next.open({});
  assert.equal(next.previousDocument('status.md'),'A 完成\nB 待办');
  next.undoDocument('status.md',next.previousDocument('status.md'));
  assert.equal(next.readDocument('status.md'),'A 完成\nB 待办');
  next.undoDocument('status.md',next.previousDocument('status.md'));
  assert.equal(next.readDocument('status.md'),'A 待办\nB 待办');
  assert.equal(next.previousDocument('status.md'),'');
  next.remove(session);
  assert.equal(db.prepare('SELECT COUNT(*) AS n FROM hh_changes').get().n,0);
  next.dispose();
});

test('协作批次按依赖分层调度，只传指定前序结果，失败分支跳过，合计有效用量', async t=>{
  const {Workspace}=context(t);
  const desk=new Workspace();await desk.open({});
  const jobs={tasks:[{role:'analyst',task:'甲任务'},{role:'analyst',task:'乙任务'},
    {role:'reviewer',task:'丙复核',dependsOn:[0]},{role:'reviewer',task:'丁复核',dependsOn:[1]}]};
  let count=0,peak=0,children=0,merged='',third='';
  const model={async stream(req){
    if(req.tools.length) {
      if(req.messages.at(-1).role==='tool'){merged=req.messages.at(-1).content;return finish()}
      return proposal('batch','delegate_tasks',jobs);
    }
    assert.equal(req.messages.length,1);
    const text=req.messages[0].content;
    children++;peak=Math.max(peak,++count);
    await new Promise(r=>setTimeout(r,12));count--;
    if(text.includes('乙任务'))throw Error('unavailable');
    if(text.includes('丙复核'))third=text;
    return {text:text.includes('丙复核')?'复核通过':'甲结果',calls:[],totalTokens:15};
  }};
  await desk.connect(model,'test',true,route);await desk.enableDelegate(true);
  desk.chat.draft='不应继承父会话';const turn=desk.send();await until(()=>desk.remoteReview);
  assert.equal(children,0);desk.reviewRemote(desk.remoteReview,true);await turn;
  assert.equal(peak,2);assert.equal(children,3);assert.equal(desk.tokens,30);
  assert.match(third,/甲结果/);assert.doesNotMatch(third,/乙任务|父会话/);
  assert.match(merged,/复核通过/);assert.match(merged,/依赖失败/);
  jobs.tasks[0].dependsOn=[3];desk.chat.draft='无效依赖';await desk.send();
  assert.equal(children,3);assert.equal(desk.remoteReview,undefined);
  desk.dispose();
});

test('ask_user 仅回填用户确认的一次回答，拒绝与过期票据均不泄露',async t=>{
  const {Workspace,db}=context(t);const desk=new Workspace();await desk.open({});
  const outputs=[];
  await desk.connect({async stream(req){
    if(req.messages.at(-1).role==='tool'){outputs.push(req.messages.at(-1).content);return finish()}
    return proposal('q','ask_user',{question:'选择哪个颜色？'});
  }},'test',false,route);
  await desk.planEnabled(true);
  let last;
  for(const allow of [true,false]){
    desk.chat.draft='询问';const pending=desk.send();await until(()=>desk.remoteReview);
    const ticket=desk.remoteReview;
    if(last)desk.reviewRemote(last,true,'旧值');
    desk.reviewRemote(ticket,true,'   ');assert.ok(desk.remoteReview);
    desk.reviewRemote(ticket,allow,'测试蓝');last=ticket;await pending;
  }
  assert.deepEqual(outputs,['测试蓝','denied']);
  assert.doesNotMatch(JSON.stringify(db.prepare('select * from harness_events').all()),/测试蓝/);
  desk.dispose();
});

test('图片必须单独确认，只发给当前模型一次，历史和重启后无图片数据',async t=>{
  const {Workspace,db}=context(t);
  const desk=new Workspace();await desk.open({});const sent=[];
  await desk.connect({async stream(req){sent.push(req);return finish()}},'test',true,{...route,provider:'custom'});
  const data='data:image/png;base64,iVBORw0KGgo=';
  desk.attachImage(desk.chat.session,'img.png',data);
  desk.chat.draft='这是什么？';await desk.send();assert.equal(sent.length,0);assert.ok(desk.sharing);
  await desk.send(true);assert.equal(sent.length,1);assert.deepEqual(sent[0].tools,[]);
  assert.equal(sent[0].messages.at(-1).image,data);assert.equal(desk.imageData,'');
  desk.chat.draft='继续';await desk.send();
  assert.doesNotMatch(JSON.stringify(sent[1]),/iVBOR/);
  assert.doesNotMatch(JSON.stringify(db.prepare('select * from harness_events').all()),/iVBOR/);
  desk.dispose();
});
test('四种模型协议按各自格式传递图文',()=>{
  const image='data:image/jpeg;base64,/9j/AA==';
  const req={messages:[{role:'user',content:'说明',image}],tools:[]};
  const encode=Codec=>JSON.parse(new Codec(()=>{},false).encode('test',req,0));
  assert.equal(encode(runtime.OpenAIChat).messages[0].content[1].image_url.url,image);
  assert.equal(encode(runtime.Responses).input[0].content[1].image_url,image);
  assert.deepEqual(encode(runtime.Anthropic).messages[0].content[1].source,{type:'base64',media_type:'image/jpeg',data:'/9j/AA=='});
  assert.deepEqual(encode(runtime.Gemini).contents[0].parts[1].inlineData,{mimeType:'image/jpeg',data:'/9j/AA=='});
});

test('超出窗口后先自动压缩，摘要失败时不发送待发内容',async t=>{
  const {Workspace}=context(t);const desk=new Workspace();await desk.open({});
  const seen=[];const responses=[{text:'x'.repeat(25000),calls:[]},{text:'',calls:[]},{text:'压缩完成',calls:[]},finish()];
  await desk.connect({async stream(req){seen.push(req);return responses.shift()}},'test',true,route);
  desk.autoSummary=true;
  desk.chat.draft='第一轮';await desk.send();desk.chat.draft='草稿';await desk.send();
  assert.equal(seen.length,2);assert.equal(desk.chat.draft,'草稿');assert.deepEqual(seen[1].tools,[]);
  await desk.send();assert.equal(seen.length,4);
  assert.equal(seen[3].messages[1].content,'压缩完成');assert.equal(seen[3].messages.at(-1).content,'草稿');
  desk.dispose();
});

test('会话目标按模型隔离，重启恢复、结束和删除，搜索仅在当前工作区检索消息',async t=>{
  const {Workspace,db}=context(t);
  const seen=[];
  const model={async stream(req){seen.push(req);return {text:'发布验收值 abc754',calls:[]}}};
  const desk=new Workspace();await desk.open({});
  await desk.connect(model,'demo',false,route);
  desk.setGoal('跟进小组评审');const id=desk.chat.session;
  desk.chat.draft='第一轮';await desk.send();
  assert.match(seen[0].messages.at(-1).content,/跟进小组评审/);
  assert.deepEqual(desk.searchChats('ABC754'),[id]);assert.deepEqual(desk.searchChats('%'),[]);
  assert.deepEqual(desk.searchChats('assistant.completed'),[]);assert.deepEqual(desk.searchChats('text'),[]);
  desk.dispose();
  const other=new Workspace('a2');await other.open({});
  assert.deepEqual(other.searchChats('ABC754'),[]);other.dispose();
  const back=new Workspace();await back.open({});
  await back.connect(model,'other',false,{...route,model:'different'});back.select(id);assert.equal(back.goal,'');
  await back.connect(model,'demo',false,route);back.select(id);assert.equal(back.goal,'跟进小组评审');
  back.setGoal('');back.chat.draft='第二轮';await back.send();
  assert.equal(seen.at(-1).messages.at(-1).content,'第二轮');
  back.setGoal('其他目标');back.remove(id);
  assert.equal(db.prepare('SELECT COUNT(*) AS n FROM hh_goals').get().n,0);back.dispose();
});
test('编辑副本只保留最近十次变更，超长修改事务不会污染正文或回退记录',async t=>{
  const {Workspace,db}=context(t);
  const desk=new Workspace();await desk.open({});
  const store=desk.documents;
  store.create('a','import','a.txt','v0');
  for(let i=1;i<=12;i++)store.revise('a','change'+i,'a.txt','v'+(i-1),'v'+i);
  assert.equal(store.written('a','change12'),'a.txt');
  assert.equal(store.written('b','change12'),'');
  assert.throws(()=>store.revise('a','change12','a.txt','v12','other'));
  assert.throws(()=>store.revise('a','too-long','a.txt','v12','X'.repeat(65537)));
  assert.equal(store.read('a','a.txt'),'v12');
  assert.equal(db.prepare('SELECT COUNT(*) AS n FROM hh_changes').get().n,10);
  for(let i=0;i<10;i++)store.undo('a','a.txt',store.previous('a','a.txt'));
  assert.equal(store.read('a','a.txt'),'v2');assert.equal(store.previous('a','a.txt'),'');
  desk.dispose();
});
test('Learn 文档读取只批准明确的公开站点，不暴露跟踪参数或其他域名',async t=>{
  const {Workspace}=context(t);const desk=new Workspace();await desk.open({});
  const name='microsoft_docs_fetch';
  const endpoint={url:'https://learn.microsoft.com/api/mcp',tools:[name],modelTools:[{name,description:'正文',parameters:'{"type":"object"}'}]};
  let url;
  const client={async discover(){return [name]},disconnect(){},async call(){assert.fail('must not call')}};
  await desk.connect({async stream(){return proposal('url','mcp_call',{name,args:{url}})}},'test',true,route);
  await desk.connectRemote(endpoint,client);
  for(url of ['https://learn.microsoft.com.example.org/a','https://learn.microsoft.com/page?secret=bad','https://learn.microsoft.com/../a']){
    desk.chat.draft='读取';await desk.send();assert.equal(desk.remoteReview,undefined);
  }
  desk.dispose();
});

const batch9={tasks:[
  {role:'analyst',task:'分析甲'},
  {role:'reviewer',task:'复核乙'},
  {role:'reviewer',task:'丙汇总',dependsOn:[0,1]}
]};

test('停止后持久化，重启不重发，重新授权后只补跑未完成的节点',async t=>{
  const {Workspace,db}=context(t);
  const desk=new Workspace();await desk.open({});
  let late;
  const calls=[];
  await desk.connect({async stream(req){
    if(req.tools.length)return proposal('jobs','delegate_tasks',batch9);
    const input=req.messages[0].content;calls.push(input);
    if(input.includes('丙汇总'))return new Promise(resolve=>{late=resolve});
    return {text:input.includes('分析甲')?'甲结论':'乙结论',calls:[]};
  }},'test',true,route);
  await desk.enableDelegate(true);
  const id=desk.chat.session;desk.chat.draft='开始';
  const turn=desk.send();await until(()=>desk.remoteReview);
  assert.equal(desk.groups.length,0);desk.reviewRemote(desk.remoteReview,true);
  await until(()=>late);
  assert.deepEqual(desk.groups[0].steps.map(s=>s.status),['completed','completed','running']);
  desk.visible(false);await turn;
  assert.equal(desk.groups[0].steps[2].status,'interrupted');
  late({text:'过时的结果',calls:[]});await new Promise(r=>setImmediate(r));
  desk.dispose();
  const next=new Workspace();await next.open({});
  assert.equal(calls.length,3);assert.equal(next.groups[0].steps[2].result,'');
  const resumed=[];
  const model={async stream(req){resumed.push(req);return {text:'完成复核',calls:[],totalTokens:22}}};
  await next.connect(model,'wrong',true,{...route,model:'another'});next.select(id);
  await next.enableDelegate(true);await next.resumeJobs(next.groups[0]);assert.equal(resumed.length,0);
  await next.connect(model,'test',true,route);next.select(id);
  await next.resumeJobs(next.groups[0]);assert.equal(resumed.length,0);
  await next.enableDelegate(true);
  const snapshot=next.groups[0];
  await Promise.all([next.resumeJobs(snapshot),next.resumeJobs(snapshot)]);
  assert.equal(resumed.length,1);assert.equal(resumed[0].tools.length,0);
  assert.match(resumed[0].messages[0].content,/甲结论.*\n.*乙结论/);
  assert.deepEqual(next.groups[0].steps.map(s=>s.attempts),[1,1,2]);
  assert.equal(next.groups[0].retryTokens,22);
  assert.equal(next.appendResults(snapshot),false);
  assert.equal(next.appendResults(next.groups[0]),true);
  assert.match(next.chat.draft,/完成复核/);
  await next.resumeJobs(next.groups[0]);assert.equal(resumed.length,1);
  next.remove(id);
  assert.equal(db.prepare('select count(*) as n from hh_jobs').get().n,0);
  next.dispose();
});

test('局部失败和阻塞可恢复，取消恢复不接受晚到结果，未授权不落库',async t=>{
  const {Workspace}=context(t);
  const desk=new Workspace();await desk.open({});
  let mode='fail',late;
  const model={async stream(req){
    if(req.tools.length)return req.messages.at(-1).role==='tool'?finish():proposal('g','delegate_tasks',batch9);
    const text=req.messages[0].content;
    if(text.includes('复核乙')){
      if(mode==='fail')throw Error('network');
      if(mode==='pending')return new Promise(resolve=>{late=resolve});
    }
    return finish();
  }};
  await desk.connect(model,'test',true,route);await desk.enableDelegate(true);
  for(const allow of [false,true]){
    desk.chat.draft='处理';const turn=desk.send();await until(()=>desk.remoteReview);
    desk.reviewRemote(desk.remoteReview,allow);await turn;
    assert.equal(desk.groups.length,allow?1:0);
  }
  assert.deepEqual(desk.groups[0].steps.map(s=>s.status),['completed','failed','blocked']);
  const other=new Workspace('guest');await other.open({});assert.deepEqual(other.groups,[]);other.dispose();
  mode='pending';
  const retry=desk.resumeJobs(desk.groups[0]);await until(()=>late);
  desk.cancel();await retry;late({text:'过期',calls:[]});
  assert.equal(desk.groups[0].steps[1].status,'interrupted');
  mode='success';await desk.resumeJobs(desk.groups[0]);
  assert.deepEqual(desk.groups[0].steps.map(s=>s.attempts),[1,3,1]);
  assert.ok(desk.groups[0].steps.every(s=>s.status==='completed'&&s.result==='已处理'));
  desk.dispose();
});

test('同一会话只保留最近十组，重试旧组不改变保留顺序且不清除其他会话',async t=>{
  const {JobStore,createGroup,open,db}=context(t);
  const jobs=new JobStore(await open());
  const group=(scope,n)=>createGroup(scope,'route',scope+'-'+n,batch9.tasks);
  jobs.add(group('b',1));
  for(let i=1;i<=10;i++)jobs.add(group('a',i));
  const first=jobs.list('a',false).at(-1);
  first.steps[0].attempts=2;
  jobs.save(first);
  jobs.add(group('a',11));
  assert.deepEqual(jobs.list('a',true).map(g=>g.operation),Array.from({length:10},(_,i)=>'a-'+(11-i)));
  assert.equal(jobs.list('b',false)[0].operation,'b-1');
  assert.equal(db.prepare('SELECT COUNT(*) AS n FROM hh_jobs').get().n,11);
  assert.throws(()=>jobs.add(group('a',11)),/Cannot record tasks/);
  assert.equal(jobs.list('a',false).length,10);
});

test('资料检索按工作区和会话隔离，只展示聊天正文和当前文件，删除来源后阻止发送',async t=>{
  const {Workspace,db}=context(t);
  const desk=new Workspace();await desk.open({});
  desk.saveMemory('周一复核 C-105');
  const calls=[];
  await desk.connect({async stream(req){ calls.push(req);return {text:'已核对 C-105',calls:[]}; }},'test',true,route);
  const first=desk.chat.session;
  desk.changeDocument(first,'private.md','C-105 旧会话文件');
  desk.chat.draft='请看 C-105';await desk.send();
  desk.select('');
  const second=desk.chat.session;
  desk.changeDocument(second,'status.md','a\nC-105 发布');
  const hits=desk.searchReferences('c-105');
  assert.deepEqual(hits.map(h=>h.kind),['memory','file','chat','chat']);
  assert.match(hits[2].label,/助手 #/);
  assert.match(hits[3].label,/用户 #/);
  assert.ok(!hits.some(h=>h.excerpt.includes('旧会话文件')));
  assert.deepEqual(desk.searchReferences('assistant.completed'),[]);
  assert.deepEqual(desk.searchReferences('schema'),[]);
  for (const other of [new Workspace('visitor'),new Workspace('local','other')]){
    await other.open({});
    assert.deepEqual(other.searchReferences('C-105'),[]);
    assert.equal(other.setReferences(other.chat.session,hits.slice(2)),false);
    other.dispose();
  }
  assert.equal(desk.setReferences(first,hits),false);
  assert.equal(desk.setReferences(second,[hits[0],hits[0]]),false);
  assert.equal(desk.setReferences(second,[{...hits[0],label:'虚假来源'}]),false);
  assert.equal(desk.setReferences(second,hits),true);
  assert.equal(calls.length,1);
  desk.chat.draft='按资料回答';await desk.send();
  assert.equal(desk.sharing,route.baseURL);
  assert.equal(calls.length,1);
  desk.remove(first);
  await desk.send(true);
  assert.equal(calls.length,1);
  assert.match(desk.chat.notice,/引用已变化/);
  assert.equal(db.prepare('SELECT count(*) AS n FROM harness_events').get().n,0);
  desk.dispose();
});

test('在线引用仅发送所选摘录，核对内容、再次确认且不会自动附加到新会话',async t=>{
  const {Workspace}=context(t);
  const desk=new Workspace();await desk.open({});
  const calls=[];
  await desk.connect({async stream(req){calls.push(req);return {text:'结论 [资料1]',calls:[]}}},'test',false,route);
  const key=desk.chat.session;
  desk.changeDocument(key,'brief.md','机密开头\n'+'a'.repeat(435)+'\n查找.*[%] 🐋\n'+'b'.repeat(440)+'不发送结尾');
  desk.saveMemory('不发送记忆');
  const hits=desk.searchReferences('查找.*[%]','file');
  assert.equal(hits.length,1);
  assert.ok(hits[0].excerpt.length<=420);
  assert.equal(desk.setReferences(key,hits),true);
  desk.chat.draft='请给出结论';await desk.send(true);assert.equal(calls.length,0);
  desk.sharing='';await desk.send();assert.equal(calls.length,0);
  desk.chat.draft='换一个问题';await desk.send(true);assert.equal(calls.length,0);
  await desk.send(true);
  assert.equal(calls.length,1);
  const sent=calls[0].messages.at(-1).content;
  assert.match(sent,/换一个问题/);assert.match(sent,/\[资料1\] brief.md · 第 2–4 行/);
  assert.match(sent,/查找\.\*\[%\] 🐋/);
  assert.doesNotMatch(sent,/机密开头|不发送|personal/);
  assert.equal(desk.references.length,0);
  assert.ok(desk.setReferences(key,hits));
  desk.select('');assert.equal(desk.references.length,0);
  desk.select(key);assert.equal(desk.references.length,0);
  assert.equal(desk.lastAnswer,'结论 [资料1]');
  desk.dispose();
});

test('资料引用处理长文、代理对、更新和数量限制，离线演示不需文件工具授权',async t=>{
  const {Workspace}=context(t);
  const desk=new Workspace();await desk.open({});
  const key=desk.chat.session;
  desk.changeDocument(key,'notes.txt','a'.repeat(419)+'🐋'+'b'.repeat(134)+'结论'+'x'.repeat(700)+'结论');
  assert.equal(desk.searchReferences('','file')[0].excerpt.length,419);
  const fragments=desk.searchReferences('结论','file');
  assert.equal(fragments.length,2);assert.ok(fragments[0].excerpt.startsWith('🐋'));
  for(let i=0;i<5;i++)desk.changeDocument(key,'a'+i+'.txt','确定');
  assert.equal(desk.setReferences(key,desk.searchReferences('确定')),false);
  desk.saveMemory('优先验收');const hits=desk.searchReferences('优先','memory');
  assert.ok(desk.setReferences(key,hits));
  desk.saveMemory('验收完毕');desk.chat.draft='查看资料';await desk.send();
  assert.match(desk.chat.notice,/引用已变化/);
  assert.ok(desk.setReferences(key,fragments));
  desk.chat.draft='/summary';await desk.send();assert.match(desk.chat.notice,/普通文本/);
  desk.chat.draft='a'.repeat(31800);await desk.send();assert.match(desk.chat.notice,/过长/);
  desk.chat.draft='请核对';await desk.send();
  assert.match(desk.lastAnswer,/收到 2 条引用/);assert.equal(desk.filesEnabled,false);
  assert.equal(desk.references.length,0);
  desk.changeDocument(key,'notes.txt');assert.equal(desk.setReferences(key,fragments),false);
  desk.dispose();
});

test('开发者工作区按会话原子导入，限制目录和命名，文件树可折叠和跨目录检索',async t=>{
  const {Workspace,projectNodes}=context(t);
  const d=new Workspace();await d.open({});
  const key=d.chat.session;
  const entry=name=>({name,text:'shared tag'});
  for (const path of ['/a.ts','../src/a.ets','test//b.js','a/b/c/d/e/f.ts','a/../b.ts','a/.hidden/k.js',
    'file://a/b.md','./a.ts','a\\b.ts','node_modules/z.js','signature/abc.json5','src/%2e%2e/c.md']){
    assert.throws(()=>d.importProject(key,[entry('tmp.ts'),entry(path)]));
    assert.deepEqual(d.names,[]);
  }
  d.importProject(key,[entry('src/app.ets'),entry('docs/a.md'),entry('config.json5')]);
  assert.equal(d.searchReferences('shared','file').length,3);
  assert.deepEqual(projectNodes(d.names,['docs']).map(x=>x.path),['config.json5','docs','src','src/app.ets']);
  assert.throws(()=>d.importProject(key,[entry('tmp.js'),entry('src/app.ets')]));
  assert.throws(()=>d.importProject(key,[entry('config.json5/test.js')]));
  assert.equal(d.names.length,3);
  d.select('');assert.throws(()=>d.importProject(key,[entry('tmp.md')]));
  assert.deepEqual(d.names,[]);d.dispose();
});

const projectFiles=[{name:'src/a.ets',text:'stage = "preview";\n'},{name:'docs/b.md',text:'发布：preview'}];
const projectEdits={edits:projectFiles.map(doc=>({name:doc.name,oldText:'preview',newText:'stable'}))};

async function prepareProject(t){
  const {Workspace,db}=context(t);
  const d=new Workspace();await d.open({});
  let items=[];
  await d.connect({async stream(){return items.shift()}},'test',true,route);
  const key=d.chat.session;
  d.importProject(key,projectFiles);await d.enableFiles(true);
  return {d,db,key,apply:async (plan=projectEdits,allow=true,before)=>{
    items=[proposal('patch','apply_patch',plan),finish()];
    d.chat.draft='成组更新';const pending=d.send();
    await until(()=>d.remoteReview);
    const ticket=d.remoteReview;
    assert.equal(ticket.tool,'apply_patch');
    assert.deepEqual(JSON.parse(ticket.input),plan);
    before?.();d.reviewRemote(ticket,allow);await pending;
  }};
}

test('多文件审批拒绝不写入，已批准后重启可核对并成组撤销',async t=>{
  const {d,db,key,apply}=await prepareProject(t);
  await apply(projectEdits,false);
  assert.equal(d.lastPatch(),undefined);
  await apply();
  const patch=d.lastPatch();
  assert.deepEqual(patch.edits,projectEdits.edits);
  for(const item of projectFiles){
    assert.match(d.readDocument(item.name),/stable/);
    assert.equal(d.previousDocument(item.name),'');
    assert.throws(()=>d.undoDocument(item.name,item.text));
  }
  const Workspace=d.constructor;d.dispose();
  const again=new Workspace();await again.open({});
  assert.equal(again.chat.session,key);assert.equal(again.lastPatch().operation,patch.operation);
  assert.throws(()=>again.undoPatch('stale'));
  again.undoPatch(patch.operation);
  for(const item of projectFiles)assert.equal(again.readDocument(item.name),item.text);
  assert.equal(again.lastPatch(),undefined);
  assert.throws(()=>again.undoPatch(patch.operation));
  again.remove(key);assert.equal(db.prepare('SELECT count(*) n FROM hh_patch').get().n,0);again.dispose();
});

test('审批期间最后一个文件发生变化或原文不唯一，先前更新全部回滚',async t=>{
  const {d,db,apply}=await prepareProject(t);
  const write=text=>db.prepare('UPDATE hh_files SET body=? WHERE name=?').run(text,'docs/b.md');
  for(const changed of ['发布：preview\n新行','preview preview']){
    await apply(projectEdits,true,()=>write(changed));
    assert.equal(d.readDocument('src/a.ets'),projectFiles[0].text);
    assert.equal(d.readDocument('docs/b.md'),changed);
    assert.equal(d.lastPatch(),undefined);
    assert.equal(db.prepare('SELECT count(*) n FROM hh_changes').get().n,0);
  }
  await apply();
  assert.equal(d.lastPatch(),undefined);
  d.dispose();
});

test('成组撤销不能越过后续单项修改，异常和删除不会留下残缺批次',async t=>{
  const {d,db,key,apply}=await prepareProject(t);
  await apply();
  const first=d.lastPatch(),scope=db.prepare('SELECT scope FROM hh_chats').get().scope;
  const body=d.readDocument('docs/b.md');
  d.documents.revise(scope,'single','docs/b.md',body,'new');
  assert.throws(()=>d.undoPatch(first.operation));
  assert.match(d.readDocument('src/a.ets'),/stable/);
  d.undoDocument('docs/b.md',body);d.undoPatch(first.operation);
  await apply();d.changeDocument(key,'docs/b.md');
  assert.equal(d.lastPatch(),undefined);
  assert.equal(d.previousDocument('src/a.ets'),projectFiles[0].text);
  d.remove(key);
  for(const name of ['hh_patch','hh_changes','hh_files'])assert.equal(db.prepare('SELECT count(*) AS n FROM '+name).get().n,0);
  d.dispose();
});

test('补丁契约拒绝重复文件、额外字段、越界路径和无效替换',t=>{
  const {parsePatch}=context(t);
  const [a,b]=projectEdits.edits;
  for(const edits of [[a],[a,a],[a,{...b,name:'../x.txt'}],[a,{...b,extra:true}],[a,{...b,oldText:' '}],
    [a,{...b,newText:b.oldText}],[a,{...b,newText:'\u202E'}],[a,{...b,newText:'a'.repeat(4001)}]]){
    assert.throws(()=>parsePatch(JSON.stringify({edits})));
  }
});

test('任务队列冷启动恢复，前台按时检查来源会话，跨账号隔离且删除时撤回提醒',async t=>{
  const {Workspace,db}=context(t);
  const a=new Workspace();await a.open({});
  const id=a.chat.session;
  a.changeDocument(id,'src/entry.ets','one\n// TODO\n// FIXME');
  const task=a.enqueue(10);
  assert.equal(a.bindReminder(task,37),true);
  a.dispose();
  const other=new Workspace('other');await other.open({});assert.deepEqual(other.queue,[]);other.dispose();
  const b=new Workspace();await b.open({});
  b.select('');b.visible(false);await b.runDue(task.due);assert.equal(b.queue[0].status,'queued');
  b.visible(true);await b.runDue(task.due-1);assert.equal(b.queue[0].status,'queued');
  await b.runDue(task.due);
  assert.match(b.queue[0].result,/2 行.*\n.*第 2 行/);assert.equal(b.queue[0].status,'completed');
  b.select(id);
  const pending=b.enqueue(60);
  b.bindReminder(pending,82);
  const reminders=[];b.cancelReminder=n=>reminders.push(n);b.remove(id);
  assert.deepEqual(reminders,[82]);assert.equal(db.prepare('select count(*) n from hh_schedule').get().n,0);
  b.dispose();
});

test('单次预约绑定模型，两个窗口只能领取一次，不附带会话、文件或工具，超期需重新确认',async t=>{
  const {Workspace}=context(t);
  let requests=[];
  const provider={async stream(req){requests.push(req);return {text:'完成',calls:[],totalTokens:77}}};
  const w=new Workspace();await w.open({});await w.connect(provider,'test',true,route);
  w.saveMemory('不得外发');
  assert.throws(()=>w.enqueue(10,'测试','wrong'));
  const task=w.enqueue(10,'请核对清单',w.scheduleRoute);
  const b=new Workspace();await b.open({});await b.connect(provider,'test',true,route);
  await Promise.all([w.runDue(task.due),b.runDue(task.due)]);
  assert.equal(requests.length,1);assert.deepEqual(requests[0].tools,[]);
  assert.deepEqual(requests[0].messages,[{role:'user',content:'请核对清单'}]);
  w.refreshQueue();assert.equal(w.queue[0].tokens,77);
  const next=w.enqueue(60,'过期',w.scheduleRoute);
  await w.connect(provider,'other',true,{...route,model:'other'});
  await w.runDue(next.due);assert.equal(requests.length,1);
  await w.runDue(next.due+600001);
  assert.equal(w.queue.find(q=>q.id===next.id).status,'expired');
  w.updateTask(w.queue.find(q=>q.id===next.id),'retry');await w.runDue(next.due+700000);
  assert.equal(requests.length,1);w.dispose();b.dispose();
});

test('退后台中断预约，拒绝晚到结果；主动重试、取消及异常中止均不重复发送',async t=>{
  const {Workspace}=context(t);const w=new Workspace();await w.open({});
  let late,calls=0;
  await w.connect({async stream(){calls++;return new Promise(r=>late=r)}},'test',true,route);
  const task=w.enqueue(10,'分析',w.scheduleRoute);
  const running=w.runDue(task.due);await until(()=>late);w.visible(false);await running;
  late(finish());w.visible(true);
  assert.equal(w.queue[0].status,'interrupted');
  await w.runDue(task.due+10);assert.equal(calls,1);
  w.updateTask(w.queue[0],'retry');
  const second=w.runDue(task.due);await until(()=>calls===2);w.updateTask(w.queue[0],'cancel');await second;
  assert.equal(w.queue[0].status,'cancelled');
  w.updateTask(w.queue[0],'delete');assert.equal(w.queue.length,0);
  const stale=w.enqueue(10,'意外退出',w.scheduleRoute);
  w.schedule.change(stale,next=>{next.status='running';next.started=stale.due;});
  await w.runDue(stale.due+121000);assert.equal(w.queue[0].status,'interrupted');assert.equal(calls,2);
  w.dispose();
});

test('导出最近一组变更仅含路径、片段与两份全文摘要，核对目录不改写副本',async t=>{
  const {d,apply}=await prepareProject(t);
  await apply();
  const change=d.exportPatch(d.lastPatch().operation);
  const digest=text=>require('node:crypto').createHash('sha256').update(text).digest('hex');
  assert.deepEqual(change,{format:'hcompass.changes.v1',files:projectEdits.edits.map((edit,i)=>({
    ...edit,baseSha256:digest(projectFiles[i].text),resultSha256:digest(projectFiles[i].text.replace('preview','stable'))
  }))});
  const {compareChangeSet}=context(t);
  assert.equal(compareChangeSet(change,projectFiles),'src/a.ets · 基线一致\ndocs/b.md · 基线一致');
  const modified=projectFiles.map(x=>({name:x.name,text:d.readDocument(x.name)}));
  modified[0].text+='// local';
  assert.equal(compareChangeSet(change,modified),'src/a.ets · 内容冲突\ndocs/b.md · 已应用');
  assert.match(compareChangeSet(change,[{name:'other/b.md',text:projectFiles[1].text}]),/docs\/b.md · 未找到或未读取/);
  assert.equal(d.readDocument('src/a.ets'),projectFiles[0].text.replace('preview','stable'));
  d.dispose();
});

test('过时批次和已有后续修改的副本不能导出',async t=>{
  const {d,db,apply}=await prepareProject(t);
  await apply();
  const operation=d.lastPatch().operation;
  assert.throws(()=>d.exportPatch('other'));
  db.prepare('UPDATE hh_files SET body=? WHERE name=?').run('other','docs/b.md');
  assert.throws(()=>d.exportPatch(operation));
  assert.equal(d.lastPatch().operation,operation);
  d.dispose();
});

test('工作区记忆按显式用户表态提取，去重、校验旧引用和隔离账户',async t=>{
  const {Workspace}=context(t);
  const w=new Workspace();await w.open({});
  await w.connect({async stream(){return {text:'我偏好模拟回复',calls:[]}}},'test',true,route);
  const session=w.chat.session;
  for(const line of ['我偏好中文回复','不要记录密码 abc','我喜欢苹果吗？','我偏好中文回复','决定只做本地测试','请记住下面的内容\n引用']) {
    w.chat.draft=line;await w.send();
  }
  assert.deepEqual(w.suggestions().map(c=>c.category),['决定','偏好']);
  const proposal=w.suggestions()[1];
  assert.equal(w.memories().length,0);
  assert.throws(()=>w.changeMemory('old',proposal,'偏好',proposal.body));
  w.changeMemory(session,proposal,'偏好',proposal.body);
  assert.equal(w.suggestions().length,1);
  const card=w.memories()[0];
  assert.equal(w.searchReferences('偏好','memory')[0].excerpt,proposal.body);
  assert.throws(()=>w.changeMemory(session,proposal,'偏好',proposal.body));
  w.select('');assert.ok(w.citeMemory(card));
  const b=new Workspace();await b.open({});
  b.changeMemory(b.chat.session,card,'约束','必须先进行测试');
  assert.throws(()=>w.changeMemory(w.chat.session,card,'偏好','替换'));
  w.chat.draft='引用示例';await w.send();
  assert.match(w.chat.notice,/引用已变化/);
  assert.equal(w.references.length,1); // 保留供用户移除，不能继续发送。
  assert.equal(w.chat.draft,'引用示例');
  assert.equal(w.runtime.readAfter(w.id()).length,0);
  w.remove(session);
  assert.equal(w.memories()[0].category,'约束');
  const other=new Workspace('another','default');await other.open({});
  assert.equal(other.memories().length,0);
  assert.equal(other.citeMemory(w.memories()[0]),false);
  w.changeMemory(w.chat.session,w.memories()[0],'','',true);
  assert.deepEqual(b.memories(),[]);
  w.dispose();b.dispose();other.dispose();
});

test('估算预算同时约束快照和后续请求，调大预算可恢复完整历史，按工作区持久化',async t=>{
  const {Workspace}=context(t);
  const w=new Workspace();await w.open({});
  const requests=[];
  await w.connect({async stream(req){requests.push(req);return {text:'蓝鲸🐋'.repeat(180),calls:[]}}},'test',true,route);
  for(let n=0;n<6;n++){w.chat.draft='第'+n+'轮'+'A'.repeat(150);await w.send()}
  const before=w.runtime.snapshot(w.id());
  assert.equal(before.history.length,12);
  assert.throws(()=>w.setHistoryBudget(123));
  assert.throws(()=>w.runtime.setHistoryTokens(0));
  w.setHistoryBudget(2048);
  const view=w.runtime.snapshot(w.id());
  assert.ok(view.estimatedHistoryTokens<=2048 && view.compactedTurns>0);
  w.chat.draft='继续';await w.send();
  assert.deepEqual(requests.at(-1).messages.slice(0,-1),view.history);
  const back=new Workspace();await back.open({});assert.equal(back.historyBudget,2048);
  back.setHistoryBudget(8192);
  assert.equal(back.runtime.snapshot(back.id()).history.length,14);
  assert.equal(back.runtime.snapshot(back.id()).compactedTurns,0);
  const other=new Workspace('another','default');await other.open({});assert.equal(other.historyBudget,8192);
  other.dispose();w.dispose();back.dispose();
});

test('目标验收复核失败后仅继续复核和修订，四角色无工具且只携带显式依赖',async t=>{
  const {Workspace}=context(t);
  const w=new Workspace();await w.open({});
  const calls=[];
  const provider={async stream(req){
    assert.deepEqual(req.tools,[]);assert.equal(req.messages.length,1);
    calls.push(req.messages[0].content);
    const n=calls.length;
    if(n===3)throw Error('interrupted');
    return {text:'结果-'+n,calls:[],totalTokens:21};
  }};
  await w.connect(provider,'test',true,route);w.saveMemory('不共享内容');
  const session=w.chat.session;
  const start=()=>w.startReview(session,w.scheduleRoute,'发布说明','包含回退');
  await assert.rejects(start());
  await w.enableDelegate(true);
  await assert.rejects(w.startReview(session,'bad','目标','条件'));
  await assert.rejects(w.startReview(session,w.scheduleRoute,'目标',' '));
  await start();
  assert.deepEqual(w.groups[0].steps.map(s=>s.status),['completed','completed','failed','blocked']);
  assert.equal(w.groups[0].reviewTokens,42);
  assert.equal(w.appendResults(w.groups[0],true),false);
  w.dispose();
  const back=new Workspace();await back.open({});await back.connect(provider,'test',true,route);
  back.select(session);await back.enableDelegate(true);
  await back.resumeJobs(back.groups[0]);
  assert.equal(calls.length,5);
  assert.ok(!calls.some(c=>c.includes('不共享内容')));
  assert.ok(!calls[0].includes('结果-')&&!calls[1].includes('结果-'));
  assert.match(calls[4],/结果-1[\s\S]*结果-2[\s\S]*结果-4/);
  assert.deepEqual(back.groups[0].steps.map(s=>s.attempts),[1,1,2,1]);
  assert.equal(back.groups[0].retryTokens,42);
  assert.ok(back.appendResults(back.groups[0],true));
  assert.match(back.chat.draft,/结果-5/);assert.doesNotMatch(back.chat.draft,/结果-2/);
  back.dispose();
});

test('副本诊断与预约检查结果一致，严格 JSON 和合并冲突定位，跳过 JSON5 语法',async t=>{
  const {Workspace}=context(t);
  const w=new Workspace();await w.open({});
  w.importProject(w.chat.session,[{name:'src/a.ets',text:'// TODO\r\n<<<<<<< HEAD\nvalue\n=======\nother\n>>>>>>> local'},
    {name:'app.json',text:'{"key":}'},{name:'ok.json',text:'{"a":1}'},{name:'dev.json5',text:'{abc:5,}'}]);
  const text=w.diagnoseCopies();
  assert.match(text,/app.json · JSON 格式无效/);
  assert.doesNotMatch(text,/ok.json|dev.json5/);
  assert.match(text,/第 2 行 · 疑似合并冲突/);
  assert.match(text,/第 6 行 · 疑似合并冲突/);
  const task=w.enqueue(10);
  await w.runDue(task.due);assert.equal(w.queue[0].result,text);
  w.dispose();
});

test('记忆库上限、重复编辑回滚与移除后释放名额',async t=>{
  const {Workspace}=context(t);
  const w=new Workspace();await w.open({});
  const session=w.chat.session;
  const add=text=>w.changeMemory(session,{id:'',category:'事实',origin:'手动添加',body:''},'事实',text);
  for(let i=1;i<=60;i++)add('条目'+i);
  assert.throws(()=>add('超额'));
  const card=w.memories()[0];
  assert.throws(()=>w.changeMemory(session,card,'决定','条目1'));
  assert.deepEqual(w.memories()[0],card);
  w.changeMemory(session,card,'决定','已调整');
  assert.equal(w.memories().length,60);
  assert.throws(()=>w.changeMemory(session,card,'','',true));
  w.changeMemory(session,w.memories()[0],'','',true);
  assert.throws(()=>add('a'.repeat(401)));
  add('新增');
  assert.equal(w.memories().length,60);
  w.dispose();
});

async function runCorrections(t,outputs,words='设备、回退') {
  const {Workspace,db}=context(t);
  const w=new Workspace();await w.open({});
  const messages=[];
  const provider={async stream(req){
    messages.push(req);
    const text=outputs.shift();
    if(!text)throw Error('no reply');
    return {text,calls:[],totalTokens:18};
  }};
  await w.connect(provider,'test',true,route);await w.enableDelegate(true);
  w.saveMemory('不发送的内容');
  const session=w.chat.session;
  await w.startReview(session,w.scheduleRoute,'写文稿','不虚构',words);
  return {Workspace,w,db,messages,provider,session};
}

test('按缺项增补修订，只传前一稿，结束后取最新稿并保存用量和执行记录',async t=>{
  const {w,messages}=await runCorrections(t,['要求','初稿','复核','设备','设备回退']);
  const group=w.groups[0];
  assert.equal(messages.length,5);
  assert.equal(group.steps.length,5);
  assert.equal(group.reviewTokens,90);
  assert.deepEqual(group.steps[4].spec.dependsOn,[3]);
  assert.match(messages[4].messages[0].content,/当前缺少 \["回退"\]/);
  assert.ok(messages.every(req=>!req.tools.length&&req.messages.length===1&&!req.messages[0].content.includes('不发送的内容')));
  assert.ok(group.steps.every(s=>s.trace[0].tokens===18 && s.trace[0].ended>=s.trace[0].started&&s.trace[0].status==='completed'));
  assert.ok(w.appendResults(group,true));assert.match(w.chat.draft,/设备回退$/);
  assert.equal(w.activity().length,0);w.dispose();
});

test('满足必含词直接结束，原文未变化提前停止，未命中只追加两步并明确告知',async t=>{
  for(const [tail,count] of [[['回退设备'],4],[['缺项','缺项'],5],[['a','b','c'],6]]){
    const {w,messages}=await runCorrections(t,['1','2','3',...tail]);
    assert.equal(messages.length,count);
    if(count>4)assert.match(w.jobNotice,/人工复核/);
    const g=w.groups[0];await w.resumeJobs(g);assert.equal(messages.length,count);
    await assert.rejects(w.startReview(w.chat.session,w.scheduleRoute,'目标','内容','a,b,c,d,e,f,g'));
    w.dispose();
  }
});

test('补充步骤失败重启后只重试该步骤，保留前四步及失败记录',async t=>{
  const {Workspace,w,messages,session}=await runCorrections(t,['A','B','C','D']);
  assert.equal(w.groups[0].steps[4].status,'failed');w.dispose();
  const b=new Workspace();await b.open({});
  await b.connect({async stream(req){messages.push(req);return {text:'回退设备',calls:[]}}},'test',true,route);
  b.select(session);await b.enableDelegate(true);
  await b.resumeJobs(b.groups[0]);
  assert.equal(messages.length,6);
  assert.deepEqual(b.groups[0].steps.map(s=>s.attempts),[1,1,1,1,2]);
  assert.deepEqual(b.groups[0].steps[4].trace.map(a=>a.status),['failed','completed']);b.dispose();
});

test('按任务绑定版本和工作站回执，拒绝旧窗口、伪造摘要、未结束回执及重复关联',async t=>{
  const {Workspace,w,session,db}=await runCorrections(t,['要求','初稿','复核','回退设备']);
  const url='https://build.example.org/mcp';
  const receipt='hcompass_build #9 passed\nrequestId internal_id\nended 2026-01-01T00:00:00.000Z\nharness_workbench-9.har 123 bytes SHA256 '+'a'.repeat(64);
  w.importProject(session,projectFiles);
  const old=new Workspace();await old.open({});old.select(session);
  w.captureFiles(w.groups[0]);
  assert.throws(()=>old.linkReceipt(old.groups[0],url,receipt));old.dispose();
  assert.throws(()=>w.captureFiles(w.groups[0]));
  const saved=w.groups[0].evidence[0];
  assert.equal(w.compareFiles(w.groups[0],saved),'与当前副本一致');
  db.prepare('UPDATE hh_files SET body=? WHERE name=?').run('changed','docs/b.md');
  assert.match(w.compareFiles(w.groups[0],saved),/docs\/b.md/);
  for(const invalid of [receipt.slice(0,-1),receipt.replace('-9.har','-4.har'),receipt.replace('passed','running')]){
    assert.throws(()=>w.linkReceipt(w.groups[0],url,invalid));
  }
  w.linkReceipt(w.groups[0],url,receipt);
  assert.throws(()=>w.linkReceipt(w.groups[0],url,receipt));
  w.linkReceipt(w.groups[0],url,'hcompass_test #2 passed\nended 2026-01-01T00:00:00.000Z\n# tests 5, # pass 5, # fail 0, # skipped 0');
  assert.equal(w.groups[0].evidence.length,3);
  assert.doesNotMatch(JSON.stringify(w.groups[0].evidence),/internal_id|preview/);
  w.select('');assert.equal(w.groups.length,0);
  w.select(session);assert.equal(w.groups[0].evidence.length,3);
  w.remove(session);assert.equal(db.prepare('SELECT count(*) n FROM hh_jobs').get().n,0);w.dispose();
});

test('导入变更集核对前后全文、文件名、过期会话和原文唯一性，整组应用可撤销',async t=>{
  const {d,db,key,apply}=await prepareProject(t);await apply();
  const id=d.lastPatch().operation;
  const change=d.exportPatch(id);const raw=JSON.stringify(change);
  assert.match(d.changeStatus(d.previewChanges(raw)),/已应用/);
  assert.throws(()=>d.applyChanges(key,raw));
  d.undoPatch(id);
  assert.match(d.changeStatus(d.previewChanges(raw)),/基线一致/);
  for(const bad of [raw.replace('docs/b.md','../bad.md'),raw.replace('docs/b.md','src/a.ets'),raw.replace('v1','v2'),
    raw.replace(change.files[1].resultSha256,'f'.repeat(64)),raw.replace('stable','other')]) {
    assert.throws(()=>d.applyChanges(key,bad));
    assert.equal(d.readDocument(projectFiles[0].name),projectFiles[0].text);
  }
  assert.throws(()=>d.applyChanges('other',raw));
  db.prepare('UPDATE hh_files SET body=? WHERE name=?').run('changed','docs/b.md');
  assert.throws(()=>d.applyChanges(key,raw));assert.equal(d.lastPatch(),undefined);
  db.prepare('UPDATE hh_files SET body=? WHERE name=?').run(projectFiles[1].text,'docs/b.md');
  d.applyChanges(key,raw);
  assert.deepEqual(d.exportPatch(d.lastPatch().operation),change);
  d.undoPatch(d.lastPatch().operation);
  for(const item of projectFiles)assert.equal(d.readDocument(item.name),item.text);
  assert.match(d.activity().join(' '),/apply_patch/);d.dispose();
});

test('只在本机按草稿和目标对已确认记忆排序，最多三条，未选择不发送',async t=>{
  const {Workspace}=context(t);
  const w=new Workspace();await w.open({});
  for(const text of ['优先验证手机','文档格式','发布说明需包含回退','回退步骤','发布标准','HarmonyOS API']){
    w.changeMemory(w.chat.session,{id:'',body:'',origin:'手动添加',category:'偏好'},'偏好',text);
  }
  assert.equal(w.recommendedMemories().length,0);
  w.chat.draft='起草发布说明，附上回退步骤';
  assert.equal(w.recommendedMemories().length,3);
  assert.equal(w.recommendedMemories()[0].excerpt,'发布说明需包含回退');
  assert.deepEqual(w.references,[]);
  w.chat.draft='harmonyos';assert.equal(w.recommendedMemories()[0].excerpt,'HarmonyOS API');w.dispose();
});

const outlineSteps=[
  {role:'writer',task:'草拟',dependsOn:[]},
  {role:'editor',task:'交付',dependsOn:[0]}
];
test('动态规划严格限制拓扑、角色、预算和逐字引文',t=>{
  const {parseOutline,parseFindings,makeBrief}=context(t);
  const [a,b]=outlineSteps;
  const parse=steps=>parseOutline(JSON.stringify({steps}));
  assert.deepEqual(parse(outlineSteps),outlineSteps);
  for(const items of [[a],[{...a,dependsOn:[1]},b],[a,{...b,dependsOn:[1]}],[a,{...b,dependsOn:[]}],
    [a,{...b,dependsOn:[0,0]}],[{...a,tool:'write'},b],[{...a,role:'shell'},b],[a,{...b,task:' 草 拟 '}]]) {
    assert.throws(()=>parse(items));
  }
  const brief=makeBrief('通知','进展\n回退','','',6,8192);
  for(const args of [['A\nA',6,8192],['A',7,8192],['A',8,1],['A\nB\nC\nD\nE',6,4096]]) {
    assert.throws(()=>makeBrief('通知',args[0],'','',args[1],args[2]));
  }
  const met={status:'met',quote:'待测',reason:'交代了进展'};
  const missing={status:'missing',quote:'',reason:'无回退'};
  const check=checks=>parseFindings(JSON.stringify({checks}),brief,'设备待测');
  assert.deepEqual(check([met,missing]),[met,missing]);
  for(const items of [[met],[{...met,quote:''},missing],[{...met,quote:'已完成'},missing],
    [met,{...missing,status:'pass'}],[met,{...missing,quote:'虚构'}]]) assert.throws(()=>check(items));
});

test('预览不可篡改，批准一次，按反馈独立重排并保存两版终稿',async t=>{
  const {Workspace,priorText,planCalls}=context(t);
  const w=new Workspace();await w.open({});
  const s=w.chat.session, r=w.scheduleRoute;
  const draft=(parent='',prior='')=>w.draftPlan(s,r,'编写内测通知。','说明设备测试进度\n提供回退方案',6,8192,parent,prior);
  await assert.rejects(draft());
  await w.enableDelegate(true);
  const first=await draft();
  assert.equal(w.groups.length,0);
  const altered=structuredClone(first);altered.items[0].task='修改目标';
  await assert.rejects(w.approvePlan(s,r,altered));
  await assert.rejects(w.approvePlan(s,'other',first));
  w.discardPlan();await assert.rejects(w.approvePlan(s,r,first));
  const approved=await draft();
  await w.approvePlan(s,r,approved);
  await assert.rejects(w.approvePlan(s,r,approved));
  const g=w.groups[0];
  assert.equal(planCalls(g),5);
  assert.deepEqual(g.findings.map(f=>f.status),['met','missing']);
  await assert.rejects(draft(g.operation,'篡改'));
  const next=await draft(g.operation,priorText(g));
  await w.approvePlan(s,r,next);
  assert.equal(w.groups.length,2);
  assert.equal(w.groups[1].operation,g.operation);
  assert.equal(w.groups[0].plan.brief.parent,g.operation);
  assert.equal(planCalls(w.groups[0]),4);
  assert.ok(w.groups[0].findings.every(f=>f.status==='met'));
  assert.ok(w.appendResults(w.groups[0],true));
  assert.match(w.chat.draft,/回退到上一版/);assert.doesNotMatch(w.chat.draft,/判定符合/);
  w.dispose();
});

test('验收引文不符只重试验收，累计预算用完后保留终稿且不再调用',async t=>{
  const {Workspace,planCalls,delivery}=context(t);
  const w=new Workspace();await w.open({});
  let n=0;
  const texts=[JSON.stringify({steps:outlineSteps}),'起草','设备待测'];
  await w.connect({async stream(req){
    assert.equal(req.tools.length,0);assert.equal(req.messages.length,1);
    assert.doesNotMatch(req.messages[0].content,/私有内容/);
    return {calls:[],text:texts[n++]??'{"checks":[{"status":"met","quote":"已完成","reason":"已完成"}]}',totalTokens:10};
  }},'test',true,route);
  w.saveMemory('私有内容');
  await w.enableDelegate(true);
  const s=w.chat.session,r=w.scheduleRoute;
  await w.approvePlan(s,r,await w.draftPlan(s,r,'通知','交代进度',6,4096));
  assert.equal(w.groups[0].steps.at(-1).status,'failed');
  assert.equal(w.groups[0].findings,undefined);
  for(let i=0;i<4;i++)await w.resumeJobs(w.groups[0]);
  assert.equal(n,6);assert.equal(planCalls(w.groups[0]),6);
  assert.equal(w.canResume(w.groups[0]),false);
  assert.equal(delivery(w.groups[0]),'设备待测');
  assert.equal(w.groups[0].retryTokens,20);
  w.dispose();
});

test('规划 Token 计入上限，提前停止后续批次并阻止过期审批',async t=>{
  const {Workspace,planTokens}=context(t);
  const w=new Workspace();await w.open({});
  let calls=0;
  await w.connect({async stream(){
    return {text:++calls<=2?JSON.stringify({steps:outlineSteps}):'草稿',calls:[],totalTokens:2048};
  }},'test',true,route);
  await w.enableDelegate(true);
  const s=w.chat.session,r=w.scheduleRoute;
  const draft=()=>w.draftPlan(s,r,'通知','交代进度',6,4096);
  const stale=await draft();
  const now=t.mock.method(Date,'now',()=>stale.proposed+301000);
  await assert.rejects(w.approvePlan(s,r,stale));now.mock.restore();
  await w.approvePlan(s,r,await draft());
  assert.equal(planTokens(w.groups[0]),4096);
  assert.deepEqual(w.groups[0].steps.map(v=>v.status),['completed','budget','budget']);
  assert.equal(w.canResume(w.groups[0]),false);
  w.dispose();
});

test('仅核对工作站指定文件，拒绝越界、重复或变化中的文件摘要',async t=>{
  const {w,session,db}=await runCorrections(t,['要求','初稿','复核','回退设备']);
  w.importProject(session,projectFiles);
  const url='https://build.example.org/mcp';
  const git='git '+'c'.repeat(40)+' dirty stable';
  const file='file '+require('node:crypto').createHash('sha256').update(projectFiles[0].text).digest('hex')+' src/a.ets';
  const bind=meta=>w.linkReceipt(w.groups[0],url,'hcompass_test #21 passed\nended 2026-01-01T00:00:00.000Z\n'+meta+'\n# tests 5, # pass 5, # fail 0, # skipped 0');
  const rows=git+'\n'+file;
  for(const invalid of [rows+'\n'+file,rows.replace('stable','changed'),rows.replace('src/','../'),file])assert.throws(()=>bind(invalid));
  bind(rows);
  const g=w.groups[0],saved=g.evidence[0];assert.match(saved.detail,/Git c{40}/);
  assert.match(w.compareFiles(g,saved),/所列文件与当前副本一致/);
  db.prepare('UPDATE hh_files SET body=? WHERE name=?').run('modified','src/a.ets');
  assert.match(w.compareFiles(g,saved),/src\/a.ets/);w.dispose();
});

test('取消规划后丢弃迟到的回复，关闭并重新启用委派也会撤销审批',async t=>{
  const {Workspace}=context(t);
  const w=new Workspace();await w.open({});
  let finish;
  const reply={text:JSON.stringify({steps:outlineSteps}),calls:[]};
  await w.connect({stream(){return new Promise(resolve=>{finish=resolve})}},'test',true,route);
  await w.enableDelegate(true);
  const s=w.chat.session,r=w.scheduleRoute;
  const draft=()=>w.draftPlan(s,r,'通知','说明进度',6,8192);
  const pending=draft();
  w.cancel();await assert.rejects(pending);finish(reply);
  assert.equal(w.chat.running,false);
  const next=draft();finish(reply);
  const preview=await next;
  await w.enableDelegate(false);await w.enableDelegate(true);
  await assert.rejects(w.approvePlan(s,r,preview));
  assert.equal(w.groups.length,0);w.dispose();
});

test('角色授权只允许指定步骤读一次，不能传路径或改用写工具，双请求均计费',async t=>{
  for(const malicious of ['', 'path','wrong','twice']) {
    const {Workspace,planCalls,planTokens}=context(t);
    const w=new Workspace();await w.open({});
    const calls=[];
    await w.connect({async stream(req) {
      calls.push(structuredClone(req));
      const raw=req.messages[0].content;
      const answer=text=>({calls:[],text,totalTokens:5});
      if(raw.startsWith('【任务规划】')) return answer(JSON.stringify({steps:[
        {role:'analyst',task:'检查材料',dependsOn:[]},{role:'writer',task:'写稿',dependsOn:[]},
        {role:'editor',task:'汇总',dependsOn:[0,1]}]}));
      if(req.tools.length || (malicious==='twice'&&req.messages.length===3)) {
        return {text:'',calls:[{name:malicious==='wrong'?'write_file':'read_copy',id:'read1',
          arguments:malicious==='path'?'{"path":"docs/b.md"}':'{}'}],totalTokens:5};
      }
      if(raw.startsWith('【逐项验收】'))return answer('{"checks":[{"status":"met","quote":"进度","reason":"可查"}]}');
      return answer('进度已说明');
    }},'test',true,route);
    const s=w.chat.session,r=w.scheduleRoute;
    w.importProject(s,projectFiles);await w.enableFiles(true);await w.enableDelegate(true);
    const plan=await w.draftPlan(s,r,'文稿','进度',6,8192);
    const grant={index:0,name:'src/a.ets',digest:require('node:crypto').createHash('sha256').update(projectFiles[0].text).digest('hex')};
    await assert.rejects(w.approvePlan(s,r,plan,{...grant,index:1}));
    await assert.rejects(w.approvePlan(s,r,plan,{...grant,digest:'b'.repeat(64)}));
    await w.approvePlan(s,r,plan,grant);
    const group=w.groups[0];
    assert.equal(calls.filter(req=>req.tools.length).length,1);
    const granted=calls.find(req=>req.tools.length);
    assert.match(granted.messages[0].content,/只允许调用一次 read_copy/);
    assert.doesNotMatch(granted.messages[0].content,/不调用工具/);
    assert.equal(planCalls(group),calls.length);assert.equal(planTokens(group),calls.length*5);
    const reads=calls.filter(req=>req.messages.some(m=>m.role==='tool'));
    if(!malicious || malicious==='twice') {
      assert.equal(reads.length,1);assert.ok(reads[0].messages[2].content.includes(projectFiles[0].text));
      assert.equal(reads[0].tools.length,0);
      assert.equal(group.steps[0].trace[0].tokens,10);
    } else assert.equal(reads.length,0);
    assert.ok(!JSON.stringify(calls).includes('发布：preview'));
    if(malicious) assert.equal(group.steps[0].status,'failed');
    else {
      assert.equal(calls.length,6);
      assert.ok(group.findings);assert.equal(group.steps[0].reads,1);
    }
    w.dispose();
  }
});

test('引用其他任务只带交付文本，禁用冒用结果，三轮重排按分支累计请求',async t=>{
  const {Workspace,priorText,delivery,chainSummary,replanStop}=context(t);
  const w=new Workspace();await w.open({});await w.enableDelegate(true);
  const s=w.chat.session,r=w.scheduleRoute;
  const draft=(parent,link)=>w.draftPlan(s,r,'通知','进度\n回退',6,8192,parent?.operation??'',parent?priorText(parent):'',link);
  const start=async(parent,link)=>w.approvePlan(s,r,await draft(parent,link));
  await start();const g=w.groups[0],link={operation:g.operation,text:delivery(g)};
  await assert.rejects(draft(null,{...link,text:'其他内容'}));
  await assert.rejects(draft(g,link));
  await start(g);const second=w.groups[0];assert.match(chainSummary(second),/第 2 轮.*9 次/);
  await start(second,link);const third=w.groups[0];
  assert.equal(third.plan.brief.link.text,link.text);
  assert.match(chainSummary(third),/第 3 轮.*13 次/);
  assert.match(replanStop(third),/三轮/);await assert.rejects(draft(third));
  const same=structuredClone(second);same.plan.trail.last=delivery(same);
  assert.match(replanStop(same),/终稿相同/);
  w.dispose();
});

test('隔离验证必须与本次变更 ID、文件顺序及全文摘要一致，重排仅携带结论',async t=>{
  const {d,apply,key}=await prepareProject(t);await apply();
  const {priorText,workstationRecord}=context(t);
  const change=d.exportPatch(d.lastPatch().operation), id=d.currentChangeId();
  assert.equal(id,require('node:crypto').createHash('sha256').update(JSON.stringify(change,null,2)+'\n').digest('hex'));
  await d.connect({async stream(req){
    const raw=req.messages[0].content;
    return {calls:[],text:raw.startsWith('【任务规划】')?JSON.stringify({steps:outlineSteps}):
      raw.startsWith('【逐项验收】')?'{"checks":[{"status":"met","quote":"交付","reason":"完成"}]}':'交付'};
  }},'test',true,route);
  d.select(key);await d.enableDelegate(true);
  const s=d.chat.session,r=d.scheduleRoute;
  await d.approvePlan(s,r,await d.draftPlan(s,r,'通知','进度',6,8192));
  const url='https://example.org/mcp';
  const header='review '+id+' passed\nhead '+'e'.repeat(40)+'\nended 2026-01-01T00:00:00.000Z\nmode test-build\n';
  const body=header+'# tests 4, # pass 4, # fail 0, # skipped 0\nhar 100 '+'f'.repeat(64)+'.har\n'+
    change.files.map(f=>'file '+f.resultSha256+' '+f.name).join('\n');
  const attach=text=>d.linkReceipt(d.groups[0],url,text);
  for(const invalid of [body.replace(id,'a'.repeat(64)),body.replace('pass 4','pass 3'),
    body.replace(change.files[0].resultSha256,'a'.repeat(64)),body.replace('src/a.ets','../a.ets'),body.replace('.har','.exe')]) {
    assert.throws(()=>attach(invalid));
  }
  attach(body);assert.match(priorText(d.groups[0]),/构建通过/);
  const failed=header.replace(' passed',' failed')+'failure test';
  attach(failed);assert.match(priorText(d.groups[0]),/单测.*失败/);
  assert.doesNotMatch(priorText(d.groups[0]),/example.org|e{40}|src\/a/);
  const evidence=d.groups[0].evidence.at(-1);
  d.chat.draft='已有内容';assert.equal(d.draftDiagnosis(d.groups[0],evidence),false);
  d.chat.draft='';assert.equal(d.draftDiagnosis(d.groups[0],evidence),true);
  assert.match(d.chat.draft,/工作台单测/);assert.doesNotMatch(d.chat.draft,/example.org|e{40}|src\/a/);
  d.chat.draft='';d.undoPatch(d.lastPatch().operation);
  assert.equal(d.draftDiagnosis(d.groups[0],evidence),false);
  assert.equal(workstationRecord(url,failed+'\nuntrusted'),undefined);
  d.dispose();
});

test('离线修复会话可恢复预览，逐文件采用后仍按原基线导出，撤销和删除均清理记录',async t=>{
  const {Workspace,db}=context(t);
  const a=new Workspace();await a.open({});await a.enableFiles(true);a.prepareRepairDemo();
  const key=a.chat.session,original=a.currentChangeId(),input=a.repairSource('',original);
  const files=input.files.map(f=>f.name);
  const draft=await a.suggestRepair(input,files,'改成 beta');
  assert.equal(draft.edits.length,2);
  assert.equal(a.currentChangeId(),original);a.dispose();
  const b=new Workspace();await b.open({});b.select(key);await b.enableFiles(true);
  const preview=b.restoreRepair(b.repairSource('',original));assert.deepEqual(preview,draft);
  assert.throws(()=>b.approveRepair(preview,[]));
  assert.throws(()=>b.approveRepair(preview,['unselected.ets']));
  const fake=structuredClone(preview);fake.edits[0].newText='unexpected';
  assert.throws(()=>b.approveRepair(fake,files));
  const rev=b.approveRepair(preview,[files[1]]);
  assert.deepEqual(rev.history,[original,b.currentChangeId()]);
  assert.equal(b.restoreRepair(input),undefined);
  assert.match(b.readDocument(files[0]),/stable/);assert.match(b.readDocument(files[1]),/beta/);
  const change=b.exportPatch(b.lastPatch().operation);
  assert.deepEqual(change.files.map(f=>f.baseSha256),input.files.map(f=>f.baseSha256));
  assert.equal(change.files[1].oldText,'发布渠道：preview');
  assert.equal(change.files[1].newText,'发布渠道：beta');
  assert.throws(()=>b.approveRepair(preview,files));
  b.undoPatch(b.lastPatch().operation);
  assert.equal(b.currentChangeId(),original);assert.equal(b.currentRevision(),undefined);
  assert.ok(files.every(name=>b.readDocument(name).includes('stable')));
  b.undoPatch(b.lastPatch().operation);
  assert.ok(files.every(name=>b.readDocument(name).includes('preview')));
  b.remove(key);
  for(const table of ['hh_revisions','hh_fix_drafts'])assert.equal(db.prepare('select count(*) n from '+table).get().n,0);
  b.dispose();
});

async function repairContext(t) {
  const {d,db,apply,key}=await prepareProject(t);await apply();
  const requests=[];
  let value='beta';
  const model={async stream(req){
    requests.push(structuredClone(req));
    const raw=req.messages[0].content;
    if(raw.startsWith('【修复建议】')) {
      if(typeof value==='function')return value();
      return {calls:[],totalTokens:21,text:JSON.stringify({fixes:[{name:'src/a.ets',replacement:value,reason:'按要求更新渠道'}]})};
    }
    return {calls:[],text:raw.startsWith('【任务规划】')?JSON.stringify({steps:outlineSteps}):
      raw.startsWith('【逐项验收】')?'{"checks":[{"status":"met","quote":"交付","reason":"完成"}]}':'交付'};
  }};
  await d.connect(model,'test',true,route);d.select(key);await d.enableFiles(true);await d.enableDelegate(true);
  await d.approvePlan(key,d.scheduleRoute,await d.draftPlan(key,d.scheduleRoute,'通知','说明进度',6,8192));
  const group=d.groups[0].operation;
  const head='d'.repeat(40);
  const fail=(url='https://work.example.org/mcp',git=head,tag='assertion 3 0 0',when='2026-01-01T00:00:00.000Z')=>{
    const raw='review '+d.currentChangeId()+' failed\nhead '+git+'\nended '+when+'\nmode test\nfailure test\ndiagnostic '+tag;
    d.linkReceipt(d.groups[0],url,raw);
  };
  const source=()=>d.repairSource(group,d.currentChangeId());
  const suggest=()=>d.suggestRepair(source(),['src/a.ets'],'核对实际值');
  const approve=preview=>d.approveRepair(preview,['src/a.ets']);
  return {d,db,requests,source,fail,suggest,approve,respond:v=>value=v};
}

test('修复子会话仅发送已选片段与结构化诊断，三轮均保留原始基线，拒绝分支漂移与重复结果',async t=>{
  const {d,requests,source,fail,suggest,approve,respond}=await repairContext(t);
  d.saveMemory('私有记忆');d.chat.draft='不附带草稿';
  assert.throws(source);assert.throws(()=>fail(undefined,undefined,'test 3 0 0\nsecret'));
  fail();const original=d.currentChangeId(),initial=source().files;
  const p=await suggest();
  const req=requests.at(-1);assert.equal(req.messages.length,1);assert.deepEqual(req.tools,[]);
  assert.match(req.messages[0].content,/断言失败/);
  assert.doesNotMatch(req.messages[0].content,/docs\/b|example.org|d{40}|私有记忆|不附带草稿|[a-f0-9]{64}/);
  assert.equal(approve(p).tokens,21);
  assert.equal(d.chat.draft,'不附带草稿');
  assert.throws(source);assert.throws(()=>fail('https://other.example.org/mcp'));assert.throws(()=>fail(undefined,'e'.repeat(40)));
  fail();respond('stable');const repeat=await suggest();assert.throws(()=>approve(repeat));
  respond('candidate');approve(await suggest());fail();respond('release');const third=approve(await suggest());
  assert.equal(third.tokens,63);assert.equal(third.history.length,4);assert.equal(third.history[0],original);
  const output=d.exportPatch(d.lastPatch().operation);
  assert.equal(output.files[0].baseSha256,initial[0].baseSha256);
  assert.equal(output.files[0].oldText,'preview');assert.equal(output.files[0].newText,'release');
  assert.deepEqual(output.files[1],initial[1]);fail();assert.throws(source);
  d.undoPatch(d.lastPatch().operation);assert.match(d.readDocument('src/a.ets'),/candidate/);d.dispose();
});

test('模型越界、变更或回执过期时不能批准，取消丢弃迟到回复',async t=>{
  const {d,db,source,fail,suggest,approve,respond}=await repairContext(t);
  fail();const id=d.currentChangeId();
  const bad={name:'docs/b.md',replacement:'outside',reason:'改写'};
  for(const fixes of [[bad],[],[{...bad,name:'src/a.ets',extra:1}],[{...bad,name:'src/a.ets',replacement:'preview'}]]) {
    respond(async()=>({calls:[],text:JSON.stringify({fixes})}));await assert.rejects(suggest());
  }
  respond(async()=>({calls:[{name:'other'}],text:'{}'}));await assert.rejects(suggest());
  let resolve;
  respond(()=>new Promise(r=>resolve=r));const late=suggest();d.cancelRepair();
  await assert.rejects(late);resolve({text:'{}',calls:[]});assert.equal(d.chat.running,false);
  assert.equal(d.restoreRepair(source()),undefined);
  respond('beta');const first=await suggest();
  fail(undefined,undefined,'test 4 0 0','2026-01-02T00:00:00.000Z');
  assert.throws(()=>approve(first));assert.equal(d.currentChangeId(),id);
  const second=await suggest();
  db.prepare('update hh_files set body=? where name=?').run('another version','docs/b.md');
  assert.throws(()=>approve(second));assert.equal(d.readDocument('docs/b.md'),'another version');
  assert.match(d.readDocument('src/a.ets'),/stable/);d.dispose();
});

test('源码定位严格匹配文件序号，窗口保留 CRLF 与偏移，相对引用只匹配已导入文件',t=>{
  const {sourceWindow,issuePoint,relatedCopies}=context(t);
  const pos=issuePoint(['变更文件 #2 · 第 7 行，第 10 列 · 类型不匹配'],2);
  assert.deepEqual(pos,{line:7,column:10});
  assert.equal(issuePoint(['文件未定位 · 第 7 行，第 10 列 · 类型不匹配'],1),undefined);
  const text=['secret','a','b','c','d','e',"import { x } from '../common/x';",'x','y','z','hidden'].join('\r\n');
  const w=sourceWindow('src/b.ets',text,'hash',7,false);
  assert.deepEqual([w.from,w.to],[4,10]);assert.equal(text.slice(w.start,w.start+w.content.length),w.content);
  assert.doesNotMatch(w.content,/secret|hidden/);
  assert.deepEqual(relatedCopies(w,['common/x.ets','common/y.ts']),['common/x.ets']);
  assert.throws(()=>sourceWindow('x','a','',2,true));
  assert.throws(()=>sourceWindow('x','a'.repeat(1801),'',1,true));
  assert.equal(sourceWindow('x','a'.repeat(1801)+'\nabc','',2,false).content,'abc');
});

test('跨片段建议仅修改授权范围，保持 v1 可回放并可撤销，合并生成独立变更集',async t=>{
  const {Workspace,threeWay,textDigest}=context(t);
  const d=new Workspace();await d.open({});await d.enableFiles(true);d.prepareRepairDemo();
  const original=d.currentChangeId(),source=d.repairSource('',original),name=source.files[0].name;
  const view=d.windowFor(name,2,true);
  await assert.rejects(d.suggestRepair(source,[name],'修订',[{...view,content:'tampered'}]));
  const preview=await d.suggestRepair(source,[name],'修订',[view]);
  assert.equal(preview.requests,2);assert.equal(preview.scoped.length,1);
  const rev=d.approveRepair(preview,[name]);
  const op=d.lastPatch().operation,base=d.mergeBase(op,name),local=d.readDocument(name);
  assert.match(rev.delta[0].oldText,/internal/);assert.match(local,/beta/);assert.match(local,/stable/);
  const file=d.exportPatch(op).files[0];
  assert.equal(base.replace(file.oldText,()=>file.newText),local);
  const upstream=base.replace('配置','定义');
  const merged=threeWay(base,local,upstream);assert.equal(merged.conflict,false);
  const patch=d.mergedPatch(op,name,upstream,merged.result);
  assert.equal(patch.files[0].baseSha256,textDigest(upstream));
  assert.equal(patch.files[0].resultSha256,textDigest(merged.result));
  assert.equal(upstream.replace(patch.files[0].oldText,()=>patch.files[0].newText),merged.result);
  assert.deepEqual(patch.files[1],source.files[1]);
  assert.throws(()=>d.mergedPatch(op,name,upstream,'<<<<<<< conflict'));
  assert.throws(()=>d.mergedPatch(op,name,'测'.repeat(22000),'测'.repeat(22000)+'x'));
  assert.equal(d.readDocument(name),local);
  d.undoPatch(op);assert.equal(d.currentChangeId(),original);assert.equal(d.readDocument(name),view.content);
  assert.throws(()=>d.mergeBase(op,name));d.dispose();
});

test('三方合并保守处理同位插入和重叠修改，唯一锚点支持删除、重复行和非 BMP 字符',t=>{
  const {threeWay,compactEdit}=context(t);
  assert.equal(threeWay('abc','axyc','azc').conflict,true);
  assert.equal(threeWay('abc','axbc','azbc').conflict,true);
  assert.deepEqual(threeWay('abc','abd','zbc'),{conflict:false,result:'zbd'});
  for(const [base,next] of [['😀x','😁x'],['abc','xabc'],['foo foo','foo zoo'],['aab','ab']]){
    const e=compactEdit('x.md',base,next);
    assert.equal(base.replace(e.oldText,()=>e.newText),next);
    assert.equal(base.indexOf(e.oldText),base.lastIndexOf(e.oldText));
    assert.equal(e.oldText.isWellFormed(),true);
  }
  assert.throws(()=>compactEdit('x.md','x'.repeat(2050),'z'));
});

test('修复工具拒绝路径、重复调用和只读越界；追加要求锁定授权与草稿并限制请求预算',async t=>{
  const {d,fail,source,respond,requests,approve}=await repairContext(t);fail();
  const src=source(),name='src/a.ets',view=d.windowFor(name,1,false);
  const ask=(parent,window=view)=>d.suggestRepair(src,[name],'核对实际值',[window],parent);
  const call={id:'one',name:'read_context',arguments:'{}'};
  for(const calls of [[{...call,arguments:'{"name":"a"}'}],[{...call,name:'read_file'}],[call,call],[]]){
    respond(()=>({text:'',calls}));await assert.rejects(ask());
  }
  let steps=0,range=true;
  respond(()=>++steps%2?{text:'',calls:[call],totalTokens:14}:{text:JSON.stringify({fixes:[
    {name,reason:'fix',replacement:'beta',...(range?{oldText:view.content}:{})}]}),calls:[],totalTokens:21});
  await assert.rejects(ask());range=false;
  const first=await ask();assert.equal(first.tokens,35);
  assert.equal(requests.at(-2).tools[0].name,'read_context');
  assert.equal(requests.at(-1).messages.at(-1).callId,'one');
  assert.equal(requests.at(-1).messages.at(-1).content.includes(view.digest),false);
  await assert.rejects(ask(first,{...view,editable:true}));
  const second=await ask(first);assert.equal(second.requests,4);
  assert.match(requests.at(-2).messages[0].content,/先前草稿/);
  await assert.rejects(ask(first));assert.throws(()=>approve(first));
  const third=await ask(second);assert.equal(third.trail.length,2);assert.equal(third.tokens,105);
  await assert.rejects(ask(third));assert.deepEqual(d.restoreRepair(src),third);
  d.discardRepair(third);
  respond(()=>({text:'',calls:[call],totalTokens:8192}));
  const count=requests.length;await assert.rejects(ask());assert.equal(requests.length,count+1);
  d.dispose();
});

const roundOptions={goal:'核对发布计划',maxCalls:6,tokenLimit:8192};
async function roundDesk(t,stream) {
  const {Workspace}=context(t);
  const w=new Workspace();await w.open({});
  await w.connect({stream},'test',true,route);
  await w.enableDelegate(true);
  return w;
}

test('独立会审分支并行，单独停止后只恢复该分支，迟到回复不覆盖结果，汇总必须明确确认',async t=>{
  const requests=[],resolvers=[];
  const w=await roundDesk(t,async req=>{
    requests.push(req);const seq=requests.length;
    if(seq<=2)return new Promise(resolve=>resolvers.push(resolve));
    return {text:'answer-'+seq,totalTokens:17,calls:[]};
  });
  const session=w.chat.session,s=w.scheduleRoute;
  await assert.rejects(w.startRound(session,s,{...roundOptions,maxCalls:99}));
  await assert.rejects(w.startRound(session,'wrong',roundOptions));
  const start=w.startRound(session,s,roundOptions);
  assert.equal(requests.length,2);
  w.stopParticipant(w.groups[0],0);
  resolvers[1]({text:'review-private',calls:[],totalTokens:15});
  await start;
  assert.deepEqual(w.groups[0].steps.map(x=>x.status),['interrupted','completed','waiting']);
  await w.resumeJobs(w.groups[0]);
  resolvers[0]({text:'late',calls:[],totalTokens:900});await new Promise(r=>setImmediate(r));
  const prior=w.groups[0];
  assert.equal(prior.steps[0].result,'answer-3');assert.equal(prior.steps[1].attempts,1);
  assert.equal(w.canResume(prior),false);await w.resumeJobs(prior);assert.equal(requests.length,3);
  assert.equal(w.appendResults(prior,true),false);
  await w.continueRound(prior,0,'补充证据');
  assert.deepEqual(requests[3].messages.map(m=>m.role),['user','assistant','user']);
  assert.doesNotMatch(JSON.stringify(requests[3]),/review-private/);
  await assert.rejects(w.continueRound(prior,2));
  await assert.rejects(w.continueRound(w.groups[0],0,'again'));
  await w.continueRound(w.groups[0],2);
  assert.equal(requests.length,5);assert.match(requests[4].messages[0].content,/answer-4/);
  assert.match(requests[4].messages[0].content,/review-private/);
  assert.doesNotMatch(requests[4].messages[0].content,/answer-3|补充证据|late/);
  assert.equal(w.appendResults(w.groups[0],true),true);assert.match(w.chat.draft,/answer-5/);
  assert.equal(w.groups[0].reviewTokens,49);assert.equal(w.groups[0].retryTokens,17);
  w.dispose();
});

test('会审副本只向获准角色提供一次，追问与编辑不携带原文，保留一次汇总额度',async t=>{
  const seen=[];
  const w=await roundDesk(t,async req=>{
    seen.push(structuredClone(req));
    if(req.tools.length)return {text:'',calls:[{name:'read_copy',arguments:'{}',id:'a'}]};
    return {text:'clean reply',calls:[],totalTokens:12};
  });
  const session=w.chat.session,s=w.scheduleRoute;
  await w.enableFiles(true);w.importProject(session,projectFiles);
  const name=projectFiles[0].name;
  const grant={index:1,name,digest:require('node:crypto').createHash('sha256').update(projectFiles[0].text).digest('hex')};
  await assert.rejects(w.startRound(session,s,roundOptions,{...grant,index:2}));
  await assert.rejects(w.startRound(session,s,roundOptions,{...grant,digest:'a'.repeat(64)}));
  await w.startRound(session,s,{...roundOptions,maxCalls:4},grant);
  assert.equal(seen.length,3);assert.deepEqual(seen.map(r=>r.tools.length),[0,1,0]);
  assert.equal(seen[2].messages.at(-1).role,'tool');assert.ok(seen[2].messages.at(-1).content.includes(projectFiles[0].text));
  await assert.rejects(w.continueRound(w.groups[0],1,'超出预算'));
  await w.continueRound(w.groups[0],2);
  assert.equal(seen.length,4);assert.ok(!seen[3].messages[0].content.includes(projectFiles[0].text));
  assert.equal(seen[3].tools.length,0);w.dispose();
});

test('会审等待确认状态跨重启保留，令牌达阈值后拒绝汇总和重试',async t=>{
  const {Workspace}=context(t);const w=new Workspace();await w.open({});
  const model={async stream(){return {text:'回复',calls:[],totalTokens:2048}}};
  await w.connect(model,'test',true,route);await w.enableDelegate(true);
  const key=w.chat.session;
  await w.startRound(key,w.scheduleRoute,{...roundOptions,tokenLimit:4096});w.dispose();
  const b=new Workspace();await b.open({});await b.connect(model,'test',true,route);b.select(key);await b.enableDelegate(true);
  assert.equal(b.groups[0].steps[2].status,'waiting');assert.equal(b.canResume(b.groups[0]),false);
  await assert.rejects(b.continueRound(b.groups[0],2));b.dispose();
});

test('多份新基线一次生成变更集，重复、未解决和过期草稿整组拒绝',async t=>{
  const {Workspace,threeWay,textDigest}=context(t);
  const d=new Workspace();await d.open({});await d.enableFiles(true);d.prepareRepairDemo();
  const {operation,edits}=d.lastPatch(),before=d.currentChangeId();
  const drafts=edits.map(({name})=>{
    const base=d.mergeBase(operation,name),local=d.readDocument(name),incoming='// v2\n'+base;
    return {name,base,local,incoming,...threeWay(base,local,incoming)};
  });
  const patch=d.mergeDrafts(operation,drafts);
  for(const [i,f] of patch.files.entries()){
    assert.equal(f.baseSha256,textDigest(drafts[i].incoming));assert.equal(f.resultSha256,textDigest(drafts[i].result));
    assert.equal(drafts[i].incoming.replace(f.oldText,()=>f.newText),drafts[i].result);
  }
  for(const bad of [drafts[0],{...drafts[1],result:''},{...drafts[1],base:'stale'},{...drafts[1],local:'stale'}])
    assert.throws(()=>d.mergeDrafts(operation,[drafts[0],bad]));
  assert.equal(d.currentChangeId(),before);d.dispose();
});

test('隔离复验回执区分首次通过和重试通过，拒绝未知重试标志',t=>{
  const {workstationRecord}=context(t);
  const digest='f'.repeat(64),head='a'.repeat(40);
  const raw='review '+digest+' passed\nhead '+head+'\nended 2026-01-01T00:00:00.000Z\nmode test\nretry test 1\n# tests 1, # pass 1, # fail 0, # skipped 0\nfile '+digest+' a.ets\nfile '+digest+' b.md';
  const item=workstationRecord('https://work.example.org/mcp',raw);
  assert.match(item.detail,/首次单测失败/);assert.match(item.feedback,/复跑/);
  assert.equal(workstationRecord('https://work.example.org/mcp',raw.replace('retry test 1','retry test 2')),undefined);
});

test('三个角色分别绑定模型与凭据，独立副本隔离，配置变化后不得回退到主模型',async t=>{
  const {Workspace,ModelVault,db,textDigest}=context(t);
  const w=new Workspace();await w.open({});
  const seen=[];
  const fallback={async stream(){throw Error('unexpected fallback')}};
  await w.connect(fallback,'test',true,route);
  await w.enableDelegate(true);await w.enableFiles(true);
  const key=w.chat.session;w.importProject(key,projectFiles);
  const profiles=[0,1,2].map(i=>({...route,model:'role-'+i,tools:i!==2}));
  for(let i=0;i<3;i++)await w.configureRole(i,profiles[i],'private-'+i);
  const models=w.roleProfiles;
  const grants=projectFiles.map((doc,index)=>({index,name:doc.name,digest:textDigest(doc.text)}));
  const original=ModelVault.prototype.client;
  ModelVault.prototype.client=function(r){
    const client=original.call(this,r);
    return {baseURL:client.baseURL,async stream(req){
      const token=await client.transport.credential();
      seen.push({model:r.model,req:structuredClone(req),token});
      if(req.tools.length)return {text:'',calls:[{id:'read',name:'read_copy',arguments:'{}'}]};
      return {text:'opinion-'+r.model,calls:[],totalTokens:21};
    }};
  };
  const start=(options,a=grants[0],b=grants[1])=>w.startRound(key,w.scheduleRoute,{...roundOptions,models,...options},a,b);
  await assert.rejects(start({maxCalls:4}));
  await assert.rejects(start({},grants[0],grants[0]));
  await assert.rejects(start({models:[{...models[0],endpoint:'https://other.example.org'}]}));
  await start({});
  assert.deepEqual(w.groups[0].steps.map(s=>s.status),['completed','completed','waiting']);
  assert.equal(seen.length,4);
  for(const [index,ticket] of grants.entries()){
    const calls=seen.filter(e=>e.model===profiles[index].model);
    assert.equal(calls[0].token,'private-'+index);
    assert.ok(calls[1].req.messages.at(-1).content.includes(projectFiles[index].text));
    assert.ok(!JSON.stringify(calls).includes(projectFiles[1-index].text.trim()));
  }
  await w.configureRole(1,{...profiles[1],model:'changed'},'different');
  await assert.rejects(w.continueRound(w.groups[0],1,'再次复核'));
  assert.equal(seen.length,4);
  await w.configureRole(1,profiles[1],'private-1');
  await w.continueRound(w.groups[0],1,'再次复核');
  assert.equal(seen[4].model,'role-1');assert.equal(seen[4].req.tools.length,0);
  assert.equal(seen[4].req.messages.length,3);
  await w.continueRound(w.groups[0],2);
  assert.equal(seen[5].model,'role-2');assert.equal(seen[5].token,'private-2');
  assert.equal(seen[5].req.tools.length,0);assert.doesNotMatch(JSON.stringify(seen[5].req),/preview/);
  assert.doesNotMatch(db.prepare('select payload from hh_jobs').get().payload,/private-|preview/);
  w.dispose();
  const restored=new Workspace();await restored.open({});
  assert.deepEqual(restored.roleProfiles,models);
  await restored.configureRole(1);
  assert.equal(restored.roleProfiles.length,2);
  const other=new Workspace('unrelated','default');await other.open({});assert.equal(other.roleProfiles.length,0);
  other.dispose();restored.dispose();
});

test('会审暂停后重开工作区，从未完成角色继续，时间线保留旧尝试和追问',async t=>{
  const {Workspace,timeline}=context(t);let block=true;
  const model={async stream(req){
    if(block&&req.messages[0].content.startsWith('【并行会审】reviewer'))return new Promise(()=>{});
    return {text:'完成',calls:[]};
  }};
  const w=new Workspace();await w.open({});await w.connect(model,'test',true,route);await w.enableDelegate(true);
  const key=w.chat.session;
  const run=w.startRound(key,w.scheduleRoute,roundOptions);
  await until(()=>w.groups[0]?.steps[0].status==='completed');
  w.pauseJobs();await run;w.dispose();
  const back=new Workspace();await back.open({});await back.connect(model,'test',true,route);back.select(key);await back.enableDelegate(true);
  assert.equal(back.groups[0].pause,'手动暂停');
  assert.deepEqual(back.groups[0].steps.map(s=>s.status),['completed','interrupted','waiting']);
  block=false;await back.resumeJobs(back.groups[0]);await back.continueRound(back.groups[0],0,'再核对');await back.continueRound(back.groups[0],2);
  assert.deepEqual(back.groups[0].steps.map(s=>s.attempts),[2,2,1]);
  const log=timeline(back.groups[0]);
  assert.ok(log.every((row,i)=>!i||row.time>=log[i-1].time));
  for(const term of ['中断','恢复','追问','汇总'])assert.ok(log.some(row=>row.summary.includes(term)));
  back.dispose();
});

test('绑定变更集的会审仅关联对应回执，引用编辑意见必须选择，跨轮记录按撤销回退',async t=>{
  const {d,key,apply}=await prepareProject(t);await apply();
  const inputs=[];let value='candidate';
  await d.connect({async stream(req){
    inputs.push(req);
    if(req.messages[0].content.startsWith('【修复建议】'))return {calls:[],text:JSON.stringify({fixes:[{name:'src/a.ets',replacement:value,reason:'修复'}]})};
    return {calls:[],text:'会审结论-仅在选择后发送'};
  }},'test',true,route);
  d.select(key);await d.enableDelegate(true);await d.enableFiles(true);
  const original=d.currentChangeId();
  await assert.rejects(d.startRound(key,d.scheduleRoute,{...roundOptions,changeId:'0'.repeat(64)}));
  await d.startRound(key,d.scheduleRoute,{...roundOptions,changeId:original});await d.continueRound(d.groups[0],2);
  assert.ok(!JSON.stringify(inputs).includes(original));
  const op=d.groups[0].operation;
  const fail=()=>d.linkReceipt(d.groups[0],'https://work.example.org/mcp','review '+d.currentChangeId()+' failed\nhead '+'a'.repeat(40)+'\nended 2026-02-01T00:00:00.000Z\nmode test\nfailure test\ndiagnostic assertion 1 0 0');
  fail();
  const src=d.repairSource(op,original),names=['src/a.ets'];
  const first=await d.suggestRepair(src,names,'核对');
  assert.doesNotMatch(inputs.at(-1).messages[0].content,/会审结论/);
  await assert.rejects(d.suggestRepair(src,names,'核对',[],undefined,'伪造'));
  const proposal=await d.suggestRepair(src,names,'核对',[],undefined,d.reviewOpinion(src));
  assert.match(inputs.at(-1).messages[0].content,/会审结论/);
  assert.throws(()=>d.approveRepair(first,names));
  const firstRevision=d.approveRepair(proposal,names);
  assert.equal(firstRevision.frames[0].previous,original);
  const id=d.currentChangeId();fail();
  value='release';
  d.approveRepair(await d.suggestRepair(d.repairSource(op,id),names,'第二次'),names);
  assert.deepEqual(d.currentRevision().frames.map(f=>f.delta[0].newText),['candidate','release']);
  d.undoPatch(d.lastPatch().operation);
  assert.equal(d.currentRevision().frames.length,1);
  d.dispose();
});

test('一次性复验授权绑定原任务与已阅片段，失败仅生成一次草稿，未选材料不发送',async t=>{
  const {d,requests,source,fail,suggest,approve,respond}=await repairContext(t);fail();
  const revision=approve(await suggest());
  const current=d.currentChangeId(),files=d.nextFragments(revision);
  assert.equal(files.length,1);assert.throws(()=>d.armNext(revision,[{...files[0],newText:'tampered'}],'重试'));
  d.armNext(revision,files,'只根据新诊断修订');
  assert.throws(()=>fail('https://other.example.org/mcp'));
  const count=requests.length;
  respond('candidate');fail();await until(()=>!d.chat.running);
  assert.equal(d.autoRepairId,'');assert.equal(requests.length,count+1);
  assert.equal(d.currentChangeId(),current);assert.equal(d.restoreRepair(source()).edits[0].newText,'candidate');
  const request=requests.at(-1);assert.equal(request.tools.length,0);
  assert.match(request.messages[0].content,/只根据新诊断修订/);
  assert.doesNotMatch(request.messages[0].content,/docs\/b|work\.example|[a-f0-9]{64}/);
  fail(undefined,undefined,undefined,'2026-04-01T00:00:00.000Z');
  assert.equal(requests.length,count+1);d.dispose();
});

test('撤销授权或退到后台后，关联失败回执不触发模型',async t=>{
  const {d,fail,requests,approve,suggest}=await repairContext(t);fail();
  const rev=approve(await suggest());const before=requests.length;
  d.armNext(rev,d.nextFragments(rev),'仅一次');d.revokeNext();
  d.armNext(rev,d.nextFragments(rev),'仅一次');d.visible(false);d.visible(true);
  assert.equal(d.autoRepairId,'');fail();assert.equal(requests.length,before);d.dispose();
});

test('通过回执消耗单次授权且不请求模型，同一版本不能事后重新授权',async t=>{
  const {d,requests,fail,approve,suggest}=await repairContext(t);fail();
  const rev=approve(await suggest()),n=requests.length;
  const files=d.nextFragments(rev);d.armNext(rev,files,'调整');
  const result=d.exportPatch(d.lastPatch().operation);
  d.linkReceipt(d.groups[0],rev.station,'review '+d.currentChangeId()+' passed\nhead '+rev.head+
    '\nended 2026-02-01T00:00:00.000Z\nmode test\n# tests 1, # pass 1, # fail 0, # skipped 0\n'+
    result.files.map(f=>'file '+f.resultSha256+' '+f.name).join('\n'));
  assert.equal(requests.length,n);assert.equal(d.autoRepairId,'');
  assert.throws(()=>d.armNext(rev,files,'再次授权'));d.dispose();
});

test('单次授权过期、撤销修订与副本工具关闭均拒绝后续生成',async t=>{
  const {d,requests,fail,approve,suggest}=await repairContext(t);fail();
  const rev=approve(await suggest()),n=requests.length;
  const arm=()=>d.armNext(rev,d.nextFragments(rev),'仅一次');
  arm();await d.enableFiles(false);assert.equal(d.autoRepairId,'');
  await d.enableFiles(true);arm();d.armed.expires=Date.now()-1;fail();
  assert.equal(requests.length,n);assert.equal(d.autoRepairId,'');
  d.undoPatch(d.lastPatch().operation);
  assert.throws(arm);d.dispose();
});

const branchFiles=['src/a.ets'];
const branchPlans=['保留写法 A','采用写法 B'];
function candidateReport(run,index,set,fail=false){
  return 'review '+run.options[index].changeId+(fail?' failed':' passed')+'\nhead '+run.source.head+
    '\nended 2026-02-01T00:00:00.000Z\nmode test\n'+(fail?'failure test':
    '# tests 1, # pass 1, # fail 0, # skipped 0\n'+set.files.map(f=>'file '+f.resultSha256+' '+f.name).join('\n'));
}

test('同一修复检查点并发生成，两侧只收到自己的策略与选中片段，未合并的结果不写文件或草稿',async t=>{
  const {d,fail,source,requests,respond}=await repairContext(t);fail();
  const checkpoint=source(),pending=[];
  d.saveMemory('不共享');d.chat.draft='私密输入';
  respond(()=>new Promise(resolve=>pending.push(resolve)));
  const job=d.compareRepairs(checkpoint,branchFiles,branchPlans);
  await until(()=>pending.length===2);
  assert.equal(d.chat.running,true);
  const sent=requests.slice(-2);
  for(const [i,req] of sent.entries()){
    assert.equal(req.messages.length,1);assert.equal(req.tools.length,0);
    const text=req.messages[0].content;
    assert.ok(text.includes(branchPlans[i])&&!text.includes(branchPlans[1-i]));
    assert.doesNotMatch(text,/私密输入|不共享|docs\/b|example.org|d{40}/);
    pending[1-i]({text:JSON.stringify({fixes:[{name:'src/a.ets',replacement:'beta-'+(1-i),reason:'按要求'}]}),calls:[],totalTokens:11+i});
  }
  const run=await job;
  assert.equal(d.chat.running,false);
  assert.deepEqual(run.options.map(x=>x.tokens),[12,11]);
  assert.notEqual(run.options[0].changeId,run.options[1].changeId);
  assert.equal(d.currentChangeId(),checkpoint.changeId);assert.equal(d.restoreRepair(checkpoint),undefined);
  const set=d.candidateSet(run,1,checkpoint.station);
  assert.equal(set.files[0].newText,'beta-1');assert.deepEqual(set.files[1],checkpoint.files[1]);
  const info=d.chooseRepair(run,1);
  assert.equal(info.tokens,11);assert.equal(d.currentChangeId(),run.options[1].changeId);
  assert.deepEqual(d.exportPatch(d.lastPatch().operation),set);
  assert.throws(()=>d.chooseRepair(run,0));assert.equal(d.branchHistory()[0].winner,1);
  d.undoPatch(d.lastPatch().operation);assert.equal(d.currentChangeId(),checkpoint.changeId);
  assert.throws(()=>d.chooseRepair(run,0));assert.equal(d.branchHistory()[0].options[0].edits[0].newText,'beta-0');d.dispose();
});

test('方案送验绑定原工作站和提交号、变更集与文件摘要，不混用主线证据，拒绝过期卡片',async t=>{
  const {d,fail,source,respond}=await repairContext(t);fail();
  let n=0;respond(()=>({calls:[],text:JSON.stringify({fixes:[{name:branchFiles[0],replacement:'beta'+n++,reason:'更新'}]})}));
  const run=await d.compareRepairs(source(),branchFiles,branchPlans);
  const url=run.source.station,set=d.candidateSet(run,0,url),raw=candidateReport(run,0,set);
  assert.throws(()=>d.candidateSet(run,0,'https://wrong.example.org/mcp'));
  assert.throws(()=>d.bindCandidate(run,0,url,raw.replace(run.source.head,'f'.repeat(40))));
  assert.throws(()=>d.bindCandidate(run,0,url,raw.replace(set.files[0].resultSha256,'a'.repeat(64))));
  assert.throws(()=>d.bindCandidate(run,1,url,raw));
  assert.throws(()=>d.linkReceipt(d.groups[0],url,raw));
  const failed=d.bindCandidate(run,1,url,candidateReport(run,1,set,true));
  assert.throws(()=>d.chooseRepair(failed,1));assert.throws(()=>d.chooseRepair(run,1));
  const updated=d.bindCandidate(failed,0,url,raw);
  assert.match(updated.options[0].receipt.feedback,/通过/);assert.equal(updated.options[1].receipt.failure,'test');
  assert.equal(d.groups[0].evidence.length,1);
  d.chooseRepair(updated,0);d.linkReceipt(d.groups[0],url,raw);
  assert.equal(d.groups[0].evidence.length,2);d.dispose();
});

test('无效策略或复核配置不发请求，已存草稿、回执漂移和篡改的方案不能覆盖主线',async t=>{
  const {d,fail,source,requests,suggest}=await repairContext(t);fail();
  const before=requests.length;
  for(const inputs of [['A',' A '],['A',''],['A'],['A','B','C']])await assert.rejects(d.compareRepairs(source(),branchFiles,inputs));
  await assert.rejects(d.compareRepairs(source(),branchFiles,branchPlans,{index:1,key:'missing'}));
  assert.equal(requests.length,before);
  const run=await d.compareRepairs(source(),branchFiles,branchPlans);
  const tamper=structuredClone(run);tamper.options[0].edits[0].newText='changed';
  assert.throws(()=>d.chooseRepair(tamper,0));
  const preview=await suggest();assert.throws(()=>d.chooseRepair(run,0));
  await assert.rejects(d.compareRepairs(source(),branchFiles,branchPlans));
  d.discardRepair(preview);assert.ok(d.canChoose(run));
  fail(undefined,undefined,undefined,'2026-02-01T00:00:00.000Z');
  assert.equal(d.canChoose(run),false);assert.throws(()=>d.chooseRepair(run,1));d.dispose();
});

test('一个分支返回越界修改时另一个仍可采用，同内容共享验证，失败记录不能绕过',async t=>{
  const {d,fail,source,respond}=await repairContext(t);fail();
  let n=0;respond(()=>({calls:[],text:JSON.stringify({fixes:[{name:n++?'src/a.ets':'docs/b.md',replacement:'rc',reason:'修改'}]})}));
  const one=await d.compareRepairs(source(),branchFiles,branchPlans);
  assert.ok(one.options[0].problem);assert.ok(one.options[1].changeId);assert.throws(()=>d.chooseRepair(one,0));
  const two=await d.compareRepairs(source(),branchFiles,branchPlans);
  assert.equal(two.options[0].changeId,two.options[1].changeId);
  const checked=d.bindCandidate(two,0,two.source.station,candidateReport(two,0,null,true));
  assert.throws(()=>d.chooseRepair(checked,1));assert.throws(()=>d.chooseRepair(one,1));
  assert.throws(()=>d.chooseRepair(d.branchHistory()[1],1));
  const again=await d.compareRepairs(source(),branchFiles,branchPlans);
  assert.throws(()=>d.chooseRepair(again,0));
  const proof=candidateReport(again,0,d.candidateSet(again,0,again.source.station));
  assert.throws(()=>d.bindCandidate(again,0,again.source.station,proof));
  const ok=d.bindCandidate(again,0,again.source.station,proof.replace('2026-02','2026-03'));
  d.chooseRepair(ok,1);d.dispose();
});

test('分支结果按会话保留五组，重启可回看，合并事务失败回滚，删除会话清理记录',async t=>{
  const {Workspace,db}=context(t);
  const a=new Workspace();await a.open({});await a.enableFiles(true);a.prepareRepairDemo();
  const key=a.chat.session,source=a.repairSource('',a.currentChangeId());
  const list=[];
  for(let i=0;i<6;i++)list.push(await a.compareRepairs(source,source.files.map(x=>x.name),['保留原格式','标注内测用途']));
  assert.equal(a.branchHistory().length,5);assert.equal(a.canChoose(list[0]),false);a.dispose();
  const d=new Workspace();await d.open({});await d.enableFiles(true);const run=d.branchHistory()[0];
  assert.deepEqual(run,list[5]);assert.ok(d.canChoose(run));
  db.exec("CREATE TRIGGER interrupt BEFORE INSERT ON hh_revisions BEGIN SELECT RAISE(ABORT,'stop'); END");
  assert.throws(()=>d.chooseRepair(run,0));assert.equal(d.currentChangeId(),source.changeId);assert.equal(d.branchHistory()[0].winner,-1);
  db.exec('DROP TRIGGER interrupt');d.chooseRepair(run,1);assert.match(d.readDocument(source.files[0].name),/内测/);
  d.remove(key);assert.equal(db.prepare('select count(*) n from hh_branches').get().n,0);d.dispose();
});

test('取消与切入后台中断两路生成，迟到的结果不保存',async t=>{
  const {d,fail,source,respond}=await repairContext(t);fail();
  const pending=[];respond(()=>new Promise(resolve=>pending.push(resolve)));
  for(const stop of [()=>d.cancelRepair(),()=>d.visible(false)]){
    const p=d.compareRepairs(source(),branchFiles,branchPlans);
    await until(()=>pending.length===2);stop();await assert.rejects(p);d.visible(true);
    pending.splice(0).forEach(done=>done({text:'{}',calls:[]}));
    assert.equal(d.chat.running,false);assert.equal(d.branchHistory().length,0);
  }
  d.dispose();
});

test('复核模型按轮显式启用，模型路由变化时不会回退主模型，记录不存密钥',async t=>{
  const {d,db,source,fail,requests}=await repairContext(t);fail();
  await d.configureRole(1,{...route,model:'alternative'},'private-branch-token');
  const reviewer=d.roleProfiles[0],received=[];
  const vault=d.roleVault(1),client=vault.client.bind(vault);
  vault.client=r=>{
    const configured=client(r);
    return {baseURL:configured.baseURL,async stream(req){
      assert.equal(await configured.transport.credential(),'private-branch-token');
      received.push(req);
      return {calls:[],text:JSON.stringify({fixes:[{name:'src/a.ets',replacement:'rc',reason:'说明'}]}),totalTokens:37};
    }};
  };
  d.roleVault=()=>vault;
  const n=requests.length;
  const first=await d.compareRepairs(source(),branchFiles,branchPlans,reviewer);
  assert.equal(requests.length,n+1);assert.equal(received.length,1);assert.equal(first.options[1].tokens,37);
  assert.ok(received[0].messages[0].content.includes(branchPlans[1]));
  assert.doesNotMatch(db.prepare('select payload from hh_branches').get().payload,/private-branch-token/);
  await d.compareRepairs(source(),branchFiles,branchPlans);
  assert.equal(received.length,1);assert.equal(requests.length,n+3);
  await d.configureRole(1,{...route,model:'changed'},'new-token');
  await assert.rejects(d.compareRepairs(source(),branchFiles,branchPlans,reviewer));
  assert.equal(requests.length,n+3);d.dispose();
});

async function treeDemo(t){
  const env=context(t),d=new env.Workspace();
  await d.open({});await d.enableDelegate(true);
  const session=d.chat.session;
  const plan=await d.draftPlan(session,d.scheduleRoute,'内测通知','设备测试进度\n回退方案',6,8192);
  await d.approvePlan(session,d.scheduleRoute,plan);
  return {...env,d,session,parent:d.groups[0]};
}

test('执行树从已完成的前缀分支，原任务和兄弟互不覆盖，终稿与验收重新生成',async t=>{
  const {d,parent,planCalls,pathCalls,forkPoints,treeUsage}=await treeDemo(t);
  const before=structuredClone(parent);
  assert.deepEqual(forkPoints(parent),[1,2]);
  const id=await d.forkJobs(parent,2,'补充回退');
  const child=d.groups[0];assert.equal(child.operation,id);
  assert.deepEqual(child.steps.map(s=>s.attempts),[0,0,1,1]);
  assert.equal(child.steps[0].trace,undefined);
  assert.deepEqual(parent,before);
  assert.equal(parent.findings[1].status,'missing');assert.equal(child.findings[1].status,'met');
  assert.equal(planCalls(child),2);assert.equal(pathCalls(child),7);
  assert.deepEqual(forkPoints(child),[]);
  await d.forkJobs(parent,1,'另一侧重');
  const sibling=d.groups[0];assert.equal(sibling.fork.parent,parent.operation);
  assert.deepEqual(forkPoints(sibling),[2]);
  await d.forkJobs(sibling,2,'从起草员继续');
  const leaf=d.groups[0];
  assert.equal(leaf.fork.parent,sibling.operation);assert.equal(leaf.fork.root,parent.operation);
  assert.equal(pathCalls(leaf),10);assert.match(treeUsage(d.groups),/合计 12 次/);
  assert.deepEqual(parent,before);d.dispose();
});

test('选定交付可改选、重开和撤销过期页面，加入草稿不自动发送，也不附带验收提示',async t=>{
  const {Workspace,d,parent,session,db}=await treeDemo(t);
  await d.forkJobs(parent,2,'回退目标');
  const old=d.groups[0];d.chooseDelivery(old);
  assert.equal(d.chat.draft,'');assert.equal(d.appendDelivery(old),false);
  const selected=d.groups[0];assert.equal(selected.chosen,true);
  d.chooseDelivery(d.groups[1]);
  assert.equal(d.appendDelivery(selected),false);assert.equal(d.groups.filter(g=>g.chosen).length,1);
  assert.equal(d.groups[1].chosen,true);
  d.chooseDelivery(d.groups[0]);d.dispose();
  const next=new Workspace();await next.open({});
  assert.equal(next.chat.session,session);assert.equal(next.groups[0].chosen,true);
  next.chat.draft='草稿';assert.ok(next.appendDelivery(next.groups[0]));
  assert.match(next.chat.draft,/草稿[\s\S]*回退到上一版/);assert.doesNotMatch(next.chat.draft,/模型判定|逐项验收/);
  next.remove(session);assert.equal(db.prepare('select count(*) n from hh_jobs').get().n,0);next.dispose();
});

test('越界检查点、会审、关闭委派、旧会话快照和伪造任务均不能分支',async t=>{
  const {d,parent,db}=await treeDemo(t);
  for(const n of [0,3,4,1.5,-1])await assert.rejects(d.forkJobs(parent,n,'改写'));
  for(const s of [' ','x'.repeat(301),'\u202e'])await assert.rejects(d.forkJobs(parent,1,s));
  await assert.rejects(d.forkJobs(structuredClone(parent),1,'改写'));
  await d.startRound(d.chat.session,d.scheduleRoute,{goal:'检查发布',maxCalls:4,tokenLimit:4096});
  await assert.rejects(d.forkJobs(d.groups[0],1,'改写'));
  await d.enableDelegate(false);await assert.rejects(d.forkJobs(parent,2,'改写'));
  await d.enableDelegate(true);parent.steps[0].result='篡改内容';
  await assert.rejects(d.forkJobs(parent,1,'改写'));assert.throws(()=>d.chooseDelivery(parent));
  assert.equal(db.prepare('select count(*) n from hh_jobs').get().n,2);d.dispose();
});

test('分支不继承文件授权、旧回执或隐含上下文，策略仅作用于生成步骤，重排统计包含来源',async t=>{
  const {Workspace,pathTokens,pathCalls,planTokens,priorText,textDigest}=context(t),w=new Workspace();
  await w.open({});const sent=[];
  await w.connect({async stream(req){
    sent.push(structuredClone(req));const raw=req.messages[0].content;
    const answer=text=>({text,calls:[],totalTokens:13});
    if(raw.startsWith('【任务规划】'))return answer(JSON.stringify({steps:[
      {role:'writer',task:'材料整理',dependsOn:[]},{role:'analyst',task:'结论核对',dependsOn:[]},
      {role:'editor',task:'最终交付',dependsOn:[0,1]}]}));
    if(req.tools.length)return {text:'',calls:[{name:'read_copy',id:'one',arguments:'{}'}],totalTokens:13};
    if(raw.startsWith('【逐项验收】'))return answer('{"checks":[{"status":"met","quote":"确认","reason":"可查"}]}');
    return answer(raw.includes('材料整理')?'来源摘要':req.messages.length>1?'旧文件结果':raw.includes('【分支策略】')?'确认分支':'确认原稿');
  }},'main',true,route);
  const id=w.chat.session,r=w.scheduleRoute;
  w.importProject(id,projectFiles);await w.enableFiles(true);await w.enableDelegate(true);
  await w.approvePlan(id,r,await w.draftPlan(id,r,'发布','确认',6,4096),
    {index:1,name:projectFiles[0].name,digest:textDigest(projectFiles[0].text)});
  w.captureFiles(w.groups[0]);
  const parent=w.groups[0];assert.ok(parent.evidence.length);
  w.chat.draft='未发送草稿';const start=sent.length;
  await w.forkJobs(parent,1,'突出风险');
  const branch=w.groups[0],batch=sent.slice(start);
  assert.equal(branch.grant,undefined);assert.equal(branch.evidence,undefined);
  assert.equal(batch.length,3);assert.ok(batch.every(req=>!req.tools.length&&req.messages.length===1));
  assert.doesNotMatch(JSON.stringify(batch),/未发送草稿|旧文件结果|确认原稿|src\/a.ets/);
  assert.doesNotMatch(batch[0].messages[0].content,/来源摘要/);
  assert.match(batch[1].messages[0].content,/来源摘要[\s\S]*突出风险/);
  assert.doesNotMatch(batch[2].messages[0].content,/突出风险/);
  assert.equal(planTokens(branch),39);assert.equal(pathTokens(branch),117);assert.equal(pathCalls(branch),9);
  const replan=await w.draftPlan(id,r,'发布','确认',6,4096,branch.operation,priorText(branch));
  assert.equal(replan.trail.calls,9);assert.equal(replan.trail.tokens,117);w.dispose();
});

test('切换角色模型后暂停分支不降级重试，恢复只向原模型发送剩余步骤',async t=>{
  const {Workspace,ModelVault,db,planCalls}=context(t),w=new Workspace();
  await w.open({});let main=0,other=0,late;
  await w.connect({async stream(){main++;return {text:'原任务',calls:[],totalTokens:5}}},'main',true,route);
  await w.enableDelegate(true);await w.startReview(w.chat.session,w.scheduleRoute,'通告','说明');
  const parent=w.groups[0],profile={...route,model:'alt'};
  await w.configureRole(2,profile,'test-private-key');
  const saved=w.roleProfiles[0],create=ModelVault.prototype.client;
  ModelVault.prototype.client=function(r){
    const client=create.call(this,r);
    return {baseURL:client.baseURL,async stream(req){
      assert.equal(await client.transport.credential(),'test-private-key');
      assert.equal(req.tools.length,0);other++;
      if(other===1)return new Promise(resolve=>{late=resolve});
      return {text:'另一交付',calls:[],totalTokens:11};
    }};
  };
  const pending=w.forkJobs(parent,3,'改为摘要',saved);
  await until(()=>late);w.visible(false);await pending;w.visible(true);
  const child=w.groups[0];assert.equal(child.steps[3].status,'interrupted');
  assert.throws(()=>w.chooseDelivery(child));
  late({text:'迟到',calls:[]});
  await w.configureRole(2,{...profile,model:'changed'},'new-key');
  await w.resumeJobs(child);await assert.rejects(w.forkJobs(parent,3,'再试',saved));
  assert.equal(main,4);assert.equal(other,1);
  await w.configureRole(2,profile,'test-private-key');await w.resumeJobs(child);
  assert.equal(other,2);assert.equal(w.groups[0].steps[3].result,'另一交付');
  assert.equal(planCalls(w.groups[0]),2);assert.equal(w.groups[0].retryTokens,11);
  assert.doesNotMatch(JSON.stringify(db.prepare('select payload from hh_jobs').all()),/test-private-key/);w.dispose();
});

test('自动补写仅按新终稿触发，禁止重复使用原修订和超预算重试',async t=>{
  const {Workspace,planCalls}=context(t),w=new Workspace();
  await w.open({});
  await w.connect({async stream(req){
    const text=req.messages[0].content;
    if(text.includes('【分支策略】'))return {text:'包含回退',calls:[],totalTokens:8192};
    return {text:text.startsWith('逐项补齐')?'回退':'未提供',calls:[],totalTokens:2};
  }},'main',true,route);
  await w.enableDelegate(true);await w.startReview(w.chat.session,w.scheduleRoute,'通告','说明','回退');
  const p=w.groups[0];assert.equal(p.steps.length,5);
  await w.forkJobs(p,3,'修订');assert.equal(w.groups[0].steps.length,4);
  assert.equal(planCalls(w.groups[0]),1);
  await w.forkJobs(p,2,'先核对');assert.equal(w.groups[0].steps[3].status,'budget');
  assert.equal(w.canResume(w.groups[0]),false);w.dispose();
});

test('普通委派沿用原有依赖和结果格式，选定不同分支时写入失败保持原选择',async t=>{
  const {Workspace,db,planCalls}=context(t),w=new Workspace();await w.open({});
  await w.connect({async stream(req){
    if(req.tools.length)return proposal('jobs','delegate_tasks',batch9);
    if(req.messages.at(-1).role==='tool')return finish();
    return {text:req.messages[0].content.includes('【分支策略】')?'新结论':'原结论',calls:[],totalTokens:3};
  }},'test',true,route);
  await w.enableDelegate(true);w.chat.draft='开始';const turn=w.send();
  await until(()=>w.remoteReview);w.reviewRemote(w.remoteReview,true);await turn;
  const g=w.groups[0];assert.equal(planCalls(g),3);
  await w.forkJobs(g,2,'重新汇总');const branch=w.groups[0];
  assert.equal(planCalls(branch),1);w.chooseDelivery(branch);
  db.exec("CREATE TRIGGER noUpdate BEFORE UPDATE ON hh_jobs WHEN NEW.operation NOT LIKE 'fork-%' BEGIN SELECT RAISE(ABORT,'blocked'); END");
  assert.throws(()=>w.chooseDelivery(w.groups[1]));assert.ok(w.appendDelivery(w.groups[0]));
  assert.match(w.chat.draft,/\[0\] 原结论[\s\S]*\[2\] 新结论/);w.dispose();
});

test('提交选择后再读取列表，分支复用中断前的完成步骤，保留十组时仍与存储一致',async t=>{
  const {d,db,parent,session}=await treeDemo(t);
  const store=d.jobStore,original=store.list.bind(store),observed=[];
  store.list=(scope,restore)=>{
    if(restore)observed.push(db.isTransaction);
    return original(scope,restore);
  };
  d.chooseDelivery(parent);
  assert.deepEqual(observed,[false]);
  assert.ok(d.groups[0].chosen);
  const root=d.groups[0];
  for(let i=0;i<9;i++)await d.forkJobs(root,2,'修改 '+i);
  const interrupted=structuredClone(root);
  interrupted.steps[2].status='interrupted';interrupted.steps[3].status='interrupted';
  interrupted.findings=undefined;interrupted.chosen=undefined;
  d.recordJobs(interrupted,false);
  assert.equal(d.groups[0].operation,root.operation);
  await d.forkJobs(d.groups[0],2,'独立执行');
  assert.equal(d.groups.length,10);
  assert.deepEqual(d.groups.map(g=>g.operation).sort(),original(root.scope,false).map(g=>g.operation).sort());
  assert.equal(d.groups[0].steps[0].attempts,0);
  assert.equal(d.groups[0].findings.length,2);d.dispose();
});

test('跨会话仅能检索已选交付，改选使旧片段失效，逐次核对后才可载入新版本',async t=>{
  const {Workspace,d,parent,session,db}=await treeDemo(t);
  await d.forkJobs(parent,2,'补充回退');
  assert.deepEqual(d.searchReferences('','delivery'),[]);
  d.chooseDelivery(parent);
  const original=d.searchReferences('设备测试','delivery')[0];
  assert.match(original.label,/已选交付/);assert.doesNotMatch(original.excerpt,/回退到/);
  d.select('');const second=d.chat.session;
  d.saveProjectContext(second,'渠道发布',[original],false);
  assert.doesNotMatch(db.prepare('select payload from hh_contexts').get().payload,/设备测试/);
  const id=d.projectContexts(second)[0].id;
  const old=d.inspectContext(second,id);d.loadContext(second,old,false);
  assert.equal(d.references.length,1);
  const writer=new Workspace();await writer.open({});writer.select(session);writer.chooseDelivery(writer.groups[0]);
  assert.ok(d.referenceChanged(second,original));
  assert.throws(()=>d.loadContext(second,old,false));
  const changed=d.inspectContext(second,id);
  assert.equal(changed.checks[0].status,'已更新');assert.match(changed.checks[0].hit.excerpt,/回退到/);
  assert.throws(()=>d.loadContext(second,changed,false));
  const next=d.updateContext(second,changed);d.loadContext(second,next,false);
  assert.match(d.references[0].excerpt,/回退到/);
  assert.equal(d.searchReferences('回退到','delivery').length,1);
  d.remove(session);assert.equal(d.inspectContext(second,id).checks[0].status,'已失效');
  assert.throws(()=>d.loadContext(second,next,false));writer.dispose();d.dispose();
});

test('项目资料组跨会话保留文件来源，摘录以外的变化同样阻止发送，账号、工作区和移除严格隔离',async t=>{
  const {Workspace}=context(t);const d=new Workspace();await d.open({});
  const source=d.chat.session,body='本版记录'+'a'.repeat(700);
  d.changeDocument(source,'work.md',body);const hit=d.searchReferences('本版','file')[0];
  d.saveProjectContext(source,'测试项目',[hit],false);
  const id=d.projectContexts(source)[0].id;
  d.select('');const target=d.chat.session;
  assert.equal(d.searchReferences('本版','file').length,0);
  d.loadContext(target,d.inspectContext(target,id),false);
  const linked=d.references[0];assert.ok(linked.origin);assert.equal(linked.project,id);
  assert.equal(d.setReferences(target,[{...linked,project:'changed'}]),false);
  for(const other of [new Workspace('other'),new Workspace('local','different')]){
    await other.open({});assert.deepEqual(other.projectContexts(other.chat.session),[]);
    assert.throws(()=>other.inspectContext(other.chat.session,id));
    assert.equal(other.setReferences(other.chat.session,[linked]),false);other.dispose();
  }
  const edit=new Workspace();await edit.open({});edit.select(source);
  edit.documents.revise(linked.origin,'revision-a','work.md',body,body+'新行');
  assert.ok(d.referenceChanged(target,linked));d.chat.draft='核对';await d.send();assert.match(d.chat.notice,/引用已变化/);
  const diff=d.inspectContext(target,id);assert.equal(diff.checks[0].hit.excerpt,hit.excerpt);
  edit.documents.revise(linked.origin,'revision-b','work.md',body+'新行',body+'第二次');
  assert.throws(()=>d.updateContext(target,diff));
  const updated=d.updateContext(target,d.inspectContext(target,id));d.loadContext(target,updated,false);
  d.deleteContext(target,updated.saved);assert.ok(d.referenceChanged(target,d.references[0]));
  assert.equal(d.projectContexts(target).length,0);d.dispose();edit.dispose();
});

test('草稿只按明确选择保存，重启后手动恢复，不覆盖新输入、不恢复工具授权或自动提交',async t=>{
  const {Workspace,db}=context(t);const a=new Workspace();await a.open({});
  const key=a.chat.session;a.chat.draft='周五继续，不自动发送';a.saveMemory('只引用本条');
  const memory=a.searchReferences('只引用','memory');
  a.saveProjectContext(key,'仅资料',memory,false);
  assert.throws(()=>a.saveProjectContext(key,'空',[],false));
  assert.doesNotMatch(db.prepare('select payload from hh_contexts').get().payload,/周五|只引用/);
  a.saveProjectContext(key,'续接点',memory,true);a.dispose();
  const d=new Workspace();await d.open({});assert.equal(d.chat.draft,'');
  const preview=d.inspectContext(key,d.projectContexts(key)[0].id);
  d.chat.draft='当前输入';assert.throws(()=>d.loadContext(key,preview,true));assert.equal(d.references.length,0);
  d.loadContext(key,preview,false);assert.equal(d.chat.draft,'当前输入');
  d.chat.draft='';d.loadContext(key,preview,true);assert.equal(d.chat.draft,'周五继续，不自动发送');
  assert.equal(d.chat.running,false);assert.equal(d.filesEnabled,false);assert.equal(d.delegateEnabled,false);
  assert.equal(db.prepare('select count(*) n from harness_events').get().n,0);
  for(let i=0;i<10;i++)d.saveProjectContext(key,'资料'+i,[],true);
  assert.throws(()=>d.saveProjectContext(key,'超额',memory,false));
  d.remove(key);assert.equal(db.prepare('select count(*) n from hh_contexts').get().n,0);d.dispose();
});

test('本地长检索经单次批准保留，可逐段阅读、从尾部检索并引用，删除结果使摘录失效',async t=>{
  const {Workspace,db}=context(t);const d=new Workspace();await d.open({});await d.enableFiles(true);
  const id=d.chat.session;d.chat.draft='演示长检索';const run=d.send();
  await until(()=>d.remoteReview);const create=d.remoteReview;assert.equal(create.tool,'create_file');
  assert.equal(d.canRetain(create),false);d.reviewRemote(create,true);
  await until(()=>d.remoteReview);const query=d.remoteReview;assert.ok(d.canRetain(query));
  d.reviewRemote(query,true,'',true);await run;
  assert.match(d.artifact(id,'checks.md').step,/create_file #\d+ · 审批 #\d+/);
  const archived=db.prepare('select body from hh_outputs').get();
  assert.ok(archived.body.length>2048);assert.ok(d.lastAnswer.includes('已保留长结果'));
  let page=d.searchReferences('','output')[0],all=page.excerpt;
  while(all.length<page.size){page=d.resultPage(id,page,all.length);all+=page.excerpt}
  assert.equal(all,archived.body);assert.match(all,/第 60 项/);
  const last=d.searchReferences('第 60 项','output')[0];assert.ok(last.start>1800);
  assert.ok(d.setReferences(id,[last]));d.select('');assert.deepEqual(d.searchReferences('','output'),[]);
  assert.equal(d.setReferences(d.chat.session,[last]),false);d.select(id);
  d.deleteResult(id,last);assert.equal(d.setReferences(id,[last]),false);assert.throws(()=>d.resultPage(id,last,0));d.dispose();
});

test('MCP 长结果只缓存当前获批的调用，短预览不给模型尾段，重启后仍可本地读取',async t=>{
  const {Workspace,db}=context(t);const d=new Workspace();await d.open({});
  const sent=[],replies=[remoteRequest(),finish(),remoteRequest(),finish()];
  const client=remoteClient();
  const raw='x'.repeat(799)+'🐋'+'z'.repeat(4300)+'尾段凭证 HX207';
  client.call=async (tool,input,approved,signal)=>{assert.ok(await approved({url:endpoint.url,tool,input}));return raw};
  await d.connect({async stream(req){sent.push(req.messages.at(-1).content);return replies.shift()}},'demo',true,route);
  await d.connectRemote(endpoint,client);const session=d.chat.session;
  for(const keep of [true,false]){
    d.chat.draft='检索';const run=d.send();await until(()=>d.remoteReview);
    d.reviewRemote(d.remoteReview,true,'',keep);await run;
  }
  assert.ok(sent[1].isWellFormed());assert.match(sent[1],/用户可在 @/);assert.ok(sent[1].length<900);
  assert.ok(sent[3].length>1900);assert.doesNotMatch(sent.join(''),/HX207/);
  assert.equal(db.prepare('select count(*) n from hh_outputs').get().n,1);
  assert.doesNotMatch(JSON.stringify(db.prepare('select payload from harness_events').all()),/HX207/);
  d.dispose();const restored=new Workspace();await restored.open({});restored.select(session);
  const hit=restored.searchReferences('HX207','output')[0];
  assert.match(hit.excerpt,/HX207/);assert.equal(restored.searchReferences('HX207').length,0);
  restored.remove(session);assert.equal(db.prepare('select count(*) n from hh_outputs').get().n,0);restored.dispose();
});

test('长结果按会话保留八份，同一资料组不能把跨会话片段扩展为任意全文',async t=>{
  const {Workspace,db}=context(t);const d=new Workspace();await d.open({});
  const key=d.chat.session;d.changeDocument(key,'check.md','准备');
  const scope=db.prepare('select scope from hh_chats').get().scope;
  assert.equal(d.library.archive(scope,'small','短结果','abc'),'abc');
  for(let i=0;i<9;i++)d.library.archive(scope,'item-'+i,'结果','记录 '+i+' '+ 'z'.repeat(9000));
  const list=d.searchReferences('','output');assert.equal(list.length,8);assert.equal(list[0].size,9005);
  assert.ok(list.every(item=>item.source!=='item-0'));
  d.saveProjectContext(key,'只选一段',[list[0]],false);
  d.select('');const target=d.chat.session,id=d.projectContexts(target)[0].id;
  const view=d.inspectContext(target,id);d.loadContext(target,view,false);
  const h=d.references[0];assert.equal(h.excerpt.length,420);
  assert.throws(()=>d.resultPage(target,h,420));
  assert.equal(d.setReferences(target,[{...h,start:420}]),false);
  d.remove(key);assert.equal(d.projectContexts(target).length,0);
  assert.equal(d.setReferences(target,[h]),false);d.dispose();
});

test('在线确认期间改选交付会中止发送，重新确认后只发新摘录和展示标签',async t=>{
  const {Workspace,d,parent,session}=await treeDemo(t);
  await d.forkJobs(parent,2,'回退');d.chooseDelivery(parent);
  const next=new Workspace();await next.open({});const requests=[];
  await next.connect({async stream(req){requests.push(req);return finish()}},'test',false,route);
  next.select('');const key=next.chat.session;
  assert.ok(next.setReferences(key,next.searchReferences('','delivery')));
  next.chat.draft='根据发布稿核对';await next.send();assert.ok(next.sharing);
  d.chooseDelivery(d.groups[0]);await next.send(true);assert.equal(requests.length,0);
  assert.ok(next.setReferences(key,next.searchReferences('','delivery')));
  await next.send();assert.equal(requests.length,0);await next.send(true);
  const prompt=requests[0].messages.at(-1).content;
  assert.match(prompt,/已选交付[\s\S]*回退到上一版/);
  assert.ok(!prompt.includes(parent.operation)&&!prompt.includes(session));
  assert.equal(next.sessions.find(x=>x.id===key).title,'根据发布稿核对');
  next.dispose();d.dispose();
});

test('本轮预算各来源相加等于请求估算，按序移除引用并二次确认，只影响一次发送',async t=>{
  const {Workspace}=context(t), w=new Workspace(), seen=[];await w.open({});
  await w.connect({async stream(req){seen.push(req);return finish()}},'test',true,route);
  const key=w.chat.session;
  w.chat.draft='旧消息';await w.send();w.setGoal('跟进版本');
  w.changeDocument(key,'alpha.md','资料一');w.changeDocument(key,'beta.md','资料二');
  const hits=w.searchReferences('资料','file');
  assert.equal(hits.length,2);assert.ok(w.setReferences(key,hits));
  w.chat.draft='  draft 🐋  ';
  const before=w.previewBudget(key,{omitGoal:false},hits);
  const p=before.preview;
  assert.equal(p.total,before.goal+before.draft+before.citations[0]+before.citations[1]+p.historyTokens+p.toolTokens);
  assert.ok(before.goal>0&&p.tools.includes('save_todos')&&p.historyTokens>0);
  const options={omitHistory:true,omitGoal:true,omitTools:true,maxTokens:2048};
  const report=w.previewBudget(key,options,hits.slice(1));
  assert.equal(report.preview.total,report.draft+report.citations[0]);
  w.applyBudget(key,options,hits.slice(1),p.seq);
  assert.equal(seen.length,1);await w.send();assert.equal(seen.length,1);
  assert.ok(w.sharing);await w.send(true);
  assert.equal(seen.length,2);assert.equal(seen[1].messages.length,1);assert.deepEqual(seen[1].tools,[]);
  const text=seen[1].messages[0].content;
  assert.ok(text.includes(hits[1].excerpt)&&!text.includes(hits[0].excerpt));
  assert.ok(!text.includes('跟进版本'));assert.match(text,/\[资料1\]/);
  assert.equal(runtime.estimateTextTokens(text),report.preview.total);
  assert.equal(w.turnBudget,undefined);
  w.chat.draft='继续';await w.send();
  assert.ok(seen[2].tools.length&&seen[2].messages.length>1);
  assert.match(seen[2].messages.at(-1).content,/跟进版本/);
  w.dispose();
});

test('修改草稿超额保留内容，切换会话清空本轮预算，图片及摘要不能套用文本预算',async t=>{
  const {Workspace}=context(t),w=new Workspace(),seen=[];await w.open({});
  await w.connect({async stream(req){seen.push(req);return finish()}},'test',false,route);
  const key=w.chat.session;
  w.chat.draft='继续';
  const options={omitGoal:false,maxTokens:2048};
  w.applyBudget(key,options,[],0);
  w.chat.draft='中'.repeat(2049);await w.send();
  assert.equal(seen.length,0);assert.equal(w.chat.draft.length,2049);assert.match(w.chat.notice,/预算/);
  assert.throws(()=>w.applyBudget(key,options,[],0));
  w.chat.draft='/summary';assert.throws(()=>w.previewBudget(key,options,[]));
  w.chat.draft='说明';w.imageData='image';assert.throws(()=>w.previewBudget(key,options,[]));
  w.select('');assert.equal(w.turnBudget,undefined);
  assert.throws(()=>w.applyBudget(key,options,[],0));w.dispose();
});

test('一百轮历史按实际发送窗口追溯事件，摘要后不恢复早期原文，预览不产生任何事件',async t=>{
  const {Workspace}=context(t),w=new Workspace(),seen=[];await w.open({});
  await w.connect({async stream(req){seen.push(req);return {text:'交接重点'+'事项🐋'.repeat(125),calls:[]}}},'test',false,route);
  w.chat.draft='历史原文';await w.send();w.chat.draft='/summary';await w.send();
  for(let i=0;i<100;i++){w.chat.draft='后续'+i;await w.send()}
  const id=w.id(), before=w.runtime.readAfter(id);
  const options={maxTokens:2048,omitGoal:false};
  w.chat.draft='检查进展';w.autoSummary=true;
  const {preview:p}=w.previewBudget(id.session,options,[]);
  assert.ok(p.total<=2048&&p.omitted>80&&p.sources[0].summary&&p.sources[0].excerpt);
  assert.match(p.messages[1].content,/交接重点/);
  assert.equal(p.sources.length+p.omitted,101);
  assert.ok(p.messages.every(m=>m.content.isWellFormed()&&!m.content.includes('历史原文')));
  assert.equal(p.messages.at(-2).content,'后续99');
  for(const [i,s] of p.sources.entries()){
    const a=before[s.question-1],b=before[s.answer-1];
    assert.equal(a.kind,'user.accepted');assert.equal(b.kind,'assistant.completed');assert.equal(a.turn,b.turn);
    if(!s.excerpt)assert.equal(b.text,p.messages[2*i+1].content);
  }
  assert.deepEqual(w.runtime.readAfter(id),before);
  w.applyBudget(id.session,options,[],p.seq);await w.send();
  assert.equal(seen.length,103);assert.deepEqual(seen.at(-1).messages.slice(0,-1),p.messages);
  assert.ok(w.autoSummary);assert.equal(w.historyBudget,8192);w.dispose();
});

test('运行时校验过期预览和输入上限，不写入被拒绝的请求，等待期间预算不可被篡改',async t=>{
  const {Workspace}=context(t),w=new Workspace(),seen=[];await w.open({});
  await w.connect({async stream(req){seen.push(req);return finish()}},'test',true,route);
  const h=w.runtime,id=w.id();
  for(const maxTokens of [0,-1,1.1,NaN,1000001]) assert.throws(()=>h.previewText(id,'abc',{maxTokens}));
  const options={expectedSeq:0,omitHistory:true,omitTools:true,maxTokens:1};
  const request=h.submit(id,'a','abcd',options); options.omitTools=false;options.maxTokens=10000;
  await request;assert.deepEqual(seen[0].tools,[]);
  const rows=h.readAfter(id);
  await assert.rejects(h.submit(id,'b','abc',options),/history changed/);
  await assert.rejects(h.submit(id,'c','abcde',{omitTools:true,maxTokens:1}),/budget/);
  assert.deepEqual(h.readAfter(id),rows);
  assert.equal(seen.length,1);
  assert.equal(h.previewText(id,'甲',{maxTokens:512,omitTools:true}).messages.length,0);
  assert.equal(h.previewText(id,'甲',{maxTokens:513,omitTools:true}).messages.length,2);w.dispose();
});

test('禁用工具后模型伪造调用也不进入审批或执行，下一轮工具注册保持不变',async t=>{
  const {Workspace}=context(t),w=new Workspace();await w.open({});
  await w.connect({async stream(req){return {text:'',calls:[{id:'1',name:'save_todos',arguments:'{"items":["x"]}'}]}}},'test',true,route);
  const id=w.id();await w.runtime.submit(id,'x','测试',{omitTools:true});
  assert.equal(w.chat.tasks.length,0);
  assert.ok(!w.runtime.readAfter(id).some(e=>e.kind.startsWith('tool.')));
  assert.ok(w.runtime.previewText(id,'继续').tools.includes('save_todos'));w.dispose();
});

async function summaryCase(t) {
  const {Workspace}=context(t),w=new Workspace(),seen=[];
  await w.open({});
  let answer;
  const model={async stream(req){seen.push(req);return answer ? answer(req) : finish()}};
  await w.connect(model,'test',true,route);
  const say=async text=>{w.chat.draft=text;await w.send()};
  const view=(n=6)=>w.summaryView(w.chat.session,n);
  return {Workspace,w,seen,say,view,model,set:f=>answer=f};
}

test('分段计划覆盖被历史预算省略的内容，分段、合并无工具且只使用日志原文',async t=>{
  const {w,seen,say,view,set}=await summaryCase(t);
  w.setHistoryBudget(2048);
  for(let i=0;i<7;i++)await say('决定'+i+'。'+'中'.repeat(610));
  const before=view();assert.equal(before.plan.calls,3);assert.equal(before.plan.covered,7);
  before.plan.sections[0].parts.length=0;
  w.chat.draft='不可发送的草稿';set(()=>({text:'分段结果'+seen.length,totalTokens:13,calls:[]}));
  await w.compressHistory(before);assert.equal(w.chat.draft,'不可发送的草稿');
  const calls=seen.slice(-3);assert.ok(calls.every(c=>!c.tools.length&&c.messages.length===1));
  assert.match(calls[0].messages[0].content,/决定4。中{610}/);
  assert.match(calls[1].messages[0].content,/决定6/);
  assert.match(calls[2].messages[0].content,/合并摘要.*\n[^]*分段结果8[^]*分段结果9/);
  assert.doesNotMatch(JSON.stringify(calls),/不可发送|save_todos/);
  const after=view();assert.equal(after.plan.calls,0);
  const v=after.book.versions[0];assert.equal(v.answer,after.book.active);
  assert.equal(v.tokens,39);assert.equal(v.sections[1].note,'分段结果9');
  assert.equal(v.sections[0].parts.length,12);
  assert.equal(w.runtime.snapshot(w.id()).history[1].content,'分段结果10');
  await assert.rejects(w.compressHistory(before));assert.equal(seen.length,10);w.dispose();
});

test('恢复版本只替换历史起点，保留后续普通对话，原文模式跳过中间摘要，重新打开仍生效',async t=>{
  const {Workspace,w,say,view,set,seen}=await summaryCase(t);
  await say('发布原稿');set(()=>({text:'摘要甲',calls:[]}));await w.compressHistory(view());
  const first=view().book.active;set();await say('补充约束');
  set(()=>({text:'摘要乙',calls:[]}));await w.compressHistory(view());
  const second=view().book.active;assert.notEqual(first,second);set();await say('后续行动');
  const prior=view();const count=seen.length;w.restoreHistory(prior,first);
  assert.throws(()=>w.restoreHistory(prior,0));assert.throws(()=>w.restoreHistory(view(),9999));
  const texts=w.runtime.snapshot(w.id()).history.map(m=>m.content);
  assert.deepEqual(texts.slice(1),['摘要甲','补充约束','已处理','后续行动','已处理']);
  assert.equal(seen.length,count);
  const id=w.chat.session;const seq=view().book.seq;w.dispose();
  const back=new Workspace();await back.open({});back.select(id);
  const restored=back.summaryView(id,6);
  assert.equal(restored.book.active,first);assert.equal(restored.book.seq,seq);
  back.restoreHistory(restored,0);
  assert.deepEqual(back.runtime.snapshot(back.id()).history.map(m=>m.content),
    ['发布原稿','已处理','补充约束','已处理','后续行动','已处理']);
  back.restoreHistory(back.summaryView(id,6),second);
  assert.deepEqual(back.runtime.snapshot(back.id()).history.slice(1).map(m=>m.content),['摘要乙','后续行动','已处理']);
  back.dispose();
});

test('合并失败、模型请求工具及取消都不能替换既有版本，不把分段中间结果混入对话',async t=>{
  const {w,say,seen,set,view}=await summaryCase(t);
  await say('A');await w.compressHistory(view());await say('B');
  const old=view().book.active, projection=w.runtime.snapshot(w.id()).history;
  set(req=>({text:req.messages[0].content.startsWith('【合并')?'':'仅限部分草稿',calls:[]}));
  await assert.rejects(w.compressHistory(view(1)));
  assert.doesNotMatch(JSON.stringify(w.runtime.readAfter(w.id())),/仅限部分草稿/);
  set(()=>({text:'调用',calls:[{id:'x',name:'save_todos',arguments:'{}'}]}));
  await assert.rejects(w.compressHistory(view()));
  const n=seen.length;set(()=>new Promise(()=>{}));
  const running=w.compressHistory(view());await until(()=>seen.length>n);
  assert.throws(()=>w.runtime.restoreSummary(w.id(),0,w.runtime.readAfter(w.id()).length));
  w.cancel();await assert.rejects(running);
  assert.equal(view().book.active,old);assert.equal(view().book.versions.length,1);
  assert.deepEqual(w.runtime.snapshot(w.id()).history,projection);assert.equal(w.chat.running,false);w.dispose();
});

test('超长问答跨段不拆代理对，分批边界只在完整轮次结束处，后续历史可继续整理',async t=>{
  const {w,say,view,set}=await summaryCase(t);
  const big='甲'+'🐋'.repeat(14999);
  set(()=>({text:'🐋'.repeat(32000),calls:[]}));await say(big);set();await say('下一轮'.repeat(7000));
  const plan=view().plan;assert.equal(plan.covered,1);assert.equal(plan.remaining,1);
  assert.ok(plan.calls<=9);let q='',a='';
  const rows=w.runtime.readAfter(w.id());
  for(const group of plan.sections){
    let length=0;
    for(const p of group.parts){
      const block=rows[p.seq-1].text.slice(p.start,p.end);
      assert.ok(block.isWellFormed());length+=block.length;
      if(p.assistant)a+=block;else q+=block;
    }
    assert.ok(length<=14000);
  }
  assert.equal(q,big);assert.equal(a.length,64000);
  await w.compressHistory(view());assert.equal(view().plan.covered,1);
  assert.match(w.runtime.snapshot(w.id()).history.at(-2).content,/下一轮/);
  await w.compressHistory(view());assert.equal(view().book.versions.length,2);assert.equal(view().plan.calls,0);w.dispose();
});

test('窗口摘要记录实际摘录范围，旧版 ready 标记仍能恢复原始对话',async t=>{
  const {w,say,view,seen}=await summaryCase(t);
  w.setHistoryBudget(2048);await say('长'.repeat(5000));await say('/summary');
  const v=view().book.versions[0], p=v.sections[0].parts[0];
  assert.equal(v.mode,'window');assert.ok(p.excerpt);
  assert.equal(seen[1].messages[0].content,'[历史摘录 1] '+'长'.repeat(p.end)+'…');
  const db=new runtime.MemoryStore(),id=w.id(),key=runtime.sessionKey(id);
  for(const row of w.runtime.readAfter(w.id())){if(row.kind==='history.summary')row.text='ready';db.append(key,row.seq-1,row)}
  const h=new runtime.Harness(db,{},{});const book=h.summaries(id);
  assert.equal(book.versions[0].mode,'legacy');h.restoreSummary(id,0,book.seq);
  assert.ok(h.snapshot(id).history[0].content.includes('长'));w.dispose();
});

test('批次最多八段且不会吃掉待处理的尾部，预算、切换会话和失焦都会阻止旧确认',async t=>{
  const {w,say,view,seen}=await summaryCase(t);
  for(let n=0;n<10;n++)await say('内容'+n);
  const first=view(1);assert.equal(first.plan.remaining,2);assert.equal(first.plan.calls,9);
  await w.compressHistory(first);
  const next=view(1);assert.equal(next.plan.calls,4);
  assert.equal(w.runtime.snapshot(w.id()).history.at(-2).content,'内容9');
  w.turnBudget={omitGoal:true};await assert.rejects(w.compressHistory(next));w.turnBudget=undefined;
  w.visible(false);await assert.rejects(w.compressHistory(next));w.visible(true);
  w.select('');await assert.rejects(w.compressHistory(next));assert.throws(()=>w.restoreHistory(next,0));
  assert.equal(seen.length,19);w.dispose();
});

test('摘要检查只读取一次日志，仅返回参与摘要的原文，工具和失败轮次不作为依据',async t=>{
  const {w,set,say,view}=await summaryCase(t);
  await say('已完成');set(()=>{throw Error('test')});await say('失败的问题');
  const store=w.runtime.store,read=store.readAfter.bind(store);let calls=0;
  store.readAfter=(...args)=>{calls++;return read(...args)};
  const data=view();assert.equal(calls,1);
  assert.deepEqual([...data.sources.values()],['已完成','已处理']);
  assert.equal(data.book.seq,data.plan.seq);w.dispose();
});

test('通用 HAR 将要点绑定原文，区分覆盖范围、冲突、改写与实际命中',async t=>{
  const {w,say,view}=await summaryCase(t);
  await say('发布决定：必须保留 HX417。禁止联网。');
  const data=view(),part=data.plan.sections[0].parts[0];
  const pin=runtime.createSummaryPin('one',data,part,'必须保留 HX417','改用 HX516');
  assert.equal(pin.start,5);
  for(const [message,state] of [['必须保留   hx417','matched'],['必须保留  HX417，改用 HX516','conflict'],
    ['改用 HX516','conflict'],['版本已保留','missing']]){
    assert.equal(runtime.summaryPinStatus(pin,part.seq,message),state);
  }
  assert.equal(runtime.summaryPinStatus(pin,0,'改用 HX516'),'pending');
  assert.equal(runtime.summaryWarningCount([pin],0,''),0);
  assert.throws(()=>runtime.createSummaryPin('bad',data,{...part,start:1},'禁止联网'));
  assert.throws(()=>runtime.createSummaryPin('bad',data,part,'伪造的句子'));
  assert.throws(()=>runtime.createSummaryPin('bad',data,part,'禁止联网','联网'));
  assert.throws(()=>runtime.createSummaryPin('two',data,part,pin.phrase,'',[pin]));w.dispose();
});

test('要点仅随本机会话保存，重启、切换、移除、删除及旧视图隔离',async t=>{
  const {w,Workspace,say,view,seen}=await summaryCase(t);await say('A100 禁止联网');
  const original=view(),source=original.plan.sections[0].parts[0],key=w.chat.session;
  w.markSummary(original,source,'禁止联网','不应外发的提醒');
  assert.throws(()=>w.markSummary(original,source,'A100',''));
  assert.equal(view().pins.length,1);
  const stored=view();await w.compressHistory(stored);
  assert.ok(!JSON.stringify(seen).includes('不应外发的提醒'));
  assert.match(w.chat.notice,/1 项待核对/);
  w.select('');assert.equal(view().pins.length,0);assert.throws(()=>w.unmarkSummary(stored,stored.pins[0].id));
  w.dispose();
  const back=new Workspace();await back.open({});back.select(key);
  const reopened=back.summaryView(key,6);assert.equal(reopened.pins[0].phrase,'禁止联网');
  back.unmarkSummary(reopened,reopened.pins[0].id);
  const blank=back.summaryView(key,6);assert.equal(blank.pins.length,0);
  back.markSummary(blank,blank.book.versions[0].sections[0].parts[0],'A100','');
  back.remove(key);assert.equal(back.notebook.db.querySqlSync('SELECT * FROM hh_summary_pins').goToNextRow(),false);
  back.dispose();
});

test('自动压缩核对失败时暂停原请求，人工修订本地生效，后续发送只使用修订版',async t=>{
  const {w,set,say,seen,view}=await summaryCase(t);
  w.setHistoryBudget(2048);w.autoSummary=true;
  set(()=>({text:'对话'.repeat(1600),calls:[]}));await say('决定：禁止联网');
  const v=view();w.markSummary(v,v.plan.sections[0].parts[0],'禁止联网','允许联网');
  set(()=>({text:'允许联网',calls:[]}));await say('下一步');
  assert.equal(seen.length,2);assert.equal(w.chat.draft,'下一步');assert.match(w.chat.notice,/尚未发送/);
  const before=view();
  assert.throws(()=>w.reviseHistory(before,'允许联网，另有计划',false));
  const answer=w.reviseHistory(before,'禁止联网。待办仍未完成。',false);
  assert.equal(seen.length,2);assert.equal(view().book.active,answer);
  assert.throws(()=>w.reviseHistory(before,'禁止联网。已完成',false));
  set();await w.send();assert.ok(w.sharing);await w.send(true);
  assert.equal(seen.length,3);assert.equal(seen[2].messages[1].content,'禁止联网。待办仍未完成。');
  assert.doesNotMatch(JSON.stringify(seen[2]),/允许联网/);
  assert.equal(seen[2].messages.at(-1).content,'下一步');w.dispose();
});

test('人工修订继承覆盖边界，后续问题保留，重开版本、再压缩、恢复都能读取来源',async t=>{
  const {w,Workspace,set,say,view}=await summaryCase(t);
  await say('首版内容');await w.compressHistory(view());
  const base=view().book.active;await say('后加的要求');
  const before=view(),id=w.id(),h=w.runtime;
  for(const value of ['','  ','a'.repeat(4001),'已处理','含\0内容'])assert.throws(()=>h.reviseSummary(id,base,before.book.seq,value));
  const first=w.reviseHistory(before,'人工稿一',false);
  const second=w.reviseHistory(view(),'人工稿二',false);
  const revised=view().book.versions.at(-1);
  assert.equal(revised.parent,first);assert.equal(revised.calls,0);assert.equal(revised.mode,'manual');
  assert.equal(revised.through,before.book.versions[0].through);
  assert.equal(view().sources.get(second),'人工稿二');
  assert.deepEqual(h.snapshot(id).history.slice(1).map(m=>m.content),['人工稿二','后加的要求','已处理']);
  const seq=view().book.seq;w.dispose();const back=new Workspace();await back.open({});back.select(id.session);
  const reopen=()=>back.summaryView(id.session,6);
  assert.equal(reopen().book.seq,seq);assert.equal(reopen().book.active,second);
  await back.compressHistory(reopen());assert.equal(reopen().book.versions.length,4);
  assert.equal(reopen().sources.get(second),'人工稿二');
  back.restoreHistory(reopen(),base);assert.equal(reopen().book.active,base);
  back.restoreHistory(reopen(),second);assert.equal(back.runtime.snapshot(id).history[1].content,'人工稿二');
  back.restoreHistory(reopen(),0);assert.equal(back.runtime.snapshot(id).history[0].content,'首版内容');back.dispose();
});

test('多轮摘要可连续核对关键约束，过期确认不能写入新版本，修订后允许再次核对窗口摘要',async t=>{
  const {w,set,say,view}=await summaryCase(t);
  for(let i=0;i<36;i++) await say('发布编号 HX417 · 检查项 '+i);
  let v=view();w.markSummary(v,v.plan.sections[0].parts[0],'HX417','HX516');
  set(()=>({text:'HX417',calls:[]}));await w.compressHistory(view());
  v=view();assert.equal(runtime.summaryWarningCount(v.pins,v.book.versions[0].through,'HX417'),0);
  await say('新任务');set(()=>({text:'改用 HX516',calls:[]}));await w.compressHistory(view(1));
  assert.match(w.chat.notice,/待核对/);assert.throws(()=>w.reviseHistory(v,'HX417 旧稿',false));
  const revision=w.reviseHistory(view(),'修正为 HX417',false);
  set(()=>({text:'保留 HX417',calls:[]}));await say('/summary');
  assert.ok(w.sharing);await w.send(true);
  assert.equal(view().book.versions.at(-1).mode,'window');
  assert.equal(view().sources.get(revision),'修正为 HX417');assert.equal(w.chat.notice,'');w.dispose();
});

test('工作区置顶和分组按本地分区持久化，重提仅回填草稿',async t=>{
  const {Workspace}=context(t);
  const w=new Workspace();await w.open({});
  w.chat.draft='整理笔记：检查文档';await w.send();
  const id=w.chat.session, feed=w.chat.feed;
  const rows=Array.from({length:feed.totalCount()},(_,i)=>feed.getData(i));
  assert.equal(w.organizeSession(id,'   ','发布',true),false);
  assert.equal(w.organizeSession(id,' 检查文档 ','发布',true),true);
  assert.equal(w.title,'检查文档');
  const first=rows.find(r=>r.kind==='user'),answer=rows.find(r=>r.kind==='answer');
  assert.equal(w.prepareQuestion(first.id,true),false);
  assert.equal(w.prepareQuestion(first.id,false),true);
  assert.equal(w.chat.draft,'整理笔记：检查文档');
  assert.equal(w.prepareQuestion(answer.id,true),false);
  w.chat.draft='';assert.equal(w.prepareQuestion(answer.id,true),true);
  assert.equal(feed.totalCount(),rows.length);
  await w.send();assert.equal(w.title,'检查文档');
  assert.equal(w.trace().length,2);
  w.dispose();
  const back=new Workspace();await back.open({});
  assert.equal(back.sessions[0].folder,'发布');assert.equal(back.sessions[0].pinned,true);
  assert.equal(back.title,'检查文档');
  const other=new Workspace('other');await other.open({});
  assert.equal(other.organizeSession(id,'外部','',false),false);
  assert.equal(back.organizeSession(id,'文档','',false),true);
  assert.equal(back.sessions[0].pinned,false);
  other.dispose();back.dispose();
});
test('轮次轨迹保留用量与时间，旧事件和时钟回拨不伪造耗时，参数及操作标识不出现在卡片',t=>{
  const {traceTurns,elapsed}=context(t);
  const events=['user.accepted','tool.requested','model.usage','assistant.completed','turn.closed'].map((kind,i)=>({
    kind,seq:i+1,turn:'a',text:['secret-input','secret-argument','217','secret-output','completed'][i],operation:'secret-id',occurredAt:1200+i*250
  }));
  const [row]=traceTurns(events);
  assert.equal(row.duration,1000);assert.equal(row.tokens,217);assert.equal(row.tools,1);
  assert.equal(row.points[2].offset,500);assert.equal(elapsed(row.duration),'1.0 s');
  assert.doesNotMatch(JSON.stringify(row),/secret-/);
  events.at(-1).occurredAt=100;
  assert.equal(traceTurns(events)[0].duration,-1);
  for(const e of events)delete e.occurredAt;
  assert.equal(elapsed(traceTurns(events)[0].duration),'耗时未知');
});

test('有工具动作的回复不开放重提，不能覆盖运行中的审批或当前草稿',async t=>{
  const {Workspace}=context(t);
  const w=new Workspace();await w.open({});
  w.chat.draft='提取待办：确认时间';const task=w.send();
  await until(()=>w.chat.awaiting);
  assert.equal(w.prepareQuestion(w.chat.feed.getData(0).id,false),false);
  w.respond(w.chat.awaiting,true,w.chat.proposed);await task;
  const answer=Array.from({length:w.chat.feed.totalCount()},(_,i)=>w.chat.feed.getData(i)).find(r=>r.kind==='answer');
  assert.equal(answer.reusable,false);
  assert.equal(w.prepareQuestion(answer.id,true),false);
  assert.equal(w.chat.draft,'');
  assert.ok(w.trace()[0].duration>=0);
  assert.ok(w.trace()[0].points.some(p=>p.detail==='save_todos'));
  w.dispose();
});

test('读取已保存的模型过程中输入文字会停止切换，保留新草稿',async t=>{
  const {Workspace}=context(t);const w=new Workspace();await w.open({});
  const session=w.chat.session;
  let finish;
  w.vault.route=()=>new Promise(resolve=>{finish=resolve});
  const pending=w.quickModel(true);
  w.chat.draft='保留这一句';
  finish({model:'test',provider:'openai',tools:false});await pending;
  assert.equal(w.chat.session,session);assert.equal(w.chat.draft,'保留这一句');
  assert.equal(w.chat.notice,'');
  await w.quickModel(false);
  assert.equal(w.chat.session,session);
  w.chat.draft='';await w.quickModel(false);
  assert.notEqual(w.chat.session,session);w.dispose();
});

test('运行保护演示可取消、可关闭、内存中的开关跨新会话生效，不覆盖草稿',async t=>{
  const {Workspace}=context(t);const desk=new Workspace();await desk.open({});
  desk.chat.draft='正在输入';assert.equal(desk.prepareDemo(false),false);
  assert.equal(desk.chat.draft,'正在输入');desk.chat.draft='';
  assert.ok(desk.prepareDemo(false));
  const work=desk.send();await until(()=>desk.waitingRetry);
  assert.match(desk.progress,/503/);
  desk.changeProtection(false,false);assert.ok(desk.retryRequests);
  desk.cancel();await work;
  assert.equal(desk.waitingRetry,false);
  assert.equal(desk.trace()[0].status,'已停止');
  desk.changeProtection(false,false);desk.select('');
  assert.equal(desk.retryRequests,false);
  assert.ok(desk.prepareDemo(false));await desk.send();
  assert.ok(desk.trace()[0].points.some(p=>p.detail.includes('未自动重试')));
  desk.chat.draft='整理笔记：事项';await desk.send();
  assert.ok(desk.prepareDemo(true));await desk.send();
  assert.ok(desk.trace()[0].points.some(p=>p.detail.includes('超限')));
  desk.changeProtection(true,true);
  assert.ok(desk.prepareDemo(true));await desk.send();
  const row=desk.trace()[0];assert.equal(row.status,'已完成');
  assert.ok(row.points.some(p=>/历史估算 .* → 0 Token/.test(p.detail)));
  const key=desk.chat.session;desk.dispose();
  const back=new Workspace();await back.open({});
  assert.equal(back.chat.session,key);assert.ok(back.trace()[0].points.some(p=>p.label==='上下文恢复'));
  assert.equal(back.waitingRetry,false);back.dispose();
});

test('工作台会话授权仅放行读操作，撤回、切换、禁用和后台均清除授权',async t=>{
  const {Workspace}=context(t);
  const w=new Workspace();
  await w.open({});
  t.after(()=>w.dispose());
  const s=w.chat.session;
  assert.equal(w.setPermission('sessionRead',s),false);
  w.changeDocument(s,'a.txt','hello');
  await w.enableFiles(true);
  assert.equal(w.setPermission('sessionRead','other'),false);
  assert.equal(w.setPermission('sessionRead',s),true);
  w.chat.draft='读取文件：a.txt';
  await w.send();
  assert.ok(w.trace()[0].points.some(p=>p.detail==='本会话已授权读取'));
  w.chat.draft='新建示例文件';
  const job=w.send();
  await until(()=>w.remoteReview);
  assert.equal(w.remoteReview.tool,'create_file');
  assert.equal(w.setPermission('readOnly',s),false);
  w.reviewRemote(w.remoteReview,false);
  await job;
  w.revokeReads();
  assert.equal(w.permission,'ask');
  w.chat.draft='列出文件';
  const next=w.send();
  await until(()=>w.remoteReview);
  assert.equal(w.remoteReview.tool,'list_files');
  w.reviewRemote(w.remoteReview,false);
  await next;
  assert.equal(w.setPermission('sessionRead',s),true);
  w.visible(false);
  w.visible(true);
  assert.equal(w.permission,'ask');
  assert.equal(w.setPermission('sessionRead',s),true);
  await w.enableFiles(false);
  assert.equal(w.permission,'ask');
  await w.enableFiles(true);
  assert.equal(w.setPermission('sessionRead',s),true);
  w.select('');
  assert.equal(w.permission,'ask');
  w.select(s);
  assert.equal(w.permission,'ask');
  assert.equal(w.setPermission('readOnly',s),true);
  w.select('');
  assert.equal(w.permission,'ask');
  w.select(s);
  assert.equal(w.permission,'readOnly');
});

test('工作站最近提交隔离会话与端点，重开后只恢复编号，不保存参数和令牌',async t=>{
  const {Workspace}=context(t);
  const w=new Workspace();
  const url='https://build.example.org/mcp';
  await w.open({});
  const s=w.chat.session;
  assert.throws(()=>w.rememberStation(s,url,'hcompass_test','{}'));
  assert.throws(()=>w.rememberStation('other',url,'hcompass_test','{"requestId":"test_001"}'));
  for(let i=0;i<12;i++)w.rememberStation(s,url,'hcompass_build',JSON.stringify({requestId:'test_000'+i,delaySeconds:2}));
  assert.equal(w.recentStation(url).length,10);
  assert.deepEqual(w.recentStation(url+'2'),[]);
  w.select('');
  assert.deepEqual(w.recentStation(url),[]);
  w.dispose();
  const next=new Workspace(); await next.open({});
  next.select(s);
  assert.deepEqual(next.recentStation(url)[0],{requestId:'test_00011',tool:'hcompass_build'});
  next.dispose();
});

test('工作站副本校验分页与全文摘要，过期、越界与空页均不能导入',async t=>{
  const {stationJob,stationFiles,stationText,textDigest}=context(t);
  const body='hello world';
  const data={name:'src/Release.ets',length:body.length,sha256:textDigest(body)};
  const [file]=stationFiles(JSON.stringify([data]));
  assert.throws(()=>stationFiles(JSON.stringify([data,data])));
  assert.throws(()=>stationFiles(JSON.stringify([{...data,name:'../src.ets'}])));
  assert.equal(await stationText(file,async offset=>JSON.stringify({offset,text:body.slice(offset,offset+3)}),textDigest),body);
  for(const reply of [{offset:0,text:''},{offset:2,text:'xx'},{offset:0,text:'a'.repeat(12)},{offset:0,text:'b'.repeat(11)},{changed:true}]) {
    await assert.rejects(stationText(file,async()=>JSON.stringify(reply),textDigest));
  }
  assert.deepEqual(stationJob('hcompass_test #5 running\nrequestId test_1234\nqueued 2026'),
    {requestId:'test_1234',jobId:5,state:'running'});
  assert.equal(stationJob('hcompass_test #5 running\nrequestId bad'),undefined);
});

test('工作站结果卡片显示变化警告，原始回执与本地化展示分开',t=>{
  const {stationJob,stationSummary}=context(t);
  const output='hcompass_build #1 passed\nrequestId test_1234\ngit '+'a'.repeat(40)+' dirty changed\n'+
    'harness_workbench-1.har 2000 bytes SHA256 '+'0'.repeat(64);
  const display=stationSummary(stationJob(output),output);
  assert.match(display,/无法核对文件版本/);
  assert.match(display,/2 KiB/);
  assert.doesNotMatch(display,/test_1234/);
});

test('运行中停止只允许人工确认并核对双编号，拒绝空参数和意外字段',t=>{
  const {validWorkstationArgs}=context(t);
  const args={jobId:3,requestId:'release_03'};
  assert.equal(validWorkstationArgs('hcompass_cancel',args),false);
  assert.equal(validWorkstationArgs('hcompass_cancel',args,true),true);
  assert.equal(validWorkstationArgs('hcompass_cancel',{jobId:null},true),false);
  assert.equal(validWorkstationArgs('hcompass_cancel',{...args,command:'x'},true),false);
  assert.equal(validWorkstationArgs('hcompass_workspace',{}),false);
  assert.equal(validWorkstationArgs('hcompass_result',{requestId:'release_03'},true),true);
});

test('项目工作站拒绝跨项目清单、错误日志游标和未授予模型的运行请求',t=>{
  const {parseStationManifest,stationChanges,outputPage,validWorkstationArgs}=context(t);
  const m={id:'app',commands:[{id:'check',title:'检查',publishOutput:true,timeoutMs:5000,variants:[{id:'debug',title:'调试'}]}],
    revision:'a'.repeat(64),files:[{name:'src/app.ets',sha256:'0'.repeat(64),length:1}]};
  const parse=entry=>parseStationManifest(JSON.stringify(entry),'app');
  assert.throws(()=>parse({...m,id:'other'}));
  assert.throws(()=>parse({...m,commands:[...m.commands,...m.commands]}));
  assert.throws(()=>parse({...m,files:[{...m.files[0],name:'../a.ets'}]}));
  assert.deepEqual(stationChanges(parse(m),parse({...m,files:[]})),['移除 · src/app.ets']);
  const args={command:'check',variant:'debug',revision:m.revision,requestId:'test_002'};
  assert.equal(validWorkstationArgs('hcompass_run',args),false);
  assert.equal(validWorkstationArgs('hcompass_run',args,true),true);
  const page={...args,offset:0,text:'ok',more:false,state:'passed',detail:'',jobId:1};
  assert.throws(()=>outputPage(JSON.stringify(page),'test_003',0));
  assert.throws(()=>outputPage(JSON.stringify(page),'test_002',1));
  assert.throws(()=>outputPage(JSON.stringify({...page,more:true,text:''}),'test_002',0));
});

test('项目工作站切换后拒收旧日志，按项目与会话恢复编号，清单变化后旧审批不能启动',async t=>{
  const {Workspace,ProjectStation}=context(t);
  const desk=new Workspace();await desk.open({});
  const station=new ProjectStation(desk);
  t.after(()=>{station.close();desk.dispose()});
  const project=id=>({url:'https://'+id+'.example.org/mcp',id,title:id,credential:async()=>id});
  let revision='a'.repeat(64),runs=0;
  const pending=Promise.withResolvers(),started=Promise.withResolvers();
  const transport={async exchange(req){
    const frame=JSON.parse(req.body),params=frame.params;
    if(!frame.id)return {status:202,body:''};
    const reply=result=>({status:200,body:JSON.stringify({id:frame.id,jsonrpc:'2.0',result})});
    if(frame.method==='initialize')return reply({capabilities:{tools:{}},protocolVersion:params.protocolVersion});
    if(frame.method==='tools/list')return reply({tools:['project','workspace','run','output','cancel'].map(key=>({name:'hcompass_'+key,inputSchema:{}}))});
    const result=value=>reply({content:[{type:'text',text:JSON.stringify(value)}]});
    if(params.name==='hcompass_project')return result({id:req.token,revision,files:[],
      commands:[{id:'check',title:'检查',publishOutput:true,timeoutMs:5000,variants:[{id:'debug',title:'调试'}]}]});
    const page={requestId:params.arguments.requestId,command:'check',variant:'debug',jobId:1,state:'running',text:'first',detail:'',offset:0,more:false};
    if(params.name==='hcompass_run'){runs++;return result(page)}
    started.resolve();await pending.promise;
    return result({...page,offset:5,text:'late',state:'passed'});
  }};
  await station.connect(project('app'),transport);
  const previous=station.catalog;
  const preview=m=>station.previewRun(m.commands[0],m.commands[0].variants[0]);
  const stale=preview(previous);
  assert.ok(stale);
  revision='b'.repeat(64);
  await station.refresh();
  await station.start(stale);assert.equal(runs,0);
  const oldConnection=preview(station.catalog);
  assert.ok(oldConnection);
  await station.connect(project('app'),transport);
  await station.start(oldConnection);assert.equal(runs,0);
  const token=preview(station.catalog);
  await station.start(token);
  await station.start(token);
  assert.equal(runs,1);
  assert.equal(station.output,'first');
  const request=station.page.requestId;
  const reading=station.poll();await started.promise;
  await station.connect(project('desk'),transport);
  pending.resolve();await reading;
  assert.equal(station.catalog.id,'desk');
  assert.equal(station.output,'');
  assert.deepEqual(station.recent,[]);
  await station.connect(project('app'),transport);
  assert.equal(station.recent[0].requestId,request);
  assert.equal(station.recent[0].command,'check');
  assert.equal(station.title('check','debug'),'检查 · 调试');
  const log='x'.repeat(3999)+'🐳'+'b'.repeat(4000);
  station.output=log;
  let copy='';
  for(let i=0;i<station.logCount();i++){
    station.logIndex=i;
    assert.ok(station.logText().isWellFormed());copy+=station.logText();
  }
  assert.equal(copy,log);
  assert.equal(runs,1);
});

test('项目工作站代码定位与复查仅接受授权文件，保留换行和摘要，禁止通用 MCP 调用',t=>{
  const {languageReport,reviseSource,validWorkstationArgs}=context(t);
  const revision='a'.repeat(64),name='src/a.ets';
  const point={name,line:2,column:1,code:2322,label:'type'};
  const catalog={revision,files:[{name}]};
  const report={revision,items:[point],action:'diagnostics',total:1,digest:''};
  const parse=value=>languageReport(JSON.stringify(value),catalog,'diagnostics','');
  assert.equal(parse(report).items[0].line,2);
  for(const bad of [{name:'other.ts'},{line:0},{column:65538},{label:'\u202e'},{code:-1}])
    assert.throws(()=>parse({...report,items:[{...point,...bad}]}));
  assert.throws(()=>parse({...report,revision:'b'.repeat(64)}));
  assert.throws(()=>parse({...report,digest:'unverified'}));
  assert.equal(reviseSource('a\r\nb\nc',2,'ok'),'a\r\nok\nc');
  assert.throws(()=>reviseSource('a',1,'b\nc'));
  assert.equal(validWorkstationArgs('hcompass_language',{action:'diagnostics',revision}),false);
});

test('语言服务复查通过后仍需确认导入，工作站变化使旧候选失效',async t=>{
  const {Workspace,ProjectStation,textDigest}=context(t);
  const desk=new Workspace();await desk.open({});
  const station=new ProjectStation(desk);
  t.after(()=>{station.close();desk.dispose()});
  const name='src/view.ts',body='const v: number = "a";\n',replacement='const v: string = "a";';
  let revision='a'.repeat(64);
  const item={name,line:1,column:7,code:2322,label:'type'};
  const transport={async exchange(req){
    const frame=JSON.parse(req.body),params=frame.params;
    if(!frame.id)return {status:202,body:''};
    const reply=result=>({status:200,body:JSON.stringify({id:frame.id,jsonrpc:'2.0',result})});
    if(frame.method==='initialize')return reply({capabilities:{tools:{}},protocolVersion:params.protocolVersion});
    if(frame.method==='tools/list')return reply({tools:['project','workspace','run','output','cancel','language'].map(key=>({name:'hcompass_'+key,inputSchema:{}}))});
    const result=value=>reply({content:[{type:'text',text:JSON.stringify(value)}]});
    if(params.name==='hcompass_project')return result({id:'app',revision,renamePreview:true,files:[{name,length:body.length,sha256:textDigest(body)}],
      commands:[{id:'check',title:'检查',publishOutput:false,timeoutMs:5000,variants:[{id:'debug',title:'调试'}]}]});
    if(params.name==='hcompass_workspace')return result({offset:0,text:body});
    assert.equal(params.name,'hcompass_language');
    const {action}=params.arguments;
    if(action==='rename'){
      assert.equal(params.arguments.replacement,'next');
      return result({revision,action,total:1,items:[{...item,code:0,label:'v → next'}],digest:''});
    }
    if(action==='preview'){
      assert.equal(params.arguments.replacement,replacement);
      return result({revision,action,total:0,items:[],digest:textDigest(replacement+'\n')});
    }
    return result({revision,action,total:1,items:[item],digest:''});
  }};
  await station.connect({id:'app',title:'项目',url:'https://app.example.org/mcp',credential:async()=>'app'},transport);
  const repair=async()=>{
    await station.inspect('diagnostics');
    await station.locate(station.report.items[0]);
    station.jump({...item,line:5});
    assert.equal(station.point.line,1);
    await station.inspect('rename',1,7,'next');
    assert.equal(station.report.items[0].label,'v → next');assert.equal(station.candidate,'');
    await station.inspect('preview',1,7,replacement);
    assert.equal(station.candidate,replacement+'\n');
    assert.equal(desk.names.includes(name),false);
  };
  await repair();
  revision='b'.repeat(64);
  await station.saveCandidate();
  assert.equal(desk.names.includes(name),false);
  await repair();
  await station.saveCandidate();
  assert.equal(desk.readDocument(name),replacement+'\n');
});

test('终端凭证只归原会话和项目，重连不重放输入，旧确认和乱序回执失效',async t=>{
  const {Workspace,ProjectStation,terminalFrame,validWorkstationArgs}=context(t);
  const desk=new Workspace();await desk.open({});
  const session=desk.chat.session;
  const station=new ProjectStation(desk);
  t.after(()=>{station.close();desk.dispose()});
  const id=require('node:crypto').randomUUID(),revision='a'.repeat(64);
  let owner='',seq=0,writes=0;
  const frame={id,state:'ready',reason:'',exitCode:null,from:0,text:'ok',sequence:0,more:false};
  for(const wrong of [{from:-1},{id:'unknown'},{state:'shell'},{sequence:-1},{text:'\x1b[44m'}])
    assert.throws(()=>terminalFrame(JSON.stringify({...frame,...wrong}),id,0));
  assert.equal(validWorkstationArgs('hcompass_terminal',{action:'read'}),false);
  const project=key=>({id:key,title:key,url:'https://'+key+'.example.org/mcp',credential:async()=>key});
  const transport={async exchange(req){
    const frameIn=JSON.parse(req.body),params=frameIn.params;
    if(!frameIn.id)return {status:202,body:''};
    const reply=result=>({status:200,body:JSON.stringify({id:frameIn.id,jsonrpc:'2.0',result})});
    if(frameIn.method==='initialize')return reply({capabilities:{tools:{}},protocolVersion:params.protocolVersion});
    if(frameIn.method==='tools/list')return reply({tools:['project','workspace','run','output','cancel','terminal'].map(key=>({name:'hcompass_'+key,inputSchema:{}}))});
    const result=value=>reply({content:[{type:'text',text:JSON.stringify(value)}]});
    if(params.name==='hcompass_project')return result({id:req.token,revision,files:[],
      commands:[{id:'check',title:'检查',publishOutput:false,timeoutMs:5000,variants:[{id:'debug',title:'调试'}]}],
      terminal:{title:'终端',inputs:['run'],idleSeconds:60,lifetimeSeconds:120}});
    const query=params.arguments;
    if(query.action==='open')owner=query.owner;
    assert.equal(query.owner,owner);
    if(query.action==='send'){
      writes++;seq++;
      assert.equal(query.sequence,seq);
      assert.equal(query.text,'run');
    }
    return result({...frame,from:query.offset,text:query.offset?'':'ok',sequence:seq});
  }};
  await station.connect(project('app'),transport);
  await station.control('open','',revision);
  assert.ok(owner);
  await station.control('send','no',id+'/0');
  await station.control('send','run',id+'/0');
  await station.control('send','run',id+'/0');
  assert.equal(writes,1);
  await station.connect(project('desk'),transport);
  assert.equal(station.terminalOwner,'');
  desk.select('');
  await station.connect(project('app'),transport);
  assert.equal(station.terminalOwner,'');
  desk.select(session);
  await station.connect(project('app'),transport);
  assert.equal(station.terminalOwner,owner);
  await station.control('read');
  assert.equal(station.terminalText,'ok');
  assert.equal(station.terminal.sequence,1);
  assert.equal(writes,1);
});

test('工作站执行策略可选，拒绝未知权限及越界预算',t=>{
  const {parseStationManifest}=context(t);
  const manifest={id:'app',commands:[{id:'check',title:'检查',publishOutput:true,timeoutMs:5000,variants:[{id:'one',title:'一次'}]}],
    revision:'a'.repeat(64),files:[]};
  const parse=isolation=>parseStationManifest(JSON.stringify({...manifest,isolation}),'app');
  const valid={mode:'read-only',memoryMiB:256,cpuSeconds:20};
  assert.equal(parse().isolation,undefined);
  assert.deepEqual(parse(valid).isolation,valid);
  for(const bad of [{mode:'all'},{memoryMiB:1},{cpuSeconds:0},{cpuSeconds:2.5}]){
    assert.throws(()=>parse({...valid,...bad}));
  }
});

async function codeFixture(t, local=false) {
  const {Workspace,ProjectStation,textDigest}=context(t);
  const desk=new Workspace();await desk.open({});
  const seen=[],calls=[],queue=[];
  if(!local)await desk.connect({stream:async req=>{
    seen.push(structuredClone({messages:req.messages,tools:req.tools}));
    if(hooks.suggest)return hooks.suggest(req);
    return queue.shift()??finish();
  }},'test',false,route);
  const station=new ProjectStation(desk);
  t.after(()=>{station.close();desk.dispose()});
  const name='src/view.ts',body='const v: number = "private-line";\n// unrelated-source\n';
  let revision='a'.repeat(64);
  const item={name,line:1,column:7,code:2322,label:'type'};
  const hooks={};
  const transport={async exchange(req){
    const frame=JSON.parse(req.body),params=frame.params;
    if(!frame.id)return {status:202,body:''};
    const reply=result=>({status:200,body:JSON.stringify({id:frame.id,jsonrpc:'2.0',result})});
    if(frame.method==='initialize')return reply({capabilities:{tools:{}},protocolVersion:params.protocolVersion});
    if(frame.method==='tools/list')return reply({tools:['project','workspace','run','output','cancel','language','delivery','cases'].map(key=>({name:'hcompass_'+key,inputSchema:{}}))});
    calls.push(params);
    const result=value=>reply({content:[{type:'text',text:JSON.stringify(value)}]});
    if(params.name==='hcompass_cases')return result(hooks.cases);
    if(params.name==='hcompass_delivery')return reply({content:[{type:'text',text:params.arguments.action==='submit'?
      'staged '+params.arguments.changeId:hooks.receipt}]});
    if(params.name==='hcompass_project')return result({id:'app',revision,review:hooks.review,verification:hooks.verification,trace:hooks.trace,caseRepair:hooks.caseRepair,batchPreview:hooks.files?true:undefined,
      files:Object.entries(hooks.files??{[name]:body}).map(([name,text])=>({name,length:text.length,sha256:textDigest(text)})),
      commands:[{id:'check',title:'检查',publishOutput:false,timeoutMs:5000,variants:[{id:'debug',title:'调试'}]}]});
    if(params.name==='hcompass_workspace')return result({offset:0,text:hooks.files?.[params.arguments.name]??body});
    assert.equal(params.name,'hcompass_language');
    const {action}=params.arguments;
    const report={revision,action,total:1,items:[item],digest:''};
    if(action==='preview'){
      const replacement=params.arguments.replacement;
      report.digest=textDigest(replacement+'\n// unrelated-source\n');
      if(replacement===correctedLine){report.items=[];report.total=0}
    }
    await hooks.after?.(report,params.arguments);
    return result(report);
  }};
  const project={id:'app',title:'项目',url:'https://app.example.org/mcp',credential:async()=>'test-key'};
  await station.connect(project,transport);
  const ask=async (...ops)=>{
    queue.push(...ops.map((args,i)=>proposal('query-'+i,'lsp',args)),finish());
    seen.length=0;
    desk.chat.draft='分析工作站代码';await desk.send();
  };
  return {desk,station,calls,seen,ask,revision,name,project,transport,hooks,textDigest,change:()=>{revision='b'.repeat(64)}};
}

test('工作站 lsp 仅在前台显式授权后注册，诊断和四种导航不附带源码',async t=>{
  const {desk,station,calls,seen,ask,revision,name}=await codeFixture(t);
  await ask();assert.ok(!seen[0].tools.some(x=>x.name==='lsp'));
  assert.ok(await station.grantCode(revision,false));
  station.close();
  const ops=['goToDefinition','findReferences','goToImplementation','hover'];
  await ask({operation:'diagnostics'},...ops.map(operation=>({operation,file_path:name,line:1,character:7})));
  assert.equal(seen.length,6);
  assert.deepEqual(calls.filter(c=>c.name==='hcompass_language').map(c=>c.arguments.action),
    ['diagnostics','definition','references','implementation','hover']);
  assert.ok(!calls.some(c=>c.name==='hcompass_workspace'));
  assert.doesNotMatch(JSON.stringify(seen),/private-line|test-key|app\.example/);
  assert.equal(JSON.parse(seen[1].messages.at(-1).content).items[0].character,7);
  assert.equal(desk.chat.feed.items.filter(l=>l.text==='已查询工作站代码').length,5);
  desk.visible(false);desk.visible(true);assert.equal(desk.codeAccess,'');
  await ask();assert.ok(!seen[0].tools.some(x=>x.name==='lsp'));
});

test('仅明确同意才取诊断行，越权参数、只读模式、换会话与换模型不能复用授权',async t=>{
  const {desk,station,seen,ask,revision,name,project,transport}=await codeFixture(t);
  assert.ok(desk.setPermission('readOnly',desk.chat.session));
  assert.equal(await station.grantCode(revision,true),false);
  assert.ok(desk.setPermission('ask',desk.chat.session));
  assert.ok(await station.grantCode(revision,true));
  const tool=desk.codeTool;
  const hover={operation:'hover',file_path:name,line:1,character:7};
  for(const bad of [{operation:'preview'},{operation:'diagnostics',source:true},{...hover,file_path:'../x.ts'},
    {...hover,line:0},{...hover,character:1.5},{...hover,replacement:'oops'}])assert.throws(()=>tool.prepare(JSON.stringify(bad)));
  await ask({operation:'diagnostics'},hover);
  assert.match(JSON.parse(seen[1].messages.at(-1).content).items[0].source,/private-line/);
  assert.doesNotMatch(seen[2].messages.at(-1).content,/private-line/);
  desk.select('');assert.equal(desk.codeAccess,'');
  assert.ok(tool.closed);
  await station.connect(project,transport);
  assert.ok(await station.grantCode(revision,false));
  await desk.connect({stream:async()=>finish()},'next',false,{...route,model:'other'});
  assert.equal(desk.codeAccess,'');
});

test('查询前后版本冲突或途中撤销时不向模型交付旧结果',async t=>{
  for(const when of ['before','after','cancel']){
    const {desk,station,calls,seen,ask,revision,hooks,change}=await codeFixture(t);
    assert.ok(await station.grantCode(revision,false));
    if(when==='before')change();
    else hooks.after=when==='after'?change:()=>desk.revokeCode();
    await ask({operation:'diagnostics'});
    assert.equal(desk.codeAccess,'');
    assert.doesNotMatch(JSON.stringify(seen),/view\.ts|2322/);
    assert.equal(calls.filter(c=>c.name==='hcompass_language').length,when==='before'?0:1);
    assert.ok(!desk.unresolved);
  }
});

test('工作站手动刷新会撤销旧授权，离线演示也使用真实诊断工具',async t=>{
  const {desk,station,ask,revision,change}=await codeFixture(t,true);
  assert.ok(await station.grantCode(revision,false));
  await ask();assert.match(desk.lastAnswer,/TS2322/);
  change();await station.refresh();assert.equal(desk.codeAccess,'');
  assert.equal(await station.grantCode(revision,true),false);
});

test('代码授权限定项目和操作，命中行有上限，失效后重新授权不会继承旧开关',async t=>{
  const {desk,station,ask,revision,seen,hooks,project,transport,calls}=await codeFixture(t);
  assert.ok(await station.grantCode(revision,true));
  hooks.after=report=>{
    report.total=5;
    report.items=Array.from({length:5},(_,i)=>({...report.items[0],column:i+1}));
  };
  await ask({operation:'diagnostics'});
  const report=JSON.parse(seen[1].messages.at(-1).content);
  assert.equal(report.items.length,5);
  assert.equal(report.items.filter(x=>x.source).length,3);
  assert.equal(calls.filter(p=>p.name==='hcompass_workspace').length,1);
  await station.connect({...project,url:'https://second.example.org/mcp'},transport);
  assert.equal(desk.codeAccess,'');
  assert.ok(await station.grantCode(revision,false));
  await ask({operation:'diagnostics'});
  assert.doesNotMatch(JSON.stringify(seen[1].messages),/private-line/);
  assert.ok(desk.setPermission('readOnly',desk.chat.session));
  assert.equal(desk.codeAccess,'');
  assert.ok(calls.every(c=>['hcompass_project','hcompass_language','hcompass_workspace'].includes(c.name)));
});

const correctedLine='const v: string = "private-line";';
function lineReply(replacement=correctedLine){
  return {text:JSON.stringify({replacement,reason:'修正接收类型'}),calls:[]};
}
async function lineFixture(t){
  const f=await codeFixture(t);
  await f.station.inspect('diagnostics');
  await f.station.locate(f.station.report.items[0]);
  f.station.reviewLine();
  assert.ok(f.station.lineApproval);
  return f;
}

test('从会话诊断重开工作站，单行修复只发送核对过的一行，复查后单独确认导入',async t=>{
  const {desk,station,ask,revision,project,transport,hooks,seen,calls,name}=await codeFixture(t);
  assert.ok(await station.grantCode(revision,false));
  station.close();await ask({operation:'diagnostics'});
  assert.equal(desk.codeIssues,1);
  await station.reopenDiagnostics([{...project,url:'https://different.example.org/mcp'}],transport);
  assert.equal(station.point,undefined);
  await station.reopenDiagnostics([project],transport);
  assert.equal(station.point.code,2322);
  seen.length=0;station.reviewLine();
  assert.equal(seen.length,0);
  hooks.suggest=()=>lineReply();
  const approval=station.lineApproval;
  await station.requestLine({...approval});
  assert.equal(seen.length,0);
  await station.requestLine(approval);
  assert.equal(station.lineFix.replacement,correctedLine);
  await station.requestLine(approval);
  assert.equal(seen.length,1);
  assert.deepEqual(seen[0].tools,[]);
  assert.equal(seen[0].messages.length,1);
  const prompt=seen[0].messages[0].content;
  assert.deepEqual(JSON.parse(prompt.split('\n').at(-1)),approval.input);
  assert.doesNotMatch(prompt,/test-key|app\.example|分析工作站代码|unrelated-source/);
  assert.equal(station.candidate,'');
  assert.equal(calls.some(c=>c.arguments.action==='preview'),false);
  await station.saveCandidate();assert.deepEqual(desk.names,[]);
  await station.inspect('preview',1,7,correctedLine);
  assert.equal(station.report.total,0);assert.deepEqual(desk.names,[]);
  await station.saveCandidate();
  assert.equal(desk.readDocument(name),correctedLine+'\n// unrelated-source\n');
  assert.equal(station.lineFix,undefined);
  assert.ok(calls.every(p=>['hcompass_language','hcompass_workspace','hcompass_project'].includes(p.name)));
});

test('单行建议拒绝多行、隐藏控制符、跳过检查、额外字段、工具调用与无变化回复',async t=>{
  const {station,hooks}=await lineFixture(t);
  for(const bad of [lineReply('a\nb'),lineReply('a\u202eb'),lineReply('// @ts-ignore'),lineReply('a'.repeat(513)),
    lineReply(station.lineApproval.input.current),lineReply(''),{...lineReply(),calls:[{name:'run'}]},
    {text:'{"replacement":"abc","reason":"x","name":"else.ts"}',calls:[]},{text:'not json',calls:[]}]){
    station.reviewLine();hooks.suggest=()=>bad;await station.requestLine(station.lineApproval);
    assert.equal(station.lineFix,undefined);assert.equal(station.candidate,'');
    assert.ok(station.point);assert.match(station.notice,/有效/);
  }
});

test('生成前、生成中、复查前和导入前版本变化均阻止使用旧建议',async t=>{
  for(const when of ['before','during','preview','import']){
    const {desk,station,hooks,change,seen,calls}=await lineFixture(t);
    if(when==='before')change();
    hooks.suggest=()=>{if(when==='during')change();return lineReply()};
    await station.requestLine(station.lineApproval);
    assert.equal(seen.length,when==='before'?0:1);
    if(when==='preview'||when==='import'){
      assert.ok(station.lineFix);
      if(when==='preview')change();
      await station.inspect('preview',1,7,correctedLine);
      if(when==='import'){assert.ok(station.candidate);change();await station.saveCandidate()}
    }
    assert.equal(calls.some(c=>c.arguments.action==='preview'),when==='import');
    assert.equal(station.candidate,'');assert.equal(station.lineFix,undefined);
    assert.deepEqual(desk.names,[]);
  }
});

test('撤销、切后台或关闭页面后丢弃迟到的单行建议，切换模型使同意失效',async t=>{
  for(const when of ['cancel','hide','close','model']){
    const {desk,station,hooks,seen}=await lineFixture(t);
    let reply;
    hooks.suggest=()=>new Promise(resolve=>{reply=resolve});
    if(when==='model'){
      await desk.connect({stream:async()=>lineReply()},'new',false,{...route,model:'other'});
      await station.requestLine(station.lineApproval);
      assert.equal(seen.length,0);
    }else{
      const pending=station.requestLine(station.lineApproval);
      await until(()=>!!reply);
      if(when==='cancel')station.discardLine();
      if(when==='hide')desk.visible(false);
      if(when==='close')station.close();
      await pending;reply(lineReply());
    }
    assert.equal(station.lineFix,undefined);assert.equal(desk.chat.running,false);
    assert.equal(station.generating,false);assert.equal(station.busy,false);
  }
});

test('复查仍有诊断、放弃建议或同名文件已存在时不覆盖会话副本',async t=>{
  const {desk,station,hooks,name}=await lineFixture(t);
  hooks.suggest=()=>lineReply();
  await station.requestLine(station.lineApproval);
  await station.inspect('preview',1,7,'const v: boolean = "x";');
  assert.equal(station.report,undefined);
  station.discardLine();
  await station.inspect('preview',1,7,'const v: boolean = "x";');
  assert.equal(station.report.total,1);assert.equal(station.candidate,'');
  await station.inspect('preview',1,7,correctedLine);
  assert.ok(station.candidate);station.discardLine();
  await station.saveCandidate();assert.deepEqual(desk.names,[]);
  desk.importProject(desk.chat.session,[{name,text:'keep'}]);
  await station.inspect('preview',1,7,correctedLine);
  await station.saveCandidate();assert.equal(desk.readDocument(name),'keep');
  assert.match(station.notice,/同名/);
});

test('多条诊断由用户定位，替换已确认的请求内容会阻止发送，撤权清空入口',async t=>{
  const {desk,station,ask,revision,project,transport,hooks,seen,calls}=await codeFixture(t);
  assert.ok(await station.grantCode(revision,false));
  hooks.after=report=>{report.items.push({...report.items[0],column:3});report.total=2};
  await ask({operation:'diagnostics'});
  assert.equal(desk.codeIssues,2);
  await station.reopenDiagnostics([project],transport);
  assert.equal(station.report.total,2);assert.equal(station.point,undefined);
  assert.equal(calls.some(p=>p.name==='hcompass_workspace'),false);
  await station.locate(station.report.items[1]);
  station.reviewLine();assert.equal(station.lineApproval.input.column,3);
  station.lineApproval.input.current='other';
  seen.length=0;await station.requestLine(station.lineApproval);
  assert.equal(seen.length,0);assert.equal(station.lineFix,undefined);
  desk.revokeCode();assert.equal(desk.codeIssues,0);
});

async function groupFixture(t){
  const f=await codeFixture(t);
  const {station,hooks,project,transport,name}=f;
  const other='src/b.ets';
  hooks.files={[name]:'const a: number = "a";\r\n// never-share\r\nconst c: number = "c";\r\n',
    [other]:'const b: boolean = "b";\n'};
  const points=[[name,1],[other,1],[name,3],[name,1]].map(([name,line],i)=>({name,line,column:i+1,code:2322,label:'type'+i}));
  const reply={fixes:['a','b','c'].map((v,i)=>({index:i+1,replacement:'const '+v+': string = "'+v+'";',reason:'类型'}))};
  hooks.suggest=()=>({calls:[],text:JSON.stringify(reply)});
  hooks.after=(report,args)=>{
    if(args.action==='diagnostics'){report.total=points.length;report.items=points}
    if(args.action==='previewBatch'){
      const next={};
      for(const row of args.edits){
        const lines=(next[row.name]??hooks.files[row.name]).split(/(\r\n|\r|\n)/);
        lines[2*row.line-2]=row.replacement;
        next[row.name]=lines.join('');
      }
      report.digest=hooks.invalid?'wrong':f.textDigest(JSON.stringify(Object.entries(next).map(([file,body])=>[file,f.textDigest(body)])));
      report.total=hooks.failed?1:0;report.items=hooks.failed?[points[0]]:[];
    }
  };
  await station.connect(project,transport);
  await station.inspect('diagnostics');
  const prepare=async()=>{await station.prepareGroup(station.report,[0,1,2]);return station.group};
  const generate=async()=>{const group=await prepare();await station.requestGroup(group);return group};
  return {...f,reply,prepare,generate,other};
}

test('联合修复按选择核对，单次发送三行，整组复查后保留两种换行并导入两个副本',async t=>{
  const {desk,station,seen,calls,name,other,prepare}=await groupFixture(t);
  await station.prepareGroup(station.report,[0,3]);assert.equal(station.group,undefined);
  await station.prepareGroup(station.report,[0,99]);assert.equal(station.group,undefined);
  const group=await prepare();
  assert.equal(group.count,2);
  assert.equal(calls.filter(c=>c.name==='hcompass_workspace').length,2);
  assert.equal(seen.length,0);
  await station.requestGroup(group);
  assert.equal(group.fixes.length,3);
  assert.equal(seen.length,1);assert.deepEqual(seen[0].tools,[]);
  assert.equal(seen[0].messages.length,1);
  assert.doesNotMatch(JSON.stringify(seen[0]),/never-share|type3|test-key|example\.org/);
  assert.deepEqual(JSON.parse(seen[0].messages[0].content.split('\n').at(-1)),group.inputs);
  await station.saveGroup(group);assert.deepEqual(desk.names,[]);
  await station.previewGroup(group);
  assert.equal(calls.filter(c=>c.arguments.action==='previewBatch').length,1);
  assert.equal(group.preview.total,0);assert.deepEqual(desk.names,[]);
  await station.saveGroup(group);
  assert.equal(desk.readDocument(name),'const a: string = "a";\r\n// never-share\r\nconst c: string = "c";\r\n');
  assert.equal(desk.readDocument(other),'const b: string = "b";\n');
  assert.equal(station.group,undefined);
});

test('联合导入遇到第二个文件同名或只剩一个名额，事务回滚第一个文件',async t=>{
  for(const collision of [true,false]){
    const {station,generate,desk,other,name}=await groupFixture(t);
    const group=await generate();
    await station.previewGroup(group);
    const before=collision?[{name:other,text:'original'}]:Array.from({length:19},(_,i)=>({name:'doc'+i+'.md',text:'keep'}));
    desk.importProject(desk.chat.session,before);
    await station.saveGroup(group);
    assert.match(station.notice,/整组未导入/);
    assert.equal(desk.names.includes(name),false);
    assert.equal(desk.readDocument(name),'');
    assert.equal(desk.names.length,before.length);
    if(collision)assert.equal(desk.readDocument(other),'original');
  }
});

test('不完整、错序、越权或带调用的联合建议整组拒绝，确认后改写原文不发送',async t=>{
  const {station,prepare,hooks,reply,seen}=await groupFixture(t);
  const group=await prepare();
  const [a,b,c]=reply.fixes;
  for(const fixes of [[a,b],[a,c,b],[a,b,b],[a,b,{...c,name:'new.ts'}],[a,b,{...c,replacement:'x\ny'}]]){
    hooks.suggest=()=>({calls:[],text:JSON.stringify({fixes})});
    await station.requestGroup(group);assert.deepEqual(group.fixes,[]);
  }
  hooks.suggest=()=>({calls:[{name:'run'}],text:JSON.stringify(reply)});
  await station.requestGroup(group);assert.deepEqual(group.fixes,[]);
  seen.length=0;group.inputs[0].current='other';
  await station.requestGroup(group);assert.equal(seen.length,0);
});

test('联合复查仍有错误、摘要不符或编辑过的建议不能沿用先前确认',async t=>{
  const {station,generate,desk,hooks}=await groupFixture(t);
  const group=await generate();hooks.failed=true;
  await station.previewGroup(group);assert.equal(group.preview.total,1);
  await station.saveGroup(group);assert.deepEqual(desk.names,[]);
  hooks.failed=false;hooks.invalid=true;
  await station.previewGroup(group);assert.equal(group.preview,undefined);
  hooks.invalid=false;await station.previewGroup(group);assert.equal(group.preview.total,0);
  group.replace(0,'const a = "a";');assert.equal(group.preview,undefined);
  await station.saveGroup(group);assert.deepEqual(desk.names,[]);
  await station.previewGroup(group);group.fixes[1].replacement='const b = "b";';
  await station.saveGroup(group);assert.deepEqual(desk.names,[]);assert.equal(group.preview,undefined);
});

test('联合修复生成中撤销、回到后台或换版本时不保留过期方案',async t=>{
  for(const when of ['discard','hide','during','save']){
    const {station,desk,hooks,prepare,change,reply}=await groupFixture(t);
    const group=await prepare();
    if(when==='save'){
      await station.requestGroup(group);await station.previewGroup(group);change();await station.saveGroup(group);
    }else{
      let respond;
      hooks.suggest=()=>new Promise(ok=>{respond=ok});
      const pending=station.requestGroup(group);await until(()=>!!respond);
      if(when==='discard')station.discardGroup();
      else if(when==='hide')desk.visible(false);
      else change();
      respond({text:JSON.stringify(reply),calls:[]});await pending;
      assert.equal(group.fixes.length,0);
    }
    assert.equal(station.group,undefined);assert.deepEqual(desk.names,[]);
    assert.equal(desk.chat.running,false);assert.equal(station.busy,false);
  }
});

test('双文件离线示例按所选顺序给出建议，旧工作站没有联合入口',async t=>{
  const {station,project,transport,hooks}=await codeFixture(t,true);
  await station.inspect('diagnostics');
  await station.prepareGroup(station.report,[0,1]);
  assert.equal(station.group,undefined);
  hooks.files={'src/config.ts':"export const release: number = '2.1';\n",
    'src/Release.ets':"import { release } from './config';\nexport const version: boolean = release;\n"};
  hooks.after=report=>{
    report.items=Object.keys(hooks.files).map((name,i)=>({name,line:i+1,column:14,code:2322,label:'type'}));
    report.total=2;
  };
  await station.connect(project,transport);await station.inspect('diagnostics');
  await station.prepareGroup(station.report,[1,0]);
  const group=station.group;
  await station.requestGroup(group);
  assert.deepEqual(group.fixes.map(x=>x.replacement),['export const version: string = release;', "export const release: string = '2.1';"]);
});

async function deliveryFixture(t){
  const f=await groupFixture(t);
  const {station,project,transport,hooks,generate,name,other}=f;
  hooks.review={head:'f'.repeat(40),files:[name,other]};
  await station.connect(project,transport);
  await station.inspect('diagnostics');
  const group=await generate();
  await station.previewGroup(group);await station.saveGroup(group);
  const item=station.delivery;assert.ok(item);
  return {...f,item};
}

test('复查导入保留原始基线与多行差异，重连后人工确认才会向当前项目暂存',async t=>{
  const {station,item,project,transport,calls,textDigest,hooks,desk}=await deliveryFixture(t);
  const raw=station.exportDelivery(item);
  assert.equal(textDigest(raw),item.id);
  assert.ok(item.change.files[0].oldText.includes('never-share'));
  for(const file of item.change.files){
    const base=hooks.files[file.name];
    assert.equal(file.baseSha256,textDigest(base));
    assert.equal(file.resultSha256,textDigest(desk.readDocument(file.name)));
    assert.equal(base.replace(file.oldText,()=>file.newText),desk.readDocument(file.name));
  }
  await station.connect({...project,url:'https://other.example.org/mcp'},transport);
  assert.equal(station.delivery,undefined);
  await station.connect(project,transport);
  assert.deepEqual(station.delivery,item);
  await station.deliver(item,true);
  assert.ok(!calls.some(c=>c.name==='hcompass_delivery'));
  await station.deliver(station.delivery,true);
  assert.match(station.deliveryStatus,/已暂存/);
  const req=calls.at(-1).arguments;
  assert.equal(req.changeId,item.id);assert.deepEqual(JSON.parse(req.change),item.change);
  assert.equal(req.head,hooks.review.head);
  assert.ok(!context(t).validWorkstationArgs('hcompass_delivery',req,true));
});

test('回执按版本、变更集 ID 和文件摘要逐项核对，支持人工拒绝和只测未构建状态',async t=>{
  const {station,hooks,item,calls}=await deliveryFixture(t);
  const lines=['review '+item.id+' passed','head '+item.head,'ended 2026-06-30T12:00:00.000Z','mode test',
    '# tests 2, # pass 2, # fail 0, # skipped 0',...item.change.files.map(f=>'file '+f.resultSha256+' '+f.name)];
  const check=async(raw,pattern)=>{
    hooks.receipt=raw;await station.deliver(item,false);assert.match(station.deliveryStatus,pattern);
    assert.ok(!('change' in calls.at(-1).arguments));
  };
  await check(lines.join('\n'),/仅测试通过/);
  await check('review '+item.id+' rejected\nhead '+item.head,/已拒绝/);
  for(const needle of [item.id,item.head,item.change.files[1].resultSha256])
    await check(lines.join('\n').replace(needle,'0'.repeat(needle.length)),/不符/);
});

test('清单变化、会话切换、变更集被改或副本移除均阻止沿用旧的暂存确认',async t=>{
  for(const state of ['revision','session','edit','remove']){
    const {desk,station,item,calls,change,name}=await deliveryFixture(t);
    if(state==='revision')change();
    if(state==='session')desk.select('');
    if(state==='edit')item.change.files[0].newText='unexpected';
    if(state==='remove')desk.changeDocument(desk.chat.session,name);
    await station.deliver(item,true);
    assert.ok(!calls.some(c=>c.name==='hcompass_delivery'));
  }
});

test('单行导入也可导出独立变更集，未配置交付的项目不能发起暂存',async t=>{
  const {desk,station,hooks,calls}=await lineFixture(t);
  hooks.suggest=()=>lineReply();await station.requestLine(station.lineApproval);
  await station.inspect('preview',1,7,correctedLine);await station.saveCandidate();
  const item=station.delivery;
  assert.equal(JSON.parse(station.exportDelivery(item)).files.length,1);
  assert.match(station.deliveryBlock(item),/未开启/);
  await station.deliver(item,true);
  assert.ok(!calls.some(c=>c.name==='hcompass_delivery'));
  assert.equal(desk.lastPatch(),undefined);
});

test('项目验证摘要区分仅测试与构建，识别深层鸿蒙源码并拒绝矛盾回执',t=>{
  const {parseStationManifest,workstationRecord}=context(t);
  const head='1'.repeat(40),id='2'.repeat(64),name='core/model/src/main/ets/common/Id.ets';
  const ended='2026-12-01T00:00:00.000Z';
  const baseline={state:'passed',built:true,retried:false,passed:2,skipped:1,ended};
  const plan={head,id,title:'应用',kind:'hap',install:true,baseline};
  const parse=verification=>parseStationManifest(JSON.stringify({id:'app',revision:id,
    commands:[{id:'test',title:'测试',publishOutput:true,timeoutMs:1000,variants:[{id:'go',title:'运行'}]}],
    files:[{name,length:1,sha256:id}],review:{head,files:[name]},verification}),'app');
  assert.equal(parse(plan).verification.baseline.passed,2);
  for(const bad of [{id:'short'},{head:'a'.repeat(40)},{kind:'exe'},{kind:'',install:false},
    {baseline:{...baseline,passed:-1}},{baseline:{state:'failed',phase:'cmd',ended}}]){
    assert.throws(()=>parse({...plan,...bad}));
  }
  const receipt=['review '+id+' passed','head '+head,'ended '+ended,'mode test-build','pipeline '+id,
    '# tests 3, # pass 2, # fail 0, # skipped 1','hap 99 '+id+'.hap','file '+id+' '+name].join('\n');
  const read=raw=>workstationRecord('https://work.example.org/mcp',raw);
  assert.match(read(receipt).detail,/验证方案/);
  assert.equal(read(receipt.replace('.hap','.har')),undefined);
  assert.equal(read(receipt.replace('pipeline '+id+'\n','')),undefined);
});

test('相同 Git 版本复跑时刷新 Hypium 结果，定位失败行并显式加入草稿，不自动请求模型',async t=>{
  const {desk,station,seen,hooks,revision}=await codeFixture(t);
  const name='entry/src/test/Total.test.ets';
  hooks.files={[name]:'// unrelated\nexpect(total(2,3)).assertEqual(5);\n'};
  const ended='2026-12-01T00:00:00.000Z';
  const failure={passed:1,failed:1,skipped:0,index:2,kind:'assertion',source:{name,line:2,column:1}};
  hooks.verification={id:'b'.repeat(64),title:'用例',kind:'',install:false,head:'c'.repeat(40),
    runner:'local',baseline:{state:'failed',ended,phase:'test',failure}};
  await station.refresh();await station.locateFailure();
  assert.equal(station.point.line,2);
  desk.chat.draft='保留';
  assert.equal(await station.draftFailure(),false);
  assert.equal(desk.chat.draft,'保留');
  desk.chat.draft='';
  assert.equal(await station.draftFailure(),true);
  assert.match(desk.chat.draft,/用例 #2.*断言失败/);
  assert.match(desk.chat.draft,/assertEqual/);
  assert.doesNotMatch(desk.chat.draft,/unrelated/);
  desk.chat.draft='';
  hooks.verification.baseline={state:'passed',passed:2,skipped:0,built:false,retried:false,ended};
  assert.equal(await station.draftFailure(),false);
  assert.equal(station.catalog.verification.baseline.state,'passed');
  assert.equal(station.catalog.revision,revision);assert.equal(seen.length,0);
  assert.equal(desk.chat.draft,'');
});

test('Hypium 变更回执核对测试模式、汇总与失败阶段',t=>{
  const {workstationRecord}=context(t);
  const id='a'.repeat(64),head='b'.repeat(40);
  const base=['review '+id+' passed','head '+head,'ended 2026-12-01T00:00:00.000Z','mode test','pipeline '+id];
  const parse=lines=>workstationRecord('https://work.example.org/mcp',lines.join('\n'));
  const ok=[...base,'hypium device 2 0 0','# tests 2, # pass 2, # fail 0, # skipped 0','file '+id+' test.ets'];
  assert.match(parse(ok).detail,/Hypium 模拟器/);
  ok[5]='hypium device 2 1 0';assert.equal(parse(ok),undefined);
  base[0]='review '+id+' failed';
  const fail=[...base,'hypium local 1 1 0 '+id+' '+id+' 9 27','failure test','diagnostic assertion 2 0 0'];
  assert.match(parse(fail).detail,/9:27/);
  assert.equal(parse(fail.slice(0,-1)),undefined);
});

test('跨用例草稿只带选定行，同文件仅读一次，版本变化或已有输入时不提交',async t=>{
  const {desk,station,hooks,calls,seen,change}=await codeFixture(t);
  const name='entry/src/test/Total.test.ets';
  hooks.files={[name]:'expect(1);\nprivate statement\nexpect(3);\n'};
  const ended='2026-12-01T00:00:00.000Z',id='d'.repeat(64);
  hooks.verification={head:'b'.repeat(40),id,title:'回归',install:false,runner:'local',kind:''};
  const rows=[1,2,3].map(index=>({index,kind:'assertion',status:index===1?'regressed':'persistent',
    source:{name,line:index,column:1}}));
  hooks.cases={run:'1234567890123-'+id,position:1,count:2,change:id,phase:'test',ended,retried:false,
    base:'1234567890122-'+id,baseEnded:ended,passed:0,failed:3,skipped:0,offset:0,items:rows,fixedIndices:[],
    totals:{regressed:1,fixed:0,persistent:2,uncertain:0,added:0,removed:0}};
  await station.refresh();await station.showCases();
  assert.equal(station.caseHistory.failed,3);
  station.selectCase(station.caseHistory.items[0]);station.selectCase(station.caseHistory.items[2]);
  desk.chat.draft='已有输入';
  assert.equal(await station.draftCases(),false);assert.equal(desk.chat.draft,'已有输入');
  desk.chat.draft='';
  assert.equal(await station.draftCases(),true);
  assert.match(desk.chat.draft,/#1 新增回归.*\nexpect\(1\);/);
  assert.match(desk.chat.draft,/#3 仍失败.*\nexpect\(3\);/);
  assert.doesNotMatch(desk.chat.draft,/private statement/);
  assert.equal(calls.filter(c=>c.name==='hcompass_workspace').length,1);assert.equal(seen.length,0);
  desk.chat.draft='';change();
  assert.equal(await station.draftCases(),false);assert.equal(station.caseHistory,undefined);
  assert.equal(station.selectedCases.length,0);assert.equal(desk.chat.draft,'');
});

async function traceFixture(t,multiple=false) {
  const f=await codeFixture(t);
  const {hooks,station,textDigest}=f;
  const name='entry/src/test/Total.test.ets',main='entry/src/main/ets/math/Total.ets';
  const assertion='expect(total(2, 3)).assertEqual(5)';
  const body='// private\r\nexport function total(a:number,b:number) {\r\n  return a - b;\r\n}\r\n// private';
  hooks.files={[name]:'// private\r\n'+assertion+'; // private',[main]:body};
  const failure={passed:1,failed:1,skipped:0,index:2,kind:'assertion',source:{name,line:2,column:21}};
  hooks.trace=true;
  hooks.verification={id:'b'.repeat(64),title:'用例',kind:'',install:false,head:'c'.repeat(40),
    runner:'local',baseline:{state:'failed',ended:'2026-12-01T00:00:00.000Z',phase:'test',failure}};
  hooks.after=(report,args)=>{
    const item={name:main,line:3,column:3,label:'total',code:0,first:2,last:4};
    if(args.action==='trace')Object.assign(report,{start:12,end:12+assertion.length,
      total:multiple?2:1,items:multiple?[item,{...item,label:'other'}]:[item]});
    if(args.action==='previewMain')Object.assign(report,{items:[],total:0,digest:textDigest(body.replace('a - b','a + b'))});
  };
  hooks.suggest=()=>lineReply('  return a + b;');
  await station.refresh();await station.locateFailure();await station.traceFailure();
  return {...f,assertion,main};
}
test('断言追踪需选择候选、人工预览，模型只收到裁剪的片段和断言，主源码复查后才导入',async t=>{
  const {station,seen,assertion,main}=await traceFixture(t,true);
  assert.equal(station.trace.selected,undefined);
  await station.chooseImplementation(station.trace.items[0]);
  station.reviewImplementation(1,2);
  assert.equal(station.lineApproval,undefined);
  station.reviewImplementation(3,0);
  assert.equal(station.lineApproval.input.snippet,'  return a - b;');
  station.discardLine();
  station.reviewImplementation(3,5);
  assert.equal(seen.length,0);
  await station.requestLine(station.lineApproval);
  assert.equal(seen.length,1);
  assert.deepEqual(seen[0].tools,[]);
  const prompt=seen[0].messages[0].content;
  assert.ok(prompt.includes(assertion)&&prompt.includes(main)&&prompt.includes('export function total'));
  assert.doesNotMatch(prompt,/private|Total\.test/);
  await station.inspect('preview',3,3,station.lineFix.replacement);
  assert.equal(station.report.action,'previewMain');
  assert.match(station.candidate,/a \+ b/);
  await station.saveCandidate();assert.equal(station.trace,undefined);
});
test('断言追踪不接受篡改过的片段或跨工程版本发送',async t=>{
  const {station,seen,change}=await traceFixture(t);
  station.reviewImplementation(3,2);
  station.lineApproval.input.snippet='other';
  await station.requestLine(station.lineApproval);
  station.reviewImplementation(3,2);
  change();await station.requestLine(station.lineApproval);
  assert.equal(station.trace,undefined);
  assert.equal(seen.length,0);
});

async function caseGroupFixture(t,extra={}) {
  const f=await codeFixture(t);
  const {hooks,station,textDigest}=f;
  const name='entry/src/test/Calc.test.ets',main='entry/src/main/ets/math/Total.ets';
  const calls=['expect(actual).assertEqual(5)','expect(total(3, 4)).assertEqual(7)'];
  const testCode='const actual = total(2, 3);\n'+calls.join(';\n')+';\n// private';
  const body='// private\nexport function total(a:number,b:number) {\n  return a - b;\n}\n// private';
  hooks.files={[name]:testCode,[main]:body,...extra};
  hooks.trace=hooks.caseRepair=true;
  const ended='2026-12-01T00:00:00.000Z',id='d'.repeat(64);
  hooks.verification={head:'b'.repeat(40),id,title:'回归',install:false,runner:'local',kind:''};
  const items=[1,2].map(index=>({index,kind:'assertion',status:'persistent',source:{name,line:index+1,column:4}}));
  hooks.cases={run:'1234567890123-'+id,position:1,count:2,change:id,phase:'test',ended,retried:false,
    base:'1234567890122-'+id,baseEnded:ended,passed:0,failed:2,skipped:0,offset:0,items,fixedIndices:[],
    totals:{regressed:0,fixed:0,persistent:2,uncertain:0,added:0,removed:0}};
  hooks.after=(report,args)=>{
    const item={name:main,line:3,column:3,label:'total',code:0,first:2,last:4};
    if(args.action==='trace'){
      const snippet=calls[args.line-2],start=testCode.indexOf(snippet);
      const links=args.line===2?[{start:6,end:testCode.indexOf(';')}]:[];
      Object.assign(report,{start,end:start+snippet.length,links,total:1,items:[item]});
    }
    if(args.action==='previewMainBatch')Object.assign(report,{items:[],total:0,
      digest:textDigest(JSON.stringify([[main,textDigest(body.replace('a - b','a + b'))]]))});
  };
  hooks.suggest=()=>({text:JSON.stringify({fixes:[{index:1,replacement:'  return a + b;',reason:'求和'}]}),calls:[]});
  await station.refresh();await station.showCases();
  for(const row of station.caseHistory.items)station.selectCase(row);
  return f;
}
test('联合断言合并相同行，仅发送核对过的关联代码，修改后需要重新复查',async t=>{
  const {station,calls,seen}=await caseGroupFixture(t);
  await station.prepareCaseGroup();
  await station.reviewCaseTargets();
  const group=station.group;
  assert.equal(group.inputs.length,1);
  assert.equal(group.inputs[0].label,'#1、#2');
  assert.equal(calls.filter(p=>p.name==='hcompass_workspace').length,2);
  assert.equal(seen.length,0);
  await station.requestGroup(group);
  assert.equal(seen.length,1);assert.deepEqual(seen[0].tools,[]);
  const prompt=seen[0].messages[0].content;
  assert.match(prompt,/actual = total\(2, 3\)/);assert.match(prompt,/total\(3, 4\)/);
  assert.doesNotMatch(prompt,/private|Calc\.test/);
  await station.previewGroup(group);
  assert.equal(group.preview.action,'previewMainBatch');
  assert.equal(group.verifiedCopies().length,1);
  group.replace(0,'  return b + a;');
  assert.throws(()=>group.verifiedCopies());
});
test('多候选时不生成半组修改，版本变化或篡改时不发送',async t=>{
  const {station,hooks,seen,change}=await caseGroupFixture(t);
  const original=hooks.after;
  hooks.after=(result,args)=>{original(result,args);if(args.line===3)result.total=2;};
  await station.prepareCaseGroup();await station.reviewCaseTargets();assert.equal(station.group,undefined);assert.match(station.notice,/#2/);
  hooks.after=original;
  await station.prepareCaseGroup();await station.reviewCaseTargets();station.group.inputs[0].assertion='forged';
  await station.requestGroup(station.group);station.discardGroup();
  await station.prepareCaseGroup();await station.reviewCaseTargets();change();await station.requestGroup(station.group);
  assert.equal(seen.length,0);assert.equal(station.group,undefined);
});

test('多候选必须明确选择，排除的断言和未选实现不读取、不发给模型',async t=>{
  const other='entry/src/main/ets/math/Other.ets';
  const {station,hooks,seen,calls}=await caseGroupFixture(t,{[other]:'export function other(){\n  return 10;\n}\n'});
  const original=hooks.after;
  hooks.after=(r,args)=>{
    original(r,args);
    if(args.action==='trace'&&args.line===2){
      r.items.unshift({name:other,line:2,column:3,label:'other',code:0,first:1,last:3});
      r.total=2;
    }
  };
  await station.prepareCaseGroup();
  const [one,two]=station.caseTargets;
  assert.equal(one.selected,-1);
  assert.equal(two.selected,0);
  await station.reviewCaseTargets();
  assert.equal(station.group,undefined);assert.match(station.notice,/#1/);
  one.choose(0);assert.equal(one.line,'2');one.choose(1);assert.equal(one.line,'3');
  one.radius=0;two.included=false;
  await station.reviewCaseTargets();
  assert.equal(station.group.inputs[0].snippet,'  return a - b;');
  assert.equal(station.group.inputs[0].label,'#1');
  assert.ok(!calls.some(q=>q.name==='hcompass_workspace'&&q.arguments.name===other));
  assert.equal(seen.length,0);
  await station.requestGroup(station.group);
  assert.equal(seen.length,1);
  assert.doesNotMatch(seen[0].messages[0].content,/total\(3, 4\)|Other\.ets|export function/);
});
test('共同目标取交集，重选保留设置，越界、全部排除和版本变化均阻止预览',async t=>{
  const {station,change,seen}=await caseGroupFixture(t);
  await station.prepareCaseGroup();
  const [one,two]=station.caseTargets;
  one.radius=5;two.radius=0;
  await station.reviewCaseTargets();
  assert.equal(station.group.inputs.length,1);
  assert.equal(station.group.inputs[0].first,3);
  assert.equal(station.group.inputs[0].snippet,'  return a - b;');
  station.discardGroup();assert.equal(station.caseTargets[0].radius,5);
  one.line='1';await station.reviewCaseTargets();assert.equal(station.group,undefined);
  one.line='2';await station.reviewCaseTargets();assert.equal(station.group.inputs.length,2);
  assert.equal(station.group.inputs[0].line,2);
  assert.doesNotMatch(station.group.inputs[0].snippet,/private/);
  station.discardGroup();one.included=two.included=false;await station.reviewCaseTargets();
  assert.equal(station.group,undefined);
  one.included=true;change();await station.reviewCaseTargets();
  assert.equal(station.group,undefined);assert.equal(station.caseTargets.length,0);assert.equal(seen.length,0);
});
test('尚未定位的断言只能显式排除，不能替其他项默许发送',async t=>{
  const {station,hooks,seen}=await caseGroupFixture(t);
  const original=hooks.after;
  hooks.after=(r,args)=>{original(r,args);if(args.line===3){r.items=[];r.total=0;}};
  await station.prepareCaseGroup();
  assert.ok(station.caseTargets[1].issue);
  await station.reviewCaseTargets();assert.equal(station.group,undefined);
  station.caseTargets[1].included=false;await station.reviewCaseTargets();
  assert.equal(station.group.inputs[0].label,'#1');
  assert.equal(seen.length,0);
});

test('智能体工作台在对话外流式执行，切换会话隔离，关闭重开保留成果并撤销临时授权',async t=>{
  const {Workspace,db}=context(t);
  const w=new Workspace();await w.open({});
  let resolve;
  await w.connect({async stream(req,delta){
    if(req.messages.at(-1).content.includes('你的角色是')) {
      delta('实时');await new Promise(r=>resolve=r);return {text:'交付成果',calls:[]};
    }
    return {text:'对话完成',calls:[]};
  }},'test',false);
  const id=w.chat.session;
  assert.ok(w.agentCard('task',[]));
  assert.ok(w.agentAction(w.agentState.cards[0],'claim','甲'));
  assert.ok(w.agentAction(w.agentState.cards[0],'run'));
  assert.match(w.agentAlert,/运行中/);
  assert.equal(w.agentState.jobs[0].output,'实时');
  assert.ok(w.agentToggle('jobs'));
  w.chat.draft='chat';await w.send();
  assert.equal(w.lastAnswer,'对话完成');
  w.select('');assert.equal(w.agentState.jobs.length,0);
  resolve();await until(()=>w.agents.session({account:'local',workspace:'personal',session:id}).space.snapshot().jobs[0].status==='completed');
  assert.equal(w.agentAlert,'');w.select(id);
  assert.deepEqual(w.agentGroups,[]);
  assert.equal(w.agentState.cards[0].result,'交付成果');
  assert.ok(w.agentJob(w.agentState.jobs[0].id,false));
  assert.equal(w.agentAlert,'');
  w.dispose();
  const fresh=new Workspace();await fresh.open({});fresh.select(id);
  assert.equal(fresh.agentState.cards[0].result,'交付成果');
  assert.equal(fresh.agentAlert,'');fresh.remove(id);
  assert.equal(db.prepare('select count(*) as n from hh_agents').get().n,0);
  fresh.dispose();
});

test('智能体逐次审批、按版本加载技能、预设收窄工具，后台撤销且重开不恢复授权',async t=>{
  const {Workspace}=context(t);
  const w=new Workspace();await w.open({});
  const sent=[];
  await w.connect({async stream(req){
    const m=req.messages.at(-1);sent.push(m.content);
    if(m.role==='tool')return {text:m.content,calls:[]};
    return {text:'',calls:[{id:'s',name:'skill',arguments:'{"skill":"codelably.notes@1.0.0"}'}]};
  }},'test',true);
  const key=w.chat.session,pin='codelably.notes@1.0.0';
  assert.ok(w.changePlugin('codelably.notes','install'));
  assert.ok(w.changePlugin('codelably.notes','enable'));
  assert.ok(w.agentSave(JSON.stringify({name:'记录员',version:1,prompt:'仅提纲',groups:['skill'],skills:[pin],tools:[]}),0));
  assert.ok(w.agentSelect(1));
  assert.deepEqual(w.runtime.previewText(w.id(),'a').tools,[]);
  w.agentToggle('skill');w.agentToggle(pin,pin);
  assert.deepEqual(w.runtime.previewText(w.id(),'a').tools,['skill_list','skill']);
  for(const allow of [false,true]){
    w.chat.draft='test';const pending=w.send();await until(()=>w.remoteReview);
    assert.equal(w.remoteReview.tool,'skill');w.reviewRemote(w.remoteReview,allow);await pending;
    assert.equal(w.unresolved,'');
    assert.match(sent.at(-2),/仅提纲/);assert.match(sent.at(-1),allow?/保留人名/:/denied/);
  }
  w.visible(false);w.visible(true);
  assert.deepEqual(w.runtime.previewText(w.id(),'a').tools,[]);
  w.dispose();
  const again=new Workspace();await again.open({});again.select(key);
  assert.equal(again.agentProfile,'记录员 · v1');
  assert.deepEqual(again.agentSkills,[]);
  again.dispose();
});

test('应用转入后台时所有会话的独立任务立即中断，迟到回复不会覆盖',async t=>{
  const {Workspace}=context(t);const w=new Workspace();await w.open({});
  const calls=[];
  await w.connect({stream(){return new Promise(r=>calls.push(r))}},'test',false);
  const id=w.chat.session;
  w.agentStart('first','甲');w.select('');w.agentStart('second','乙');
  w.visible(false);
  for(const cb of calls)cb({text:'late',calls:[]});
  await new Promise(r=>setImmediate(r));w.visible(true);
  assert.equal(w.agentState.jobs[0].status,'interrupted');
  w.select(id);assert.equal(w.agentState.jobs[0].status,'interrupted');
  assert.equal(w.agentState.jobs[0].output,'');w.dispose();
});

test('会话在组内移动，置顶和其他分组不参与，重开恢复并支持恢复时间顺序',async t=>{
  const {Workspace}=context(t);const w=new Workspace();await w.open({});
  const ids=[];
  for(const group of ['a','a','b','a']){
    w.select('');ids.push(w.chat.session);w.agentCard('演示',[]);
    assert.ok(w.organizeSession(w.chat.session,'item'+ids.length,group,ids.length===4));
  }
  const order=v=>v.sessions.filter(s=>!s.pinned&&s.folder==='a').map(s=>s.id);
  const before=order(w);assert.equal(before.length,2);
  assert.ok(w.moveSession(before[0],1));assert.deepEqual(order(w),before.slice().reverse());w.dispose();
  const b=new Workspace();await b.open({});assert.deepEqual(order(b),before.slice().reverse());
  assert.ok(b.moveSession(before[0],0));assert.deepEqual(order(b),before);
  assert.equal(b.moveSession(ids[3],1),false);
  assert.equal(b.moveSession(ids[2],-1),false);b.dispose();
});

test('默认工作台无模型时等待配置，跳过和临时模型不会生成演示会话',async t=>{
  const {Workspace}=context(t,false);
  const desk=new Workspace();
  await desk.open({});
  assert.equal(desk.needsModel,true);
  assert.equal(desk.ready,false);
  assert.equal(desk.modelReadFailed,false);
  assert.equal(desk.chat.model,'未配置模型');
  desk.chat.draft='不要发出请求';
  await desk.send();
  assert.equal(desk.sessions.length,0);
  assert.equal(desk.chat.running,false);
  desk.chat.draft='';
  await desk.useModel(route,'temporary',false);
  assert.equal(desk.needsModel,false);
  assert.equal(desk.ready,true);
  await desk.quickModel(false);
  assert.equal(desk.chat.model,route.model);
  assert.equal(desk.savedModel,'');
  desk.dispose();
  const next=new Workspace();await next.open({});
  assert.equal(next.needsModel,true);assert.equal(next.sessions.length,0);
  next.dispose();
});
test('已保存模型自动恢复，资产读取失败可重试，删除后停用运行时且不回退演示',async t=>{
  const {Workspace,asset}=context(t,false);
  const a=new Workspace();await a.open({});await a.useModel(route,'saved',true);a.dispose();
  const b=new Workspace();await b.open({});
  assert.equal(b.needsModel,false);assert.equal(b.savedModel,route.model);b.dispose();
  const query=asset.query;
  asset.query=async()=>{throw Error('locked')};
  const c=new Workspace();await c.open({});
  assert.equal(c.needsModel,true);assert.equal(c.modelReadFailed,true);
  assert.equal(await c.restoreModel(),false);
  asset.query=query;
  assert.equal(await c.restoreModel(),true);assert.equal(c.needsModel,false);
  assert.equal(c.chat.model,route.model);
  await c.forgetModel();
  assert.equal(c.needsModel,true);assert.equal(c.ready,false);assert.equal(c.destination,'');
  assert.equal(c.chat.model,'未配置模型');assert.equal(c.runtime,undefined);
  await c.useModel(route,'new',false);
  assert.equal(c.needsModel,false);assert.equal(c.ready,true);c.dispose();
  const d=new Workspace();await d.open({});assert.equal(d.needsModel,true);d.dispose();
});
test('首次手动配置模型开启空白会话，旧的开发演示记录仍可查阅',async t=>{
  const {Workspace}=context(t,false);
  const old=new Workspace('local','personal',undefined,true);
  await old.open({});
  old.chat.draft='离线样例';
  await old.send();
  const id=old.chat.session;
  old.dispose();
  const desk=new Workspace();
  await desk.open({});
  await desk.useModel(route,'temporary',false);
  assert.notEqual(desk.chat.session,id);
  assert.ok(desk.sessions.some(item=>item.id===id));
  desk.dispose();
});

test('跨窗口停用后再启用同一工作流，旧审批失效且不会覆盖其他窗口的权限',async t=>{
  const {Workspace,db}=context(t);
  const a=new Workspace(), b=new Workspace(), id='codelably.actions';
  await a.open({});
  for(const op of ['install','enable','use'])assert.ok(a.changePlugin(id,op));
  await b.open({});
  a.chat.draft='一；二；二';
  const pending=a.send();
  await until(()=>a.chat.awaiting);
  const token=a.chat.awaiting;
  assert.ok(b.changePlugin(id,'disable'));
  assert.ok(b.changePlugin(id,'enable'));
  a.respond(token,true,a.chat.proposed);
  a.respond(token,true,a.chat.proposed);
  await pending;
  assert.equal(db.prepare('SELECT count(*) n FROM hh_tasks').get().n,0);
  assert.equal(a.changePlugin(id,'disable'),false);
  assert.equal(a.plugins[0].blocked,'工作区已变化');
  a.recheckPlugins();
  assert.equal(a.selected,'');
  assert.ok(a.changePlugin(id,'use'));
  a.dispose();b.dispose();
});

test('检查不请求模型，已选择的 Skill 失效时保留草稿，切换工作区互不影响',async t=>{
  const {Workspace}=context(t);
  const a=new Workspace(), b=new Workspace(), c=new Workspace('local','other'), id='codelably.notes';
  await a.open({});
  let calls=0;
  await a.connect({stream:async()=>{calls++;throw Error('unexpected request')}},'fake',true);
  for(const op of ['install','enable','use'])assert.ok(a.changePlugin(id,op));
  await b.open({});await c.open({});
  assert.ok(c.changePlugin(id,'install'));
  a.recheckPlugins();
  assert.equal(a.selected,id);
  assert.equal(a.pluginState(a.plugins[0]).location,'当前模型');
  assert.ok(b.changePlugin(id,'disable'));
  a.chat.draft='未发送的输入';
  await a.send();
  assert.equal(a.chat.draft,'未发送的输入');
  assert.match(a.chat.notice,/未发送/);
  assert.equal(calls,0);
  a.recheckPlugins();
  assert.equal(a.pluginState(a.plugins[0]).status,'已停用');
  assert.equal(c.plugins[0].blocked,'');
  for(const w of [a,b,c])w.dispose();
});

test('旧版授权记录可读，写入版本失败时回滚授权和状态',async t=>{
  const {Workspace,db}=context(t);
  const a=new Workspace(), id='codelably.notes';
  await a.open({});
  assert.ok(a.changePlugin(id,'install'));a.dispose();
  db.exec('DROP TABLE hh_plugin_versions');
  const b=new Workspace();
  await b.open({});
  assert.equal(b.pluginState(b.plugins[0]).status,'已停用');
  db.exec("CREATE TRIGGER stop BEFORE INSERT ON hh_plugin_versions BEGIN SELECT RAISE(ABORT, 'conflict'); END");
  assert.equal(b.changePlugin(id,'enable'),false);
  assert.equal(b.plugins[0].enabled,false);
  assert.equal(JSON.parse(db.prepare('SELECT grants FROM hh_plugins').get().grants)[0].enabled,false);
  b.dispose();
});

test('会话只读和预设限制收窄可用状态，显式恢复后才可使用工作流',async t=>{
  const {Workspace}=context(t);
  const w=new Workspace(), id='codelably.actions';
  await w.open({});
  for(const op of ['install','enable'])assert.ok(w.changePlugin(id,op));
  const state=()=>w.pluginState(w.plugins.find(p=>p.bundle.id===id));
  assert.ok(w.setPermission('readOnly',w.chat.session));
  assert.equal(state().status,'会话只读');
  assert.equal(w.changePlugin(id,'use'),false);
  assert.ok(w.setPermission('ask',w.chat.session));
  assert.ok(w.agentSave(JSON.stringify({name:'对话',version:1,prompt:'只回答',groups:[],skills:[],tools:[]}),0));
  assert.ok(w.agentSelect(1));
  assert.equal(state().action,'presets');
  assert.equal(w.changePlugin(id,'use'),false);
  assert.ok(w.agentSelect(0));
  assert.ok(w.changePlugin(id,'use'));
  w.dispose();
});

test('工作站检查不读取凭据，手动连接失败后只标记本会话对应项目',async t=>{
  const {Workspace,ProjectStation}=context(t);
  const w=new Workspace();
  await w.open({});
  let reads=0;
  const p={id:'sample',title:'示例工程',url:'https://station.example.org/mcp',credential:async()=>{reads++;throw Error('Offline')}};
  const station=new ProjectStation(w);
  assert.equal(w.stationState(p).status,'已登记');
  assert.equal(reads,0);
  await station.connect(p,{exchange(){assert.fail('must not dispatch')}});
  assert.equal(reads,1);
  assert.equal(w.stationState(p).status,'上次请求失败');
  assert.equal(w.stationState({...p,id:'another'}).status,'已登记');
  w.select('');
  assert.equal(w.stationState(p).status,'已登记');
  station.close();w.dispose();
});

test('相同待办跨回执合并，人工进度和顺序随会话恢复，移除后旧操作不能复活',async t=>{
  const {Workspace,db}=context(t);
  const w=new Workspace(); await w.open({});
  const id=w.chat.session;
  for(const op of ['install','enable','use'])assert.ok(w.changePlugin('codelably.actions',op));
  async function save(input){
    w.chat.draft=input;
    const run=w.send();
    await until(()=>w.chat.awaiting);
    w.respond(w.chat.awaiting,true,w.chat.proposed);await run;
  }
  await save('整理纪要；通知参会人');
  const item=w.todos.items[0];
  assert.ok(w.toggleTodo(id,item));
  await save('整理纪要；核对时间');
  assert.deepEqual(w.chat.tasks,['整理纪要','通知参会人','核对时间']);
  assert.equal(w.todos.items[0].done,true);
  const text='核对时间\n整理纪要\n整理纪要\n补发附件',preview=w.previewTodos(text);
  assert.deepEqual(preview.added,['补发附件']);assert.deepEqual(preview.removed,['通知参会人']);
  assert.ok(w.replaceTodos(id,w.todos.version,text,preview));
  assert.equal(w.todos.items[1].id,item.id);
  const receipt=db.prepare('SELECT * FROM hh_tasks ORDER BY rowid LIMIT 1').get();
  w.notebook.save(receipt.scope,receipt.operation,receipt.payload);
  assert.throws(()=>w.notebook.save(receipt.scope,receipt.operation,'{"items":["其他"]}'));
  w.dispose();
  const b=new Workspace();await b.open({});
  assert.deepEqual(b.chat.tasks,['核对时间','整理纪要','补发附件']);
  assert.equal(b.todos.items[1].done,true);
  assert.equal(b.todos.items[1].id,item.id);
  b.remove(id);
  assert.equal(db.prepare('SELECT count(*) n FROM hh_todo_board').get().n,0);b.dispose();
});

test('旧版清单按回执顺序恢复，跨窗口替换和篡改预览不得覆盖人工进度',async t=>{
  const {Workspace,db}=context(t);
  const a=new Workspace();await a.open({});
  a.chat.draft='提取待办：甲；乙';const run=a.send();await until(()=>a.chat.awaiting);
  a.respond(a.chat.awaiting,true,['甲','乙']);await run;
  db.exec('DELETE FROM hh_todo_board');
  const b=new Workspace();await b.open({});
  const id=b.chat.session;assert.deepEqual(b.chat.tasks,['甲','乙']);
  const change=b.previewTodos('甲\n丙'),version=b.todos.version;
  assert.ok(a.toggleTodo(id,a.todos.items[0]));
  assert.equal(b.replaceTodos(id,version,'甲\n丙',change),false);
  assert.equal(b.todos.items[0].done,true); assert.equal(b.todos.items[1].title,'乙');
  const tampered=b.previewTodos('甲\n丙');tampered.board.items[0].done=false;
  assert.equal(b.replaceTodos(id,b.todos.version,'甲\n丙',tampered),false);
  assert.throws(()=>b.previewTodos('a'.repeat(121)));
  b.select('');assert.deepEqual(b.chat.tasks,[]);assert.equal(b.replaceTodos(id,version,'甲\n丙',change),false);
  a.dispose();b.dispose();
});

test('周期任务多次遗漏合并一次，跳过不执行，后台与切换模型后不会自动重发',async t=>{
  const {Workspace}=context(t);
  const w=new Workspace();await w.open({});
  let calls=0;
  const model={stream:async req=>{calls++;assert.deepEqual(req.tools,[]);assert.deepEqual(req.messages,[{role:'user',content:'核对进度'}]);return finish()}};
  await w.connect(model,'test',true,route);
  const task=w.enqueue(60,'核对进度',w.scheduleRoute,true);
  w.visible(false);await w.runDue(task.due+60000);assert.equal(calls,0);w.visible(true);
  await w.runDue(task.due+60000);
  const pending=w.queue[0];assert.equal(pending.missed,2);assert.equal(pending.status,'missed');
  const b=new Workspace();await b.open({});await b.connect(model,'test',true,route);
  await Promise.all([w.runDue(task.due+60000,pending),b.runDue(task.due+60000,pending)]);
  assert.equal(calls,1);
  w.refreshQueue();assert.equal(w.queue[0].due,task.due+120000);assert.equal(w.queue[0].status,'queued');
  await w.runDue(task.due+120000);assert.equal(calls,1);
  w.updateTask(w.queue[0],'skip');assert.equal(w.queue[0].due,task.due+180000);
  await w.connect(model,'new',true,{...route,model:'new'});
  await w.runDue(task.due+240000);await w.runDue(task.due+240000,w.queue[0]);
  assert.equal(w.queue[0].status,'missed');assert.equal(calls,1);
  w.updateTask(w.queue[0],'cancel');assert.equal(w.queue[0].status,'cancelled');
  w.dispose();b.dispose();
});

test('周期副本检查可按时运行，过期选择必须按最新触发次数重新确认',async t=>{
  const {Workspace}=context(t);
  const w=new Workspace();await w.open({});
  const task=w.enqueue(10,'','',true);
  await w.runDue(task.due);assert.equal(w.queue[0].attempts,1);
  await w.runDue(task.due+20000);const last=w.queue[0];assert.equal(last.missed,2);
  await w.runDue(task.due+30000);assert.equal(w.queue[0].missed,3);
  await w.runDue(task.due+30000,last);assert.equal(w.queue[0].attempts,1);
  await w.runDue(task.due+30000,w.queue[0]);assert.equal(w.queue[0].attempts,2);
  assert.equal(w.queue[0].due,task.due+40000);w.dispose();
});

test('缺证据不能通过验收，修订只重算受影响步骤，版本、累计预算和人工验收跨重启保存',async t=>{
  const {Workspace,planCalls,delivery}=context(t);
  const a=new Workspace();await a.open({});await a.enableDelegate(true);
  const id=a.chat.session;
  const draft=await a.draftPlan(id,'','编写内测通知','说明进度\n明确回退',6,8192);
  await a.approvePlan(id,'',draft);
  const g=a.groups[0];
  assert.equal(a.acceptPlan(g),false);assert.equal(planCalls(g),5);
  const edit=a.previewRevision(g,1,'起草通知并补充回退');
  assert.deepEqual(edit.affected,[1,2,3]);assert.equal(edit.ceiling,8);
  await assert.rejects(a.approveRevision(g,{...edit,affected:[1]}));
  const other=new Workspace();await other.open({});await other.enableDelegate(true);
  const older=other.groups[0],stale=other.previewRevision(older,2,'补充回退要求');
  await a.approveRevision(g,edit);
  await assert.rejects(other.approveRevision(older,stale));
  await assert.rejects(a.approveRevision(g,edit));
  const updated=a.groups[0];
  assert.equal(updated.changes.length,1);assert.equal(updated.changes[0].delivery,delivery(g));
  assert.deepEqual(updated.steps.map(s=>s.attempts),[1,2,2,2]);
  assert.equal(planCalls(updated),8);assert.equal(updated.findings[1].status,'met');
  assert.throws(()=>a.previewRevision(updated,2,'再次修改'));
  assert.ok(a.acceptPlan(updated));
  a.dispose();other.dispose();
  const b=new Workspace();await b.open({});
  assert.ok(b.groups[0].accepted);
  assert.equal(b.groups[0].changes[0].findings[1].status,'missing');
  assert.equal(planCalls(b.groups[0]),8);
  assert.ok(!b.delegateEnabled);b.dispose();
});

test('预览被替换、后台切换和过期窗口不能批准局部修订',async t=>{
  const {Workspace}=context(t);const w=new Workspace();await w.open({});await w.enableDelegate(true);
  const id=w.chat.session;
  await w.approvePlan(id,'',await w.draftPlan(id,'','编写通知','进度\n回退',8,8192));
  const g=w.groups[0],a=w.previewRevision(g,1,'更正要求');
  const b=w.previewRevision(g,2,'另一要求');
  await assert.rejects(w.approveRevision(g,a));w.visible(false);w.visible(true);
  await assert.rejects(w.approveRevision(g,b));assert.equal(w.groups[0],g);w.dispose();
});

test('动态规划单独指定步骤模型，其他步骤结果、无关资料和工具不随请求跨模型发送',async t=>{
  const {Workspace}=context(t);
  const w=new Workspace();await w.open({});
  const primary=w.provider;
  await w.connect(primary,'main',true,route);
  await w.enableDelegate(true);
  await w.configureRole(1,{...route,model:'alternate'},'test-role-key');
  const requests=[];
  w.roleVault=()=>({client:()=>({stream:async req=>{requests.push(req);return {text:'已核对',calls:[]}}})});
  const session=w.chat.session,key=w.scheduleRoute;
  w.saveMemory('无关资料');
  const p=await w.draftPlan(session,key,'编写通知','设备进度\n回退说明',8,8192);
  const role=w.roleProfiles[0];
  await assert.rejects(w.approvePlan(session,key,p,undefined,{step:12,role}));
  await assert.rejects(w.approvePlan(session,key,p,undefined,{step:0,role:{...role,endpoint:'https://example.org'}}));
  await w.approvePlan(session,key,p,undefined,{step:0,role});
  assert.equal(requests.length,1);assert.deepEqual(requests[0].tools,[]);
  assert.doesNotMatch(JSON.stringify(requests),/无关资料|起草内测通知|test-role-key/);
  assert.equal(w.groups[0].steps[0].result,'已核对');
  assert.equal(w.groups[0].stepModel.role.label,'alternate');
  w.dispose();
});

test('取消整个计划会停止在途子任务，迟到的返回不能覆盖断点，重启后只续跑未完成步骤',async t=>{
  const {Workspace,planCalls}=context(t);
  const w=new Workspace();await w.open({});await w.enableDelegate(true);
  const id=w.chat.session,plan=await w.draftPlan(id,'','编写通知','进度\n回退',6,8192);
  const model=w.provider,original=model.stream.bind(model);
  let finish,child;
  model.forTurn=()=>model;
  model.stream=(req,delta,signal)=>{
    if (!req.messages[0].content.includes('起草内测通知')) return original(req,delta,signal);
    child=signal;
    return new Promise(resolve=>{finish=resolve;});
  };
  const run=w.approvePlan(id,'',plan);
  await until(()=>finish && w.groups[0]?.steps[0].status==='completed');
  w.cancel();await run;
  assert.ok(child.isCancelled());
  finish({text:'迟到的草稿',calls:[]});
  await new Promise(resolve=>setImmediate(resolve));w.dispose();
  const back=new Workspace();await back.open({});
  const checkpoint=back.groups[0];
  assert.equal(checkpoint.steps[0].status,'completed');
  assert.equal(checkpoint.steps[1].status,'interrupted');
  assert.equal(back.canResume(checkpoint),false);
  await back.enableDelegate(true);await back.resumeJobs(back.groups[0]);
  assert.deepEqual(back.groups[0].steps.map(s=>s.attempts),[1,2,1,1]);
  assert.equal(planCalls(back.groups[0]),6);
  assert.ok(back.groups[0].steps.every(s=>s.status==='completed'));
  assert.doesNotMatch(JSON.stringify(back.groups[0]),/迟到的草稿/);back.dispose();
});

test('单独停止起草员只阻塞后继任务，独立结果保留并可从断点完成验收',async t=>{
  const {Workspace}=context(t);
  const w=new Workspace();await w.open({});await w.enableDelegate(true);
  const id=w.chat.session,plan=await w.draftPlan(id,'','编写内测通知','进度\n回退',6,8192);
  const model=w.provider,original=model.stream.bind(model);
  let finish;
  model.forTurn=()=>model;
  model.stream=(req,delta,signal)=>{
    if (!finish && req.messages[0].content.includes('起草内测通知')) {
      return new Promise(resolve=>{finish=resolve;});
    }
    return original(req,delta,signal);
  };
  const running=w.approvePlan(id,'',plan);
  await until(()=>finish && w.groups[0]?.steps[0].status==='completed');
  w.stopParticipant(w.groups[0],1);await running;
  assert.deepEqual(w.groups[0].steps.map(s=>s.status),['completed','interrupted','blocked','blocked']);
  assert.match(w.jobNotice,/已中断/);
  await w.resumeJobs(w.groups[0]);
  finish({text:'过期草稿',calls:[]});
  assert.deepEqual(w.groups[0].steps.map(s=>s.attempts),[1,2,1,1]);
  assert.ok(w.groups[0].steps.every(s=>s.status==='completed'));
  assert.doesNotMatch(JSON.stringify(w.groups[0]),/过期草稿/);
  w.dispose();
});

test('带版本的宿主存储原子提交、隔离通知、旧版中断后按最后一次提交恢复',async t=>{
  const {open}=context(t),db=await open();
  const a=new runtime.RdbVersionStorage(db,'a'),b=new runtime.RdbVersionStorage(db,'b');
  const events=[];
  const off=a.subscribe(item=>events.push([item.category,item.revision,a.get(item.category,item.key).body]));
  a.subscribe(()=>{throw Error('subscriber');});
  const create=(category,body)=>({category,key:'same',schema:1,revision:0,body});
  a.commit([create('task','one'),create('document','two')]);
  assert.equal(b.get('task','same'),undefined);
  assert.throws(()=>a.commit([create('config','hidden'),create('task','bad')]));
  assert.equal(a.get('config','same'),undefined);
  assert.deepEqual(events,[['task',1,'one'],['document',1,'two']]);
  const calls=[];
  const migrate=(body,v)=>{calls.push(v);if(v===3&&calls.length===2)throw Error('power');return body+v};
  assert.throws(()=>runtime.upgradeValue(a,'task','same',3,migrate));
  assert.equal(a.get('task','same').body,'one2');
  off();
  const reopened=new runtime.RdbVersionStorage(db,'a');
  assert.equal(runtime.upgradeValue(reopened,'task','same',3,migrate).body,'one23');
  runtime.upgradeValue(reopened,'task','same',3,migrate);
  assert.deepEqual(calls,[2,3,3]);assert.equal(events.length,3);
  assert.throws(()=>a.commit([{...create('task','bad'),revision:3}]));
});

test('两个项目同名会话与资料隔离、切换和重开不继承模型授权，清单导入重新绑定',async t=>{
  const {Workspace}=context(t);
  const base=new Workspace();await base.open({});
  const profile={id:'demo',url:'https://example.org/mcp',title:'站点',credential:()=>{throw Error('no')}};
  const digest=require('node:crypto').createHash('sha256').update(JSON.stringify(['demo',profile.url,''])).digest('hex');
  const a=base.registerSpace('北区','docs',digest,false),b=base.registerSpace('南区','docs','',false);
  const start=async id=>{const d=new Workspace('local','personal',undefined,id);await d.open({});return d;};
  const x=await start(a.id),y=await start(b.id);
  assert.equal(x.mappedStations([profile]).length,1);
  assert.equal(x.mappedStations([{...profile,url:'https://other.org'}]).length,0);
  for (const [d,phrase] of [[x,'北区发货'],[y,'南区装车']]){
    d.changeDocument(d.chat.session,'docs/AGENTS.md',phrase);
    d.chat.draft='整理：项目纪要；'+phrase;await d.send();
    d.organizeSession(d.chat.session,'同名会议','通知',false);
  }
  assert.deepEqual(base.searchChats('同名会议'),[]);
  assert.equal(x.searchMessages('南区装车').length,0);
  assert.equal(y.searchMessages('北区发货').length,0);
  assert.equal(x.previewRules('docs',1024)[0].text,'北区发货');
  assert.equal(y.previewRules('docs',1024)[0].text,'南区装车');
  assert.notEqual(x.chat.session,y.chat.session);
  assert.throws(()=>x.exportMessages(y.chat.session,[1]));
  const manifest=x.spaceManifest();
  assert.deepEqual(JSON.parse(manifest),{schema:1,name:'北区',root:'docs'});
  const other=new Workspace('local','other');await other.open({});
  assert.throws(()=>other.importSpace(JSON.stringify({...JSON.parse(manifest),token:'fake'})));
  const imported=other.importSpace(manifest);
  assert.notEqual(imported.id,a.id);
  const z=new Workspace('local','other',undefined,imported.id);await z.open({});
  assert.equal(z.sessions.length,0);assert.deepEqual(z.mappedStations([profile]),[]);
  assert.equal(z.names.length,0);assert.equal(z.destination,'');
  const restored=await start(a.id);
  assert.equal(restored.searchChats('北区发货').length,1);
  assert.deepEqual(restored.names,['docs/AGENTS.md']);
  assert.equal(restored.sessions[0].folder,'通知');
  for(const d of [x,y,z,base,other,restored])d.dispose();
});

test('项目指令严格停在根目录、限制逐份开销、只发送预览过的当前副本',async t=>{
  const {Workspace}=context(t);
  const base=new Workspace();await base.open({});
  const a=base.registerSpace('写作','docs','',false);
  const w=new Workspace('local','personal',undefined,a.id);await w.open({});
  const sent=[];
  await w.connect({stream:async req=>{sent.push(req);return finish()}},'test',true,route);
  const id=w.chat.session;
  for(const [path,body] of [['AGENTS.md','禁止越界'],['docs/AGENTS.md','按标题分级'],['docs/api/AGENTS.md','例子'.repeat(600)],['docs2/AGENTS.md','另一个项目']])w.changeDocument(id,path,body);
  for(const path of ['docs2','docs/../api','docs//api','/docs','docs\\api','docs/./api','.','docs/node_modules'])assert.throws(()=>w.previewRules(path,1024));
  const preview=w.previewRules('docs/api',256);
  assert.deepEqual(preview.map(p=>[p.path,p.included]),[['docs/AGENTS.md',true],['docs/api/AGENTS.md',false]]);
  assert.throws(()=>w.applyRules(id,'docs/api',256,preview.slice(0,1)));
  w.applyRules(id,'docs/api',256,preview);
  w.chat.draft='整理需求';await w.send();assert.ok(w.sharing);assert.equal(sent.length,0);
  await w.send(true);assert.equal(sent.length,1);
  assert.match(JSON.stringify(sent),/docs\/AGENTS.md.*按标题分级/);
  assert.doesNotMatch(JSON.stringify(sent),/禁止越界|另一个项目|例子/);
  assert.equal(w.activeRules.length,0);
  w.applyRules(id,'docs/api',256,preview);
  w.chat.draft='复查';await w.send();assert.ok(w.sharing);
  w.changeDocument(id,'docs/AGENTS.md');await w.send(true);
  assert.equal(sent.length,1);assert.equal(w.chat.draft,'复查');assert.equal(w.activeRules.length,0);
  w.dispose();base.dispose();
});

test('消息投影只含对话正文，逐项导出、定位、父子关联和删除同步',async t=>{
  const {Workspace,db}=context(t);
  const w=new Workspace();await w.open({});
  w.chat.draft='整理：周会清单；项目进度 ABC-874';await w.send();
  const parent=w.chat.session;
  const hits=w.searchMessages('abc-874');
  assert.ok(hits.length>=1);
  assert.equal(w.searchMessages('user.accepted').length,0);
  const question=hits.find(item=>item.role==='用户');
  w.locateMessage(parent,question.seq);
  assert.equal(w.anchor,question.turn+'/'+question.seq);
  const output=w.exportMessages(parent,[question.seq]);
  assert.ok(output.includes('ABC-874'));assert.doesNotMatch(output,/助手 · #/);
  const hidden=w.runtime.readAfter(w.id()).find(e=>!['user.accepted','assistant.completed'].includes(e.kind));
  assert.throws(()=>w.exportMessages(parent,[hidden.seq]));
  assert.throws(()=>w.locateMessage(parent,hidden.seq));
  w.branchMessage(parent,question.seq);
  const child=w.chat.session;
  assert.notEqual(child,parent);
  assert.equal(w.chat.feed.totalCount(),0);assert.equal(w.references.length,0);
  assert.equal(w.family(child)[0].session,parent);
  assert.equal(w.family(parent)[0].session,child);
  assert.equal(w.searchMessages('',child).length,0);
  w.chat.draft='整理：分支结论';await w.send();
  w.dispose();
  const next=new Workspace();await next.open({});
  assert.equal(next.family(child)[0].seq,question.seq);
  next.locateMessage(parent,question.seq);
  assert.equal(next.chat.session,parent);next.remove(parent);
  assert.equal(next.searchMessages('ABC-874').length,0);
  assert.equal(next.family(child).length,0);assert.ok(next.searchMessages('分支结论').length);
  assert.equal(db.prepare('SELECT count(*) n FROM hh_messages WHERE scope NOT IN (SELECT scope FROM hh_chats)').get().n,0);
  assert.throws(()=>next.exportMessages(parent,[question.seq]));next.dispose();
});

test('旧日志按批次建立索引，中断只回滚未提交批次，重试和多窗口不产生副本',async t=>{
  const {Workspace,db}=context(t);
  const a=new Workspace();await a.open({});
  a.chat.draft='整理：分批检索';await a.send();
  const scope=runtime.sessionKey(a.id());
  const next=db.prepare('SELECT max(seq) s FROM harness_events WHERE scope=?').get(scope).s+1;
  const ins=db.prepare('INSERT INTO harness_events VALUES(?,?,?)');
  for(let i=0;i<170;i++){
    const seq=next+i;
    ins.run(scope,seq,JSON.stringify({schema:1,seq,turn:'turn'+i,kind:'user.accepted',text:'old-doc'+i,operation:''}));
  }
  db.exec("CREATE TRIGGER blockIndex BEFORE INSERT ON hh_messages WHEN NEW.seq=132 BEGIN SELECT RAISE(ABORT,'pause'); END");
  assert.throws(()=>a.searchMessages('old-doc'));
  assert.equal(db.prepare('SELECT seq FROM hh_index_tail').get().seq,128);
  db.exec('DROP TRIGGER blockIndex');
  const b=new Workspace();await b.open({});
  assert.equal(b.searchMessages('old-doc').length,30);
  assert.equal(b.searchMessages('old-doc','',150).length,20);
  assert.equal(a.searchMessages('old-doc169').length,1);
  assert.equal(db.prepare("SELECT count(*) n FROM hh_messages WHERE body LIKE 'old-doc%'").get().n,170);
  a.dispose();b.dispose();
});

test('其他窗口移动根目录后撤销旧预览，过期登记不能覆盖新映射',async t=>{
  const {Workspace}=context(t);const main=new Workspace();await main.open({});
  const entry=main.registerSpace('甲','docs','',false);
  const a=new Workspace('local','personal',undefined,entry.id),b=new Workspace('local','personal',undefined,entry.id);
  await a.open({});await b.open({});
  a.changeDocument(a.chat.session,'docs/AGENTS.md','旧规则');
  const rules=a.previewRules('docs',256);a.applyRules(a.chat.session,'docs',256,rules);
  b.registerSpace('甲','other','',true);
  a.chat.draft='检查旧版';await a.send();
  assert.equal(a.chat.draft,'检查旧版');
  assert.equal(a.activeRules.length,0);
  assert.throws(()=>a.previewRules('docs',256));a.chat.draft='';
  assert.throws(()=>a.registerSpace('旧版','docs','',true));
  assert.throws(()=>main.registerSpace('目录','../tmp','',false));
  main.dispose();a.dispose();b.dispose();
});

test('分段结果跨代理对查至末尾，超限、片段损坏、跨会话和到期均拒绝',async t=>{
  const {Workspace,db}=context(t),w=new Workspace();await w.open({});
  const s=w.chat.session;w.changeDocument(s,'memo.txt','本机');
  const scope=db.prepare('select scope from hh_chats').get().scope;
  const body='z'.repeat(8191)+'🐋'+'x'.repeat(253944)+'结束HX204';
  assert.equal(body.length,runtime.RESULT_CAPACITY);
  const parts=runtime.resultParts(body);
  assert.ok(parts.every(p=>p.isWellFormed()&&p.length<=8192));assert.equal(parts.join(''),body);
  assert.match(w.library.archive(scope,'over','日志',body+'a'),/超出本机容量/);
  assert.match(w.library.archive(scope,'log','日志',body),/仅显示开头/);
  assert.throws(()=>w.library.archive(scope,'log','日志',body));
  const tail=w.searchReferences('HX204','output')[0];assert.ok(tail.excerpt.endsWith('HX204'));
  assert.equal(w.resultPage(s,tail,body.length-420).excerpt,body.slice(-420));
  assert.ok(w.setReferences(s,[tail]));w.select('');assert.equal(w.setReferences(w.chat.session,[tail]),false);
  w.select(s);assert.ok(w.setReferences(s,[tail]));
  db.exec("UPDATE hh_output_parts SET body='破损' WHERE part=1");
  assert.equal(w.setReferences(s,[tail]),false);assert.throws(()=>w.resultPage(s,tail,0));
  w.library.archive(scope,'new','结果',body.slice(-10000));
  const found=w.searchReferences('HX204','output');assert.equal(found.length,1);
  db.exec('UPDATE hh_output_meta SET expires=0');
  assert.equal(w.setReferences(s,found),false);assert.deepEqual(w.searchReferences('','output'),[]);
  for(const table of ['hh_output_meta','hh_output_parts','hh_outputs'])assert.equal(db.prepare('SELECT COUNT(*) n FROM '+table).get().n,0);
  w.dispose();
});

test('单元格、双引号、跨行、PDF 提取页与 DOCX 文本段均按真实命中位置显示',async t=>{
  const {Workspace}=context(t),w=new Workspace();await w.open({});const s=w.chat.session;
  const text='标题,年度,指标\r\n"备注, ""内部""\n进度",2026,完成\r\n明年,2027,计划';
  w.changeDocument(s,'table.csv',text);const v=w.artifact(s,'table.csv');
  const a=w.locateCopy(s,v,'完成',0);assert.match(a.label,/单元格 C2/);
  assert.equal(w.searchReferences('计划','file')[0].label.includes('C3'),true);
  assert.ok(w.setReferences(s,[a]));assert.equal(w.setReferences(s,[{...a,focus:0}]),false);
  for(const [name,value,key,place] of [
    ['a.csv',','.repeat(26)+'ok','ok','AA1'],
    ['a.pdf.txt','[第 1 页]\n首页\n[第 4 页]\n尾页','尾页','第 4 页'],
    ['b.pdf.txt','没有标记','没有','页码未定位'],
    ['a.docx.txt','一\n二\n三','三','提取段 3']
  ])assert.ok(runtime.documentPlace(name,value,value.indexOf(key)).includes(place));
  w.dispose();
});

test('来源绑定、重名与重复导入、撤销及删除重建均严格区分附件身份',async t=>{
  const {Workspace,textDigest,db}=context(t);const w=new Workspace();await w.open({});const s=w.chat.session;
  const doc={name:'需求.md',text:'验收甲'},link={original:textDigest('path'),baseline:textDigest(doc.text)};
  assert.equal(w.importCopy(s,doc,link),doc.name);assert.equal(w.importCopy(s,doc,link),doc.name);
  const changed={...doc,text:'验收乙'};
  assert.equal(w.importCopy(s,changed,{...link,baseline:textDigest(changed.text)}),'需求-2.md');
  assert.equal(w.names.length,2);const hit=w.searchReferences('验收甲','file')[0];
  const v=w.artifact(s,doc.name);assert.equal(hit.attachment,v.id);
  w.saveProjectContext(s,'核对',[hit],false);const ctx=w.projectContexts(s)[0].id;
  assert.equal(runtime.compareOriginal(v,link.original,link.baseline),'');
  assert.match(runtime.compareOriginal(v,'another',link.baseline),/并非原件/);
  assert.match(runtime.compareOriginal(v,link.original,'changed'),/原件已变化/);
  assert.match(runtime.firstDifference('一\n甲','一\n乙'),/第 2 行/);
  w.revokeSource(s,v);assert.throws(()=>w.checkArtifact(s,v));assert.equal(w.setReferences(s,[hit]),false);
  assert.equal(w.artifact(s,doc.name).original,'');assert.equal(w.inspectContext(s,ctx).checks[0].status,'已失效');
  w.changeDocument(s,doc.name);w.importCopy(s,doc,link);assert.equal(w.setReferences(s,[hit]),false);
  assert.equal(w.readDocument('需求-2.md'),'验收乙');w.remove(s);
  assert.equal(db.prepare('select count(*) n from hh_sources').get().n,0);w.dispose();
});

test('保存回答持久关联引用版本与生成步骤，分享仅记动作，过时审批无效',async t=>{
  const {Workspace,db}=context(t);let w=new Workspace();await w.open({});const s=w.chat.session;
  w.changeDocument(s,'brief.md','材料 HX912');const hit=w.searchReferences('HX912','file')[0];
  assert.ok(w.setReferences(s,[hit]));w.chat.draft='整理';await w.send();
  const name=w.saveAnswer(s);assert.equal(w.saveAnswer(s),name);assert.equal(w.readDocument(name),w.lastAnswer);
  const version=w.artifact(s,name);assert.match(version.step,/回答 #/);assert.ok(version.sources[0].includes(hit.version.slice(0,12)));
  w.recordDelivery(s,version,'另存','结果.md',Date.now());w.reviseCopy(s,version,'新稿');
  assert.throws(()=>w.recordDelivery(s,version,'分享面板','正文',Date.now()));
  assert.throws(()=>w.saveAnswer(s));const latest=w.artifact(s,name);
  w.recordDelivery(s,latest,'分享面板','系统分享 · 仅正文',Date.now());w.dispose();
  w=new Workspace();await w.open({});w.select(s);
  const history=w.deliveryHistory(s,name);assert.equal(history.length,2);assert.equal(history[1].version.digest,version.digest);
  assert.equal(history[0].action,'分享面板');assert.doesNotMatch(JSON.stringify(history),/HX912/);
  w.remove(s);for(const table of ['hh_receipts','hh_evidence'])assert.equal(db.prepare('select count(*) n from '+table).get().n,0);
  w.dispose();
});

test('图片确认只适用于原图、原模型和原问题，换图或编辑后必须重新确认',async t=>{
  const {Workspace}=context(t);const w=new Workspace();await w.open({});const sent=[];
  await w.connect({async stream(req){sent.push(req);return finish()}},'test',true,{...route,provider:'custom'});
  const s=w.chat.session,a='data:image/png;base64,iVBORw0KGgo=',b='data:image/png;base64,iVBORw0KGgk=';
  w.attachImage(s,'photo.png',a);w.chat.draft='看图';await w.send(true);assert.equal(sent.length,0);
  w.chat.draft='换个问题';await w.send(true);assert.equal(sent.length,0);
  w.attachImage(s,'photo.png',b);await w.send(true);assert.equal(sent.length,0);
  await w.send(true);assert.equal(sent[0].messages.at(-1).image,b);w.dispose();
});

test('原件二次校验、授权撤回、写后恢复和非空目标保护均在文件边界生效', async t=>{
  const {textDigest}=context(t);
  const hash=bytes=>require('node:crypto').createHash('sha256').update(bytes).digest('hex');
  const util={TextEncoder:class{encodeInto(s){return new TextEncoder().encode(s)}},
    TextDecoder:{create:()=>({decodeToString:b=>new TextDecoder().decode(b)})}};
  const original='/local/a.txt', before='原始版本', body='新稿';
  let raw=Buffer.from(before),writeCount=0,locked=false,revoked=false,fail=false,target='/local/b.txt';
  const file={name:'a.txt',fd:3,tryLock(){if(revoked)throw Error('revoked');locked=true}};
  const io={OpenMode:{READ_WRITE:2,READ_ONLY:0,WRITE_ONLY:1,NOFOLLOW:4},openSync:()=>file,open:async()=>file,
    closeSync(){locked=false},close:async()=>{},statSync:()=>({isFile:()=>true,size:raw.length}),
    readSync(fd,buf,options){assert.equal(options.offset,0);new Uint8Array(buf).set(raw);return raw.length},
    writeSync(fd,buf,options){assert.equal(locked,true);writeCount++;raw=Buffer.from(buf);
      if(fail){fail=false;return raw.length-1}return raw.length},
    truncateSync(fd,size){raw=raw.subarray(0,size)},fdatasyncSync(){}};
  const picker={DocumentViewPicker:class{select(){return [original]}save(){return [target]}}};
  const files=new Function('fileIo','picker','util','textDigest','byteDigest','compareOriginal','firstDifference',
    stripTypeScriptTypes(source('packages/harness-workbench/src/main/ets/ProjectPicker'),{mode:'transform'})+
    '\nreturn {reviewOriginal,writeOriginal,saveCopy}')(io,picker,util,textDigest,hash,runtime.compareOriginal,runtime.firstDifference);
  const v={original:textDigest(original),baseline:textDigest(before),digest:textDigest(body)};
  assert.ok((await files.reviewOriginal({},v,body)).allowed);
  revoked=true;assert.throws(()=>files.writeOriginal(original,v,body),/revoked/);revoked=false;
  raw=Buffer.from('外部更新');assert.throws(()=>files.writeOriginal(original,v,body),/Original changed/);
  assert.equal((await files.reviewOriginal({},v,body)).allowed,false);
  await assert.rejects(files.saveCopy({},'a.txt',body,()=>{},v.original),/Nonempty/);
  target=original;await assert.rejects(files.saveCopy({},'a.txt',body,()=>{},v.original),/Original selected/);
  assert.equal(writeCount,0);raw=Buffer.from(before);fail=true;
  assert.throws(()=>files.writeOriginal(original,v,body),/Restored/);assert.equal(raw.toString(),before);
  files.writeOriginal(original,v,body);assert.equal(raw.toString(),body);assert.equal(locked,false);
});

test('本机版本命令逐次审批，设备接口不可用时只返回不可用',async t=>{
  const {Workspace}=context(t);
  const desk=new Workspace();await desk.open({});
  t.after(()=>desk.dispose());
  let result;
  await desk.connect({async stream(req){
    if(result===undefined){result='requested';return proposal('version','run_command',{command:'runtime'})}
    result=req.messages.at(-1).content;return finish();
  }},'demo',false,route);
  await desk.enableFiles(true);
  desk.chat.draft='检查运行时';
  const turn=desk.send();
  await until(()=>desk.remoteReview);
  assert.equal(desk.remoteReview.tool,'run_command');
  desk.reviewRemote(desk.remoteReview,true);
  await turn;
  assert.match(result,/本机版本不可用/);
});

test('执行环境不接受与策略冲突的进程树和网络隔离声明',t=>{
  const {parseStationManifest}=context(t);
  const info={platform:'win32',node:'v24.15.0',network:false,tree:false,files:'host',limits:false};
  const read=execution=>parseStationManifest(JSON.stringify({id:'app',execution,files:[],revision:'b'.repeat(64),
    commands:[{id:'offline',title:'离线',missing:['network'],publishOutput:false,timeoutMs:5000,
      variants:[{id:'test',title:'测试'}]}]}),'app');
  assert.equal(read(info).commands[0].missing[0],'network');
  for(const invalid of [{network:true},{tree:true},{limits:true},{files:'read-only'},{node:'v24 ok'}])
    assert.throws(()=>read({...info,...invalid}));
});

test('电脑使用只发送已确认主屏与问题，不附加工具和历史，不持久化图片，不重发',async t=>{
  const {Workspace,db}=context(t);
  const desk=new Workspace();await desk.open({});
  const sent=[];
  const client=runtime.LLM.create(route,{async send(wire,receive){
    sent.push(JSON.parse(wire.body));
    receive(Buffer.from('data: '+JSON.stringify({choices:[{delta:{content:'卡片'},finish_reason:'stop'}]})+'\n\ndata: [DONE]\n\n'));
  }});
  await desk.connect(client,route.model,true,route,true);
  desk.chat.draft='之前的消息';await desk.send();
  assert.equal(sent.length,1);
  assert.equal(desk.visionAvailable,true);
  assert.equal(desk.screenAvailable,true);
  await desk.setComputer(true,{});
  desk.chat.draft='绿色按钮是什么？';
  const image='data:image/jpeg;base64,/9j/AAAA';
  await desk.observeWindow(async()=>image,'整个主屏');
  assert.equal(desk.windowPreview,image);
  await desk.send(true);
  assert.equal(sent.length,1);
  await Promise.all([desk.confirmWindow(),desk.confirmWindow()]);
  assert.equal(sent.length,2);
  assert.equal(sent[1].tools,undefined);
  assert.equal(sent[1].messages.length,1);
  assert.equal(sent[1].messages[0].content[1].image_url.url,image);
  assert.match(sent[1].messages[0].content[0].text,/绿色按钮/);
  assert.doesNotMatch(JSON.stringify(sent[1]),/之前的消息/);
  assert.doesNotMatch(JSON.stringify(db.prepare('select * from harness_events').all()),/base64|\/9j\//);
  assert.equal(desk.windowPreview,'');assert.equal(desk.chat.draft,'');
  desk.dispose();
});

test('电脑使用在问题改变、主动取消、退到后台、切换模型或过期时不发送，保留原草稿',async t=>{
  const {Workspace}=context(t);
  const desk=new Workspace();await desk.open({});
  let sent=0;
  const client=runtime.LLM.create(route,{async send(){sent++;throw Error('unexpected')}});
  await desk.connect(client,route.model,false,route,true);
  const read=async()=>'data:image/jpeg;base64,/9j/AAAA';
  await desk.setComputer(true,{});
  desk.chat.draft='观察';
  await desk.observeWindow(read,'整个主屏');
  desk.chat.draft='改变问题';
  await desk.confirmWindow();
  assert.equal(desk.chat.draft,'改变问题');
  await desk.observeWindow(async()=>{throw Error('denied')},'整个主屏');
  assert.equal(desk.windowPreview,'');
  await desk.observeWindow(read,'整个主屏');
  desk.windowUntil=Date.now()-1;
  await desk.confirmWindow();
  let done,signal;
  const work=desk.observeWindow(s=>{signal=s;return new Promise(resolve=>{done=resolve})},'整个主屏');
  desk.discardWindow();assert.ok(signal.isCancelled());
  done(await read());await work;
  assert.equal(desk.windowPreview,'');
  await desk.observeWindow(read,'整个主屏');desk.visible(false);
  assert.equal(desk.windowPreview,'');assert.equal(desk.computer,false);
  desk.visible(true);await desk.setComputer(true,{});
  await desk.observeWindow(read,'整个主屏');
  await desk.useModel({...route,model:'unknown'},'fixture',false);
  assert.equal(desk.visionAvailable,false);assert.equal(desk.screenAvailable,false);
  assert.equal(desk.windowPreview,'');assert.equal(desk.computer,false);
  await desk.setComputer(true,{});assert.equal(desk.computer,false);
  await desk.confirmWindow();assert.equal(sent,0);
  desk.dispose();
});

test('电脑操作的发送、授权与执行各自审批，旧按钮与重复提交不能推进后续步骤',async t=>{
  const events=[];
  class Task {
    stop(){events.push('stop')}
    async run(goal,review){
      const action={goal,target:'看板',label:'卡片',expiresAt:Date.now()+20000};
      const data={model:route.model,endpoint:route.baseURL,goal,frame:{state:'列表',controls:[{id:'card',label:'卡片'}]}};
      if(!await review.preview(1,data))return {status:'denied',verified:0};
      events.push('send');
      if(!await review.requestInput(1,action))return {status:'denied',verified:0};
      events.push('authorize');
      if(!await review.confirm(1,action))return {status:'denied',verified:0};
      events.push('execute');
      return {status:'completed',verified:1};
    }
  }
  const {Workspace}=context(t,false,Task);
  const desk=new Workspace();await desk.open({});
  t.after(()=>desk.dispose());
  const client=runtime.LLM.create(route,{async send(){throw Error('unexpected')}});
  await desk.connect(client,route.model,false,route,true);
  await desk.setComputer(true,{});desk.chat.draft='切换视图';
  const work=desk.runPcTask({});
  const first=desk.pcReview;
  assert.equal(first.button,'发送本步');assert.match(first.details,/状态　列表/);
  await desk.runPcTask({});assert.equal(first,desk.pcReview);
  desk.answerPc(first,true);await until(()=>desk.pcReview);
  const grant=desk.pcReview;
  desk.answerPc(first,true);assert.equal(desk.pcReview,grant);
  assert.deepEqual(events,['send']);
  desk.answerPc(grant,true);await until(()=>desk.pcReview);
  assert.equal(desk.pcReview.button,'执行一次');
  desk.answerPc(grant,true);assert.deepEqual(events,['send','authorize']);
  desk.answerPc(desk.pcReview,true);await work;
  assert.deepEqual(events,['send','authorize','execute']);
  assert.match(desk.pcCompletion,/已验证 1 步/);assert.equal(desk.chat.draft,'');
  assert.equal(desk.observing,false);assert.equal(desk.pcReview,undefined);
});

test('电脑操作退到后台、改变问题、过期、换模型或接管时丢弃待审批动作',async t=>{
  let executed=0;
  class Task {
    stop(){}
    async run(goal,review){
      if(await review.confirm(2,{goal,target:'看板',label:'卡片',expiresAt:Date.now()+20000}))executed++;
      return {status:'denied',verified:1};
    }
  }
  const {Workspace}=context(t,false,Task);
  const desk=new Workspace();await desk.open({});
  t.after(()=>desk.dispose());
  const client=runtime.LLM.create(route,{async send(){throw Error('unexpected')}});
  for(const reason of ['hidden','draft','expired','discard','model','deny']){
    desk.visible(true);await desk.connect(client,route.model,false,route,true);
    await desk.setComputer(true,{});desk.chat.draft='切换视图';
    const work=desk.runPcTask({});
    const old=desk.pcReview;assert.equal(old.step,2);
    if(reason==='hidden')desk.visible(false);
    if(reason==='draft')desk.chat.draft='新任务';
    if(reason==='expired')old.expiresAt=Date.now()-1;
    if(reason==='discard')desk.discardWindow();
    if(reason==='model')await desk.connect(client,route.model,false,route,true);
    desk.answerPc(old,reason!=='deny');await work;
    assert.equal(executed,0);assert.equal(desk.pcReview,undefined);
    assert.equal(desk.pcProgress,'');assert.equal(desk.observing,false);
  }
});

test('主屏选择指引后不会再走问答发送路径，重复复核和迟到响应不能恢复过期画面',async t=>{
  const counts={sent:0,reads:0};
  let release;
  class Guide {
    constructor(frame,signal){this.signal=signal}
    async suggest(){counts.sent++;return '标签页'}
    async check(read){await read(this.signal);return {x:400,y:320,label:'标签页'}}
  }
  const {Workspace,db}=context(t,false,undefined,Guide);
  const desk=new Workspace();await desk.open({});t.after(()=>desk.dispose());
  await desk.connect(runtime.LLM.create(route,{send:()=>assert.fail()}),route.model,false,route,true);
  const frame={layout:'layout',region:{width:1560,height:1040},data:'data:image/jpeg;base64,/9j/AAAA'};
  await desk.setComputer(true,{});desk.chat.draft='找到按钮';
  await desk.observeWindow(async()=>frame.data,'仅本窗口');
  assert.equal(desk.canGuide,false);desk.discardWindow();
  await desk.observeWindow(async()=>frame,'整个主屏');
  await Promise.all([desk.suggestDesktop(),desk.suggestDesktop(),desk.confirmWindow()]);
  assert.equal(counts.sent,1);assert.equal(desk.guideLabel,'标签页');
  await desk.confirmWindow();assert.equal(desk.guidePoint,undefined);
  const read=async()=>{counts.reads++;return frame};
  await Promise.all([desk.recheckDesktop(read),desk.recheckDesktop(read)]);
  assert.equal(desk.guidePoint.x,400);assert.equal(counts.reads,1);
  desk.discardWindow();assert.equal(desk.guidePoint,undefined);assert.equal(desk.desktopFrame,undefined);
  await desk.observeWindow(async()=>frame,'整个主屏');
  await desk.suggestDesktop();
  const pending=desk.recheckDesktop(()=>new Promise(r=>{release=r}));
  desk.visible(false);release(frame);await pending;
  assert.equal(desk.windowPreview,'');assert.equal(desk.guidePoint,undefined);
  assert.equal(desk.guideLabel,'');assert.equal(desk.guideProgress,'');
  assert.equal(desk.chat.draft,'找到按钮');
  assert.doesNotMatch(JSON.stringify(db.prepare('select * from harness_events').all()),/base64|标签页/);
});

test('指引发图前重新绑定问题和期限，取消旧模型请求后不污染新预览',async t=>{
  let done,signal,sent=0;
  class Guide {
    constructor(frame,s){signal=s}
    async suggest(){sent++;return new Promise(r=>{done=r})}
  }
  const {Workspace}=context(t,false,undefined,Guide);
  const desk=new Workspace();await desk.open({});t.after(()=>desk.dispose());
  await desk.connect(runtime.LLM.create(route,{send:()=>assert.fail()}),route.model,false,route,true);
  const frame={layout:'desktop',region:{width:1560,height:1040},data:'data:image/jpeg;base64,/9j/AAAA'};
  const preview=()=>desk.observeWindow(async()=>frame,'整个主屏');
  await desk.setComputer(true,{});desk.chat.draft='两行\n问题';
  await preview();assert.equal(desk.canGuide,false);assert.match(desk.guideHint,/单行/);desk.discardWindow();
  desk.chat.draft='找到按钮';await desk.observeWindow(async()=>({...frame,layout:''}),'整个主屏');
  assert.equal(desk.canGuide,false);assert.match(desk.guideHint,/稳定/);desk.discardWindow();
  assert.equal(desk.guideHint,'');
  desk.chat.draft='旧目标';await preview();desk.chat.draft='另一个目标';
  await desk.suggestDesktop();assert.equal(sent,0);
  await preview();desk.windowUntil=Date.now()-1;await desk.suggestDesktop();assert.equal(sent,0);
  await preview();const work=desk.suggestDesktop();desk.discardWindow();
  assert.equal(signal.isCancelled(),true);
  desk.chat.draft='新任务';await preview();
  done('旧标记');await work;
  assert.equal(sent,1);assert.equal(desk.guideLabel,'');assert.equal(desk.windowPreview,frame.data);
  assert.equal(desk.chat.draft,'新任务');assert.equal(desk.canGuide,true);
});

test('视觉目标变化和未获得复核画面均清理指引，分别解释原因并保留问题',async t=>{
  class Guide {
    async suggest(){return '标签页'}
    async check(read){await read();return undefined}
  }
  const {Workspace}=context(t,false,undefined,Guide);
  const desk=new Workspace();await desk.open({});t.after(()=>desk.dispose());
  await desk.connect(runtime.LLM.create(route,{send:()=>assert.fail()}),route.model,false,route,true);
  const frame={layout:'desktop',region:{width:1560,height:1040},data:'data:image/jpeg;base64,/9j/AAAA'};
  await desk.setComputer(true,{});desk.chat.draft='新建标签页';
  for(const denied of [false,true]){
    await desk.observeWindow(async()=>frame,'整个主屏');await desk.suggestDesktop();
    await desk.recheckDesktop(async()=>{if(denied)throw Error('refused');return frame});
    assert.match(desk.chat.notice,denied?/重新授权/:/未能确认/);
    assert.equal(desk.canGuide,false);assert.equal(desk.guideLabel,'');assert.equal(desk.guidePoint,undefined);
    assert.equal(desk.windowPreview,'');assert.equal(desk.chat.draft,'新建标签页');
  }
});

test('电脑使用开启后直接交给模型，日历回执直接入会话且没有过程消息',async t=>{
  const {ScreenTask}=runtime.load('harness-computer',['src/main/ets/ScreenTask'],'ScreenTask');
  const {Workspace,db}=context(t,false,undefined,undefined,ScreenTask);
  const desk=new Workspace();await desk.open({});t.after(()=>desk.dispose());
  const client=runtime.LLM.create(route,{async send(){throw Error('Unexpected upload')}});
  await desk.connect(client,route.model,true,route,true);
  const goal='帮我在日历中创建一个日程：提醒我明天早上9点开会。';
  await desk.setComputer(true,{});desk.chat.draft=goal;
  let calls=0;
  const create=()=>({async agent(model,prompt,check,progress,submitted){
    assert.equal(model,client);assert.equal(prompt,goal);calls++;
    check();progress('仅测试的中间规划');submitted();
    return {text:'已创建并核对日程「开会」',tokens:21,frames:0};
  },close(){}});
  await desk.runScreen(create);
  assert.equal(calls,1);assert.equal(desk.pcReview,undefined);
  assert.equal(desk.lastAnswer,'已创建并核对日程「开会」');
  const events=JSON.stringify(db.prepare('select * from harness_events').all());
  assert.ok(events.includes(goal));
  assert.doesNotMatch(events,/仅测试的中间规划|calendar_create|base64/);
});

test('直接使用最近三轮已授权内容，每轮过期后不再发给模型',async t=>{
  const {ScreenTask}=runtime.load('harness-computer',['src/main/ets/ScreenTask'],'ScreenTask');
  const {Workspace}=context(t,false,undefined,undefined,ScreenTask);
  const desk=new Workspace();await desk.open({});t.after(()=>desk.dispose());
  const client=runtime.LLM.create(route,{async send(){throw Error('Unexpected upload')}});
  await desk.connect(client,route.model,true,route,true);
  await desk.setComputer(true,{});
  const received=[];
  const create=()=>({async agent(model,prompt,check,progress,submitted,options){
    received.push([...(options.earlier??[]),...(options.previous?[options.previous]:[])].map(v=>v.goal));
    return {text:'本轮回答',tokens:8,frames:1};
  },close(){}});
  const submit=async(n,expected)=>{
    desk.chat.draft='查资料'+n;
    const done=desk.runScreen(create);
    assert.equal(desk.pcReview,undefined);await done;
    assert.deepEqual(received.at(-1),expected);
  };
  for(let i=0;i<5;i++)await submit(i,Array.from({length:i},(_,n)=>'查资料'+n).slice(-3));
  desk.computerTurns[0].at-=601000;
  await submit(5,['查资料3','查资料4']);
  for(const turn of desk.computerTurns)turn.at-=601000;
  await submit(6,[]);
});

test('连续电脑任务披露同一会话上一轮与变更目标，清空开关后不再共享',async t=>{
  const {ScreenTask}=runtime.load('harness-computer',['src/main/ets/ScreenTask'],'ScreenTask');
  const {Workspace}=context(t,false,undefined,undefined,ScreenTask);
  const desk=new Workspace();await desk.open({});t.after(()=>desk.dispose());
  const client=runtime.LLM.create(route,{async send(){throw Error('Unexpected upload')}});
  await desk.connect(client,route.model,true,route,true);
  const first='明早九点开会，提醒我。',result='已创建日程「开会」';
  const previous=[];
  const create=()=>({async agent(model,prompt,check,progress,submitted,options){
    previous.push(options.previous);
    if(previous.length===2){
      const ok=await options.review('取消这条日程？','开会 · 09:00','确认取消日程');
      assert.ok(ok);
    }
    check();submitted();return {text:result,frames:0,tokens:3};
  },close(){}});
  await desk.setComputer(true,{});desk.chat.draft=first;
  await desk.runScreen(create);
  desk.chat.draft='取消刚才的会议';
  const b=desk.runScreen(create);
  await until(()=>desk.pcReview);
  assert.equal(desk.pcReview.button,'确认取消日程');
  desk.answerPc(desk.pcReview,true);await b;
  desk.setComputer(false);await desk.setComputer(true,{});desk.chat.draft='查阅下周活动';
  await desk.runScreen(create);
  assert.deepEqual(previous,[undefined,{goal:first,result},undefined]);
});

test('可见窗口操作独立确认落点，旧审批失效，只记录最终文字',async t=>{
  const {ScreenTask}=runtime.load('harness-computer',['src/main/ets/ScreenTask'],'ScreenTask');
  const {Workspace,db}=context(t,false,undefined,undefined,ScreenTask);
  const desk=new Workspace();await desk.open({});t.after(()=>desk.dispose());
  const client=runtime.LLM.create(route,{async send(){throw Error('Unexpected upload')}});
  await desk.connect(client,route.model,true,route,true);
  await desk.setComputer(true,{});desk.chat.draft='浏览器新建一个空白标签页';
  let inputs=0,closed=0;
  const create=()=>({
    async click(llm,action,check,progress,confirm,submitted){
      assert.equal(llm,client);assert.equal(action,'新建空白标签页');check();
      if(!await confirm({data:'data:image/jpeg;base64,/9j/AAAA',point:{x:400,y:500,label:'+'},ratio:5}))throw Error('Declined');
      check();submitted();inputs++;return {text:'已新建空白标签页。',frames:2,tokens:21}
    },close:()=>closed++
  });
  const first=desk.runScreen(create),ticket=desk.pcReview;
  assert.match(ticket.details,/目标工具栏/);
  desk.answerPc(ticket,true);await until(()=>desk.pcReview);
  const point=desk.pcReview;assert.match(point.preview.data,/^data:image/);assert.equal(point.button,'确认点击');
  desk.answerPc(point,false);await first;assert.equal(inputs,0);assert.equal(closed,1);
  assert.equal(desk.pcReview,undefined);assert.equal(desk.chat.draft,'浏览器新建一个空白标签页');
  const second=desk.runScreen(create);desk.answerPc(desk.pcReview,true);await until(()=>desk.pcReview);
  desk.answerPc(point,true);assert.equal(inputs,0);desk.answerPc(desk.pcReview,true);
  await second;assert.equal(inputs,1);assert.equal(closed,2);
  assert.equal(desk.lastAnswer,'已新建空白标签页。');
  const rows=JSON.stringify(db.prepare('select * from harness_events').all());
  assert.doesNotMatch(rows,/base64|\/9j\/|确认点击/);assert.match(rows,/已新建空白标签页/);
});

test('主屏按任务确认，只显示和存储最后的文字，取消时不触发采集',async t=>{
  const {ScreenTask}=runtime.load('harness-computer',['src/main/ets/ScreenTask'],'ScreenTask',{
    setTimeout:(fn,n)=>setTimeout(fn,n<5000?0:n)
  });
  const {Workspace,db}=context(t,false,undefined,undefined,ScreenTask);
  const desk=new Workspace();await desk.open({});t.after(()=>desk.dispose());
  const sent=[],frames=[];
  const client=runtime.LLM.create(route,{async send(wire,receive){
    sent.push(JSON.parse(wire.body));
    const content=JSON.stringify(sent.length===1?{action:'open'}:{action:'done',text:'本周五是 25 日。'});
    receive(Buffer.from('data: '+JSON.stringify({choices:[{delta:{content},finish_reason:'stop'}]})+'\n\ndata: [DONE]\n\n'));
  }});
  const create=()=>({
    next:async()=>{frames.push('read');return 'data:image/jpeg;base64,/9j/'+(frames.length===1?'AAAA':'BBBB')},
    open:async target=>{frames.push(target)},
    close:()=>frames.push('close')
  });
  await desk.connect(client,route.model,true,route,true);
  await desk.setComputer(true,{});desk.chat.draft='用日历看看本周五是几号';
  const rejected=desk.runScreen(create);
  const old=desk.pcReview;assert.equal(old.button,'授权本次任务');
  desk.answerPc(old,false);await rejected;
  assert.equal(frames.length,0);assert.equal(sent.length,0);
  const pending=desk.runScreen(create);
  desk.answerPc(old,true);assert.equal(frames.length,0);
  desk.answerPc(desk.pcReview,true);
  await pending;
  assert.deepEqual(frames,['read','系统日历','read','close']);
  assert.equal(desk.pcReview,undefined);
  assert.equal(desk.windowPreview,'');assert.equal(desk.observing,false);
  assert.equal(sent.length,2);
  for(const data of sent){
    assert.equal(data.messages.length,2);
    assert.equal(data.tools,undefined);
  }
  assert.match(JSON.stringify(sent[0]),/9j\/AAAA/);
  assert.match(JSON.stringify(sent[1]),/9j\/BBBB/);
  assert.doesNotMatch(JSON.stringify(sent[1]),/9j\/AAAA/);
  assert.equal(desk.lastAnswer,'本周五是 25 日。');
  const rows=JSON.stringify(db.prepare('select * from harness_events').all());
  assert.match(rows,/本周五是几号/);assert.match(rows,/本周五是 25 日/);
  assert.doesNotMatch(rows,/base64|\/9j\/|allowed|action.*(?:done|open)/);
});

test('主屏任务在等帧时退后台，关流、保留问题、禁止后续模型请求',async t=>{
  const {ScreenTask}=runtime.load('harness-computer',['src/main/ets/ScreenTask'],'ScreenTask');
  const {Workspace}=context(t,false,undefined,undefined,ScreenTask);
  const desk=new Workspace();await desk.open({});t.after(()=>desk.dispose());
  let done,closed=0,calls=0;
  const client=runtime.LLM.create(route,{async send(){calls++}});
  await desk.connect(client,route.model,false,route,true);
  await desk.setComputer(true,{});desk.chat.draft='看看屏幕';
  const work=desk.runScreen(()=>({next:()=>new Promise(r=>{done=r}),close:()=>closed++}));
  desk.answerPc(desk.pcReview,true);await until(()=>done);
  desk.visible(false);await work;
  done('data:image/jpeg;base64,/9j/AAAA');
  await new Promise(r=>setImmediate(r));
  assert.equal(closed,1);assert.equal(calls,0);
  assert.equal(desk.chat.draft,'看看屏幕');assert.equal(desk.computer,false);
});

test('指定窗口滚动在本地核对，旧步骤、失效授权和未完成的任务不写入对话',async t=>{
  const {ScreenTask}=runtime.load('harness-computer',['src/main/ets/ScreenTask'],'ScreenTask');
  const {Workspace,db}=context(t,false,undefined,undefined,ScreenTask);
  const desk=new Workspace();await desk.open({});t.after(()=>desk.dispose());
  const client=runtime.LLM.create(route,{async send(){throw Error('Unexpected upload')}});
  await desk.connect(client,route.model,true,route,true);
  await desk.setComputer(true,{});desk.chat.draft='在阅读手记中点击删除';
  const sent=[];
  const create=()=>({
    async flow(llm,plan,check,progress,confirm,submit){
      for(let i=0;i<plan.steps.length;i++){
        check();
        if(!await confirm({data:'data:image/jpeg;base64,/9j/AAAA',ratio:2.5,step:i+1,title:plan.title,
          wheel:plan.steps[i].kind!==3,point:{x:500,y:500,label:plan.steps[i].label}}))throw Error('Declined');
        check();submit();sent.push(plan.steps[i].kind);
      }
      return {text:'已在阅读手记完成滚动。',frames:0,tokens:0};
    },close(){}
  });
  await desk.runScreen(create);assert.equal(desk.pcReview,undefined);assert.match(desk.chat.notice,/窗口标题/);
  desk.chat.draft='在阅读手记中点击第二章，再向下滚动';
  const first=desk.runScreen(create);assert.match(desk.pcReview.details,/最多 2 张/);
  desk.answerPc(desk.pcReview,true);await until(()=>desk.pcReview);
  const prior=desk.pcReview;
  desk.answerPc(prior,true);await until(()=>desk.pcReview);
  assert.equal(desk.pcReview.step,2);assert.equal(desk.pcReview.button,'确认滚动');
  desk.answerPc(prior,true);desk.answerPc(desk.pcReview,false);await first;
  assert.deepEqual(sent,[3]);assert.match(desk.chat.notice,/不会自动重试/);
  desk.chat.draft='在阅读手记中向下滚动';
  const second=desk.runScreen(create);assert.match(desk.pcReview.details,/不调用模型/);
  desk.answerPc(desk.pcReview,true);await until(()=>desk.pcReview);desk.answerPc(desk.pcReview,true);await second;
  assert.deepEqual(sent,[3,4]);assert.equal(desk.lastAnswer,'已在阅读手记完成滚动。');
  const events=JSON.stringify(db.prepare('select * from harness_events').all());
  assert.doesNotMatch(events,/第二章|base64|\/9j\/|确认滚动/);
});

test('自动选窗先说明整屏外发与窗口数量，拒绝后不采集，授权后用同一目标完成两处查找',async t=>{
  const {ScreenTask}=runtime.load('harness-computer',['src/main/ets/ScreenTask'],'ScreenTask');
  const {Workspace,db}=context(t,false,undefined,undefined,ScreenTask);
  const desk=new Workspace();await desk.open({});t.after(()=>desk.dispose());
  const client=runtime.LLM.create(route,{async send(){throw Error('Unexpected upload')}});
  await desk.connect(client,route.model,true,route,true);await desk.setComputer(true,{});
  let started=0;
  const host=()=>({async flow(llm,plan,check,progress,confirm,submitted){
    started++;assert.deepEqual(plan.goals,['活动时间','集合地点']);
    check();submitted();submitted();return {text:'周六在书屋集合。',frames:7,tokens:35};
  },close(){}});
  desk.chat.draft='分别查找活动时间和集合地点';
  const declined=desk.runScreen(host),ticket=desk.pcReview;
  assert.match(ticket.details,/整个主屏/);assert.match(ticket.details,/选择 2 个/);
  assert.match(ticket.details,/最多 16 张/);assert.ok(ticket.details.includes(desk.destination));
  desk.answerPc(ticket,false);await declined;assert.equal(started,0);
  const work=desk.runScreen(host);desk.answerPc(desk.pcReview,true);await work;
  assert.equal(started,1);assert.equal(desk.lastAnswer,'周六在书屋集合。');
  assert.doesNotMatch(JSON.stringify(db.prepare('select * from harness_events').all()),/base64|\/9j\/|窗口编号/);
});

test('主屏自动查找显示范围和接收方，身份确认后不需要单步审批，键入请求不触发模型',async t=>{
  const {ScreenTask}=runtime.load('harness-computer',['src/main/ets/ScreenTask'],'ScreenTask');
  const {Workspace,db}=context(t,false,undefined,undefined,ScreenTask);
  const desk=new Workspace();await desk.open({});t.after(()=>desk.dispose());
  const client=runtime.LLM.create(route,{async send(){throw Error('Unexpected upload')}});
  await desk.connect(client,route.model,true,route,true);await desk.setComputer(true,{});
  let asked=0;
  const host=()=>({async flow(llm,plan,check,progress,confirm,submitted,identify){
    asked++;assert.equal(plan.find,'第二章的简介');
    assert.ok(await identify('data:image/jpeg;base64,/9j/PRIVATE'));
    check();submitted();
    submitted();return {text:'画面显示“城市漫步”。',frames:2,tokens:27};
  },close(){}});
  desk.chat.draft='在阅读手记中输入明天的计划';await desk.runScreen(host);
  assert.match(desk.chat.notice,/手动输入/);assert.equal(asked,0);assert.equal(desk.pcReview,undefined);
  desk.chat.draft='在阅读手记中找到第二章的简介';
  const task=desk.runScreen(host),details=desk.pcReview.details;
  assert.match(details,/最多 16 张/);assert.match(details,/8 步/);assert.equal(desk.pcReview.button,'授权自动查找');
  assert.ok(details.includes(desk.destination));assert.match(details,/第二章的简介/);
  desk.answerPc(desk.pcReview,true);await until(()=>desk.pcReview);
  const identity=desk.pcReview;
  assert.equal(identity.button,'确认窗口');assert.match(identity.identity,/PRIVATE/);assert.equal(identity.preview,undefined);
  desk.answerPc(identity,true);await task;assert.equal(desk.pcReview,undefined);
  assert.equal(asked,1);assert.equal(desk.lastAnswer,'画面显示“城市漫步”。');
  assert.doesNotMatch(JSON.stringify(db.prepare('select * from harness_events').all()),/base64|\/9j\/|点击第二章|明天的计划/);
});

test('开关授权后第一条及后续任务不再弹卡，拒绝具体变更、停止当前任务都不结束共享',async t=>{
  const {ScreenTask}=runtime.load('harness-computer',['src/main/ets/ScreenTask'],'ScreenTask');
  const {Workspace}=context(t,false,undefined,undefined,ScreenTask);
  const desk=new Workspace();await desk.open({});t.after(()=>desk.dispose());
  const client=runtime.LLM.create(route,{async send(){throw Error('Unexpected upload')}});
  await desk.connect(client,route.model,true,route,true);
  const values=[];
  const create=()=>({async agent(model,goal,check,progress,sent,options){
    values.push(options.sharing);
    if(goal==='修改')assert.equal(await options.review('更新文件？','内容','确认写入'),false);
    if(goal==='停止')return new Promise(()=>{});
    return {text:'OK',frames:1,tokens:1};
  },close(){}});
  let prompts=0;
  const start=async()=>{
    await desk.setComputer(true,{grant:()=>prompts++});
    assert.ok(desk.computer);assert.ok(desk.desktopSharing.active);assert.equal(desk.pcReview,undefined);
    return desk.desktopSharing;
  };
  const first=await start();assert.equal(values.length,0);
  assert.equal(await start(),first);assert.equal(prompts,1);
  desk.chat.draft='看主屏';await desk.runScreen(create);
  desk.chat.draft='修改';const next=desk.runScreen(create);
  await until(()=>desk.pcReview);
  assert.equal(desk.pcReview.button,'确认写入');
  desk.answerPc(desk.pcReview,false);await next;assert.equal(desk.computer,true);
  desk.chat.draft='停止';const pending=desk.runScreen(create);desk.discardWindow();await pending;
  desk.chat.draft='再看看';await desk.runScreen(create);
  assert.equal(prompts,1);assert.deepEqual(values,[first,first,first,first]);
  await desk.setComputer(false);assert.equal(desk.computer,false);assert.equal(first.active,false);
  const second=await start();assert.notEqual(first,second);
  second.close();assert.equal(desk.computer,false);
  await start();desk.visible(false);assert.equal(desk.computer,false);
  desk.visible(true);await start();desk.select('');assert.equal(desk.computer,false);
  await start();await desk.connect(client,route.model,true,route,true);assert.equal(desk.computer,false);
  await start();desk.chat.session+='-other';desk.chat.draft='结束';await desk.runScreen(create);
  assert.equal(values.length,4);assert.equal(desk.computer,false);assert.equal(desk.pcReview,undefined);
});

test('授权请求期间禁发、拒绝保持关闭，迟到的系统回调不能恢复已关闭或新开的会话',async t=>{
  const {Workspace}=context(t,false);
  const desk=new Workspace();await desk.open({});t.after(()=>desk.dispose());
  let calls=0;
  const client=runtime.LLM.create(route,{async send(){calls++;throw Error('Unexpected upload')}});
  await desk.connect(client,route.model,true,route,true);
  desk.chat.draft='保留我的输入';
  await desk.setComputer(true,{grant:()=>{throw Error('Denied')}});
  assert.equal(desk.computer,false);assert.equal(desk.authorizingComputer,false);assert.match(desk.chat.notice,/权限|授权/);
  for(const change of ['off','background','select']){
    let resolve;
    const ready=new Promise(r=>resolve=r);
    const work=desk.setComputer(true,{grant:()=>ready});
    await until(()=>desk.authorizingComputer);
    await desk.setComputer(true,{grant:()=>calls++});
    await desk.send();await desk.runScreen(()=>calls++);
    assert.equal(desk.computer,false);assert.equal(calls,0);
    if(change==='off')await desk.setComputer(false);
    if(change==='background'){desk.visible(false);desk.visible(true)}
    if(change==='select')desk.select('');
    assert.equal(desk.authorizingComputer,false);
    await desk.setComputer(true,{});
    const newer=desk.desktopSharing;
    resolve();await work;
    assert.ok(desk.computer);assert.equal(desk.desktopSharing,newer);
    await desk.setComputer(false);
  }
});
