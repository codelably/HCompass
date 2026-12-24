const {test}=require('node:test');
const assert=require('node:assert/strict');
const {AgentHost,AgentSession,AgentSpace,AgentLinks,LearnWeb,TurnSignal,agentPreset}=require('./harness-runtime.cjs');
const id={account:'local',workspace:'test',session:'one'};
const policy={permitted:()=>true,review:async()=>({allow:true})};
const signal=()=>new TurnSignal();
const reply=text=>({text,calls:[],totalTokens:5});
const provider={stream:async()=>reply('done')};
const preset={name:'检查',version:1,groups:['jobs'],prompt:'核对来源',tools:[],skills:[]};
function pending() {
  let resolve;
  const wait=new Promise(r=>resolve=r);
  return {resolve,provider:{async stream(req,delta){assert.equal(req.tools.length,0);delta('partial');return wait}}};
}

test('后台任务流式读取、并发上限、等待超时及完成后停止无效', async()=>{
  const p=pending(),space=new AgentSpace(id,p.provider);
  const j=space.start('a'), other=space.start('b');
  space.start('c');
  assert.throws(()=>space.start('d'));
  assert.equal((await space.output(j,5,signal())).output,'partial');
  const cancelled=signal();cancelled.cancel();
  await assert.rejects(space.output(j,2,cancelled));
  await assert.rejects(space.output(j,10001,signal()));
  space.cancel(other);
  p.resolve(reply('done'));
  assert.equal((await space.output(j,500,signal())).tokens,5);
  assert.equal((await space.output(other,0,signal())).status,'cancelled');
  assert.throws(()=>space.cancel(j));
  space.close();
});

test('重建标记中断、任务释放且不重新请求，存储冲突前不派发',async()=>{
  let state='', count=0;
  const store={load:()=>state, save:(key,rev,s)=>{assert.equal(state?JSON.parse(state).revision:0,rev);state=s}};
  const p={stream(){count++;return new Promise(()=>{})}};
  const a=new AgentSpace(id,p,store);
  const c=a.create('a');a.change(c.id,1,'claim','甲');a.start('','甲',c.id,2);
  const b=new AgentSpace(id,p,store);
  assert.equal(b.snapshot().cards[0].status,'assigned');
  assert.equal(b.snapshot().jobs[0].status,'interrupted');
  assert.throws(()=>a.start('stale'));
  assert.throws(()=>new AgentSpace({...id,session:'other'},p,store));
  assert.equal(count,1);
  assert.throws(()=>a.close());
  b.close();
});

test('任务板竞争、依赖、移交、角色执行、快照隔离',async()=>{
  const seen=[];
  const space=new AgentSpace(id,{async stream(req){seen.push(req.messages[0].content);return reply('已核对')}});
  const a=space.create('a'),b=space.create('b',[a.id]);
  assert.throws(()=>space.create('x',['T99']));
  assert.throws(()=>space.change(b.id,1,'claim','丙'));
  space.change(a.id,1,'claim','甲');
  assert.throws(()=>space.change(a.id,1,'claim','乙'));
  assert.throws(()=>space.change(a.id,2,'handoff','乙','丙'));
  space.change(a.id,2,'handoff','甲','乙');
  const j=space.start('','乙',a.id,3);
  assert.throws(()=>space.change(a.id,4,'complete','乙','late'));
  await space.output(j,500,signal());
  space.change(b.id,1,'claim','丙');
  const k=space.start('','丙',b.id,2);
  await space.output(k,500,signal());
  assert.match(seen[1],/已核对/);
  const copy=space.snapshot();copy.cards[1].status='oops';
  assert.equal(space.snapshot().cards[1].status,'done');
  space.close();
});

