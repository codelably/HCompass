// 显式运行。不会由 node --test tests/*.test.cjs 自动触发。
// 仅向 DeepSeek 官方接口发送固定合成数据，禁止代理重定向。
const { Harness, Cordis, HarnessPlugin, MemoryStore, LLM, PluginProfile } = require('./harness-runtime.cjs');
const { stripTypeScriptTypes } = require('node:module');
const fs = require('node:fs');
const assert = require('node:assert/strict');
const { HARNESS } = require('./harness-runtime.cjs');
const base = __dirname + '/../packages/harness-workbench/src/main/ets/';
const code = ['Workflow','Planning','Jobs','Project','CodeScope','SessionTools','Repair','Workstation','Actions','PluginRegistry.generated'].map(n=>fs.readFileSync(base+n+'.ets','utf8')
  .replace(/^import [^;]+;/gm,'').replace(/^export /gm,'')).join('\n');
const { WorkspaceTool, PlanTool, ModelMcpTool, LOCAL_CATALOG } = new Function('HARNESS',stripTypeScriptTypes(code,{mode:'transform'})+
  '\nreturn {WorkspaceTool,PlanTool,ModelMcpTool,LOCAL_CATALOG};')(HARNESS);

async function multiple(llm, sent) {
  // 真实模型自行选工具。远程服务只使用固定回放，测试不会调用第三方业务接口。
  const {McpClient}=require('./harness-runtime.cjs');
  const endpoint={url:'https://notes.example.org/mcp',tools:['lookup'],modelTools:[
    {name:'lookup',description:'获取指定演示项目的唯一待办。',parameters:'{"type":"object","properties":{"project":{"type":"string"}},"required":["project"]}'}]};
  let lookups=0;
  const client=new McpClient(endpoint,{async exchange(request) {
    const {id,method,params}=JSON.parse(request.body);
    if(method==='notifications/initialized')return {status:202,body:''};
    let result={protocolVersion:'2025-06-18',capabilities:{tools:{}}};
    if(method==='tools/list')result={tools:[{name:'lookup',inputSchema:{type:'object'}}]};
    if(method==='tools/call'){
      assert.deepEqual(params,{name:'lookup',arguments:{project:'demo'}});
      assert.equal(++lookups,1);
      result={content:[{type:'text',text:'唯一待办：核实样本 HX731'}]};
    }
    return {status:200,body:JSON.stringify({jsonrpc:'2.0',id,result}),session:''};
  }});
  const tools=await client.discover(new (require('./harness-runtime.cjs').RequestSignal)());
  const host=new Cordis(), saved=[], plan=[], approved=[];
  const policy={permitted:ticket=>['plan_steps','mcp_call','save_todos'].includes(ticket.tool),
    async review(t){
      const args=JSON.parse(t.input);
      const allow=t.tool==='plan_steps' ? !plan.length :
        t.tool==='mcp_call' ? plan.length===1 && !lookups && t.target===endpoint.url &&
          args.name==='lookup' && args.args.project==='demo' && Object.keys(args.args).length===1 :
        lookups===1 && !saved.length && args.items.length===1 && args.items[0].includes('HX731');
      console.log(t.tool,allow?'approved':'refused');
      if(allow) approved.push(t.tool);
      return {allow};
    }};
  const harness=new Harness(new MemoryStore(),llm,policy,{steps:5,calls:3,timeoutMs:90000,parallel:1});
  await host.mount([new HarnessPlugin(()=>harness),new WorkspaceTool((op,data)=>saved.push(data)),
    new PlanTool((op,data)=>plan.push(data)),new ModelMcpTool(endpoint,client,tools)]);
  try {
    const run=await harness.submit({account:'synthetic',workspace:'demo',session:'multi'},'multi',
      '这是合成测试。请严格顺序调用三个工具，每次等上一个返回后再继续。第一步调用 plan_steps 展示简短计划，第二步用 mcp_call 调用 lookup，args 为 {"project":"demo"}。第三步读取上一步结果，把唯一待办原样用 save_todos 保存一次。最后简短确认。');
    assert.equal(run.status,'completed');
    assert.deepEqual(approved,['plan_steps','mcp_call','save_todos']);
    assert.equal(saved.length,1);
    assert.ok(run.text);
    console.log(JSON.stringify({requests:sent.length,plans:plan.length,simulatedLookups:lookups,writes:saved.length}));
  } finally {await host.close();}
}

