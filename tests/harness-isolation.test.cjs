const {test}=require('node:test');
const assert=require('node:assert/strict');
const path=require('node:path');
const fs=require('node:fs');
const {randomUUID}=require('node:crypto');
const {setTimeout:wait}=require('node:timers/promises');
const {projectProfile}=require('../tools/harness-projects.cjs');
const {WorkstationQueue,validArgs}=require('../tools/workstation-queue.cjs');
const windows=process.platform==='win32' && process.arch==='x64';
const platform={skip:!windows && 'Windows x64 Job Objects required'};

function fixture(t,mode='read-only') {
  const root=fs.mkdtempSync(path.join(require('node:os').tmpdir(),'hc-policy-'));
  t.after(()=>fs.rmSync(root,{recursive:true,force:true,maxRetries:5}));
  fs.mkdirSync(root+'/src');
  fs.writeFileSync(root+'/src/app.ets','original');
  fs.writeFileSync(root+'/src/ignored.md','outside');
  fs.writeFileSync(root+'/check.cjs',[
    "const fs=require('node:fs');",
    "console.log('cwd',process.cwd());",
    "console.log('pid',process.pid);",
    "console.log('files',fs.readdirSync('src').join(','),fs.readFileSync('src/app.ets','utf8'));",
    "console.log('argument',process.argv[2]);",
    "for (const op of [()=>fs.readFileSync(process.argv[3]),()=>fs.writeFileSync(process.argv[3],'no'),",
    "()=>require('node:child_process').execFileSync(process.execPath,['-v']),()=>fs.writeFileSync('src/app.ets','updated')]){",
    "try{op();console.log('op ok')}catch(e){console.log('op '+e.code)}}"
  ].join('\n'));
  return {root,id:'test',folders:[{path:'src',extensions:['ets']}],
    isolation:{mode,memoryMiB:256,cpuSeconds:5},
    commands:[{id:'check',title:'检查',executable:'node',publishOutput:true,timeoutMs:8000,
      variants:[{id:'one',title:'一次',args:['check.cjs','a "quoted" value',root+'/src/app.ets']}]}]};
}
const manifest=p=>JSON.parse(p.manifest());
const request=p=>({command:'check',variant:'one',revision:manifest(p).revision,requestId:'policy_12345'});
const resolve=p=>p.resolve(request(p));

test('isolation fails closed for unknown modes, incompatible entry points and remote overrides',t=>{
  const c=fixture(t);
  for(const values of [{mode:'none'},{memoryMiB:127},{cpuSeconds:0},{mode:'workspace-write',network:true}])
    assert.throws(()=>projectProfile({...c,isolation:{...c.isolation,...values}}));
  for(const args of [['-e','foo'],['../check.cjs'],['C:/run.cjs'],['script.cmd'],[]]){
    c.commands[0].variants[0].args=args;
    assert.throws(()=>projectProfile(c));
  }
  assert.equal(validArgs('hcompass_run',{command:'check',variant:'one',revision:'a'.repeat(64),
    requestId:'policy_12345',isolation:false}),false);
});

for (const mode of ['read-only','workspace-write']){
  test(mode+' grants only snapshot reads, denies child processes and cleans after exit',platform,async t=>{
    const c=fixture(t,mode),p=projectProfile(c);
    assert.deepEqual(manifest(p).isolation,c.isolation);
    assert.doesNotMatch(p.manifest(),/check\.cjs|hc-policy-/);
    let log='';
    await p.execute(resolve(p),new AbortController().signal,data=>log+=data);
    assert.match(log,/files app.ets original/);
    assert.match(log,/argument a "quoted" value/);
    const results=log.match(/op \w+/g);
    assert.deepEqual(results,Array(3).fill('op ERR_ACCESS_DENIED').concat(mode==='read-only'?'op ERR_ACCESS_DENIED':'op ok'));
    const dir=/cwd ([^\r\n]+)/.exec(log)[1];
    assert.notEqual(dir,c.root);
    assert.ok(!fs.existsSync(dir));
    assert.equal(fs.readFileSync(c.root+'/src/app.ets','utf8'),'original');
  });
}

test('script changes invalidate pending approvals and configured links are not copied',platform,async t=>{
  const c=fixture(t),p=projectProfile(c);
  const action=resolve(p);
  fs.appendFileSync(c.root+'/check.cjs','\n// change');
  await assert.rejects(p.execute(action,new AbortController().signal,()=>{}),{code:'STALE'});
  fs.linkSync(c.root+'/check.cjs',c.root+'/linked.cjs');
  assert.throws(()=>p.manifest());
});

test('isolated command retries a transient working directory lock before reporting completion',platform,async t=>{
  const c=fixture(t),p=projectProfile(c);
  let cwd='',blocked=false;
  const remove=fs.rmSync;
  t.mock.method(fs,'rmSync',(dir,opts)=>{
    if(!blocked && dir===cwd){
      blocked=true;
      throw Object.assign(Error('Busy'),{code:'EBUSY'});
    }
    return remove(dir,opts);
  });
  let log='';
  await p.execute(resolve(p),new AbortController().signal,data=>{
    log+=data;
    cwd=/cwd ([^\r\n]+)\r?\n/.exec(log)?.[1]??'';
  });
  assert.ok(blocked);
  assert.ok(!fs.existsSync(cwd));
});