test('可移植预设版本锁与回退，权限只取交集',()=>{
  const space=new AgentSpace(id,provider),s=new AgentSession(space);
  const text=JSON.stringify(preset);
  const v=space.savePreset(text,0);
  assert.throws(()=>space.savePreset(text,0));
  assert.throws(()=>agentPreset(JSON.stringify({...preset,script:'oops'})));
  assert.throws(()=>agentPreset(JSON.stringify({...preset,tools:['*']})));
  space.select(v);assert.equal(s.allows('job_start',true),false);
  s.grant(['team','jobs'],[]);
  assert.equal(s.allows('job_start',true),true);
  assert.equal(s.allows('team_task_create',true),false);
  assert.equal(s.allows('save_todos',false),false);
  const next=space.savePreset(JSON.stringify({...preset,version:2,groups:['team']}),1);
  space.select(next);assert.equal(s.allows('job_start',true),false);
  space.select(1);assert.equal(s.allows('job_start',true),true);
  space.select(0);assert.equal(s.allows('save_todos',false),true);s.close();
});

test('独立宿主经模型启动、读取结果、只通知一次、日志不改写原文、隔离会话',async t=>{
  const sent=[],approved=[];
  const host=await AgentHost.open({policy:{...policy,review:async t=>{approved.push(t.tool);return {allow:true}}},
    provider:{async stream(req){
      const m=req.messages.at(-1);
      if(m.content.startsWith('你的角色是'))return reply('任务结果');
      if(m.role==='tool')return reply(m.content);
      sent.push(m.content);
      if(m.content==='start')return {text:'',calls:[{id:'a',name:'job_start',arguments:'{"prompt":"inspect"}'}]};
      if(m.content.endsWith('check'))return {text:'',calls:[{id:'b',name:'job_output',arguments:'{"job_id":"J1","wait_ms":300}'}]};
      return reply('ok');
    }}});
  t.after(()=>host.close());
  const session=host.session(id),other={...id,session:'other'};
  assert.deepEqual(host.runtime.previewText(id,'x').tools,[]);
  session.grant(['jobs'],[]);
  assert.equal((await host.task(id,'a').run('start')).text,'J1');
  await session.space.output('J1',500,signal());
  assert.equal(host.runtime.previewText(other,'x').tools.length,0);
  await assert.rejects(host.session(other).space.output('J1',0,signal()));
  assert.match((await host.task(id,'b').run('check')).text,/任务结果/);
  await host.task(id,'c').run('again');
  assert.match(sent[1],/J1 completed/);assert.equal(sent[2],'again');
  assert.equal(host.task(id,'b').events()[0].text,'check');
  assert.deepEqual(approved,['job_start','job_output']);
  host.runtime.setPermissions(id,'readOnly');
  assert.deepEqual(host.runtime.previewText(id,'x').tools,['job_list','job_output']);
  host.suspend();assert.deepEqual(host.runtime.previewText(id,'x').tools,[]);
});

test('Skill 仅发现简介，按 id 和版本加载，撤销、换版后立即失效',async()=>{
  const row={enabled:true,blocked:'',bundle:{kind:'skill',id:'local.a',title:'提纲',version:'1.0.0',summary:'摘要',prompt:'秘密正文'}};
  const s=new AgentSession(new AgentSpace(id,provider),()=>[row]);
  const pin='local.a@1.0.0', input=JSON.stringify({skill:pin});
  s.grant(['skill'],[pin]);
  assert.equal(await s.invoke('skill_list','{"query":"提纲"}',signal()),pin+' 提纲 摘要');
  assert.match(await s.invoke('skill',input,signal()),/秘密正文/);
  row.enabled=false;await assert.rejects(s.invoke('skill',input,signal()));
  row.enabled=true;row.bundle.version='2.0.0';await assert.rejects(s.invoke('skill',input,signal()));s.close();
});

