const {test} = require('node:test');
const assert = require('node:assert/strict');
const {DatabaseSync} = require('node:sqlite');
const {Cordis, Harness, HarnessPlugin, ReplayProvider, MemoryStore, RdbSessionStore,
  LLM, TurnSignal, sessionKey, TodoPlugin, RdbTodoRepository, runMeetingExample} = require('./harness-runtime.cjs');
const id = {account:'a', workspace:'w', session:'s'};
const args = '{"items":["整理纪要","通知参会人"]}';
const proposal = (key='call1', input=args) => ({text:'', calls:[{id:key, name:'save_todos', arguments:input}]});
const done = {text:'完成', calls:[]};
const allow = {permitted:()=>true, review:async()=>({allow:true})};

async function fixture(t, opts={}) {
  const host = new Cordis();
  const writes = [];
  const repo = opts.repo ?? {saveOnce:async(op, items)=>{writes.push({op,items})}};
  const store = opts.store ?? new MemoryStore();
  const provider = opts.provider ?? new ReplayProvider([proposal(),done]);
  const runtime = new Harness(store, provider, opts.policy ?? allow, opts.limits);
  await host.mount([new TodoPlugin(repo), new HarnessPlugin(()=>runtime)]);
  t.after(()=>host.close());
  return {runtime, host, writes, store, repo};
}

test('离线会议示例先编辑再确认',async()=>{
  assert.equal(await runMeetingExample(),'已保存两条待办');
});

test('同一请求排队去重、事件先落盘、参数不进入工具日志、观察者异常隔离',async t=>{
  const {runtime,writes} = await fixture(t);
  const persisted = [];
  const off = runtime.observe(id,{fact:e=>{
    persisted.push(runtime.readAfter(id,e.seq-1)[0].kind);
    e.kind='modified';
    throw Error('view');
  },delta:()=>{}});
  const [a,b] = await Promise.all([runtime.submit(id,'r','会议'),runtime.submit(id,'r','会议')]);
  off();
  assert.deepEqual(a,b);
  assert.equal(writes.length,1);
  assert.deepEqual(persisted,['user.accepted','tool.requested','approval.resolved','tool.started',
    'tool.finished','assistant.completed','turn.closed']);
  assert.equal(runtime.readAfter(id).at(-1).text,'completed');
  assert.ok(!JSON.stringify(runtime.readAfter(id)).includes('整理纪要'));
  await assert.rejects(runtime.submit(id,'r','different'),/ID reused/);
});

test('用户修改后必须按新内容确认，工具仅收到新值',async t=>{
  const tickets = [];
  const next = '{"items":["发送纪要","开会"]}';
  const policy = {permitted:()=>true,review:async ticket=>{
    tickets.push(ticket);
    return tickets.length===1 ? {allow:true,edit:next} : {allow:true};
  }};
  const {runtime,writes} = await fixture(t,{policy});
  await runtime.submit(id,'r','meeting');
  assert.deepEqual(tickets.map(a=>a.input),[args,next]);
  assert.deepEqual(writes[0].items,JSON.parse(next).items);
});

test('拒绝后反馈给模型，模型再提同一工具不会反复弹窗或写入',async t=>{
  let reviews=0, steps=0;
  const results=[];
  const policy={permitted:()=>true,review:async()=>{reviews++;return {allow:false}}};
  const provider={stream:async request=>{
    if(steps>0) results.push(request.messages.at(-1).content);
    return ++steps<3?proposal('c'+steps):done;
  }};
  const {runtime,writes}=await fixture(t,{policy,provider});
  await runtime.submit(id,'r','meeting');
  assert.deepEqual(results,['denied','denied']);
  assert.equal(reviews,1);
  assert.equal(writes.length,0);
});

test('拒绝越权及非法参数，审批后撤权不能写入',async t=>{
  let permitted=true, reviews=0;
  const policy={permitted:()=>permitted,review:async()=>{reviews++;permitted=false;return {allow:true}}};
  const provider=new ReplayProvider([proposal('bad','{"items":["x"]}'),proposal()]);
  const {runtime,writes}=await fixture(t,{policy,provider});
  for(const turn of ['1','2']) assert.equal((await runtime.submit(id,turn,'in')).status,'failed');
  assert.equal(reviews,1);
  assert.equal(writes.length,0);
});

test('热卸载插件会取消审批，晚到同意不能执行',async t=>{
  const ready=Promise.withResolvers(), response=Promise.withResolvers();
  const policy={permitted:()=>true,review:()=>{ready.resolve();return response.promise}};
  const {runtime,host,writes}=await fixture(t,{policy});
  const result=runtime.submit(id,'r','meeting');
  await ready.promise;
  await host.unmount('meeting-todos');
  response.resolve({allow:true});
  assert.equal((await result).status,'cancelled');
  assert.equal(writes.length,0);
  assert.equal(runtime.readAfter(id).filter(e=>e.kind==='turn.closed').length,1);
});