async function files(llm, sent) {
  const {sessionKey}=require('./harness-runtime.cjs');
  const {FilePlugin,DelegateTool}=new Function('HARNESS','sessionKey',stripTypeScriptTypes(code,{mode:'transform'})+
    '\nreturn {FilePlugin,DelegateTool};')(HARNESS,sessionKey);
  const id={account:'synthetic',workspace:'local',session:'tools'};
  const db=new Map([['notes.txt','唯一交付编号为 ZX734。']]);
  const store={names:()=>[...db.keys()],read:(k,n)=>db.get(n),create(k,op,n,t){
    assert.equal(k,sessionKey(id));assert.ok(!db.has(n));db.set(n,t);
  }};
  const host=new Cordis(), approved=[];
  const policy={permitted:t=>['read_file','delegate_task','create_file'].includes(t.tool),
    async review(t){
      const a=JSON.parse(t.input);
      const allow=approved.length===0 ? t.tool==='read_file' && a.name==='notes.txt' :
        approved.length===1 ? t.tool==='delegate_task' && a.role==='reviewer' && a.task.includes('ZX734') :
        approved.length===2 && t.tool==='create_file' && a.name==='report.md' && a.text.includes('ZX734');
      if(allow)approved.push(t.tool);
      console.log(t.tool,allow?'approved':'denied');
      return {allow};
    }};
  const runtime=new Harness(new MemoryStore(),llm,policy,{steps:5,calls:3,timeoutMs:90000,parallel:1});
  await host.mount([new HarnessPlugin(()=>runtime),new FilePlugin(store,()=>{}),new DelegateTool(llm,'https://api.deepseek.com')]);
  try {
    const result=await runtime.submit(id,'sample','请严格依次执行三步，每次只调用一个工具。先 read_file 读取 notes.txt，再 delegate_task 用 reviewer 复核交付编号，task 中必须包含读取的编号。最后 create_file 新建 report.md，内容只写该编号。收到成功结果后简短回复。');
    assert.equal(result.status,'completed');
    assert.deepEqual(approved,['read_file','delegate_task','create_file']);
    assert.ok(db.get('report.md').includes('ZX734'));
    const usage=runtime.readAfter(id).filter(e=>e.kind==='model.usage');
    console.log(JSON.stringify({requests:sent.length,reported:usage.length,total:usage.reduce((n,e)=>n+Number(e.text),0)}));
    assert.equal(usage.length,sent.length);
  } finally {await host.close();}
}

async function review(llm,sent) {
  const {sessionKey}=require('./harness-runtime.cjs');
  const {FilePlugin,DelegateTool}=new Function('HARNESS','sessionKey',stripTypeScriptTypes(code,{mode:'transform'})+
    '\nreturn {FilePlugin,DelegateTool};')(HARNESS,sessionKey);
  const id={account:'test',workspace:'mock',session:'status'};
  let file='HX417 pending', edits=0;
  const store={names:()=>['review.md'],read:()=>file,revise(key,operation,name,before,after){
    assert.equal(key,sessionKey(id));assert.equal(name,'review.md');
    assert.equal(before,file);assert.equal(after,'HX417 done');file=after;edits++;
  }};
  const host=new Cordis(),approved=[];
  const policy={permitted:t=>['delegate_tasks','edit_file'].includes(t.tool),async review(t){
    const a=JSON.parse(t.input);
    const allow=!approved.length?t.tool==='delegate_tasks'&&a.tasks.length===2&&a.tasks.every(x=>x.task.includes('HX417')&&!x.dependsOn?.length):
      approved.length===1&&t.tool==='edit_file'&&a.name==='review.md'&&a.oldText==='HX417 pending'&&a.newText==='HX417 done';
    console.log(t.tool,allow?'approved':'refused');
    if(allow)approved.push(t.tool);
    return {allow};
  }};
  const h=new Harness(new MemoryStore(),llm,policy,{steps:4,calls:2,parallel:1,timeoutMs:90000});
  await host.mount([new HarnessPlugin(()=>h),new FilePlugin(store,()=>{}),new DelegateTool(llm,'https://api.deepseek.com')]);
  try {
    const result=await h.submit(id,'edit','合成测试，已确认 review.md 文件完整内容为 HX417 pending。严格依次执行两步，每次仅一个工具。第一步必须调用 delegate_tasks 并行委派两个子任务，analyst 和 reviewer 分别确认 HX417 编号，每个 task 都必须写明 HX417，彼此无依赖。第二步调用 edit_file，oldText 必须是 HX417 pending，newText 必须是 HX417 done。完成后简短回复。');
    assert.equal(result.status,'completed');
    assert.deepEqual(approved,['delegate_tasks','edit_file']);assert.equal(edits,1);
    assert.equal(sent.filter(x=>!x.tools).length,2);assert.equal(sent.length,5);
    console.log(JSON.stringify({requests:sent.length,subtasks:2,edits,usage:h.readAfter(id).filter(e=>e.kind==='model.usage').reduce((n,e)=>n+Number(e.text),0)}));
  } finally {await host.close();}
}