function endpoint(url,tools=['lookup']){
  return {url,tools,modelTools:tools.map(name=>({name,description:'doc',parameters:'{"type":"object"}'}))};
}
function mock(services,fn){
  return {async exchange(req){
    const {method,id,params}=JSON.parse(req.body);
    if(!id)return {status:202,body:'',session:''};
    const result=method==='initialize'?{protocolVersion:params.protocolVersion,capabilities:{tools:{}}}:
      method==='tools/list'?{tools:services.tools.map(name=>({name,inputSchema:{}}))}:
      {content:[{type:'text',text:await fn(params)}]};
    return {status:200,body:JSON.stringify({jsonrpc:'2.0',id,result}),session:'ok'};
  }};
}
test('同名 MCP 工具按别名分开，重新连接不沿用旧代次，拒绝陈旧响应',async()=>{
  const links=new AgentLinks(),a=endpoint('https://a.example.org/mcp'),b=endpoint('https://b.example.org/mcp');
  await links.connect('a',a,signal(),mock(a,()=> 'a'));
  await links.connect('b',b,signal(),mock(b,()=> 'b'));
  const [x,y]=links.list();
  assert.equal(await links.call('b',y.generation,'lookup','{}',signal()),'b');
  await assert.rejects(links.call('a',y.generation,'lookup','{}',signal()));
  links.disconnect('a');
  await links.connect('a',a,signal(),mock(a,()=>{links.disconnect('a');return 'late'}));
  await assert.rejects(links.call('a',x.generation,'lookup','{}',signal()));
  await assert.rejects(links.call('a',links.list()[1].generation,'lookup','{}',signal()));
  assert.equal(links.list()[0].alias,'b');links.close();
});
test('Web 只读服务返回的同源编号，拒绝模型指定地址、跨站结果和连接撤销后的引用',async()=>{
  const links=new AgentLinks(),e=endpoint('https://learn.microsoft.com/api/mcp',['microsoft_docs_search','microsoft_docs_fetch']);
  const url='https://learn.microsoft.com/zh-cn/test';
  await links.connect('learn',e,signal(),mock(e,p=>p.name.endsWith('fetch')?p.arguments.url+' 内容':JSON.stringify({results:[
    {contentUrl:url,title:'示例',content:'资料'.repeat(4600)},{contentUrl:url,title:'重复',content:'资料'},
    {contentUrl:'https://learn.microsoft.com.bad.site/x',title:'wrong',content:''}]})));
  links.setWeb(new LearnWeb(links,'learn'));
  const hits=await links.search('sample',signal());assert.equal(hits.length,1);
  await assert.rejects(links.read(url,signal()));
  assert.match(await links.read(hits[0].ref,signal()),/内容/);
  links.disconnect('learn');assert.deepEqual(links.citations(),[]);
  await assert.rejects(links.read(hits[0].ref,signal()));
});

test('纯 HAR 宿主示例读取团队任务板且关闭 Cordis',async()=>{
  assert.equal(await require('./harness-runtime.cjs').runAgentExample(),'已核对 1 项团队任务');
});

test('网页审批锁定来源，审批期间切换提供方拒绝外发',async t=>{
  let called=0,session,target;
  const source=origin=>({origin,async search(){called++;return []},async read(){return ''}});
  const host=await AgentHost.open({provider:{async stream(){
    return {text:'',calls:[{id:'s',name:'web_search',arguments:'{"query":"public"}'}]};
  }},policy:{permitted:()=>true,async review(ticket){
    target=ticket.target;session.links.setWeb(source('https://new.example.org'));return {allow:true};
  }}});
  t.after(()=>host.close());
  session=host.session(id);session.links.setWeb(source('https://old.example.org'));session.grant(['web'],[]);
  const result=await host.task(id,'a').run('search');
  assert.equal(target,'https://old.example.org');
  assert.equal(result.status,'failed');assert.equal(called,0);
});

test('上一次认领的版本冲突可刷新任务板，不产生未对账写入',async t=>{
  const stream=async req=>{
    if(req.messages.length===1)return {text:'',calls:[{id:'update',name:'team_task_update',
      arguments:JSON.stringify({task_id:'T1',action:'claim',worker:'late',revision:1})}]};
    return reply(req.messages.at(-1).content);
  };
  const host=await AgentHost.open({provider:{stream},policy});t.after(()=>host.close());
  const session=host.session(id);session.grant(['team'],[]);
  session.space.create('first');session.space.change('T1',1,'claim','early');
  assert.match((await host.task(id,'claim').run('test')).text,/未完成/);
  assert.equal(session.space.snapshot().cards[0].owner,'early');
  assert.deepEqual(host.runtime.resume(id),[]);
});