test('超时停止等待，不接受迟到增量和结果，断网不泄露异常内容',async t=>{
  let send, count=0;
  const late=Promise.withResolvers();
  const provider={stream:async(req,delta)=>{
    if(send) throw Error('sensitive diagnostic');
    send=delta;
    return late.promise;
  }};
  const {runtime}=await fixture(t,{provider,limits:{steps:2,calls:1,timeoutMs:20,parallel:1}});
  runtime.observe(id,{fact:()=>{},delta:()=>count++});
  assert.equal((await runtime.submit(id,'1','meeting')).status,'timeout');
  late.resolve(done);
  send('late');
  assert.equal(count,0);
  assert.equal((await runtime.submit(id,'2','meeting')).status,'failed');
  assert.ok(!JSON.stringify(runtime.readAfter(id)).includes('sensitive'));
});

test('步骤和调用次数超限整批停止，重复调用 ID 不执行',async t=>{
  for(const [steps,calls,status] of [[1,3,'budget'],[2,1,'budget'],[2,3,'failed']]){
    const provider=new ReplayProvider([{text:'',calls:[...proposal().calls,...proposal().calls]}]);
    const {runtime,writes}=await fixture(t,{provider,limits:{steps,calls,parallel:1,timeoutMs:500}});
    assert.equal((await runtime.submit(id,'r','meeting')).status,status);
    assert.equal(writes.length,0);
  }
});

test('主动取消清空同会话排队任务，其他会话并发受限',async t=>{
  const ready=Promise.withResolvers();
  const provider={stream:()=>{ready.resolve();return new Promise(()=>{})}};
  const {runtime}=await fixture(t,{provider,limits:{steps:2,calls:1,timeoutMs:1000,parallel:1}});
  const first=runtime.submit(id,'1','meeting');
  const queued=runtime.submit(id,'2','meeting');
  await ready.promise;
  await assert.rejects(runtime.submit({...id,account:'b'},'1','other'),/Too many/);
  runtime.cancel(id);
  assert.equal((await first).status,'cancelled');
  assert.equal((await queued).status,'cancelled');
  assert.equal(runtime.readAfter(id).length,2);
});

test('外部写入状态不明时阻止隐式重试，先对账再继续',async t=>{
  const repo={saveOnce:async()=>{throw Error('unknown')}};
  const {runtime,store}=await fixture(t,{repo});
  assert.equal((await runtime.submit(id,'1','meeting')).status,'failed');
  const second=await fixture(t,{store});
  const [pending]=second.runtime.resume(id);
  assert.equal(pending.kind,'tool.started');
  await assert.rejects(second.runtime.submit(id,'2','again'),/Reconciliation/);
  second.runtime.reconcile(id,pending.operation,true);
  assert.deepEqual(second.runtime.resume(id),[]);
  assert.equal((await second.runtime.submit(id,'1','meeting')).status,'failed');
  assert.equal(second.writes.length,0);
});

// 将同一份 RDB SQL 送到 Node 的 SQLite 引擎，验证约束、关闭重开和查询顺序。
function sqlite(db) {
  return {
    executeSync(sql,params=[]) { return db.prepare(sql).run(...params); },
    querySqlSync(sql,params) {
      const rows=db.prepare(sql).all(...params);
      let i=-1;
      return {goToNextRow:()=>++i<rows.length,getString:col=>Object.values(rows[i])[col],close:()=>{}};
    }
  };
}

test('SQLite 重开后恢复中断请求，隔离账户与工作区，拒绝重复写和跳号',async t=>{
  const fs=require('node:fs'),path=require('node:path');
  const dir=fs.mkdtempSync(path.join(require('node:os').tmpdir(),'hc-db-'));
  const file=path.join(dir,'sessions.db');
  let db=new DatabaseSync(file);
  t.after(()=>{db.close();fs.rmSync(dir,{recursive:true,force:true})});
  const store=new RdbSessionStore(sqlite(db));
  const event={schema:1,seq:1,turn:'1',kind:'user.accepted',text:'meeting',operation:''};
  store.append(sessionKey(id),0,event);
  assert.throws(()=>store.append(sessionKey(id),0,event));
  assert.throws(()=>store.append(sessionKey(id),2,{...event,seq:3}));
  store.append(sessionKey(id),1,{...event,seq:2,kind:'tool.started',text:'save_todos',operation:'operation'});
  db.close();
  db=new DatabaseSync(file);
  const {runtime,writes}=await fixture(t,{store:new RdbSessionStore(sqlite(db))});
  assert.equal(runtime.resume(id)[0].operation,'operation');
  assert.equal(runtime.readAfter(id).at(-1).text,'interrupted');
  assert.equal((await runtime.submit(id,'1','meeting')).status,'interrupted');
  assert.deepEqual(runtime.readAfter({...id,workspace:'else'}),[]);
  assert.deepEqual(runtime.readAfter({...id,account:'b'}),[]);
  assert.equal(writes.length,0);
});

const frame=(delta,finish_reason=null)=>'data: '+JSON.stringify({choices:[{delta,finish_reason}]})+'\r\n\r\n';
const closed='data: [DONE]\n\n';
function fromWire(wire,inspect=()=>{}) {
  return LLM.create({provider:'deepseek',model:'test'},{send:async({body},receive)=>{
    inspect(JSON.parse(body));
    for(const byte of Buffer.from(wire)) receive(Uint8Array.of(byte));
  }});
}

