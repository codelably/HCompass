const {test} = require('node:test');
const assert = require('node:assert/strict');
const {Harness, MemoryStore, Cordis, HarnessPlugin, HostSourcesPlugin, RdbSessionStore,
  runIndependentHost} = require('./harness-runtime.cjs');

const id = {account:'local', workspace:'demo', session:'one'};
const read = 'host_read_file';
const save = 'host_save_plan';
const call = (name, args={}, key='a') => ({text:'',calls:[{id:key,name,arguments:JSON.stringify(args)}]});
const file = call(read,{name:'a.md'});
const plan = call(save,{steps:[' check ']},'p');
const done = {text:'ok',calls:[]};

async function setup(t, replies, options={}) {
  const host = new Cordis();
  const reviews=[], reads=[], writes=[], requests=[];
  const sources = {
    files:{list:async()=>['a.md'],read:async(name,ctx)=>{reads.push(ctx.session);return 'a';}},
    plans:{save:async(steps,ctx)=>writes.push({steps,ctx})},
    ...options.sources
  };
  const policy = {permitted:()=>true,review:async ticket=>{reviews.push(ticket.tool);return {allow:true};},
    ...options.policy};
  const model = {async stream(req) {
    requests.push({tools:req.tools.map(tool=>tool.name),last:req.messages.at(-1).content});
    return replies.shift() ?? done;
  }};
  const store=options.store ?? new MemoryStore();
  const h=new Harness(store,model,policy);
  await host.mount([new HarnessPlugin(()=>h),new HostSourcesPlugin(sources)]);
  t.after(()=>host.close());
  return {host,h,store,policy,sources,reviews,reads,writes,requests};
}

test('independent host restores approved and declined tasks without replay',async()=>{
  const sequence=[];
  assert.equal(await runIndependentHost(async ticket=>{sequence.push(ticket.tool);return true;}),
    'completed · plans=1 · pending=0');
  assert.deepEqual(sequence,[read,'host_read_context',save]);
  for (const stop of sequence) {
    assert.equal(await runIndependentHost(async ticket=>ticket.tool!==stop),'cancelled · plans=0 · pending=0');
  }
});

test('read-only mode filters preview, request and forged calls',async t=>{
  const {h,requests,reviews,writes}=await setup(t,[plan]);
  h.setPermissions(id,'readOnly');
  assert.deepEqual(h.previewText(id,'go').tools.sort(),['host_list_files',read]);
  assert.equal((await h.task(id,'one').run('go')).status,'failed');
  assert.deepEqual(requests[0].tools.sort(),['host_list_files',read]);
  assert.deepEqual([reviews,writes],[[],[]]);
});

test('session read grants are explicit, atomic, scoped and bound to a plugin instance',async t=>{
  const {h,host,sources,reviews,reads,writes}=await setup(t,[file,plan,done,file,done,file,done]);
  h.setPermissions(id,'sessionRead',[read]);
  for(const list of [[],[read,read],[read,save],['unknown']]){
    assert.throws(()=>h.setPermissions(id,'sessionRead',list));
  }
  assert.throws(()=>h.setPermissions(id,'ask',[read]));
  assert.throws(()=>h.setPermissions(id,'all'));
  h.permissions(id).grants.push(save);
  const first=h.task(id,'one');
  assert.equal((await first.run('go')).status,'completed');
  assert.deepEqual(first.events().filter(f=>f.kind==='approval.resolved').map(f=>f.text),['session','approved']);
  assert.deepEqual(writes[0].steps,['check']);
  await h.task({...id,workspace:'other'},'one').run('go');
  await host.unmount('harness-host-sources');
  await host.mount([new HostSourcesPlugin(sources)]);
  assert.deepEqual(h.permissions(id).grants,[]);
  await h.task(id,'two').run('again');
  assert.deepEqual(reviews,[save,read,read]);
  assert.deepEqual(reads.map(x=>x.workspace),['demo','other','demo']);
});

test('session grant does not bypass the host policy or invocation-time revocation',async t=>{
  let permit=false;
  const {h,reads,reviews}=await setup(t,[file,done,file],{policy:{permitted:()=>permit}});
  h.setPermissions(id,'sessionRead',[read]);
  const first=h.task(id,'one');
  await first.run('go');
  assert.ok(first.events().some(f=>f.kind==='approval.resolved'&&f.text==='denied'));
  permit=true;
  const second=h.task(id,'two');
  const off=second.observe({delta(){},fact(f){if(f.kind==='tool.started')h.revokePermissions(id);}});
  await second.run('go');
  off();
  assert.deepEqual(h.permissions(id),{preset:'ask',grants:[]});
  assert.deepEqual(second.recover().pending,[]);
  assert.deepEqual([reads,reviews],[[],[]]);
});