test('工作站操作目录分页、逐次确认、拒绝和撤销，参数与同意时一致',async()=>{
  const {OperatorClient,operatorEndpoint}=require('./harness-runtime.cjs');
  const ep=operatorEndpoint({url:'https://ops.example.org/mcp',credential:async()=>'test'});
  const links=new AgentLinks(),calls=[];
  const row={tool:'operator_ptc',title:'运行',operation:'math.run',resource:'统计',field:'程序',example:'return 2'};
  const transport=mock(ep,params=>{
    if(params.name==='operator_catalog'){
      const next=params.arguments.offset;
      return JSON.stringify({items:[next?{...row,operation:'other.run'}:row],next:next?0:1});
    }
    calls.push(params);
    return 'ok';
  });
  await links.connect('test',ep,signal(),transport);
  const client=new OperatorClient(links,links.list()[0]);
  const rows=await client.list(signal());
  assert.equal(rows.length,2);
  assert.throws(()=>client.preview({...rows[0],title:'修改'},'return 2'));
  assert.throws(()=>client.preview(rows[0],' '));
  await assert.rejects(client.run(rows[0],'return 2',async()=>false,signal()));
  assert.equal(calls.length,0);
  const ok=await client.run(rows[0],'return 2',async request=>{
    assert.equal(request.url,ep.url);
    request.input='{}';rows[0].operation='other.run';
    return true;
  },signal());
  assert.equal(ok,'ok');
  assert.deepEqual(calls,[{name:row.tool,arguments:{operation:'math.run',value:'return 2'}}]);
  await assert.rejects(client.run(rows[1],'return 3',async()=>{
    links.disconnect('test');
    await links.connect('test',ep,signal(),transport);
    return true;
  },signal()));
  assert.equal(calls.length,1);
});

test('工作站拒绝越权工具、重复项、错误分页和双向控制字符',async()=>{
  const {OperatorClient,operatorEndpoint}=require('./harness-runtime.cjs');
  const row={tool:'operator_ssh',title:'列出',operation:'lab.list',resource:'lab',field:'',example:''};
  for(const page of [{items:[{...row,tool:'other'}],next:0},{items:[row,row],next:0},
    {items:[row],next:3},{items:[{...row,title:'x\u202ey'}],next:0}]){
    const links=new AgentLinks(),ep=operatorEndpoint({url:'https://ops.example.org/mcp'});
    await links.connect('test',ep,signal(),mock(ep,()=>JSON.stringify(page)));
    await assert.rejects(new OperatorClient(links,links.list()[0]).list(signal()));
  }
});

test('连接器检查与模型工具随授权和断开变化，调用失败自动撤下入口',async()=>{
  const {checkService}=require('./harness-runtime.cjs');
  let updates=0;
  const agent=new AgentSession(new AgentSpace(id,provider),()=>[],()=>updates++);
  const e=endpoint('https://m.example.org/mcp');
  const check=()=>checkService(agent.links.list()[0],agent.allows('connector_call',true),true);
  assert.equal(check().status,'未连接');
  await agent.links.connect('a',e,signal(),mock(e,()=>{throw Error('connection lost')}));
  assert.equal(check().status,'未授权模型');
  agent.grant(['connector'],[]);
  assert.equal(check().available,true);
  const generation=agent.links.list()[0].generation;
  const target=(tool)=>agent.target('connector_call',JSON.stringify({alias:'a',generation,tool}));
  assert.equal(target('unknown'),'');
  assert.equal(target('lookup'),e.url);
  agent.grant([],[]);
  assert.equal(check().available,false);
  agent.grant(['connector'],[]);
  const before=updates;
  await assert.rejects(agent.links.call('a',generation,'lookup','{}',signal()));
  assert.ok(updates>before);
  assert.equal(check().available,false);
  assert.equal(agent.allows('connector_call',true),false);
  await agent.links.connect('a',e,signal(),mock(e,()=> 'new'));
  assert.equal(target('lookup'),'');
  agent.close();
});