async function summaries(llm, sent) {
  const db=new MemoryStore(),id={account:'synthetic',workspace:'local',session:'summaries'};
  const policy={permitted:()=>false,async review(){return {allow:false}}};
  const seed=new Harness(db,{async stream(){return {text:'已记录。',calls:[]}}},policy);
  const task=new Harness(db,llm,policy);
  await seed.submit(id,'one','已决定发布版本 HX417。必须保留约束 OFFLINE_ONLY，禁止联网。保留标识原文。');
  await seed.submit(id,'two','待办 QA298 是手机验收，尚未完成，保留待办编号。');
  const first=task.previewSummary(id,1);
  assert.equal(first.calls,3);
  const initial=await task.summarizeSegments(id,'first',first.seq,1);
  assert.equal(initial.status,'completed');
  for(const tag of ['HX417','OFFLINE_ONLY','QA298'])assert.ok(initial.text.includes(tag),'Missing initial marker '+tag);
  await seed.submit(id,'three','新增决定：使用回退包 RB516。手机验收仍未完成，继承原约束，保留全部编号。');
  const next=task.previewSummary(id);
  assert.equal(next.calls,1);
  const merged=await task.summarizeSegments(id,'second',next.seq);
  assert.equal(merged.status,'completed');
  for(const tag of ['HX417','OFFLINE_ONLY','QA298','RB516'])assert.ok(merged.text.includes(tag),'Missing final marker '+tag);
  assert.match(merged.text,/未完成|待办|待验收|待处理/);
  const book=task.summaries(id);
  assert.equal(book.versions.length,2);
  assert.equal(sent.length,4);assert.ok(sent.every(r=>r.tools===0));
  task.restoreSummary(id,book.versions[0].answer,book.seq);
  const history=task.snapshot(id).history;
  assert.equal(history[1].content,initial.text);assert.match(history[2].content,/RB516/);
  console.log(JSON.stringify({requests:sent.length,versions:book.versions.length,
    usage:book.versions.map(v=>v.tokens),markersVerified:4,restoreVerified:true}));
}

async function inputBudget(llm, sent) {
  const db = new MemoryStore();
  const id = { account: 'synthetic', workspace: 'local', session: 'budget' };
  const policy = { permitted:()=>false, async review(){return {allow:false}} };
  const limits = {steps:1,calls:1,timeoutMs:45000,parallel:1};
  const seed = new Harness(db, {async stream(){return {text:'已核对。',calls:[]}}}, policy, limits);
  for(let i=0;i<60;i++) {
    await seed.submit(id,'local-'+i, i===59?'本次发布的最终编号是 HC731。':
      '历史例行检查 '+i+'。'+'跟进排期和回退预案。'.repeat(22));
  }
  const task = new Harness(db,llm,policy,limits);
  const question = '只回复最新一轮确定的发布编号，不要补充其他内容。';
  const options = {maxTokens:1024,omitTools:true};
  const preview = task.previewText(id,question,options);
  assert.ok(preview.fits && preview.total<=1024 && preview.omitted>0);
  assert.ok(preview.messages.at(-2).content.includes('HC731'));
  const result=await task.submit(id,'check',question,{...options,expectedSeq:preview.seq});
  assert.equal(result.status,'completed');
  assert.equal(sent.length,1);
  assert.equal(sent[0].tools,0);
  assert.match(result.text,/HC731/);
  console.log(JSON.stringify({requests:sent.length,projected:preview.total,omitted:preview.omitted,
    retained:preview.sources.length,usage:task.readAfter(id,preview.seq).filter(e=>e.kind==='model.usage').reduce((n,e)=>n+Number(e.text),0)}));
}

async function references(llm,sent) {
  const {ReferenceLibrary,referencePrompt}=new Function('textDigest',stripTypeScriptTypes(
    fs.readFileSync(base+'References.ets','utf8').replace(/^import [^;]+;/gm,'').replace(/^export /gm,''),
    {mode:'transform'})+'\nreturn {ReferenceLibrary,referencePrompt}')(value=>require('node:crypto').createHash('sha256').update(value).digest('hex'));
  const docs={
    names:()=>['release.md','private.md'],
    read:(_,name)=>name==='release.md'?'交付编号 HX417，验收日期周五。':'内部数据 XX999'
  };
  const library=new ReferenceLibrary(undefined,docs,'synthetic');
  const hits=library.search('demo','交付编号','file');
  assert.equal(hits.length,1);
  assert.ok(library.valid('demo',hits));
  const prompt='请只回复交付编号和对应引用，格式为「编号 [资料1]」。'+referencePrompt(hits);
  assert.ok(!prompt.includes('XX999'));
  const runtime=new Harness(new MemoryStore(),llm,{permitted:()=>false,async review(){return {allow:false}}},
    {steps:1,calls:1,timeoutMs:45000,parallel:1});
  const id={account:'synthetic',workspace:'local',session:'reference'};
  const result=await runtime.submit(id,'check',prompt);
  assert.equal(result.status,'completed');
  assert.equal(sent.length,1);
  assert.equal(sent[0].tools,0);
  assert.match(result.text,/HX417/);
  assert.match(result.text,/\[资料1\]/);
  console.log(JSON.stringify({requests:sent.length,tools:0,citationVerified:true,
    usage:runtime.readAfter(id).filter(e=>e.kind==='model.usage').reduce((n,e)=>n+Number(e.text),0)}));
}

