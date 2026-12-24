const { test } = require('node:test');
const assert = require('node:assert/strict');
const { Harness, HttpStatusError, MemoryStore, TurnSignal, clientWith } = require('./harness-runtime.cjs');

const id = {account:'local',workspace:'notes',session:'s'};
const answer = {text:'done', calls:[], totalTokens:5};
const call = i => ({text:'',calls:[{id:'id'+i,name:'action',arguments:'{"q":"parameter"}'}]});
const error = (code,overflow=false) => {throw new HttpStatusError(code,overflow)};
const policy = {permitted:()=>true,review:async()=>({allow:true})};
const limits = {steps:10,calls:9,parallel:1,timeoutMs:2000};
function fixture(stream, options={}, tool={}, gate=policy) {
  const recovery = {retries:2,delayMs:2,recoverContext:true,repeatThreshold:3,...options};
  const h = new Harness(new MemoryStore(),{stream},gate,{...limits,recovery});
  h.register({id:'test',generation:1,isActive:()=>true,onCancel:()=>{}},
    {target:'local',version:'1',spec:{name:'action',description:'test',parameters:'{}'},
     prepare:x=>JSON.stringify(JSON.parse(x)),invoke:async()=>'output',...tool});
  return h;
}
const facts = (h,kind) => h.readAfter(id).filter(e=>e.kind===kind);
const sleep = ms => new Promise(resolve=>setTimeout(resolve,ms));

test('暂时性错误只重试当前模型步骤，退避和用量落盘，工具与审批仅一次',async()=>{
  let requests=0,writes=0,approvals=0;
  const h=fixture(async req=>{
    requests++;
    if(requests===1) return call(1);
    assert.equal(req.messages.at(-1).content,'output');
    if(requests<4) error(503);
    return answer;
  },{}, {invoke:async()=>{writes++;return 'output'}},
    {...policy,review:async()=>{approvals++;return {allow:true}}});
  assert.equal((await h.submit(id,'a','input')).status,'completed');
  await h.submit(id,'a','input');
  assert.deepEqual([requests,writes,approvals],[4,1,1]);
  assert.deepEqual(facts(h,'model.retry').map(e=>e.text),['503/1/2','503/2/4']);
  assert.equal(facts(h,'model.recovered').length,1);
  assert.equal(facts(h,'model.usage').length,1);
  assert.equal(facts(h,'tool.started').length,1);
});

test('整轮共享重试额度，跨工具步骤不重置，配置复制与校验',async()=>{
  const codes=[429];let n=0;
  const h=fixture(async()=>++n===2 ? call(1) : error(429),{retries:1,retryStatuses:codes});
  codes.length=0;
  assert.equal((await h.submit(id,'a','input')).status,'failed');
  assert.equal(n,3);assert.equal(facts(h,'model.exhausted')[0].text,'429');
  for(const bad of [{retries:5},{delayMs:0},{retryStatuses:[401]},{toolTimeoutMs:NaN},{repeatThreshold:1}])
    assert.throws(()=>h.setRecovery(bad),/Invalid recovery/);
});

test('取消中断等待，旧回调不能污染新轮次',async()=>{
  const ready=Promise.withResolvers();let count=0,old;
  const h=fixture(async(req,delta)=>{count++;old=delta;error(502)},{delayMs:10000});
  const deltas=[];
  h.observe(id,{fact:e=>{if(e.kind==='model.retry')ready.resolve()},delta:(t,d)=>deltas.push(d)});
  const p=h.submit(id,'a','hello');
  await ready.promise;h.cancel(id);
  assert.equal((await p).status,'cancelled');
  old('late');assert.deepEqual(deltas,[]);assert.equal(count,1);
  assert.equal(facts(h,'model.retrying').length,0);
});

