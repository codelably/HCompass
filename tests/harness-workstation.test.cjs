const { test } = require('node:test');
const assert = require('node:assert/strict');
const { once } = require('node:events');
const { createBridge } = require('../tools/harness-workstation.cjs');
const { McpClient, RequestSignal } = require('./harness-runtime.cjs');
const { stripTypeScriptTypes } = require('node:module');
const fs = require('node:fs');
const code=fs.readFileSync(__dirname+'/../packages/harness-workbench/src/main/ets/Workstation.ets','utf8')
  .replace(/^import [^;]+;/gm,'').replace(/^export /gm,'');
const profile=new Function(stripTypeScriptTypes(code)+'\nreturn workstationEndpoint')();

async function setup(t, allowJobs, execute, staging, receipt, browse) {
  const token='test'.repeat(10);
  const server=createBridge({token,allowJobs,execute,staging,receipt,browse});
  server.listen(0,'127.0.0.1');
  await once(server,'listening');
  t.after(()=>server.close());
  const url='http://127.0.0.1:'+server.address().port+'/mcp';
  const endpoint=profile('https://workstation.example.org/mcp',async()=>token,true,undefined,!!staging,!!browse);
  const exchange=async req=>{
    const res=await fetch(url,{method:'POST',headers:{Authorization:'Bearer '+req.token,
      'Content-Type':'application/json'},body:req.body});
    return {status:res.status,body:await res.text()};
  };
  const client=new McpClient(endpoint,{exchange});
  const signal=new RequestSignal();
  return {client,signal,exchange,token};
}

test('工作站默认只开放 Git 统计，拒绝无效凭据和未审批请求',async t=>{
  let runs=0;
  assert.throws(()=>createBridge({token:''}));
  const {client,signal,exchange}=await setup(t,false,async()=>{runs++;return 'status'});
  assert.equal((await exchange({body:'{}',token:'wrong'})).status,401);
  assert.deepEqual(await client.discover(signal),['hcompass_git_status']);
  await assert.rejects(client.call('hcompass_git_status','{}',async()=>false,signal));
  await assert.rejects(client.call('hcompass_build','{}',async()=>true,signal));
  assert.equal(runs,0);
  assert.equal(await client.call('hcompass_git_status','{}',async()=>true,signal),'status');
  assert.equal(runs,1);
});