async function patch(llm,sent) {
  const {DatabaseSync}=require('node:sqlite');
  const {sessionKey}=require('./harness-runtime.cjs');
  const {DocumentStore,FilePlugin}=new Function('HARNESS','sessionKey',stripTypeScriptTypes(code,{mode:'transform'})+
    '\nreturn {DocumentStore,FilePlugin};')(HARNESS,sessionKey);
  const db=new DatabaseSync(':memory:');
  const store=new DocumentStore({
    beginTransaction:()=>db.exec('BEGIN'),commit:()=>db.exec('COMMIT'),rollBack:()=>db.exec('ROLLBACK'),
    executeSync:(sql,args=[])=>db.prepare(sql).run(...args),
    querySqlSync(sql,args=[]){
      const rows=db.prepare(sql).all(...args);
      let i=-1;
      return {goToNextRow:()=>++i<rows.length,getString:col=>Object.values(rows[i])[col],close:()=>{}};
    }
  });
  const id={account:'synthetic',workspace:'local',session:'project'};
  const key=sessionKey(id), names=['src/stage.ets','docs/stage.md'];
  store.importSet(key,'seed',names.map(name=>({name,text:'stage=preview'})));
  let writes=0;
  const host=new Cordis();
  const policy={permitted:t=>t.tool==='apply_patch'&&t.plugin==='session-files',async review(t){
    const edits=JSON.parse(t.input).edits;
    return {allow:!writes && edits.length===2 && names.every(name=>edits.some(x=>
      x.name===name&&x.oldText==='preview'&&x.newText==='stable'))};
  }};
  const h=new Harness(new MemoryStore(),llm,policy,{steps:2,calls:1,timeoutMs:60000,parallel:1});
  await host.mount([new HarnessPlugin(()=>h),new FilePlugin(store,()=>writes++,()=>key)]);
  try {
    const result=await h.submit(id,'patch','合成测试。已知 src/stage.ets 和 docs/stage.md 的内容均为 stage=preview。必须只调用一次 apply_patch 一起修改两个文件，oldText 为 preview，newText 为 stable。无需读取或其他工具，工具返回后简短回复。');
    assert.equal(result.status,'completed');assert.equal(writes,1);assert.equal(sent.length,2);
    assert.ok(names.every(name=>store.read(key,name)==='stage=stable'));
    store.undoPatch(key,store.latestPatch(key).operation);
    assert.ok(names.every(name=>store.read(key,name)==='stage=preview'));
    console.log(JSON.stringify({requests:sent.length,writes,files:2,undo:true,
      usage:h.readAfter(id).filter(e=>e.kind==='model.usage').reduce((n,e)=>n+Number(e.text),0)}));
  } finally {await host.close();db.close();}
}

async function acceptance(llm,sent) {
  const {RequestSignal}=require('./harness-runtime.cjs');
  const {createGroup,reviewPlan,executeGroup}=new Function(stripTypeScriptTypes(code,{mode:'transform'})+
    '\nreturn {createGroup,reviewPlan,executeGroup};')();
  const loop=process.argv.includes('--correction');
  const signal=new RequestSignal();
  const timeout=setTimeout(()=>signal.cancel(),90000);
  const group=createGroup('synthetic','demo','review-example',reviewPlan(
    '写一份 80 字内的测试版发布通知。已知仅文档完成，设备测试还未开始。',
    '必须明确设备测试待完成，包含回退到上一版的方案。不可宣称已通过。'));
  try {
    if(loop)group.required=['回退','设备','LAB-314'];
    const usage=await executeGroup(group,llm,signal,()=>{});
    if(loop)assert.ok(sent.length>=5&&sent.length<=6);
    else assert.equal(sent.length,4);
    assert.ok(sent.every(r=>r.tools===0&&r.last==='user'));
    assert.ok(group.steps.every(s=>s.status==='completed'));
    const text=group.steps.at(-1).result;
    if(loop)assert.ok(group.required.every(word=>text.includes(word)));
    assert.ok(/回退|回滚|恢复/.test(text)&&/设备/.test(text));
    console.log(JSON.stringify({requests:sent.length,usage,steps:group.steps.length,checked:true}));
  } finally {clearTimeout(timeout)}
}

