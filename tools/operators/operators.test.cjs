'use strict';
const {test}=require('node:test');
const assert=require('node:assert/strict');
const fs=require('node:fs'),path=require('node:path'),os=require('node:os');
const {randomBytes}=require('node:crypto');
const {unzipSync}=require('fflate');
const {OperatorClient,operatorEndpoint,AgentLinks,TurnSignal,AgentHost}=require('../harness-runtime.cjs');
const {operatorServer,createOperators}=require('./server.cjs');
const {document}=require('./document.cjs');
const {program}=require('./ptc.cjs');
const {browser}=require('./browser.cjs');
const {ssh}=require('./ssh.cjs');
const {bindWindow}=require('./desktop.cjs');
const {workbook,mathFixture,windowFixture,sshFixture,browserFixture}=require('./fixtures.cjs');
const signal=()=>new TurnSignal();
const run=(r,name,value,cancel=AbortSignal.timeout(18000),session='a')=>
  r.actions.find(a=>a.id===name).run({value,signal:cancel,session});

async function station(t,resources,limits) {
  const token=randomBytes(24).toString('hex');
  const server=operatorServer({token,resources,limits});
  await new Promise(resolve=>server.listen(0,'127.0.0.1',resolve));
  t.after(()=>{server.close();server.closeAllConnections()});
  const endpoint=operatorEndpoint({url:'https://ops.example.org/mcp',credential:async()=>token});
  const url='http://127.0.0.1:'+server.address().port+'/mcp';
  const transport={async exchange(req,s){
    const control=new AbortController(),off=s.onCancel(()=>control.abort());
    try {
      const res=await fetch(url,{method:'POST',body:req.body,signal:control.signal,headers:{
        'Content-Type':'application/json',Authorization:'Bearer '+req.token,'Mcp-Session-Id':req.session}});
      return {status:res.status,body:await res.text(),session:res.headers.get('mcp-session-id')||''};
    } finally {off()}
  }};
  const connect=async(links=new AgentLinks())=>{
    await links.connect('ops',endpoint,signal(),transport);
    t.after(()=>links.close());
    return links;
  };
  return {connect,url,transport,token};
}
test('Authenticated MCP, pagination, rejection before dispatch, replay and session separation',async t=>{
  let calls=0;
  const resource={id:'local',kind:'ssh',title:'test',actions:Array.from({length:24},(_,i)=>({
    id:'read_'+i,title:'read only',run:async()=>String(++calls)}))};
  assert.throws(()=>createOperators([resource,resource]));
  const {connect,url,transport,token}=await station(t,[resource,mathFixture()]);
  assert.equal((await fetch(url,{method:'POST'})).status,401);
  const links=await connect(),client=new OperatorClient(links,links.list()[0]);
  const rows=await client.list(signal());
  assert.equal(rows.length,25);
  const last=rows.at(-1);
  assert.deepEqual(JSON.parse(await client.run(last,last.example,async()=>true,signal())),{lines:['42'],result:84});
  await assert.rejects(links.call('ops',1,'operator_ssh','{"operation":"local.read_1","value":"x"}',signal()));
  assert.equal(calls,0);
  const send=async(session,id,method,params)=>{
    const res=await transport.exchange({body:JSON.stringify({id,method,jsonrpc:'2.0',params}),session,token},signal());
    return {session:res.session,reply:res.body?JSON.parse(res.body):null};
  };
  const {session}=await send('',1,'initialize',{});
  const params={name:'operator_ssh',arguments:{operation:'local.read_1'}};
  assert.ok((await send(session,2,'tools/call',params)).reply.error);
  await send(session,undefined,'notifications/initialized',{});
  assert.ok((await send('bad',3,'tools/call',params)).reply.error);
  assert.ok((await send(session,3,'tools/call',params)).reply.result);
  assert.ok((await send(session,3,'tools/call',params)).reply.error);
  assert.equal(calls,1);
});
test('Model connector_call uses the same contract with a per-call approval',async t=>{
  const {connect}=await station(t,[mathFixture()]);
  let reviews=0,steps=0;
  const id={account:'owner',workspace:'work',session:'model'};
  const args={alias:'ops',generation:1,tool:'operator_ptc',args:{operation:'calc.run',value:"return await tool('sum',[4,6])"}};
  const host=await AgentHost.open({policy:{permitted:()=>true,review:async ticket=>{
    reviews++;assert.equal(ticket.target,'https://ops.example.org/mcp');return {allow:true};
  }},provider:{async stream(req){
    if(!steps++)return {calls:[{id:'call',name:'connector_call',arguments:JSON.stringify(args)}],text:'',totalTokens:3};
    assert.ok(JSON.stringify(req.messages).includes('result'));
    return {text:'finished',calls:[],totalTokens:2};
  }}});
  t.after(()=>host.close());
  const session=host.session(id);
  await connect(session.links);
  session.grant(['connector'],[]);
  await host.task(id,'a').run('calculate');
  assert.equal(reviews,1);assert.equal(steps,2);
});
test('Client abort, timeout and idle cleanup dispose session resources',async t=>{
  let begin;
  const started=new Promise(resolve=>{begin=resolve});
  let cancelled=0,disposed=0;
  const resource={id:'lab',title:'test',kind:'ptc',dispose:()=>disposed++,actions:[
    {id:'run',title:'wait',run:async({signal})=>new Promise((_,reject)=>{
      signal.addEventListener('abort',()=>{cancelled++;reject(Error('stop'))});begin();
    })}]};
  const {connect}=await station(t,[resource],{idleMs:90,timeoutMs:350});
  const s=signal(),links=await connect();
  const task=links.call('ops',1,'operator_ptc','{"operation":"lab.run"}',s);
  await started;s.cancel();await assert.rejects(task);
  await assert.rejects((await connect()).call('ops',1,'operator_ptc','{"operation":"lab.run"}',signal()));
  await connect();
  await new Promise(ok=>setTimeout(ok,310));
  assert.equal(cancelled,2);assert.equal(disposed,3);
});
test('QuickJS asynchronous calls, no host globals, limits, cancellation and fresh state',async()=>{
  const r=mathFixture();
  assert.deepEqual(JSON.parse(await run(r,'run',"return await Promise.all([tool('sum',[4,2]),tool('sum',[3])]);")).result,[6,3]);
  await run(r,'run','globalThis.previous=7;');
  assert.deepEqual(JSON.parse(await run(r,'run','return [typeof previous,typeof process,typeof require,typeof fetch];')).result,
    ['undefined','undefined','undefined','undefined']);
  await assert.rejects(run(r,'run',"return await tool('unknown',[])"));
  await assert.rejects(run(r,'run',"for(let i=0;i<17;i++)await tool('sum',[i]);"));
  await assert.rejects(run(r,'run',"try{for(let i=0;i<17;i++)await tool('sum',[i])}catch{};return 1"));
  const p=program({approve:()=>true,bindings:{one:async()=>1},timeoutMs:250});
  await assert.rejects(run(p,'run','while(true){}'));
  await assert.rejects(run(r,'run','while(true){}',AbortSignal.timeout(100)));
});
test('SSH host pin, public key, SFTP listing, read and fixed exec',async t=>{
  const {resource,profile,close}=await sshFixture();t.after(close);
  assert.deepEqual(JSON.parse(await run(resource,'list')),['note']);
  assert.match(await run(resource,'read_note'),/workspace ready/);
  const info=JSON.parse(await run(resource,'run_version'));
  assert.equal(info.code,0);assert.equal(info.stdout.trim(),process.version);
  assert.throws(()=>ssh({...profile,files:{other:'../other'}}));
  await assert.rejects(run(ssh({...profile,fingerprint:'SHA256:'+'A'.repeat(43)}),'list'));
});

