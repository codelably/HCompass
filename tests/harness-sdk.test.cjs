const {test}=require('node:test');
const assert=require('node:assert/strict');
const {spawn}=require('node:child_process');
const {once}=require('node:events');
const {AgentClient}=require('../tools/harness-sdk.cjs');

async function setup(t,options){
  const child=spawn(process.execPath,[require.resolve('../tools/harness-sdk.cjs')],{stdio:['pipe','pipe','inherit'],windowsHide:true});
  const exit=once(child,'exit');
  const client=new AgentClient(child.stdout,child.stdin,options);
  t.after(async()=>{client.close();child.stdin.end();assert.equal((await exit)[0],0)});
  await assert.rejects(client.create(),{code:-32002});
  const init=await client.initialize();assert.equal(init.protocolVersion,1);
  const id=await client.create();
  return {client,id};
}

test('进程外 sdk 经 stdio 协商、流式输出、订阅、增量回读、会话隔离', {timeout:9000},async t=>{
  const {client,id}=await setup(t);
  const events=[];let text='';
  client.on('update',p=>{text+=p.update.content.text});
  client.on('event',p=>events.push(p.event));
  await client.subscribe(id);
  const result=await client.prompt(id,'编写试用报告');
  assert.equal(result.stopReason,'end_turn');
  assert.equal(text,'本地演示 · 编写试用报告');
  const page=await client.events(id);
  assert.deepEqual(events,page.events);
  assert.equal((await client.events(id,page.next)).events.length,0);
  assert.equal((await client.status(id)).busy,false);
  assert.equal((await client.events(await client.create())).next,0);
  await assert.rejects(client.events('unknown'),{code:-32602});
  await assert.rejects(client.request('session/new',{cwd:process.cwd(),mcpServers:[{command:'ignored'}]}),{code:-32602});
  await assert.rejects(client.request('session/prompt',{sessionId:id,prompt:[{type:'image'}]}),{code:-32602});
  assert.equal(client.hello.agentCapabilities.loadSession,true);
  await assert.rejects(client.request('session/load',{sessionId:id}),{code:-32602});
  await client.load(id);
});

test('ACP 单次审批，拒绝后不调用，等待审批可取消，迟到答复不影响下一轮', {timeout:9000},async t=>{
  let count=0,late,waiting;
  const gate=new Promise(r=>waiting=r);
  const {client,id}=await setup(t,{approve:p=>{
    assert.match(p.toolCall.title,/job_list/);
    count++;
    if(count===3){waiting();return new Promise(r=>late=r);}
    return count===1;
  }});
  await client.prompt(id,'查看后台任务');await client.prompt(id,'查看后台任务');
  let page=await client.events(id);
  assert.equal(page.events.filter(e=>e.kind==='tool.started').length,1);
  assert.ok(page.events.some(e=>e.kind==='approval.resolved'&&e.text==='denied'));
  const pending=client.prompt(id,'查看后台任务');
  await gate;assert.ok((await client.status(id)).busy);
  await assert.rejects(client.prompt(id,'重复'),{code:-32001});
  client.cancel(id);
  assert.equal((await pending).stopReason,'cancelled');
  late(true);
  assert.equal((await client.prompt(id,'下一轮')).stopReason,'end_turn');
  assert.ok(!(await client.events(id,page.next)).events.some(e=>e.kind==='tool.started'));
});
test('取消流式输出后清理任务，后续轮次正常', {timeout:9000},async t=>{
  const {client,id}=await setup(t);client.once('update',()=>client.cancel(id));
  assert.equal((await client.prompt(id,'测试'.repeat(100))).stopReason,'cancelled');
  assert.equal((await client.prompt(id,'继续')).stopReason,'end_turn');
});

const {listenLocal}=require('../tools/harness-sdk.cjs');
const delay=ms=>new Promise(r=>setTimeout(r,ms));
async function shared(t){
  const provider={async stream(req,delta,signal){
    const last=req.messages.at(-1);
    if(last.role==='user'&&last.content==='授权')return {text:'',calls:[{id:'job',name:'job_list',arguments:'{}'}]};
    return {text:'完成',calls:[]};
  }};
  const server=await listenLocal({provider,configure:s=>s.grant(['jobs'],[]),permitted:p=>p.tool==='job_list'});
  t.after(()=>server.close());
  return server.endpoint;
}