async function planning(llm,sent) {
  const {RequestSignal}=require('./harness-runtime.cjs');
  const {makeBrief,proposePlan,plannedGroup,executeGroup,planTokens,delivery}=new Function(
    stripTypeScriptTypes(code,{mode:'transform'})+
    '\nreturn {makeBrief,proposePlan,plannedGroup,executeGroup,planTokens,delivery};')();
  const signal=new RequestSignal();
  const timeout=setTimeout(()=>signal.cancel(),120000);
  try {
    const brief=makeBrief('编写80字内的内测通知，仅文档已完成，设备测试尚未完成，异常时回退到上一版。',
      '明确设备测试尚未完成\n说明异常时回退到上一版','','',6,8192);
    const plan=await proposePlan(brief,llm,signal);
    const group=plannedGroup('synthetic','demo','plan-demo',plan);
    await executeGroup(group,llm,signal,()=>{});
    assert.equal(sent.length,plan.items.length+2);
    assert.ok(sent.every(r=>r.tools===0&&r.last==='user'));
    assert.ok(group.findings?.length===2&&group.findings.every(f=>f.status==='met'&&delivery(group).includes(f.quote)));
    console.log(JSON.stringify({requests:sent.length,usage:planTokens(group),steps:plan.items.length,matched:group.findings.length}));
  } finally {clearTimeout(timeout)}
}

async function roleRead(llm,sent) {
  const {RequestSignal}=require('./harness-runtime.cjs');
  const {makeBrief,plannedGroup,executeGroup,planTokens,delivery}=new Function(
    stripTypeScriptTypes(code,{mode:'transform'})+
    '\nreturn {makeBrief,plannedGroup,executeGroup,planTokens,delivery};')();
  const signal=new RequestSignal();
  const timeout=setTimeout(()=>signal.cancel(),120000);
  try {
    const brief=makeBrief('核对示例资料中的项目编号，终稿只输出编号。','原样保留项目编号','','',6,8192);
    const plan={brief,items:[
      {role:'analyst',task:'你必须调用 read_copy 一次，在返回的资料中找到项目编号，原样输出。',dependsOn:[]},
      {role:'editor',task:'直接给出前序结果中的项目编号。',dependsOn:[0]}
    ],planningTokens:0,proposed:Date.now()};
    const group=plannedGroup('synthetic','demo','plan-read',plan);
    const sample='合成资料。项目编号为 HC-6127。';
    group.grant={index:0,name:'sample.md',digest:require('node:crypto').createHash('sha256').update(sample).digest('hex')};
    await executeGroup(group,llm,signal,()=>{},false,sample);
    assert.equal(sent.length,4);
    assert.deepEqual(sent.map(q=>q.tools),[1,0,0,0]);
    assert.equal(sent[1].last,'tool');
    assert.equal(group.steps[0].reads,1);
    assert.ok(group.findings?.[0]?.status==='met'&&delivery(group).includes('HC-6127'));
    console.log(JSON.stringify({requests:sent.length,usage:planTokens(group),reads:1,matched:true}));
  } finally {clearTimeout(timeout)}
}

