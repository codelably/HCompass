const {test}=require('node:test');
const assert=require('node:assert/strict');
const {randomUUID}=require('node:crypto');
const {setTimeout:wait}=require('node:timers/promises');
const {terminalProvider}=require('../tools/workstation-terminal.cjs');
const {validArgs}=require('../tools/workstation-queue.cjs');
const revision='a'.repeat(64);
const spec={title:'检查',executable:'node',args:['check.cjs'],ready:'ready>',inputs:['run','status'],idleSeconds:20,lifetimeSeconds:60};
function setup(){
  const handles=[];
  const api=terminalProvider(spec,process.cwd(),()=>({}),{spawn(exe,args,options){
    const handle={writes:[],onData(cb){this.data=cb},onExit(cb){this.exit=cb},kill(){this.killed=true},
      write(line){this.writes.push(line)}};
    handles.push(handle);
    return handle;
  }});
  const owner=randomUUID();
  const call=(action,fields={})=>JSON.parse(api.call({action,offset:0,owner,...fields}));
  const open=()=>call('open',{revision});
  return {api,owner,handles,call,open};
}

test('terminal schema rejects free form arguments, missing handles and multiline input',()=>{
  const owner=randomUUID(),id=randomUUID();
  const args={owner,id,action:'send',offset:0,text:'run',sequence:1};
  const valid=a=>validArgs('hcompass_terminal',a);
  assert.ok(valid(args));
  for(const changed of [{owner:'guess'},{id:''},{sequence:0},{text:'run\nexit'},{offset:-1},
    {cwd:'..'},{action:'exec'},{text:'\u001b[A'},{text:'\u202e'},{action:'read'}])assert.ok(!valid({...args,...changed}));
});

test('PTY ownership and send sequence survive reattach, waiting blocks input and stop awaits exit',async()=>{
  const {api,handles,call,open}=setup();
  const {id,state}=open();
  assert.equal(state,'starting');
  assert.equal(open().id,id);
  const p=handles[0];
  p.data('\x1b]0;C:\\private');
  p.data('\\app.exe\x07\x1b[31mhello\x1b[1Cthere\x1b[0m\r\nrea');
  p.data('dy> ');
  const page=call('read');
  assert.equal(page.state,'ready');
  assert.equal(page.text,'hello there\nready> ');
  assert.equal(call('read',{owner:randomUUID()}).state,'missing');
  assert.throws(()=>call('stop',{id:randomUUID()}));
  assert.throws(()=>call('send',{id,text:'extra',sequence:1}));
  assert.throws(()=>call('send',{id,text:'run',sequence:1,offset:9999}));
  assert.equal(p.writes.length,0);
  const send=n=>call('send',{id,text:'run',sequence:n});
  assert.equal(send(1).state,'waiting');
  send(2);send(1);
  p.data('ok\nready>');
  assert.equal(send(1).sequence,1);
  assert.deepEqual(p.writes,['run\r']);
  assert.equal(send(2).sequence,2);
  assert.equal(call('read',{offset:page.text.length}).text,'ok\nready>');
  assert.equal(call('stop',{id}).state,'stopping');
  assert.ok(p.killed);
  p.kill=()=>assert.fail('Repeated stop must not signal the process again');
  assert.equal(call('stop',{id}).state,'stopping');
  let done=false;
  const closing=api.close().then(()=>{done=true});
  await wait(10);
  assert.ok(!done);
  p.exit({exitCode:0});
  await closing;
  assert.throws(open);
});

test('PTY bounded scrollback preserves Unicode and inactivity is independent of reads',()=>{
  const {api,handles,call,open}=setup();
  open();
  const p=handles[0];
  p.data('🐳'.repeat(22000)+'ready>');
  let page=call('read');
  assert.ok(page.from>0);
  let all='';
  while(true) {
    assert.ok(page.text.isWellFormed());
    all+=page.text;
    if(!page.more)break;
    page=call('read',{offset:page.from+page.text.length});
  }
  assert.ok(all.length<=32768 && all.endsWith('ready>'));
  api.sweep(Date.now()+21000);
  assert.equal(call('read').reason,'idle');
  p.exit({exitCode:0});
  assert.equal(call('read').state,'exited');
  api.sweep(Date.now()+301000);
  assert.equal(call('read').state,'missing');
});

test('terminal startup deadline, lifetime and active project limit',()=>{
  const {api,handles,call,open}=setup();
  open();
  for(let i=0;i<3;i++)call('open',{revision,owner:randomUUID()});
  assert.equal(call('open',{revision,owner:randomUUID()}).state,'full');
  handles[1].data('ready>');
  api.sweep(Date.now()+11000);
  assert.equal(call('read').reason,'startup');
  assert.ok(!handles[1].killed);
  api.sweep(Date.now()+61000);
  assert.ok(handles[1].killed);
});