test('本机多客户端只允许控制者审批，其他连接即使有请求编号也不能取消或抢答',async t=>{
  const endpoint=await shared(t);
  const invalid=endpoint.slice(0,-1)+(endpoint.endsWith('f')?'0':'f');
  await assert.rejects(AgentClient.connect(invalid),{code:-32003});
  let resolve,seen;
  const waiting=new Promise(r=>seen=r);
  const a=await AgentClient.connect(endpoint,{approve:()=>new Promise(r=>{resolve=r;seen();})});
  const b=await AgentClient.connect(endpoint);
  const id=await a.create();
  assert.equal(a.hello._meta.hcompass.terminal,false);
  await assert.rejects(b.events(id),{code:-32003});
  await assert.rejects(b.load(id,process.cwd()+'/else'),{code:-32602});
  assert.equal((await b.load(id))._meta.hcompass.control,false);
  await assert.rejects(b.claim(id),{code:-32003});
  await assert.rejects(b.prompt(id,'另一个任务'),{code:-32003});
  let request;
  const original=a.pipe.send;
  a.pipe.send=frame=>{
    if(!frame.result?.outcome)return original(frame);
    request=frame;
    b.pipe.send({...frame,result:{outcome:{outcome:'selected',optionId:'reject-once'}}});
    setTimeout(()=>original(frame),15);
  };
  const active=a.prompt(id,'授权');
  await waiting;
  b.cancel(id);
  await assert.rejects(b.request('session/cancel',{sessionId:id}),{code:-32003});
  resolve(true);
  await active;
  assert.ok(request);
  b.pipe.send(request);a.pipe.send(request);
  assert.equal((await b.events(id)).events.filter(e=>e.kind==='tool.started').length,1);
  const updates=[];
  b.on('update',p=>updates.push(p.update.sessionUpdate));
  await b.load(id);
  assert.deepEqual(updates,['user_message_chunk','tool_call','tool_call_update','agent_message_chunk']);
  a.close();b.close();
});

test('控制端断开中断待审批任务，接管时按游标补读与跟随，迟到批准无效',async t=>{
  const endpoint=await shared(t);
  let release,waiting;
  const gate=new Promise(r=>waiting=r);
  const a=await AgentClient.connect(endpoint,{approve:()=>new Promise(r=>{release=r;waiting();})});
  const b=await AgentClient.connect(endpoint);
  const id=await a.create();
  await a.prompt(id,'开始');const cursor=(await a.status(id)).seq;
  await b.load(id);
  const rejected=assert.rejects(a.prompt(id,'授权'),/Disconnected/);
  await gate;a.close();await rejected;
  for(let i=0;i<100&&(await b.status(id)).busy;i++)await delay(5);
  await b.claim(id);release(true);
  const seen=[];const stop=await b.follow(id,cursor,e=>seen.push(e));
  await b.prompt(id,'接管');
  assert.deepEqual(seen,(await b.events(id,cursor)).events);
  assert.ok(seen.length>1&&!seen.some(e=>e.kind==='tool.started'));
  await assert.rejects(b.follow(id,9999,()=>{}),{code:-32602});
  stop();b.close();
});

test('追赶跨页历史时并行到达的实时事实按序去重，不自动重发任务',async t=>{
  const endpoint=await shared(t);const a=await AgentClient.connect(endpoint),b=await AgentClient.connect(endpoint);
  const id=await a.create();
  for(let i=0;i<53;i++)await a.prompt(id,'第 '+i+' 轮');
  await b.load(id);
  const seen=[];let sending;
  const stop=await b.follow(id,0,e=>{
    seen.push(e.seq);
    if(seen.length===1)sending=a.prompt(id,'新消息');
  });
  await sending;
  const {seq}=await b.status(id);
  assert.ok(seq>100);assert.deepEqual(seen,Array.from({length:seq},(_,i)=>i+1));
  stop();a.close();b.close();
});