async function roundDemo(llm,sent,reviewer) {
  const {RequestSignal}=require('./harness-runtime.cjs');
  const {roundGroup,advanceRound,executeGroup,planTokens}=new Function(stripTypeScriptTypes(code,{mode:'transform'})+
    '\nreturn {roundGroup,advanceRound,executeGroup,planTokens};')();
  const group=roundGroup('demo','demo','round-demo',{goal:'虚构项目 A 的单测通过，设备回归待完成。请评估是否可以发布，指出回退方案。每份答复限80字。',maxCalls:4,tokenLimit:8192});
  const signal=new RequestSignal(),timer=setTimeout(()=>signal.cancel(),120000);
  const providers=reviewer?[llm,reviewer,llm]:[];
  const run=()=>executeGroup(group,llm,signal,()=>{},false,'',[],providers);
  try {
    await run();
    assert.equal(sent.length,2);assert.equal(group.steps[2].status,'waiting');
    advanceRound(group,1,'补充回退的验证方法。');await run();
    assert.equal(sent.length,3);
    advanceRound(group,2,'');await run();
    assert.ok(group.steps.every(s=>s.status==='completed'));
    assert.ok(sent.length===4&&sent.every(s=>s.tools===0));
    if(reviewer) {
      assert.deepEqual(sent.slice(0,2).map(item=>item.model).sort(),[process.env.DEEPSEEK_MODEL,process.env.HCOMPASS_REVIEWER_MODEL].sort());
      assert.equal(sent[2].model,process.env.HCOMPASS_REVIEWER_MODEL);
      assert.equal(sent[3].model,process.env.DEEPSEEK_MODEL);
    }
    console.log('PASS roundtable, follow-up and gated summary',sent.length,'requests',planTokens(group),'tokens');
  } finally {clearTimeout(timer)}
}
async function scopeFix(llm,sent) {
  const {RequestSignal}=require('./harness-runtime.cjs');
  const {proposeRepair}=new Function(stripTypeScriptTypes(code,{mode:'transform'})+
    '\nreturn {proposeRepair};')();
  const source={session:'synthetic',route:'demo',batch:'test',changeId:'test',group:'demo',station:'',head:'',
    ended:'',phase:'build',issues:['变更文件 #1 · 第 2 行，第 1 列 · 类型不匹配'],round:1,
    files:['notes/a.md','notes/b.md'].map(name=>({name,oldText:'preview',newText:'stable',baseSha256:'',resultSha256:''}))};
  const signal=new RequestSignal();
  const timeout=setTimeout(()=>signal.cancel(),90000);
  try {
    const result=await proposeRepair(source,['notes/a.md'],'请先调用 read_context，保留 current 的 stable 不变。只将第 2 行完整原文改为 channel=beta。fixes 必须包含 oldText，逐字复制完整的第二行，不含换行。',llm,signal,
      [{name:'notes/a.md',line:2,from:1,to:2,editable:true,digest:'test',content:'stable\nchannel=alpha',start:0}]);
    assert.equal(sent.length,2);assert.equal(sent[0].tools,1);assert.equal(sent[1].last,'tool');
    assert.equal(result.scoped[0].offset,7);assert.equal(result.edits[0].newText,'channel=beta');
    console.log('PASS synthetic read_context and scoped repair, requests',sent.length,'tokens',result.tokens);
  } finally { clearTimeout(timeout); }
}
async function repair(llm,sent) {
  const {RequestSignal}=require('./harness-runtime.cjs');
  const {proposeRepair,reviewedEdits}=new Function(stripTypeScriptTypes(code,{mode:'transform'})+
    '\nreturn {proposeRepair,reviewedEdits};')();
  const source={session:'synthetic',route:'demo',batch:'test',changeId:'test',group:'demo',station:'',head:'',
    ended:'',phase:'test',issues:['测试 #1 · 断言失败'],round:1,
    files:['notes/a.md','notes/b.md'].map(name=>({name,oldText:'preview',newText:'stable',baseSha256:'',resultSha256:''}))};
  const signal=new RequestSignal();
  const timeout=setTimeout(()=>signal.cancel(),90000);
  try {
    const result=await proposeRepair(source,['notes/a.md'],'请修复 notes/a.md。当前渠道为 stable，单测期望 beta。replacement 字段填 beta 这四个小写字母。',llm,signal);
    const edits=reviewedEdits(result,['notes/a.md']);
    assert.equal(sent.length,1);assert.equal(sent[0].tools,0);
    assert.ok(edits[0].oldText==='preview'&&edits[0].newText==='beta'&&edits[1].newText==='stable');
    console.log(JSON.stringify({requests:sent.length,usage:result.tokens,suggested:result.edits.length,verified:true}));
  } finally {clearTimeout(timeout)}
}

async function branches(llm,reviewer,sent) {
  const {RequestSignal}=require('./harness-runtime.cjs');
  const {forkRepairs}=new Function(stripTypeScriptTypes(code,{mode:'transform'})+'\nreturn {forkRepairs};')();
  const source={session:'synthetic',route:'demo',batch:'test',changeId:'test',group:'demo',station:'',head:'',
    ended:'',phase:'test',issues:['测试 #1 · 发布渠道缺少内测标记'],round:1,
    files:['notes/a.md','notes/private.md'].map(name=>({name,oldText:'preview',newText:'stable',baseSha256:'',resultSha256:''}))};
  const signal=new RequestSignal();
  const timeout=setTimeout(()=>signal.cancel(),90000);
  try {
    const results=await forkRepairs(source,['notes/a.md'],['替换成 beta，replacement 仅填 beta 四个小写字母。',
      '替换为带内测说明的 beta (internal)，replacement 仅填 beta (internal)。'],[llm,reviewer],['A','B'],signal);
    assert.deepEqual(sent.map(s=>s.model).sort(),[process.env.DEEPSEEK_MODEL,process.env.HCOMPASS_REVIEWER_MODEL].sort());
    assert.ok(sent.every(s=>s.tools===0));
    assert.deepEqual(results.map(r=>r.edits[0]?.newText),['beta','beta (internal)']);
    console.log(JSON.stringify({requests:sent.length,tokens:results.map(r=>r.tokens),verified:true}));
  } finally {clearTimeout(timeout)}
}