const confirmation=preview=>preview.match(/输入 ([0-9a-f]{8})（/)[1];
test('Chromium lifecycle, DOM input and click, isolation between sessions',async t=>{
  assert.throws(()=>browser({url:'https://example.org/',allow:['https://invalid.org/']}));
  const r=browserFixture();t.after(()=>r.dispose('a'));
  assert.match(await run(r,'open'),/Preview/);
  await assert.rejects(run(r,'inspect',undefined,undefined,'other'));
  const fill=await run(r,'fill_text','HCompass');
  assert.match(fill,/尚未执行/);
  assert.equal(await run(r,'read_result'),'等待输入');
  await run(r,'confirm',confirmation(fill));
  const preview=await run(r,'click_show');
  assert.equal(await run(r,'read_result'),'等待输入');
  assert.match(await run(r,'confirm',confirmation(preview)),/HCompass/);
  assert.equal(await run(r,'read_result'),'HCompass');
  await run(r,'close');await assert.rejects(run(r,'inspect'));
});
test('Windows UI Automation, exact text, invoke and revoked PID',{skip:process.platform!=='win32'},async t=>{
  const {profile,resource,close}=await windowFixture();t.after(close);
  assert.match(await run(resource,'inspect'),/Ready/);
  await run(resource,'text','中文 Sample');
  await run(resource,'save');
  assert.match(await run(resource,'result'),/= Saved 中文 Sample$/);
  resource.takeover();
  await assert.rejects(run(resource,'text','denied'));
  assert.equal(await resource.resume(),true);
  const inflight=run(resource,'text','cancelled');
  resource.stop();
  await assert.rejects(inflight);
  assert.equal(await resource.resume(),false);
  await assert.rejects(run(resource,'save'));
  assert.ok(resource.audit().some(row=>row.result==='revoked'));
  assert.doesNotMatch(JSON.stringify(resource.audit()),/Sample|cancelled/);
  await assert.rejects(bindWindow({...profile,caption:'Wrong window'}));
  close();
  await assert.rejects(run(resource,'inspect'));
});

