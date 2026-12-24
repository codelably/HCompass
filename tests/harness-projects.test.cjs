const {test}=require('node:test');
const assert=require('node:assert/strict');
const fs=require('node:fs');
const path=require('node:path');
const {once}=require('node:events');
const {setTimeout:sleep}=require('node:timers/promises');
const {projects,projectProfile}=require('../tools/harness-projects.cjs');
const {WorkstationQueue}=require('../tools/workstation-queue.cjs');

const cleanups=new WeakMap();
function cleanup(t,fn) {
  if (!cleanups.has(t)) {
    cleanups.set(t,[]);
    t.after(async()=>{for(const callback of cleanups.get(t).reverse())await callback()});
  }
  cleanups.get(t).push(fn);
}
function fixture(t,id='app') {
  const root=fs.mkdtempSync(path.join(require('node:os').tmpdir(),'harness-profile-'));
  cleanup(t,()=>fs.rmSync(root,{recursive:true,force:true,maxRetries:5,retryDelay:120}));
  fs.mkdirSync(path.join(root,'src'));
  fs.writeFileSync(path.join(root,'src','hello.ets'),'v1');
  fs.writeFileSync(path.join(root,'src','token.ets'),'hidden');
  fs.writeFileSync(path.join(root,'src','other.txt'),'skip');
  fs.writeFileSync(path.join(root,'run.cjs'),[
    "console.log('hello 🌏',process.argv[2],process.env.HCOMPASS_PROJECT_APP??'clean');",
    "if(process.argv[2]==='sleep'){setTimeout(()=>{},20000)}",
    "if(process.argv[2]==='long')console.log('🐋'.repeat(36000));",
    "if(process.argv[2]==='pipe')require('node:child_process').spawn(process.execPath,['-e','setTimeout(()=>{},3000)'],{stdio:['ignore','inherit','inherit']}).unref();",
    "if(process.argv[2]==='fail')process.exitCode=7;"
  ].join('\n'));
  const variants=['ok','sleep','fail','long','pipe'].map(id=>({id,title:id,args:['run.cjs',id]}));
  return {id,root,tokenEnv:'HCOMPASS_PROJECT_'+id.toUpperCase(),port:id==='app'?18021:18022,
    folders:[{path:'src',extensions:['ets']}],
    commands:[{id:'check',title:'检查',executable:'node',timeoutMs:5000,publishOutput:true,variants}]};
}
function queue(t,c) {
  const p=projectProfile(c);
  const q=new WorkstationQueue(c.root,undefined,p);
  cleanup(t,async()=>{q.close();await q.pending});
  const submit=(variant,requestId='request_'+variant)=>JSON.parse(q.submit('hcompass_run',
    {command:'check',variant,requestId,revision:JSON.parse(p.manifest()).revision}));
  const read=(requestId,offset=0)=>JSON.parse(q.submit('hcompass_output',{requestId,offset}));
  return {q,p,submit,read};
}

test('project configuration isolates roots, tokens, extension scope and command variants',t=>{
  const a=fixture(t),b=fixture(t,'other');
  const env={HCOMPASS_PROJECT_APP:'a'.repeat(40),HCOMPASS_PROJECT_OTHER:'b'.repeat(40)};
  assert.throws(()=>projects([a,b],{...env,HCOMPASS_PROJECT_OTHER:env.HCOMPASS_PROJECT_APP}));
  assert.throws(()=>projects([a,{...b,root:a.root}],env));
  assert.throws(()=>projects([a,{...b,root:path.join(a.root,'src'),folders:[]}],env));
  for(const name of ['..','/tmp','src/../src','.git','signature','node_modules']){
    assert.throws(()=>projectProfile({...a,folders:[{path:name,extensions:['ets']}]}));
  }
  const p=projectProfile(a),manifest=JSON.parse(p.manifest());
  assert.deepEqual(manifest.files.map(f=>f.name),['src/hello.ets']);
  assert.doesNotMatch(p.manifest(),/run\.cjs|HCOMPASS_PROJECT/);
  assert.throws(()=>p.read({name:'src/other.txt',offset:0,sha256:manifest.files[0].sha256}));
  const req={command:'check',variant:'ok',revision:manifest.revision};
  assert.throws(()=>p.resolve({...req,variant:'x'}));
  fs.writeFileSync(a.root+'/src/hello.ets','v2');
  assert.throws(()=>p.resolve(req),/Stale/);
  const before=JSON.parse(p.manifest());
  fs.writeFileSync(a.root+'/src/new.ets','new');
  assert.notEqual(JSON.parse(p.manifest()).revision,before.revision);
  fs.unlinkSync(a.root+'/src/new.ets');
  assert.equal(JSON.parse(p.manifest()).revision,before.revision);
});