test('host sources recheck the selection after approval and page without splitting surrogate pairs',async t=>{
  const lookups=[];
  let names=['a.md'];
  const {h,requests}=await setup(t,[file,call('host_read_context',{name:'key'},'b'),
    call('host_read_context',{name:'key',offset:1799},'c'),done],{
    policy:{review:async()=>{names=[];return {allow:true};}},
    sources:{files:{list:async()=>names,read:async()=>{lookups.push('unexpected');return '';}},
      context:{keys:async()=>['key'],lookup:async(key,ctx)=>{lookups.push(ctx.session.session);return 'x'.repeat(1799)+'🐋';}}}
  });
  await h.task(id,'one').run('read');
  assert.equal(requests[1].last,'条目不可用');
  assert.match(requests[2].last,/\[next=1799\]$/);
  assert.equal(requests[3].last,'🐋');
  assert.deepEqual(lookups,['one','one']);
});

test('invalid names, offsets and plans fail before approval',async t=>{
  const invalid=[...['../a','./a','/a','a//b','%2e%2e/a','C:/a',' a','a\\b'].map(name=>call(read,{name})),
    call(read,{name:'a.md',offset:-1}),call(save,{steps:['  ']}),call(save,{steps:Array(13).fill('x')})];
  const {h,reads,reviews,writes}=await setup(t,[...invalid]);
  for(let i=0;i<invalid.length;i++) assert.equal((await h.task(id,'test'+i).run('go')).status,'failed');
  assert.deepEqual([reads,reviews,writes],[[],[],[]]);
});

test('cancelling while the host lists entries prevents the read',async t=>{
  let task,readCount=0;
  const {h}=await setup(t,[file],{sources:{files:{list:async()=>{task.cancel();return ['a.md'];},
    read:async()=>{readCount++;return 'a';}}}});
  task=h.task(id,'one');
  assert.equal((await task.run('go')).status,'cancelled');
  assert.equal(readCount,0);
  assert.deepEqual(task.recover().pending,[]);
  assert.equal((await h.task(id,'two').run('again')).status,'completed');
});

test('queued cancellation and event observers only affect the selected turn',async t=>{
  const {h,requests}=await setup(t,[done,done]);
  const a=h.task(id,'a'),b=h.task(id,'b'),c=h.task(id,'c');
  const observed=[];
  const off=c.observe({fact:f=>observed.push(f.turn),delta(){}});
  const all=[a.run('first'),b.run('second'),c.run('last')];
  assert.throws(()=>h.setPermissions(id,'readOnly'),/busy/);
  assert.throws(()=>a.recover(),/busy/);
  assert.equal(b.cancel(),true);
  assert.equal(b.cancel(),false);
  assert.deepEqual((await Promise.all(all)).map(r=>r.status),['completed','cancelled','completed']);
  off();
  assert.deepEqual(requests.map(x=>x.last),['first','last']);
  assert.ok(observed.length && observed.every(turn=>turn==='c'));
  assert.equal(b.recover().status,'unknown');
  assert.deepEqual(c.events(c.events().at(-1).seq),[]);
  assert.equal(c.cancel(),false);
});

test('reopening a database restores only this task’s pending operation, never the grant',async t=>{
  const {DatabaseSync}=require('node:sqlite');
  const db=new DatabaseSync(':memory:');
  t.after(()=>db.close());
  const open=()=>new RdbSessionStore({
    executeSync:(sql,args=[])=>db.prepare(sql).run(...args),
    querySqlSync(sql,args=[]){
      const rows=db.prepare(sql).all(...args);
      let i=-1;
      return {goToNextRow:()=>++i<rows.length,getString:col=>Object.values(rows[i])[col],close(){}};
    }
  });
  const first=await setup(t,[plan],{store:open(),sources:{plans:{save:async()=>{throw Error('unknown');}}}});
  first.h.setPermissions(id,'sessionRead',[read]);
  assert.equal((await first.h.task(id,'save').run('go')).status,'failed');
  await first.host.close();
  const {h,requests}=await setup(t,[],{store:open()});
  assert.deepEqual(h.permissions(id),{preset:'ask',grants:[]});
  const restored=h.task(id,'save'),other=h.task(id,'other');
  const [pending]=restored.recover().pending;
  assert.equal(pending.kind,'tool.started');
  assert.deepEqual(other.recover().pending,[]);
  assert.throws(()=>other.reconcile(pending.operation,true));
  await assert.rejects(other.run('new'),/Reconciliation/);
  restored.reconcile(pending.operation,true);
  assert.deepEqual(restored.recover(),{status:'failed',pending:[]});
  assert.equal((await restored.run('go')).status,'failed');
  assert.deepEqual(requests,[]);
});

test('revocation during an asynchronous read discards late data and leaves no write to reconcile',async t=>{
  const start=Promise.withResolvers(),complete=Promise.withResolvers();
  const {h,requests}=await setup(t,[file,done],{sources:{
    files:{list:async()=>['a.md'],read:async()=>{start.resolve();return complete.promise;}}
  }});
  h.setPermissions(id,'sessionRead',[read]);
  const task=h.task(id,'read');
  const job=task.run('go');
  await start.promise;
  h.revokePermissions(id);
  complete.resolve('late');
  assert.equal((await job).status,'cancelled');
  assert.deepEqual(task.recover().pending,[]);
  assert.ok(task.events().some(f=>f.kind==='tool.finished' && f.text==='read_failed'));
  assert.equal((await h.task(id,'again').run('next')).status,'completed');
  assert.deepEqual(requests.map(r=>r.last),['go','next']);
});