test('Shared resource refuses concurrent requests without issuing a second action',async t=>{
  let begin,finish,invoked=0;
  const ready=new Promise(resolve=>{begin=resolve});
  const {connect}=await station(t,[{kind:'desktop',id:'test',title:'desktop',lock:'one',actions:[{
    id:'click',title:'click',run:async()=>new Promise(resolve=>{invoked++;begin();finish=resolve})
  }]}]);
  const one=await connect(),two=await connect();
  const request=link=>link.call('ops',1,'operator_desktop','{"operation":"test.click"}',signal());
  const result=request(one);
  await ready;
  assert.match(await request(two),/本次未执行/);
  assert.equal(invoked,1);
  finish('done');
  assert.equal(await result,'done');
});

test('LibreOffice WASM produces PDF, PNG and recalculated cached values without rewriting input',async t=>{
  const directory=fs.mkdtempSync(path.join(os.tmpdir(),'hcompass-office-'));
  const file=path.join(directory,'report.xlsx'),source=Buffer.from(workbook());
  t.after(()=>{for(const entry of fs.readdirSync(directory))fs.unlinkSync(path.join(directory,entry));fs.rmdirSync(directory)});
  fs.writeFileSync(file,source);
  const r=document({id:'table',file,directory});
  const output=async name=>{
    const {artifact,bytes}=JSON.parse(await run(r,name));
    const data=fs.readFileSync(path.join(directory,artifact));
    assert.equal(data.length,bytes);
    return data;
  };
  assert.equal((await output('pdf')).subarray(0,5).toString(),'%PDF-');
  assert.equal((await output('png')).subarray(0,8).toString('hex'),'89504e470d0a1a0a');
  const result=unzipSync(await output('recalc'));
  const xml=Buffer.from(result['xl/worksheets/sheet1.xml']).toString();
  assert.match(xml,/r="A3"[^>]*>.*?<f[^>]*>SUM\(A1:A2\)<\/f><v>5<\/v>/s);
  assert.deepEqual(fs.readFileSync(file),source);
  await assert.rejects(run(r,'pdf',undefined,AbortSignal.timeout(50)));
  assert.equal(fs.readdirSync(directory).length,4);
});

test('Explicit cancellation reaches the matching call even if the transport keeps the original HTTP request alive',async t=>{
  let started;
  const ready=new Promise(resolve=>{started=resolve});
  let aborted=false;
  const resource={kind:'ptc',title:'slow',id:'slow',actions:[{id:'run',title:'wait',run:async({signal})=>
    new Promise((_,reject)=>{
      started();
      signal.addEventListener('abort',()=>{aborted=true;reject(Error('cancelled'))});
    })}]};
  const {connect,transport}=await station(t,[resource],{timeoutMs:5000});
  const send=transport.exchange;
  let active,notice;
  transport.exchange=(req,s)=>{
    const frame=JSON.parse(req.body);
    if(frame.method==='tools/call'){
      active=req;
      return send(req,signal());
    }
    if(frame.method==='notifications/cancelled')notice=frame;
    return send(req,s);
  };
  const links=await connect(),cancel=signal();
  const task=links.call('ops',1,'operator_ptc','{"operation":"slow.run"}',cancel);
  await ready;
  const id=JSON.parse(active.body).id;
  await send({...active,body:JSON.stringify({jsonrpc:'2.0',method:'notifications/cancelled',params:{requestId:id-1}})},signal());
  assert.equal(aborted,false);
  const before=Date.now();
  cancel.cancel();
  await assert.rejects(task);
  assert.equal(notice.params.requestId,id);
  assert.equal(aborted,true);
  assert.ok(Date.now()-before<2500);
});