test('工作站只运行固定任务，拒绝额外参数，并发请求不重复启动',async t=>{
  let done;
  const ran=[];
  const {client,signal,token,exchange}=await setup(t,true,async name=>{
    ran.push(name);return new Promise(resolve=>{done=resolve});
  });
  assert.equal((await client.discover(signal)).length,5);
  for(const [name,args] of [['shell',{}],['hcompass_build',{path:'/tmp'}],['hcompass_test',{command:'other'}]]){
    const reply=await exchange({token,body:JSON.stringify({id:42,jsonrpc:'2.0',method:'tools/call',params:{name,arguments:args}})});
    assert.equal(JSON.parse(reply.body).error.code,-32602);
  }
  const call=name=>client.call(name,'{}',async()=>true,signal);
  assert.match(await call('hcompass_test'),/#1 running/);
  assert.match(await call('hcompass_build'),/Busy/);
  assert.deepEqual(ran,['hcompass_test']);done();
  assert.match(await call('hcompass_result'),/#1 passed/);
});

test('定时请求在重启后可查询，按请求标识去重，撤销不会影响其他任务',async t=>{
  const {WorkstationQueue}=require('../tools/workstation-queue.cjs');
  const path=require('node:path');
  const dir=fs.mkdtempSync(path.join(require('node:os').tmpdir(),'hcompass-jobs-'));
  t.after(()=>fs.rmSync(dir,{recursive:true,force:true}));
  const ran=[];
  const execute=async name=>{ran.push(name);return {counts:'passed'}};
  let q=new WorkstationQueue(dir,execute);
  const a={requestId:'build_id_1',delaySeconds:45};
  assert.match(q.submit('hcompass_build',a),/#1 queued/);
  assert.match(q.submit('hcompass_test',a),/Conflict/);
  assert.match(q.submit('hcompass_test',{requestId:'check_id_2',delaySeconds:30}),/#2 queued/);
  q.close();
  q=new WorkstationQueue(dir,execute);
  assert.match(q.submit('hcompass_cancel',{jobId:2}),/#2 cancelled/);
  assert.match(q.submit('hcompass_build',a),/#1 queued/);
  q.tick(Date.now()+46000);await q.pending;
  assert.deepEqual(ran,['hcompass_build']);
  assert.match(q.submit('hcompass_result',{requestId:a.requestId}),/#1 passed/);
  assert.match(q.submit('hcompass_result',{jobId:2}),/#2 cancelled/);
  assert.match(q.submit('hcompass_build',a),/#1 passed/);
  assert.equal(ran.length,1);
  q.db.prepare("UPDATE jobs SET state='running' WHERE id=1").run();
  q.close();q=new WorkstationQueue(dir,execute);q.tick();
  assert.match(q.submit('hcompass_result',{jobId:1}),/interrupted/);
  assert.equal(ran.length,1);q.close();
});

test('MCP 可以按序号查询和取消，禁止模糊参数和任意命令',async t=>{
  const {client,signal}=await setup(t,true,()=>assert.fail('cancelled job executed'));
  await client.discover(signal);
  const call=(name,args)=>client.call(name, JSON.stringify(args),async()=>true,signal);
  const args={requestId:'example_927',delaySeconds:90};
  assert.match(await call('hcompass_build',args),/#1 queued/);
  assert.match(await call('hcompass_result',{jobId:1}),/example_927/);
  assert.match(await call('hcompass_cancel',{jobId:1}),/cancelled/);
  const {validArgs}=require('../tools/workstation-queue.cjs');
  for (const invalid of [{delaySeconds:60},{...args,delaySeconds:-1},{...args,requestId:'short'}, {...args,command:'x'}]) {
    assert.equal(validArgs('hcompass_test',invalid),false);
  }
  assert.equal(validArgs('hcompass_result',{jobId:1,requestId:'test_abc'}),false);
});

test('归档可核对 SHA-256，仅清理本队列未被修改的过期产物',async t=>{
  const {WorkstationQueue}=require('../tools/workstation-queue.cjs');
  const path=require('node:path');
  const dir=fs.mkdtempSync(path.join(require('node:os').tmpdir(),'hcompass-artifacts-'));
  const artifact=path.join(dir,'release.har');
  fs.writeFileSync(artifact,'contents');
  const q=new WorkstationQueue(dir,async()=>({artifact}));
  t.after(()=>{q.close();fs.rmSync(dir,{recursive:true,force:true})});
  const target=n=>path.join(dir,'harness_workbench-'+n+'.har');
  fs.writeFileSync(target(0),'unrelated');
  for(let i=1;i<=7;i++){
    q.submit('hcompass_build',{requestId:'release_'+i});
    await q.pending;
    if(i===1) fs.writeFileSync(target(1),'replaced');
  }
  assert.equal(fs.readFileSync(target(0),'utf8'),'unrelated');
  assert.equal(fs.readFileSync(target(1),'utf8'),'replaced');
  assert.equal(fs.existsSync(target(2)),false);
  assert.equal(fs.readFileSync(target(3),'utf8'),'contents');
  const sha=require('node:crypto').createHash('sha256').update('contents').digest('hex');
  assert.ok(q.submit('hcompass_result',{jobId:7}).includes('harness_workbench-7.har 8 bytes SHA256 '+sha));
});

test('工作站按端点传递宿主 CA，拒绝私钥或多张证书',async()=>{
  const ca='-----BEGIN CERTIFICATE-----\nY2E=\n-----END CERTIFICATE-----\n';
  const make=data=>profile('https://build.example.org/mcp',async()=>'',true,data);
  for (const invalid of ['',ca+ca,ca.replaceAll('CERTIFICATE','PRIVATE KEY')]) {
    assert.throws(()=>new McpClient(make(invalid)));
  }
  let sent;
  const client=new McpClient(make(ca),{async exchange(request){sent=request.caData;throw new Error('stop')}});
  await assert.rejects(client.discover(new RequestSignal()));
  assert.equal(sent,ca);
  assert.equal(make().caData,undefined);
});

function stageFixture(t) {
  const path=require('node:path');
  const {workspaceFiles}=require('../tools/workstation-files.cjs');
  const folder=fs.mkdtempSync(path.join(require('node:os').tmpdir(),'hc-stage-'));
  t.after(()=>fs.rmSync(folder,{recursive:true,force:true}));
  const names=['source.ets','发布.md'];
  const sha=s=>require('node:crypto').createHash('sha256').update(s).digest('hex');
  const change={format:'hcompass.changes.v1',files:names.map(name=>{
    const before=name+' preview\n';
    fs.writeFileSync(path.join(folder,name),before);
    return {name,oldText:'preview',newText:'$&',baseSha256:sha(before),resultSha256:sha(name+' $&\n')};
  })};
  const inbox=path.join(folder,'.hcompass','workstation','inbox');
  return {folder,names,change,inbox,project:workspaceFiles(folder,names)};
}

test('变更集只供人工确认，模型不可见，重复投递只暂存一次且源文件不变',async t=>{
  const {folder,names,change,inbox,project}=stageFixture(t);
  const {client,signal}=await setup(t,true,()=>assert.fail('stage must not start a job'),project.stage);
  const enabled=profile('https://example.org/mcp',async()=>'',true,undefined,true);
  assert.equal(enabled.modelTools.some(tool=>tool.name==='hcompass_stage'),false);
  assert.equal(profile('https://example.org/mcp',async()=>'',true).tools.includes('hcompass_stage'),false);
  assert.ok((await client.discover(signal)).includes('hcompass_stage'));
  const stage=granted=>client.call('hcompass_stage',JSON.stringify({change:JSON.stringify(change)}),async()=>granted,signal);
  await assert.rejects(stage(false));assert.ok(!fs.existsSync(inbox));
  const out=await stage(true);
  assert.match(out,/待人工审查/);
  assert.equal(await stage(true),out);
  assert.deepEqual(fs.readdirSync(inbox),[out.split('\n')[1]]);
  for(const name of names) assert.equal(fs.readFileSync(folder+'/'+name,'utf8'),name+' preview\n');
});

test('拒绝未列入范围、同名、链接、非法摘要与陈旧基线，整组失败不写入收件箱',t=>{
  const {workspaceFiles}=require('../tools/workstation-files.cjs');
  const {folder,change,project,inbox}=stageFixture(t);
  for (const name of ['../escape.md','C:/file.md','aux.md','signature/key.md','secret.json','node_modules/a.md','a\\b.ts']) {
    assert.throws(()=>workspaceFiles(folder,[name]));
  }
  for(const patch of [{name:'unknown.md'},{name:'../a.md'},{name:'source.ets'},{resultSha256:'b'.repeat(64)},
    {baseSha256:'z'},{extra:1},{oldText:'absent'}]) {
    const clone=structuredClone(change);Object.assign(clone.files[1],patch);
    assert.throws(()=>project.stage(JSON.stringify(clone)));
  }
  fs.writeFileSync(folder+'/发布.md','modified');
  assert.throws(()=>project.stage(JSON.stringify(change)));
  fs.writeFileSync(folder+'/发布.md','发布.md preview\n');
  fs.linkSync(folder+'/source.ets',folder+'/other.ets');
  assert.throws(()=>project.stage(JSON.stringify(change)));
  assert.ok(!fs.existsSync(inbox));
});

test('Git 前后采样隐藏无关路径，已脏文件再次变更也会撤下可核对摘要',async t=>{
  const {versionLines}=require('../tools/workstation-files.cjs');
  const {folder,project}=stageFixture(t);
  const git=(...args)=>require('node:child_process').execFileSync('git',args,{cwd:folder,windowsHide:true,stdio:'ignore'});
  git('init','-q');
  git('-c','user.name=Test','-c','user.email=test@example.org','-c','commit.gpgsign=false','commit','--allow-empty','-qm','fixture');
  fs.writeFileSync(folder+'/other.md','unrelated');
  const before=await project.snapshot();
  const lines=versionLines(before,await project.snapshot());
  assert.match(lines,/^git [a-f0-9]{40,64} dirty stable\nfile [a-f0-9]{64} source.ets/);
  assert.doesNotMatch(lines,/other|preview/);
  fs.writeFileSync(folder+'/source.ets','changed');
  assert.match(versionLines(before,await project.snapshot()),/dirty changed$/);
});

function reviewFixture(t,code) {
  const {folder,names,change,project,inbox}=stageFixture(t);
  const git=(...args)=>require('node:child_process').execFileSync('git',args,{cwd:folder,windowsHide:true,encoding:'utf8'}).trim();
  fs.mkdirSync(folder+'/tests');
  fs.writeFileSync(folder+'/tests/harness-workbench.test.cjs',code);
  git('init','-q');git('config','core.autocrlf','false');
  git('add','--','source.ets','发布.md','tests');
  git('-c','user.name=Test','-c','user.email=test@example.org','-c','commit.gpgsign=false','commit','-qm','fixture');
  const id=project.stage(JSON.stringify(change)).split('\n')[1].slice(0,-5);
  const api=require('../tools/harness-review.cjs').reviews(folder,names);
  return {api,id,git,head:git('rev-parse','HEAD'),folder,inbox};
}

test('隔离验证仅运行审批版本。原工作树与未提交文件保留，查询工具没有执行入口',async t=>{
  const {api,id,git,head,folder}=reviewFixture(t,[
    "const {test}=require('node:test');const fs=require('node:fs');",
    "test('only isolated edits',()=>{for(const name of ['source.ets','发布.md'])",
    " require('node:assert/strict').equal(fs.readFileSync(name,'utf8'),name+' $&\\n')})"
  ].join('\n'));
  const {client,signal}=await setup(t,true,()=>assert.fail('Unexpected job'),()=>'',api.result);
  assert.ok((await client.discover(signal)).includes('hcompass_review'));
  const fetchReceipt=changeId=>client.call('hcompass_review',JSON.stringify({changeId}),async()=>true,signal);
  assert.match(await fetchReceipt(id),/尚无/);
  await assert.rejects(api.verify(id,'f'.repeat(40)));
  fs.writeFileSync(folder+'/unrelated.md','local');
  const pending=api.verify(id,head);
  await assert.rejects(api.verify(id,head));
  const output=await pending;
  assert.match(output,/ passed\n/);assert.match(output,/file [a-f0-9]{64} 发布.md/);
  assert.equal(await fetchReceipt(id),output);
  assert.equal(fs.readFileSync(folder+'/source.ets','utf8'),'source.ets preview\n');
  assert.equal(fs.readFileSync(folder+'/unrelated.md','utf8'),'local');
  assert.equal(git('worktree','list','--porcelain').match(/^worktree /gm).length,1);
  assert.equal(git('diff','HEAD'),'');
  assert.equal(profile('https://example.org/mcp',async()=>'',true,undefined,true).modelTools.some(x=>x.name==='hcompass_review'),false);
  await assert.rejects(fetchReceipt('../x'));
});

test('未提交基线和篡改的变更集不能执行，失败时不返回文件摘要或终端日志',async t=>{
  const {api,id,head,folder,inbox}=reviewFixture(t,"require('node:test').test('failure',()=>{throw Error('synthetic-private-log')})");
  const out=await api.verify(id,head,true);
  assert.match(out,/failure test\ndiagnostic test 1 0 0$/);assert.doesNotMatch(out,/synthetic-private-log|file |har /);
  fs.writeFileSync(folder+'/source.ets','dirty');
  await assert.rejects(api.verify(id,head));
  fs.writeFileSync(folder+'/source.ets','source.ets preview\n');
  fs.appendFileSync(inbox+'/'+id+'.json',' ');
  assert.throws(()=>api.show(id));assert.throws(()=>api.result('../x'));
});

test('测试过程再次修改指定文件，回执显示完整性失败',async t=>{
  const {api,id,head}=reviewFixture(t,"require('node:test').test('edit',()=>require('node:fs').writeFileSync('source.ets','changed'))");
  assert.match(await api.verify(id,head),/failure integrity$/);
});

test('工作站进程异常的输出只在开发机留存，结果查询仅含退出码',async t=>{
  const {folder}=stageFixture(t);
  const {WorkstationQueue}=require('../tools/workstation-queue.cjs');
  const queue=new WorkstationQueue(folder,async()=>{
    const error=new Error('synthetic');error.code=42;error.stderr='local-only-message';throw error;
  });
  try {
    queue.submit('hcompass_build',{requestId:'local_diagnosis'});
    await queue.pending;
    const result=queue.submit('hcompass_result',{jobId:1});
    assert.match(result,/failed[\s\S]*Exit code 42/);assert.doesNotMatch(result,/local-only-message/);
    assert.match(fs.readFileSync(folder+'/failed-1.log','utf8'),/local-only-message/);
  } finally {queue.close()}
});

test('ArkTS 与 TAP 诊断仅返回枚举、序号和坐标，忽略原文、绝对路径与控制序列',()=>{
  const {diagnostics}=require('../tools/workstation-diagnostics.cjs');
  const build="> hvigor ERROR: ArkTS:ERROR File: C:\\Users\\name\\private\\src\\A.ets:7:16\n"+
    " Type 'confidential' is not assignable to type 'string'\n"+
    "> hvigor ERROR: ArkTS:ERROR File: /home/secret/Other.ets:1:5\nCannot find name 'private'\n";
  assert.deepEqual(diagnostics('build',build,['src/A.ets']),['diagnostic type 1 7 16','diagnostic missing 0 1 5']);
  const tap='not ok 3 - confidential\n  ---\n  code: \'ERR_ASSERTION\'\n  expected: 8692\nnot ok 6 - secret # SKIP';
  assert.deepEqual(diagnostics('test',tap,[]),['diagnostic assertion 3 0 0']);
  assert.deepEqual(diagnostics('install',tap,[]),[]);
  assert.equal(diagnostics('test',Array.from({length:10},(_,i)=>'not ok '+(i+1)+' - t').join('\n'),[]).length,4);
});

test('同一 Git 基线上的变更集先失败、修订后通过，原目录与两份回执分别保留',async t=>{
  const {api,id,head,folder,inbox}=reviewFixture(t,
    "require('node:test').test('private test',()=>require('node:assert/strict').equal(require('node:fs').readFileSync('source.ets','utf8'),'source.ets beta\\n'))");
  const failed=await api.verify(id,head);
  assert.match(failed,/failure test\ndiagnostic assertion 1 0 0$/);
  assert.doesNotMatch(failed,/private test|beta|source\.ets/);
  const change=JSON.parse(fs.readFileSync(inbox+'/'+id+'.json','utf8'));
  const {workspaceFiles,digest}=require('../tools/workstation-files.cjs');
  change.files[0].newText='beta';change.files[0].resultSha256=digest('source.ets beta\n');
  const id2=workspaceFiles(folder,change.files.map(f=>f.name)).stage(JSON.stringify(change)).split('\n')[1].slice(0,-5);
  const passed=await api.verify(id2,head);
  assert.match(passed,/ passed\n/);assert.equal(api.result(id),failed);assert.equal(api.result(id2),passed);
  assert.equal(fs.readFileSync(folder+'/source.ets','utf8'),'source.ets preview\n');
});

test('显式复跑只重试一次测试失败，隔离工作树不复用且保留第一份回执',async t=>{
  const {api,id,head,folder,git}=reviewFixture(t,
    "require('node:test').test('fails',()=>{const fs=require('node:fs'); if(fs.existsSync('dirty.flag'))return; fs.writeFileSync('dirty.flag','x');throw Error('private-token')})");
  const out=await api.verify(id,head,false,true);
  assert.match(out,/retry test 1\nfailure test/);
  assert.doesNotMatch(out,/private-token/);assert.equal(api.result(id),out);
  const reports=folder+'/.hcompass/workstation/reviews/';
  const names=fs.readdirSync(reports);
  assert.equal(names.filter(n=>n.endsWith('.log')).length,2);
  const first=names.find(n=>n.endsWith('-initial.txt'));
  assert.ok(first);assert.doesNotMatch(fs.readFileSync(reports+first,'utf8'),/retry|private-token/);
  assert.equal(git('worktree','list','--porcelain').match(/^worktree /gm).length,1);
});
test('复跑仅限单测失败，基线完整性失败不重试',async t=>{
  const {api,id,head}=reviewFixture(t,"require('node:test').test('edit',()=>require('node:fs').writeFileSync('source.ets','changed'))");
  const out=await api.verify(id,head,false,true);
  assert.match(out,/failure integrity$/);assert.doesNotMatch(out,/retry/);
});

test('偶发断言失败在全新工作树复跑成功时标记首次失败',async t=>{
  const {api,id,head}=reviewFixture(t,"require('node:test').test('unstable',()=>{const fs=require('node:fs');if(!fs.existsSync('../once')){fs.writeFileSync('../once','1');throw Error('first')}fs.unlinkSync('../once')})");
  const out=await api.verify(id,head,false,true);
  assert.match(out,/ passed\n/);assert.match(out,/retry test 1\n# tests 1, # pass 1/);
});

test('HTTPS 工作站预检仅执行初始化和工具发现，拒绝未鉴权服务和非预期工具',async()=>{
  const {checkProtocol,endpoint}=require('../tools/workstation-check.cjs');
  for(const url of ['http://example.com/mcp','https://guest@example.com/mcp','https://example.com/mcp?a=1','https://example.com/other'])
    assert.throws(()=>endpoint(url));
  const seen=[];
  const run=(code,names)=>checkProtocol(async(frame,auth)=>{
    seen.push([frame.method,auth]);
    if(!auth)return {status:code};
    if(!frame.id)return {status:202};
    const result=frame.id===1?{serverInfo:{name:'hcompass-workstation'},protocolVersion:'2025-06-18',capabilities:{tools:{}}}:
      {tools:names.map(name=>({name}))};
    return {status:200,body:JSON.stringify({jsonrpc:'2.0',id:frame.id,result})};
  });
  await assert.rejects(run(200,[]));assert.equal(seen.length,1);seen.length=0;
  assert.deepEqual(await run(401,['hcompass_git_status']),['hcompass_git_status']);
  assert.deepEqual(seen,[['initialize',false],['initialize',true],['notifications/initialized',true],['tools/list',true]]);
  await assert.rejects(run(401,['other']));
});

test('内网直连缺少完整 TLS 配置、通配地址和公网目标都不监听',()=>{
  const {listener}=require('../tools/harness-workstation.cjs');
  assert.deepEqual(listener({}),{address:'127.0.0.1'});
  assert.throws(()=>listener({HCOMPASS_MCP_BIND:'192.168.1.8'}));
  for(const address of ['0.0.0.0','8.8.8.8','::','127.0.0.1','172.32.0.1','192.168.9.999','']) {
    assert.throws(()=>listener({HCOMPASS_MCP_BIND:address,HCOMPASS_MCP_KEY:'k',HCOMPASS_MCP_CERT:'c'}),/private IPv4/);
  }
});

test('显式开启项目读取后只列出已选文件，分段检查版本，模型无目录调用权限',async t=>{
  const {project,folder}=stageFixture(t);
  const content='a'.repeat(4095)+'🌏'+'\n'.repeat(6000);
  fs.writeFileSync(folder+'/source.ets',content);
  fs.writeFileSync(folder+'/other.md','private');
  const {client,signal}=await setup(t,false,undefined,undefined,undefined,project.browse);
  const endpoint=profile('https://example.org/mcp',async()=>'',true,undefined,true,true);
  assert.equal(endpoint.modelTools.some(s=>s.name==='hcompass_workspace'),false);
  assert.equal(profile('https://example.org/mcp',async()=>'').tools.includes('hcompass_workspace'),false);
  assert.deepEqual(await client.discover(signal),['hcompass_git_status','hcompass_workspace']);
  const call=args=>client.call('hcompass_workspace',JSON.stringify(args),async()=>true,signal);
  const entries=JSON.parse(await call({}));
  assert.deepEqual(entries.map(e=>e.name),['source.ets','发布.md']);
  const {name,sha256}=entries[0];
  let text='';
  while(text.length<content.length){
    const part=JSON.parse(await call({name,sha256,offset:text.length}));
    assert.equal(part.offset,text.length);
    assert.ok(part.text && part.text.isWellFormed());
    text+=part.text;
  }
  assert.equal(text,content);
  fs.writeFileSync(folder+'/source.ets','changed');
  assert.deepEqual(JSON.parse(await call({name,sha256,offset:0})),{changed:true});
  await assert.rejects(call({name:'other.md',sha256,offset:0}));
  assert.throws(()=>project.browse({name:'../other.md',sha256,offset:0}));
  const {validArgs}=require('../tools/workstation-queue.cjs');
  for (const args of [{name},{name,sha256,offset:-1},{name,sha256,offset:0,command:'x'}]) {
    assert.equal(validArgs('hcompass_workspace',args),false);
  }
});

test('运行中停止需匹配双编号，释放子进程前不提前启动下一项，也不归档旧产物',async t=>{
  const {WorkstationQueue}=require('../tools/workstation-queue.cjs');
  const start=Promise.withResolvers(),finish=Promise.withResolvers(),seen=[];
  const queue=new WorkstationQueue(undefined,async(tool,signal)=>{
    seen.push(tool);
    if(tool==='hcompass_test')return {counts:'passed'};
    start.resolve(signal);
    return finish.promise;
  });
  t.after(()=>queue.close());
  const requestId='release_build';
  queue.submit('hcompass_build',{requestId});
  const signal=await start.promise;
  const pending=queue.pending;
  queue.submit('hcompass_test',{requestId:'release_test'});
  assert.match(queue.submit('hcompass_cancel',{jobId:1}),/running/);
  assert.match(queue.submit('hcompass_cancel',{jobId:1,requestId:'wrong_request'}),/No matching/);
  assert.equal(signal.aborted,false);
  assert.match(queue.submit('hcompass_cancel',{jobId:1,requestId}),/stopping/);
  assert.equal(signal.aborted,true);
  assert.deepEqual(seen,['hcompass_build']);
  finish.resolve({artifact:'missing.har'});
  await pending;await queue.pending;
  assert.match(queue.submit('hcompass_result',{requestId}),/cancelled/);
  assert.deepEqual(seen,['hcompass_build','hcompass_test']);
});

test('已验证的变更需在本地显式应用，冲突或仅单测通过时不写入任何文件',async t=>{
  const {folder,id,head,api,git}=reviewFixture(t,"require('node:test').test('ok',()=>{})");
  assert.throws(()=>api.apply(id,head));
  const text=await api.verify(id,head);
  assert.throws(()=>api.apply(id,head));
  const report=folder+'/.hcompass/workstation/reviews/'+id+'.txt';
  const artifact=require('../tools/workstation-files.cjs').digest('mock-har')+'.har';
  fs.writeFileSync(report,text.replace('mode test','mode test-build').replace('\nfile ', '\nhar 8 '+artifact+'\nfile '));
  assert.throws(()=>api.apply(id,head));
  fs.writeFileSync(folder+'/.hcompass/workstation/reviews/'+artifact,'mock-har');
  fs.writeFileSync(folder+'/发布.md','newer version');
  assert.throws(()=>api.apply(id,head));
  assert.equal(fs.readFileSync(folder+'/source.ets','utf8'),'source.ets preview\n');
  fs.writeFileSync(folder+'/发布.md','发布.md preview\n');
  assert.throws(()=>api.apply(id,'a'.repeat(40)));
  assert.match(api.apply(id,head),/2 个文件/);
  assert.equal(fs.readFileSync(folder+'/发布.md','utf8'),'发布.md $&\n');
  assert.equal(git('rev-parse','HEAD'),head);
  assert.throws(()=>api.apply(id,head));
});

test('工程交付仅接收手动暂存与回执参数，拒绝命令、远端写回和混入的字段',()=>{
  const {validArgs}=require('../tools/workstation-queue.cjs');
  const receipt={action:'receipt',revision:'a'.repeat(64),head:'b'.repeat(40),changeId:'c'.repeat(64)};
  const valid=args=>validArgs('hcompass_delivery',args);
  assert.ok(valid(receipt));
  assert.ok(valid({...receipt,action:'submit',change:'{}'}));
  for(const args of [{...receipt,change:'{}'},{...receipt,action:'submit'},{...receipt,command:'test'},
    {...receipt,head:'HEAD'},{...receipt,changeId:'x'},...['apply','reject','verify'].map(action=>({...receipt,action}))]){
    assert.equal(valid(args),false);
  }
});

test('单文件交付绑定可读范围、Git 提交和版本，重复暂存不覆盖人工拒绝',t=>{
  const {projectProfile}=require('../tools/harness-projects.cjs');
  const {folder,git}=reviewFixture(t,'');
  fs.mkdirSync(folder+'/src');
  const name='src/version.ts',before='const value = 1;\n',after='const value = 2;\n';
  fs.writeFileSync(folder+'/'+name,before);
  fs.writeFileSync(folder+'/typescript.js','');
  git('add','--',name);
  const commit=()=>git('-c','user.name=Test','-c','user.email=test@example.org','-c','commit.gpgsign=false',
    'commit','--allow-empty','-qm','revision');
  commit();
  const config={root:folder,id:'app',folders:[{path:'src',extensions:['ts']}],typescript:folder+'/typescript.js',
    commands:[{id:'test',title:'测试',executable:'node',timeoutMs:1000,variants:[{id:'one',title:'版本',args:['--version']}]}]};
  const local=projectProfile(config);
  assert.equal(local.submit,undefined);
  assert.equal(JSON.parse(local.manifest()).review,undefined);
  const station=projectProfile({...config,deliveryFiles:[name,'source.ets']});
  const manifest=JSON.parse(station.manifest()),head=git('rev-parse','HEAD');
  assert.deepEqual(manifest.review,{head,files:[name]});
  const digest=s=>require('node:crypto').createHash('sha256').update(s).digest('hex');
  const change={format:'hcompass.changes.v1',files:[{name,oldText:'1',newText:'2',
    baseSha256:digest(before),resultSha256:digest(after)}]};
  const changeId=digest(JSON.stringify(change,null,2)+'\n');
  const receipt={action:'receipt',revision:manifest.revision,head,changeId};
  const submit={...receipt,action:'submit',change:JSON.stringify(change)};
  for(const invalid of [{head:'0'.repeat(40)},{changeId:'1'.repeat(64)},{revision:'a'.repeat(64)}]){
    assert.throws(()=>station.submit({...submit,...invalid}));
  }
  // The general session staging route still requires a multi-file change.
  assert.throws(()=>require('../tools/workstation-files.cjs').workspaceFiles(folder,[name]).stage(submit.change));
  assert.equal(station.submit(submit),'staged '+changeId);
  assert.match(station.submit(receipt),/尚无/);
  const api=require('../tools/harness-review.cjs').reviews(folder,[name]);
  assert.throws(()=>api.reject(changeId,'0'.repeat(40)));
  api.reject(changeId,head);
  assert.equal(station.submit(submit),'staged '+changeId);
  assert.equal(station.submit(receipt),'review '+changeId+' rejected\nhead '+head);
  assert.throws(()=>api.apply(changeId,head));
  assert.equal(fs.readFileSync(folder+'/'+name,'utf8'),before);
  commit();
  assert.notEqual(JSON.parse(station.manifest()).revision,manifest.revision);
  assert.throws(()=>station.submit(submit));
  assert.throws(()=>station.submit(receipt));
});

function customPipeline(t) {
  const fixture=reviewFixture(t,"throw Error('must not use the default test')");
  const {verification}=require('../tools/workstation-verification.cjs');
  const {reviews}=require('../tools/harness-review.cjs');
  const {folder}=fixture;
  const command=code=>({executable:'node',args:['-e',code]});
  const adapter=folder+'/adapter.test.cjs';
  fs.writeFileSync(adapter,"require('node:test').test('check',()=>require('node:assert/strict').ok(require('node:fs').existsSync('source.ets')))");
  const test={executable:'node',args:['--test','--test-reporter=tap',adapter]};
  const build=command("const fs=require('node:fs');fs.mkdirSync('out');fs.writeFileSync('out/lib.hap','content')");
  const config={title:'应用',test,build,artifact:'out/lib.hap'};
  const make=value=>verification({root:folder,id:'app',verification:value});
  const apiFor=plan=>reviews(folder,['source.ets','发布.md'],plan);
  return {...fixture,make,config,apiFor,command,adapter};
}

test('自定义验证区分提交基线与变更集，HAP 回执绑定方案和审批，原有流程不能复用',async t=>{
  const {api,id,head,folder,make,config,apiFor,adapter}=customPipeline(t);
  const plan=make(config),review=apiFor(plan);
  assert.equal(plan.status(folder,head),undefined);
  await review.verify(null,head,true);
  assert.equal(plan.status(folder,head).built,true);
  assert.equal(plan.status(folder,head).passed,1);
  assert.equal(plan.status(folder,'f'.repeat(40)),undefined);
  assert.match(review.result(id),/尚无/);
  const out=await review.verify(id,head,true);
  assert.match(out,/hap 7 [0-9a-f]{64}\.hap/);
  assert.throws(()=>api.apply(id,head));
  assert.throws(()=>apiFor(make({...config,title:'另一个方案'})).apply(id,head));
  fs.appendFileSync(adapter,'\n');
  assert.throws(()=>review.apply(id,head));
  const updated=make(config);
  assert.notEqual(updated.summary.id,plan.summary.id);
  assert.equal(updated.status(folder,head),undefined);
  assert.throws(()=>apiFor(updated).apply(id,head));
  fs.writeFileSync(adapter,fs.readFileSync(adapter,'utf8').trimEnd());
  assert.match(review.apply(id,head),/已写入 2/);
});

test('隔离步骤拒绝越界路径、错误统计、沿用旧产物或未登记构建',async t=>{
  const {id,head,folder,make,config,apiFor,command}=customPipeline(t);
  for(const invalid of [{artifact:'../output.har'},{artifact:'out//file.har'},{artifact:'out/app.txt'},
    {test:{...config.test,shell:true}},{build:{...config.build,timeoutMs:1}},{cmd:'other'}]){
    assert.throws(()=>make({...config,...invalid}));
  }
  const bad=make({title:'错误用例',test:command("console.log('# tests 2\\n# pass 1\\n# fail 0\\n# skipped 0')")});
  await apiFor(bad).verify(null,head);
  assert.equal(bad.status(folder,head).phase,'test');
  await assert.rejects(apiFor(bad).verify(id,head,true));
  const stale=make({...config,install:config.build,build:command("console.log('ok')")});
  assert.match(await apiFor(stale).verify(id,head,true),/failure build/);
  assert.throws(()=>apiFor(stale).apply(id,head));
});

test('登记独立基线不需要开启交付，清单不包含开发机命令、参数或路径',async t=>{
  const {folder,head,make,config,apiFor}=customPipeline(t);
  const {projectProfile}=require('../tools/harness-projects.cjs');
  const settings={root:folder,id:'app',commands:[{id:'version',title:'版本',executable:'node',timeoutMs:1000,
    variants:[{id:'quick',title:'检查',args:['--version']}]}],verification:config};
  const station=projectProfile(settings),before=JSON.parse(station.manifest());
  assert.equal(station.submit,undefined);
  assert.equal(before.review,undefined);
  assert.equal(before.verification.head,head);
  assert.doesNotMatch(station.manifest(),/adapter|out\/lib|executable|node:fs/);
  await apiFor(make(config)).verify(null,head);
  const after=JSON.parse(station.manifest());
  assert.equal(after.revision,before.revision);
  assert.equal(after.verification.baseline.built,false);
  const changed=projectProfile({...settings,verification:{...config,title:'变更'}});
  assert.notEqual(JSON.parse(changed.manifest()).revision,before.revision);
});

test('Hvigor 退出零也必须校验本地报告，截断、空跑、计数冲突均不能通过',()=>{
  const parse=text=>require('../tools/workstation-hypium.cjs').parseReport(text,'local');
  const report=['class=total','test=zero','result=Success','test=sum','    at anonymous (entry/src/test/Total.test.ets:9:27)',
    'result=Failure','Tests run: 2, Failure: 1, Error: 0, Pass: 1, Ignore: 0'].join('\r\n');
  const summary=parse(report);
  assert.equal(summary.failed[0].number,2);
  assert.equal(summary.passed,1);
  for(const bad of ['',report.slice(0,-2),report+report,report.replace('Failure: 1','Failure: 0'),
    'Tests run: 0, Failure: 0, Error: 0, Pass: 0, Ignore: 0',report.replace('result=Failure','result=Unknown')]){
    assert.throws(()=>parse(bad));
  }
});

test('设备报告要求开始与结束事件配对，不能单凭 TestFinished 认定通过',()=>{
  const parse=text=>require('../tools/workstation-hypium.cjs').parseReport(text,'device');
  const rows=['OHOS_REPORT_SUM: 1','OHOS_REPORT_STATUS: current=1','OHOS_REPORT_STATUS_CODE: 1',
    'OHOS_REPORT_STATUS: current=1','OHOS_REPORT_STATUS_CODE: -2',
    'OHOS_REPORT_RESULT: stream=Tests run: 1, Failure: 1, Error: 0, Pass: 0, Ignore: 0','TestFinished-ResultCode: 0'];
  const text=rows.join('\n');
  assert.equal(parse(text).failed.length,1);
  for(const line of rows)assert.throws(()=>parse(text.replace(line,'')));
  assert.throws(()=>parse(text.replace('CODE: -2','CODE: 0')));
  assert.throws(()=>parse(text.replace('current=1','current=2')));
});

test('Hypium 方案限制设备选择与模块路径，已修改的测试文件不提供过时坐标',t=>{
  const {folder,head}=reviewFixture(t,'');
  for(const name of ['hvigorw.js','pm-cli.js',process.platform==='win32'?'hdc.exe':'hdc'])fs.writeFileSync(folder+'/'+name,'');
  const {verification}=require('../tools/workstation-verification.cjs');
  const {digest}=require('../tools/workstation-files.cjs');
  const config={module:'entry',directory:'entry',hvigor:folder+'/hvigorw.js',ohpm:folder+'/pm-cli.js'};
  const make=hypium=>verification({id:'app',root:folder,verification:{title:'测试',hypium}});
  const device={hdc:folder+(process.platform==='win32'?'/hdc.exe':'/hdc'),target:'127.0.0.1:5555',bundle:'org.example.test'};
  const plan=make(config);
  assert.notEqual(plan.summary.id,make({...config,device}).summary.id);
  for(const bad of [{module:'abc@debug'},{directory:'../x'},{device:{...device,target:'remote:5555'}},
    {device:{...device,bundle:'org.example a'}},{cmd:'shell'}])assert.throws(()=>make({...config,...bad}));
  const name='entry/src/test/Total.test.ets',sha256=digest('body');
  const key='baseline-'+plan.baselineId(head);
  const rows=['review '+key+' failed','head '+head,'ended 2026-12-01T00:00:00.000Z','mode test','pipeline '+plan.summary.id,
    'hypium local 1 1 0 '+digest(name)+' '+sha256+' 9 27','failure test','diagnostic assertion 2 0 0'];
  fs.writeFileSync(folder+'/.hcompass/workstation/reviews/'+key+'.txt',rows.join('\n'));
  assert.equal(plan.status(folder,head,[{name,sha256}]).failure.source.line,9);
  assert.equal(plan.status(folder,head,[{name,sha256:digest('changed')}]).failure.source,undefined);
  assert.equal(plan.status(folder,head,[]).failure.source,undefined);
});

test('Hypium 按套件与用例标识对比，重排和新增失败不误判为修复或回归',()=>{
  const {compare}=require('../tools/workstation-cases.cjs');
  const {parseReport}=require('../tools/workstation-hypium.cjs');
  function source(order) {
    return parseReport([...order.map(([suite,title,kind])=>'class='+suite+'\ntest='+title+'\nresult='+kind),
      'Tests run: 3, Failure: 2, Error: 0, Pass: 1, Ignore: 0'].join('\n'),'local').results;
  }
  const initial=source([['A','same','Failure'],['B','same','Success'],['A','old','Failure']]);
  const next=source([['B','same','Failure'],['A','new','Failure'],['A','same','Success']]);
  const diff=compare(next,initial);
  assert.deepEqual(diff.totals,{fixed:1,regressed:1,persistent:0,added:1,removed:1,uncertain:0});
  assert.deepEqual(diff.fixedIndices,[3]);
  assert.deepEqual(diff.rows.map(row=>row.status),['regressed','added']);
  const ambiguous=compare([next[0],next[0],{kind:'Ignore',key:initial[0].key}],initial);
  assert.equal(ambiguous.totals.regressed,0);
  assert.equal(ambiguous.totals.fixed,0);
  assert.equal(ambiguous.totals.uncertain,3);
  assert.equal(compare([{key:'',kind:'Failure'}],[{key:'',kind:'Success'}]).rows[0].status,'uncertain');
});

test('验证记录按方案及 HEAD 隔离，分页保留失败依据，不泄露标题、日志或过期坐标',t=>{
  const {folder,head}=reviewFixture(t,'');
  const {history}=require('../tools/workstation-cases.cjs');
  const {digest}=require('../tools/workstation-files.cjs');
  const plan=digest('policy'),name='entry/src/test/Total.test.ets',sha256=digest('line');
  const store=history(folder,plan,head),ended=new Date().toISOString();
  const cases=Array.from({length:12},(_,i)=>({key:digest('private title'+i),kind:'Failure',
    site:' '+digest(name)+' '+sha256+' '+(i+1)+' 8'}));
  const base=store.save({ended,cases,phase:'test'});
  assert.equal(store.latestBase(),base);
  const run=store.save({ended,cases,phase:'test',change:digest('candidate'),base});
  const page=store.page({run,offset:0},[{name,sha256}]);
  assert.equal(page.items.length,8);
  assert.equal(page.totals.persistent,12);
  assert.equal(page.items[0].source.line,1);
  assert.doesNotMatch(JSON.stringify(page),/private title|stack/);
  const tail=store.page({run,offset:8},[{name,sha256:digest('changed')}]);
  assert.equal(tail.items.length,4);assert.equal(tail.items[3].index,12);
  assert.equal(tail.items[0].source,undefined);
  assert.deepEqual(history(folder,digest('other'),head).page({offset:0},[]),{empty:true});
  assert.deepEqual(history(folder,plan,'f'.repeat(40)).page({offset:0},[]),{empty:true});
  assert.throws(()=>store.page({run:'../run',offset:0},[]));
  fs.appendFileSync(folder+'/.hcompass/workstation/reviews/cases/'+plan+'/'+head+'/'+run+'.change.json',' ');
  assert.throws(()=>store.page({run,offset:0},[]));
});

test('用例历史只接受当前工程版本、只读记录编号和页偏移',()=>{
  const {validArgs}=require('../tools/workstation-queue.cjs');
  const ok=args=>validArgs('hcompass_cases',args);
  const base={revision:'a'.repeat(64),offset:0};
  assert.ok(ok(base));assert.ok(ok({...base,run:'1234567890123-'+'a'.repeat(64)}));
  for(const bad of [{run:'../../etc'},{action:'run'},{offset:-1},{revision:'HEAD'},{path:'a.ts'}]){
    assert.equal(ok({...base,...bad}),false);
  }
});