test('鉴权、普通参数错误、流式输出后失败、图片、非结构化故障均不自动重试',async()=>{
  for(const mode of [401,403,400,413,'partial','image','plain','overflow-image']){
    let n=0;
    const h=fixture(async(req,delta)=>{
      n++;
      if(mode==='partial')delta('first');
      if(mode==='plain')throw Error('HTTP 503');
      if(mode==='overflow-image')error(400,true);
      error(typeof mode==='number'?mode:503);
    });
    const result=String(mode).endsWith('image')?await h.submitImage(id,'a','hi','data:image/png;base64,QQ=='):await h.submit(id,'a','hi');
    assert.equal(result.status,'failed');assert.equal(n,1);assert.equal(facts(h,'model.retry').length,0);
  }
});

test('明确超限后按完整问答对缩减，仅影响当前轮，保留问题与工具结果',async()=>{
  let n=0;
  const h=fixture(async req=>{
    const m=req.messages;
    if(m.at(-1).content==='new')return call(1);
    if(m.at(-1).role!=='tool')return answer;
    if(!n++){assert.equal(m.length,9);error(400,true)}
    assert.deepEqual(m.map(x=>x.content),['c','done','new','','output']);
    assert.equal(m.at(-2).calls[0].id,m.at(-1).callId);
    return answer;
  });
  for(const name of ['a','b','c','new'])assert.equal((await h.submit(id,name,name)).status,'completed');
  assert.equal(facts(h,'history.reduced')[0].text,'2/6/2');
  assert.equal(h.previewText(id,'next').messages.length,8);
  assert.equal(facts(h,'tool.started').length,1);
});

test('无历史或再次超限时明确停止，超限不进入临时故障重试',async()=>{
  let n=0;const h=fixture(async req=>req.messages.at(-1).content==='seed'?answer:(n++,error(400,true)));
  await h.submit(id,'a','hi');assert.equal(n,1);
  await h.submit(id,'b','seed');
  assert.equal((await h.submit(id,'c','hi')).status,'failed');assert.equal(n,3);
  assert.equal(facts(h,'model.context_limit').length,2);
  assert.equal(facts(h,'model.retry').length,0);
});

test('单次期限不包含审批，超时取消执行、保留未决事务并忽略迟到结果',async()=>{
  const late=Promise.withResolvers();let signal;
  const h=fixture(async()=>call(1),{toolTimeoutMs:10},{invoke:async(input,context)=>{signal=context.signal;return late.promise}},
    {...policy,review:async()=>{await sleep(20);return {allow:true}}});
  const result=await h.submit(id,'a','input');
  assert.equal(result.status,'tool_timeout');assert.ok(signal.isCancelled());
  assert.equal(facts(h,'tool.timeout')[0].text,'10');
  const [pending]=h.resume(id);
  late.resolve('arrived');await sleep(5);
  assert.equal(facts(h,'tool.finished').length,0);
  await assert.rejects(h.submit(id,'b','new'),/Reconciliation/);
  h.reconcile(id,pending.operation,true);
  assert.equal(h.resume(id).length,0);
});

test('连续无进展提示只发给模型，不持久化入参和结果；轮询及变化中的结果豁免',async()=>{
  for(const mode of ['repeat','poll','change']){
    let n=0;
    const h=fixture(async req=>{
      if(++n<4)return call(n);
      assert.equal(req.messages.at(-1).content.includes('运行提示'),mode==='repeat');
      return answer;
    },{}, {polling:mode==='poll',invoke:async()=>mode==='change'?'output'+n:'output'});
    assert.equal((await h.submit(id,'a','test')).status,'completed');
    assert.equal(facts(h,'tool.repeat').length,mode==='repeat'?1:0);
    assert.doesNotMatch(JSON.stringify(h.readAfter(id)),/parameter|output/);
  }
});