test('PTC requires each approval, serializes prompts, enforces budget and drops late grants',async()=>{
  const reviewed=[],called=[];
  assert.throws(()=>program({bindings:{sum:()=>1}}));
  const pending=Promise.withResolvers(),started=Promise.withResolvers();
  const p=program({maxCalls:2,bindings:{sum:async a=>{called.push(a);return a}},
    approve:async(ticket,signal)=>{
      assert.ok(Object.isFrozen(ticket));
      reviewed.push(ticket.input);
      if(ticket.input==='3'){started.resolve();return pending.promise}
      return ticket.input!=='2';
    }});
  await assert.rejects(run(p,'run',"return await Promise.all([tool('sum',1),tool('sum',2)])"));
  assert.deepEqual(reviewed,['1','2']);assert.deepEqual(called,[1]);
  const controller=new AbortController();
  const waiting=run(p,'run',"return await tool('sum',3)",controller.signal);
  await started.promise;
  assert.equal(p.status('a').phase,'approving');
  controller.abort();await assert.rejects(waiting);
  pending.resolve(true);
  assert.equal(p.status('a'),undefined);
  assert.deepEqual(called,[1]);
  await assert.rejects(run(p,'run',"for(let i=4;i<7;i++) await tool('sum',i)"));
  assert.deepEqual(called,[1,4,5]);
  assert.equal(JSON.parse(await run(p,'run',"return await tool('sum',7)")).result,7);
});

test('SSH lost acknowledgement blocks retry across sessions until host verification, moved root blocks exec',async t=>{
  const lab=await sshFixture({drop:true});t.after(lab.close);
  await assert.rejects(run(lab.resource,'run_version'));
  const status=JSON.parse(await run(lab.resource,'status'));
  assert.equal(status.state,'unknown');
  await assert.rejects(run(lab.resource,'run_version',undefined,undefined,'another'));
  assert.equal(lab.count(),1);
  assert.equal(lab.resource.reconcile('stale','failed'),false);
  assert.equal(lab.resource.reconcile(status.request,'failed'),true);
  assert.equal(JSON.parse(await run(lab.resource,'run_version')).code,0);
  assert.equal(lab.count(),2);
  const moved=await sshFixture({redirect:true});t.after(moved.close);
  await assert.rejects(run(moved.resource,'run_version'));
  assert.equal(moved.count(),0);
});

test('browser rejects stale previews, identity switches and unknown destinations',async t=>{
  for(const effect of ["document.cookie='identity=changed'","location.href='https://blocked.invalid/'","document.querySelector('b').innerText='changed'"]){
    const r=browser({url:'https://panel.invalid/',executablePath:process.env.EDGE_PATH||
      'C:/Program Files (x86)/Microsoft/Edge/Application/msedge.exe',
      html:'<b>sample</b><input id="q"><button onclick="'+effect+'">switch</button>',
      controls:{q:{mode:'fill',selector:'#q',label:'填入'},go:{mode:'click',selector:'button',label:'切换'}}});
    t.after(()=>r.dispose('a'));
    await run(r,'open');
    const earlier=confirmation(await run(r,'fill_q','held'));
    const next=confirmation(await run(r,'click_go'));
    if(effect.startsWith('document.query')){
      await assert.rejects(run(r,'confirm',earlier));
    } else {
      await assert.rejects(run(r,'confirm',next));
    }
    await assert.rejects(run(r,'inspect'));
  }
});

test('switching focus to a second real window suspends the old grant',{skip:process.platform!=='win32'},async t=>{
  const first=await windowFixture();t.after(first.close);
  const second=await windowFixture();t.after(second.close);
  assert.match(await run(second.resource,'inspect'),/Ready/);
  await assert.rejects(run(first.resource,'save'));
  assert.equal(first.resource.audit().at(-1).result,'manual');
  assert.equal(await first.resource.resume(),false);
  await assert.rejects(run(first.resource,'inspect'));
  second.close();
  await assert.rejects(run(second.resource,'inspect'));
});