test('DeepSeek SSE 逐字节拆包，中文、多工具交错、跨帧参数和回填',async()=>{
  const wire=': heartbeat\n\n'+frame({content:'你好'})+frame({tool_calls:[
    {index:1,id:'b',function:{name:'second',arguments:'{}'}},
    {index:0,id:'a',function:{name:'save_',arguments:'{"items":'}}
  ]})+frame({tool_calls:[{index:0,function:{name:'todos',arguments:'["整理纪要","通知参会人"]}'}}]},'tool_calls')+closed;
  const deltas=[];
  const reply=await fromWire(wire).stream({messages:[],tools:['save_todos','second'].map(name=>({name,parameters:'{}'}))},d=>deltas.push(d),new TurnSignal());
  assert.deepEqual(deltas,['你好']);
  assert.deepEqual(reply.calls.map(c=>c.id),['a','b']);
  assert.equal(reply.calls[0].arguments,args);
  assert.equal(reply.calls[0].name,'save_todos');
  await fromWire(frame({content:'好'},'stop')+closed,body=>{
    assert.equal(body.messages[0].tool_calls[1].id,'b');
    assert.equal(body.messages[1].tool_call_id,'a');
    assert.equal(body.thinking.type,'disabled');
  }).stream({messages:[{role:'assistant',content:'',calls:reply.calls},{role:'tool',content:'ok',callId:'a'}],
    tools:[]},()=>{},new TurnSignal());
});

test('断流、截断、参数无效和协议错误全部失败，不能触发审批',async t=>{
  for(const wire of [frame({content:'截断'},'stop'),frame({},'length')+closed,
    frame({tool_calls:[{index:0,id:'c',function:{name:'save_todos',arguments:'{'}}]},'tool_calls')+closed,
    'data: {"error":{}}\n\n'+closed]){
    const {runtime,writes}=await fixture(t,{provider:fromWire(wire)});
    assert.equal((await runtime.submit(id,'1','meeting')).status,'failed');
    assert.equal(writes.length,0);
    assert.equal(runtime.readAfter(id).length,2);
  }
});

test('持久化待办按业务编号去重，快照与下一轮历史仅带已完成的对话',async t=>{
  const db=new DatabaseSync(':memory:');
  t.after(()=>db.close());
  const repo=new RdbTodoRepository(sqlite(db));
  const store=new RdbSessionStore(sqlite(db));
  const {runtime}=await fixture(t,{repo,store});
  const result=await runtime.submit(id,'1','meeting');
  assert.equal(result.status,'completed');
  const op=runtime.readAfter(id).find(e=>e.kind==='tool.started').operation;
  const items=JSON.parse(args).items;
  assert.deepEqual(repo.find(op),items);
  await repo.saveOnce(op,items);
  await assert.rejects(repo.saveOnce(op,['other']),/conflict/);
  assert.equal(db.prepare('SELECT COUNT(*) n FROM meeting_todos').get().n,1);
  const view=runtime.snapshot(id);
  assert.equal(view.seq,7);
  assert.deepEqual(view.pending,[]);
  assert.deepEqual(view.history,[{role:'user',content:'meeting'},{role:'assistant',content:'完成'}]);
  const replay=await fixture(t,{store,repo,provider:{stream:async req=>{
    assert.deepEqual(req.messages.slice(0,2),view.history);
    return done;
  }}});
  assert.equal((await replay.runtime.submit(id,'2','next')).status,'completed');
});

test('鸿蒙传输等待状态码和数据结束，失败、取消、解析异常均销毁请求',async()=>{
  const {clientWith}=require('./harness-runtime.cjs');
  for (const mode of ['ok','cancel','bad data','http failure']) {
    const ready=Promise.withResolvers(), code=Promise.withResolvers(), listeners={};
    const signal=new TurnSignal();
    let released=0;
    const {HarmonyTransport}=clientWith({RequestMethod:{POST:'POST'},createHttp:()=>({
      on:(name,fn)=>{listeners[name]=fn},
      requestInStream(url,opts){
        assert.equal(new URL(url).origin,'https://api.deepseek.com');
        assert.equal(opts.maxRedirects,0);
        assert.equal(opts.usingCache,false);
        assert.equal(opts.header.Authorization,'Bearer simulated');
        ready.resolve();
        return code.promise;
      },
      destroy:()=>released++
    })});
    const transport=new HarmonyTransport('https://api.deepseek.com',async()=>'simulated');
    const task=transport.send({protocol:'openai-completions',method:'POST',url:'https://api.deepseek.com/chat/completions',body:'{}'},()=>{if(mode==='bad data')throw Error('bad')},signal);
    await ready.promise;
    listeners.dataReceive(new ArrayBuffer(1));
    if(mode==='cancel') signal.cancel();
    listeners.dataEnd();
    assert.equal(released,0);
    code.resolve(mode==='http failure'?401:200);
    if(mode==='ok') await task;
    else await assert.rejects(task,/Stream failed|HTTP 401/);
    assert.equal(released,1);
  }
});