test('CPU limits are reported, and cancellation removes the child process and directory',platform,async t=>{
  const c=fixture(t);
  c.isolation.cpuSeconds=1;
  fs.writeFileSync(c.root+'/check.cjs',"console.log('pid',process.pid);console.log('cwd',process.cwd());let x=1;while(true)x=Math.sqrt(x+1)");
  const p=projectProfile(c),q=new WorkstationQueue(undefined,undefined,p);
  t.after(()=>q.close());
  const job=request(p);
  q.submit('hcompass_run',job);
  await q.pending;
  assert.equal(q.find(job).detail,'limit');
  fs.writeFileSync(c.root+'/check.cjs',"console.log('pid',process.pid);console.log('cwd',process.cwd());setInterval(()=>{},1000)");
  const stop=new AbortController();
  let log='';
  await assert.rejects(p.execute(resolve(p),stop.signal,data=>{log+=data;if(log.includes('cwd '))stop.abort()}));
  const pid=Number(/pid (\d+)/.exec(log)[1]);
  await wait(150);
  assert.throws(()=>process.kill(pid,0),{code:'ESRCH'});
  assert.ok(!fs.existsSync(/cwd ([^\r\n]+)/.exec(log)[1]));
});

test('real PTY keeps the isolated copy for one session and cleans it on exit',
  {skip:(!windows||!process.env.HCOMPASS_PTY)&&'Requires Windows and node-pty'},async t=>{
    const c=fixture(t,'workspace-write');
    fs.writeFileSync(c.root+'/console.cjs',[
      "const fs=require('node:fs');",
      "const rl=require('node:readline').createInterface({input:process.stdin,terminal:false});",
      "console.log('cwd '+process.cwd());",
      "const prompt=()=>process.stdout.write('ready> ');prompt();",
      "rl.on('line',s=>{if(s==='save')fs.writeFileSync('note.txt','kept');else console.log(fs.readFileSync('note.txt','utf8'));prompt()})"
    ].join('\n'));
    c.terminal={title:'终端',executable:'node',args:['console.cjs'],ready:'ready>',inputs:['save','read'],
      idleSeconds:30,lifetimeSeconds:60,pty:process.env.HCOMPASS_PTY};
    const p=projectProfile(c);
    const owner=randomUUID();
    const call=(action,fields={})=>JSON.parse(p.controlTerminal({action,owner,offset:0,...fields}));
    const {id}=call('open',{revision:manifest(p).revision});
    async function ready(){
      for(let i=0;i<120;i++){
        const frame=call('read');
        if(frame.state==='ready')return frame;
        await wait(60);
      }
      assert.fail('No prompt');
    }
    try{
      const first=await ready();
      const dir=/cwd ([^\r\n]+)/.exec(first.text)[1];
      assert.ok(fs.existsSync(dir));
      call('send',{id,sequence:1,text:'save'});
      await ready();
      call('send',{id,sequence:2,text:'read'});
      assert.match((await ready()).text,/kept/);
      assert.ok(!fs.existsSync(c.root+'/note.txt'));
      await p.terminal.close();
      assert.ok(!fs.existsSync(dir));
    }finally{await p.terminal.close()}
  });

test('job memory budget prevents an allocation larger than the configured limit',platform,async t=>{
  const c=fixture(t);
  fs.writeFileSync(c.root+'/check.cjs',
    "try { const block=new ArrayBuffer(300*1024*1024); console.log('allocated',block.byteLength) }"+
    "catch(e){ console.log('denied',e.name) }");
  let log='';
  const p=projectProfile(c);
  await p.execute(resolve(p),new AbortController().signal,data=>log+=data);
  assert.match(log,/denied RangeError/);
});

test('wall timeout frees the copy even when the script does not consume CPU',platform,async t=>{
  const c=fixture(t);
  c.commands[0].timeoutMs=1800;
  fs.writeFileSync(c.root+'/check.cjs',"console.log('cwd',process.cwd());setInterval(()=>{},1000)");
  let log='';
  const p=projectProfile(c);
  await assert.rejects(p.execute(resolve(p),new AbortController().signal,data=>log+=data),{code:'TIMEOUT'});
  assert.ok(!fs.existsSync(/cwd ([^\r\n]+)/.exec(log)[1]));
});

test('unmet guarantees disable the affected preset and PTY but leave file browsing available',t=>{
  const c=fixture(t);
  delete c.isolation;
  c.commands[0].requires=['files','tree','limits','network'];
  c.terminal={requires:['network']};
  const p=projectProfile(c);
  assert.deepEqual(manifest(p).commands[0].missing,c.commands[0].requires);
  assert.deepEqual(manifest(p).terminalMissing,['network']);
  assert.equal(manifest(p).execution.node,process.version);
  assert.equal(manifest(p).execution.files,'host');
  assert.throws(()=>resolve(p));
  assert.equal(p.terminal,undefined);
  assert.match(p.read({}),/app.ets/);
  c.commands[0].requires=['other'];
  assert.throws(()=>projectProfile(c));
});

test('Windows Job timeout reclaims a live process and its copy before the queue advances',platform,async t=>{
  const c=fixture(t);
  c.commands[0].timeoutMs=1500;
  c.commands[0].requires=['files','read-only','tree','limits'];
  fs.writeFileSync(c.root+'/check.cjs',"console.log('pid',process.pid);console.log('cwd',process.cwd());setInterval(()=>{},1000)");
  const p=projectProfile(c),q=new WorkstationQueue(undefined,undefined,p);
  t.after(()=>q.close());
  assert.equal(manifest(p).execution.network,false);
  const job=request(p);
  q.submit('hcompass_run',job);
  await q.pending;
  const out=JSON.parse(q.output({requestId:job.requestId,offset:0}));
  assert.equal(out.detail,'timeout');
  assert.match(out.text,/管道已关闭[\s\S]*临时副本已清理/);
  const pid=Number(/pid (\d+)/.exec(out.text)[1]);
  assert.throws(()=>process.kill(pid,0),{code:'ESRCH'});
  assert.ok(!fs.existsSync(/cwd ([^\r\n]+)/.exec(out.text)[1]));
});