test('传输按 HTTP 状态及结构化错误分类，不向 SSE 回调泄漏错误正文',async()=>{
  for(const early of [true,false])for(const code of ['context_length_exceeded','invalid_parameter']){
    const events={};let destroyed=0,seen=0;
    const {HarmonyTransport}=clientWith({RequestMethod:{POST:'POST'},createHttp:()=>({
      on:(k,cb)=>events[k]=cb,destroy:()=>destroyed++,requestInStream:async()=>{
        const deliver=()=>{events.dataReceive(Buffer.from(JSON.stringify({error:{code,message:'private'}})));events.dataEnd()};
        if(early)deliver();else setTimeout(deliver,3);
        return 400;
      }
    })});
    const client=new HarmonyTransport('https://service.test',async()=>'token');
    await assert.rejects(client.send({method:'POST',body:'{}',url:'https://service.test/chat',protocol:'openai-completions'},
      ()=>seen++,new TurnSignal()),err=>err instanceof HttpStatusError && err.contextOverflow===(code==='context_length_exceeded') &&
       !err.message.includes('private'));
    assert.equal(seen,0);assert.equal(destroyed,1);
  }
});

test('错误响应晚于取消、普通协议异常以及已选择备用模型的图片不被重发',async()=>{
  let sends=0;
  const {LLM}=require('./harness-runtime.cjs');
  const provider=LLM.create({provider:'openai',protocol:'openai-completions',model:'one',fallbackModel:'two'},
    {send:async()=>{sends++;error(503)}});
  const h=new Harness(new MemoryStore(),provider,policy,{...limits,recovery:{retries:2,delayMs:1}});
  const result=await h.submitImage(id,'a','picture','data:image/png;base64,QA==');
  assert.equal(result.status,'failed');assert.equal(sends,1);
  const events={};const ready=Promise.withResolvers();
  const {HarmonyTransport}=clientWith({RequestMethod:{POST:'POST'},createHttp:()=>({
    on:(k,cb)=>events[k]=cb,destroy:()=>{},requestInStream:async()=>{ready.resolve();return 400}
  })});
  const signal=new TurnSignal();
  const task=new HarmonyTransport('https://service.test',async()=>'token').send(
    {method:'POST',body:'{}',url:'https://service.test/chat',protocol:'openai-completions'},()=>assert.fail(),signal);
  await ready.promise;signal.cancel();await assert.rejects(task);
  events.dataReceive(Buffer.from('private'));events.dataEnd();
});

test('工具调用与上下文缩减共用同一条历史快照，缩减不触发摘要或编辑回写',async()=>{
  let count=0;
  const h=fixture(async req=>{
    if(req.messages.at(-1).content==='first')return answer;
    count++;if(count===1)error(400,true);
    if(count===2)error(429);
    assert.equal(req.messages.length,1);return answer;
  });
  await h.submit(id,'a','first');
  assert.equal((await h.submit(id,'b','second')).status,'completed');
  assert.equal(facts(h,'history.summary').length,0);
  assert.equal(facts(h,'model.recovered').length,1);
  assert.equal(facts(h,'model.retry').length,1);
  assert.equal(h.previewText(id,'third').messages[0].content,'first');
});

test('跨工具循环在下一次调用前停止，轮询、变化中的结果和只相同的前缀不会误判',async()=>{
  for(const mode of ['cycle','polling','different','disabled']){
    let requests=0,invocations=0;
    const h=fixture(async()=>{
      if(++requests===9)return answer;
      const turn=call(requests);
      if(requests%2===0)turn.calls[0].name='lookup';
      return turn;
    },{repeatThreshold:mode==='disabled'?0:3},{invoke:async()=>{invocations++;return 'secret'}});
    h.register({id:'other',generation:1,isActive:()=>true,onCancel:()=>{}},
      {target:'local',version:'1',spec:{name:'lookup',description:'read',parameters:'{}'},
       polling:mode==='polling',prepare:v=>v,invoke:async()=>{invocations++;return 'x'.repeat(2200)+(mode==='different'?invocations:0)}});
    const result=await h.submit(id,'cycle','test');
    assert.equal(result.status,mode==='cycle'?'stalled':'completed');
    assert.equal(invocations,mode==='cycle'?6:8);
    assert.equal(facts(h,'tool.cycle').length,mode==='cycle'?1:0);
    assert.equal(facts(h,'tool.finished').length,invocations);
    assert.doesNotMatch(JSON.stringify(h.readAfter(id)),/secret|parameter/);
  }
});