test('local node-pty carries REPL state across reads, supports exit and forced shutdown',
  {skip:!process.env.HCOMPASS_PTY && 'Set HCOMPASS_PTY to local node-pty directory'},async t=>{
    const {projectProfile}=require('../tools/harness-projects.cjs');
    const fs=require('node:fs');
    const path=require('node:path');
    const root=fs.mkdtempSync(path.join(require('node:os').tmpdir(),'hc-pty-'));
    fs.writeFileSync(path.join(root,'check.cjs'),[
      "const rl=require('node:readline').createInterface({input:process.stdin,terminal:false});",
      "let count=0;console.log('tty',process.stdin.isTTY,process.stdout.isTTY);",
      "const prompt=()=>process.stdout.write('ready> ');prompt();",
      "rl.on('line',s=>{if(s==='exit')return rl.close();console.log('count',++count);prompt()});"
    ].join('\n'));
    const profile=projectProfile({root,id:'app',
      commands:[{id:'test',title:'检查',executable:'node',timeoutMs:1000,variants:[{id:'test',title:'检查',args:['-v']}]}],
      terminal:{...spec,inputs:['run','exit'],pty:process.env.HCOMPASS_PTY}});
    t.after(async()=>{await profile.terminal.close();fs.rmSync(root,{recursive:true,force:true,maxRetries:5})});
    const owner=randomUUID();
    const call=(action,fields={})=>JSON.parse(profile.controlTerminal({owner,action,offset:0,...fields}));
    const version=JSON.parse(profile.manifest()).revision;
    assert.equal(call('open',{revision}).state,'changed');
    const {id}=call('open',{revision:version});
    async function until(state) {
      for(let i=0;i<120;i++){
        const frame=call('read');
        if(frame.state===state)return frame;
        await wait(60);
      }
      assert.fail('Did not reach '+state);
    }
    assert.match((await until('ready')).text,/tty true true/);
    call('send',{id,text:'run',sequence:1});
    assert.match((await until('ready')).text,/count 1/);
    call('send',{id,text:'run',sequence:2});
    assert.match((await until('ready')).text,/count 2/);
    call('send',{id,text:'exit',sequence:3});
    assert.equal((await until('exited')).exitCode,0);
    call('open',{owner:randomUUID(),revision:version});
    await wait(800);
  });

test('opting out of the terminal keeps the previous manifest revision for queued jobs',()=>{
  const {projectProfile}=require('../tools/harness-projects.cjs');
  const {digest}=require('../tools/workstation-files.cjs');
  const commands=[{id:'test',title:'check',executable:'node',timeoutMs:1000,variants:[{id:'version',title:'版本',args:['-v']}]}];
  const config={root:process.cwd(),id:'app',commands};
  const profile=projectProfile(config);
  const info=JSON.parse(profile.manifest());
  const policy=digest(JSON.stringify(['app',profile.root,[],commands,undefined]));
  assert.equal(info.revision,digest(JSON.stringify([policy,[]])));
  assert.equal(info.terminal,undefined);
  assert.throws(()=>projectProfile({...config,terminal:{...spec,inputs:['bad\ninput']}}));
});

test('handoff invalidates in-flight automation even after return, human input and reattach work',async()=>{
  const {api,handles,owner,call,open}=setup();
  const {id}=open(),pty=handles[0];
  pty.data('ready>');
  const input={action:'send',id,owner,text:'run',offset:6,sequence:1};
  const prompt=Promise.withResolvers();
  const earlier=api.sendApproved(input,()=>prompt.promise);
  assert.equal(call('take',{id,sequence:1}).manual,true);
  assert.equal(call('read').manual,true);
  assert.equal(await api.sendApproved({...input,sequence:2},()=>assert.fail()),false);
  assert.equal(call('send',{id,text:'status',sequence:2}).state,'waiting');
  pty.data('ready>');
  assert.equal(call('release',{id,sequence:2}).manual,true);
  assert.equal(call('release',{id,sequence:3}).manual,false);
  prompt.resolve(true);
  assert.equal(await earlier,false);
  const next={...input,sequence:4,offset:12};
  assert.equal(await api.sendApproved(next,()=>false),false);
  assert.equal(await api.sendApproved(next,({text})=>text==='run'),true);
  assert.equal(await api.sendApproved(next,()=>true),false);
  assert.deepEqual(pty.writes,['status\r','run\r']);
  pty.data('ready>');
  pty.write=()=>{throw Error('Lost terminal')};
  assert.equal(await api.sendApproved({...next,sequence:5,offset:18},()=>true),false);
  assert.equal(call('read').reason,'write');
  pty.exit({exitCode:0});await api.close();
});