test('MCP project endpoint cannot run arbitrary args, cross-project requests or retrieve another queue',async t=>{
  const env={HCOMPASS_PROJECT_APP:'a'.repeat(40),HCOMPASS_PROJECT_OTHER:'b'.repeat(40)};
  const apis=projects([fixture(t),fixture(t,'other')],env);
  const requests=[];
  for (const {id,server} of apis) {
    server.listen(0,'127.0.0.1');await once(server,'listening');cleanup(t,()=>new Promise(resolve=>server.close(resolve)));
    requests.push(async(name,args={},token=env['HCOMPASS_PROJECT_'+id.toUpperCase()])=>{
      const result=await fetch('http://127.0.0.1:'+server.address().port+'/mcp',{method:'POST',
        headers:{Authorization:'Bearer '+token,'Content-Type':'application/json'},
        body:JSON.stringify({id:1,jsonrpc:'2.0',method:'tools/call',params:{name,arguments:args}})});
      if(!result.ok)return result.status;
      const body=await result.json();
      return body.error?.code??JSON.parse(body.result.content[0].text);
    });
  }
  const [app,other]=requests;
  assert.equal(await other('hcompass_project',{},env.HCOMPASS_PROJECT_APP),401);
  const {revision}=await app('hcompass_project');
  const request={requestId:'test_1234',command:'check',variant:'ok',revision};
  for (const extra of [{args:[]},{cwd:'..'},{delaySeconds:1},{executable:'x'},{command:'../x'}]) {
    assert.equal(await app('hcompass_run',{...request,...extra}),-32602);
  }
  assert.equal(await app('hcompass_build',{}),-32602);
  assert.equal(await app('hcompass_cancel',{jobId:1}),-32602);
  assert.equal((await app('hcompass_run',request)).jobId,1);
  assert.equal((await app('hcompass_run',request)).jobId,1);
  assert.equal(await app('hcompass_run',{...request,variant:'sleep'}),-32603);
  assert.equal(await other('hcompass_output',{requestId:request.requestId,offset:0}),-32603);
  let result;
  for(let i=0;i<80;i++){
    result=await app('hcompass_output',{requestId:request.requestId,offset:0});
    if (result.state==='passed') break;
    await sleep(40);
  }
  assert.equal(result.state,'passed');
});

test('live log, targeted cancellation and delayed execution after project change',async t=>{
  const c=fixture(t),{q,submit,read}=queue(t,c);
  const job=submit('sleep'),pending=q.pending;
  submit('ok');
  for (let i=0;i<80 && !read(job.requestId).text.includes('hello');i++) await sleep(35);
  assert.match(read(job.requestId).text,/hello 🌏 sleep clean/);
  assert.equal(read(job.requestId).state,'running');
  fs.writeFileSync(c.root+'/src/hello.ets','changed');
  const stop=()=>q.submit('hcompass_cancel',{jobId:1,requestId:job.requestId});
  assert.match(stop(),/stopping/);
  assert.match(stop(),/stopping/);
  await pending;await q.pending;
  assert.match(stop(),/cancelled/);
  assert.equal(read(job.requestId).state,'cancelled');
  assert.equal(read('request_ok').detail,'changed');
  assert.equal(read('request_ok').text,'');
});

test('bounded UTF-16 log cursor survives restart, private output stays hidden and timeout is terminal',async t=>{
  const c=fixture(t),{q,submit,read}=queue(t,c);
  const {requestId}=submit('long');
  await q.pending;
  let result='';
  for(let i=0;i<50;i++) {
    const part=read(requestId,result.length);
    assert.ok(part.text.isWellFormed());
    result+=part.text;
    if (!part.more) break;
  }
  assert.equal(result.length,65536);assert.match(result,/output capped/);
  assert.throws(()=>read(requestId,65537));
  q.close();
  c.commands[0].publishOutput=false;c.commands[0].timeoutMs=650;
  const next=queue(t,c);
  assert.equal(next.read(requestId).state,'passed');
  next.submit('fail');await next.q.pending;
  assert.equal(next.read('request_fail').detail,'exit 7');
  assert.doesNotMatch(next.read('request_fail').text,/hello/);
  next.submit('sleep');await next.q.pending;
  assert.equal(next.read('request_sleep').detail,'timeout');
});

test('a descendant holding inherited pipes cannot stall the next job past timeout',async t=>{
  const c=fixture(t);
  c.commands[0].timeoutMs=1100;
  const {q,submit,read}=queue(t,c);
  const start=Date.now();
  submit('pipe');
  const first=q.pending;
  submit('ok');
  await first;
  await q.pending;
  // Windows 下父进程退出时管道可能立即关闭，POSIX 下后代可能继续持有它。
  assert.ok(['timeout','Completed'].includes(read('request_pipe').detail));
  assert.ok(Date.now()-start<2900,'queue waited for the 3-second descendant');
  assert.equal(read('request_ok').state,'passed');
});