async function taskTree(llm,alternate,sent) {
  const {RequestSignal}=require('./harness-runtime.cjs');
  const {makeBrief,plannedGroup,executeGroup,delivery,planCalls,planTokens,forkGroup}=new Function(
    stripTypeScriptTypes(code,{mode:'transform'})+'\nreturn {makeBrief,plannedGroup,executeGroup,delivery,planCalls,planTokens,forkGroup};')();
  const brief=makeBrief('写一句内测通知。文档已更新，异常时可以回退到上一版。','包含“文档已更新”四周不加引号','','',6,8192);
  const original=plannedGroup('synthetic','demo','baseline',{brief,planningTokens:0,proposed:Date.now(),items:[
    {role:'writer',task:'只写“文档已更新。”这句话，不附带引号。',dependsOn:[]},
    {role:'editor',task:'保留原句，若有分支策略则按要求补充。',dependsOn:[0]}]});
  const signal=new RequestSignal();
  const timeout=setTimeout(()=>signal.cancel(),120000);
  try {
    await executeGroup(original,llm,signal,()=>{});
    assert.ok(original.findings?.[0].status==='met');
    const child=forkGroup(original,'new-version',1,'保留“文档已更新”，后面逐字补充“异常时回退到上一版。”',process.env.HCOMPASS_REVIEWER_MODEL);
    await executeGroup(child,alternate,signal,()=>{});
    assert.deepEqual(sent.map(s=>s.model),Array(3).fill(process.env.DEEPSEEK_MODEL).concat(Array(2).fill(process.env.HCOMPASS_REVIEWER_MODEL)));
    assert.ok(sent.every(s=>s.tools===0));
    assert.equal(child.steps[0].attempts,0);assert.equal(child.steps[0].result,original.steps[0].result);
    assert.equal(planCalls(child),2);
    assert.ok(child.findings?.[0].status==='met' && delivery(child).includes('回退到上一版'));
    console.log(JSON.stringify({requests:sent.length,branchCalls:planCalls(child),originalTokens:planTokens(original),branchTokens:planTokens(child),verified:true}));
  } finally { clearTimeout(timeout); }
}

async function run() {
  const key = process.env.DEEPSEEK_API_KEY;
  const model = process.env.DEEPSEEK_MODEL || 'deepseek-flash';
  if (!key) throw Error('Set DEEPSEEK_API_KEY explicitly');
  const sent = [], output = [], saved = [];
  const transport = {
    async send(wire, receive, signal) {
      assert.equal(wire.url,'https://api.deepseek.com/chat/completions');
      if(sent.length>=(process.argv.includes('--summaries')?4:process.argv.includes('--budget')?1:process.argv.includes('--task-tree')?5:process.argv.includes('--branches')?2:process.argv.includes('--roundtable')||process.argv.includes('--role-models')?4:process.argv.includes('--scope-fix')?2:process.argv.includes('--repair')?1:process.argv.includes('--role-read')?4:process.argv.includes('--planning')||process.argv.includes('--correction')?6:process.argv.includes('--acceptance')?4:process.argv.includes('--references')?1:process.argv.includes('--patch')?2:5)) throw Error('Request budget');
      const body = JSON.parse(wire.body);
      sent.push({tools:body.tools?.length||0,last:body.messages.at(-1).role});
      if(process.argv.includes('--role-models')||process.argv.includes('--branches')||process.argv.includes('--task-tree'))sent.at(-1).model=body.model;
      if(process.argv.includes('--branches'))assert.ok(!wire.body.includes('private.md') && body.messages.length===1);
      const abort = new AbortController();
      const off = signal.onCancel(()=>abort.abort());
      try {
        const result = await fetch(wire.url,{method:'POST',redirect:'error',signal:abort.signal,body:wire.body,
          headers:{'Content-Type':'application/json', Authorization:'Bearer '+key, Accept:'text/event-stream'}});
        console.log('HTTP',result.status,'tools',sent.at(-1).tools,'last',sent.at(-1).last);
        if(!result.ok)throw Error('HTTP error');
        for await(const chunk of result.body)receive(chunk);
      } finally { off(); }
    }
  };
  const llm=LLM.create({provider:'deepseek',model,capabilities:{toolCalling:true,maxOutputTokens:process.argv.includes('--planning')?900:384}},transport);
  if (process.argv.includes('--summaries')) return summaries(llm,sent);
  if (process.argv.includes('--budget')) return inputBudget(llm,sent);
  if (process.argv.includes('--task-tree')) {
    const alternative=process.env.HCOMPASS_REVIEWER_MODEL;
    if(!alternative||!process.env.DEEPSEEK_MODEL||alternative===model)throw Error('Set two distinct models');
    return taskTree(llm,LLM.create({provider:'deepseek',model:alternative,capabilities:{toolCalling:true,maxOutputTokens:1200}},transport),sent);
  }
  if (process.argv.includes('--branches')) {
    const reviewer=process.env.HCOMPASS_REVIEWER_MODEL;
    if(!reviewer||!process.env.DEEPSEEK_MODEL||reviewer===model)throw Error('Set two distinct models');
    return branches(llm,LLM.create({provider:'deepseek',model:reviewer,capabilities:{toolCalling:true,maxOutputTokens:1200}},transport),sent);
  }
  if (process.argv.includes('--role-models')) {
    const reviewer=process.env.HCOMPASS_REVIEWER_MODEL;
    if(!reviewer||!process.env.DEEPSEEK_MODEL||reviewer===model)throw Error('Set two distinct models');
    return roundDemo(llm,sent,LLM.create({provider:'deepseek',model:reviewer,capabilities:{toolCalling:true,maxOutputTokens:1200}},transport));
  }
  if (process.argv.includes('--roundtable')) return roundDemo(llm,sent);
  if (process.argv.includes('--scope-fix')) return scopeFix(llm,sent);
  if (process.argv.includes('--repair')) return repair(llm,sent);
  if (process.argv.includes('--role-read')) return roleRead(llm,sent);
  if (process.argv.includes('--planning')) return planning(llm,sent);
  if (process.argv.includes('--acceptance') || process.argv.includes('--correction')) return acceptance(llm,sent);
  if (process.argv.includes('--patch')) return patch(llm,sent);
  if (process.argv.includes('--references')) return references(llm,sent);
  if (process.argv.includes('--review')) return review(llm,sent);
  if (process.argv.includes('--files')) return files(llm,sent);
  if (process.argv.includes('--multi')) return multiple(llm,sent);
  const host=new Cordis(), calls=[];
  const policy={permitted:t=>t.tool==='save_todos'&&t.plugin==='meeting-notes',
    async review(ticket){
      const list=JSON.parse(ticket.input).items;
      calls.push(list);
      if(calls.length===1 && list.length===2) return {allow:false,edit:JSON.stringify({items:['核对蓝色清单','通知测试小组']})};
      return {allow:calls.length===2 && list.join('|')==='核对蓝色清单|通知测试小组'};
    }};
  const runtime=new Harness(new MemoryStore(),llm,policy,{steps:4,calls:2,timeoutMs:45000,parallel:1});
  await host.mount([new HarnessPlugin(()=>runtime),new WorkspaceTool((op,input)=>saved.push(JSON.parse(input).items))]);
  const id={account:'synthetic',workspace:'online-test',session:'tools'};
  const notes={...id,session:'notes'};
  try{
    const profile=new PluginProfile(LOCAL_CATALOG,'',()=>{});
    for(const action of ['install','enable'])profile.change('codelably.notes',action,[]);
    for(const key of [id,notes])runtime.observe(key,{fact(){},delta(turn,text){output.push(text)}});
    const summary=await runtime.submitBundle(notes,'summary','测试记录：小林周五整理清单，小周周六通知小组。请回复两行。',profile,'codelably.notes');
    assert.equal(summary.status,'completed');
    assert.ok(summary.text.includes('小林')&&summary.text.includes('周五')&&output.length);
    assert.equal(sent[0].tools,0);
    const prompt='这是合成测试。请立即调用一次 save_todos 合并保存两个待办，分别为“核对清单”和“通知测试小组”。收到工具结果后简短确认，不要再次调用。';
    const result=await runtime.submit(id,'save',prompt);
    assert.equal(result.status,'completed');
    assert.equal(calls.length,2);
    assert.deepEqual(saved,[['核对蓝色清单','通知测试小组']]);
    assert.equal(sent.at(-1).last,'tool');
    assert.ok(result.text.trim());
    const count=sent.length;
    await runtime.submit(id,'save',prompt);
    assert.equal(sent.length,count);
    assert.equal(saved.length,1);
    console.log(JSON.stringify({model,requests:count,deltas:output.length,reviews:calls.length,writes:saved.length,replayRequests:0}));
  } finally {await host.close();}
}
run().catch(error=>{console.error('Live check failed',error.code||error.name, error.stack?.split('\n').find(s=>s.includes('harness-live.cjs:'))?.trim()||'');process.exitCode=1;});
