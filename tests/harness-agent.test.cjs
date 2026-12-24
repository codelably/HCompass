const {test}=require('node:test');
const assert=require('node:assert/strict');
const {stripTypeScriptTypes}=require('node:module');
const {DatabaseSync}=require('node:sqlite');
const fs=require('node:fs');
const crypto=require('node:crypto');
const {Harness,MemoryStore}=require('./harness-runtime.cjs');
const code=['AgentAccess','NotesChannel','HarnessAgent'].map(name=>fs.readFileSync(
  __dirname+'/../tools/templates/'+name+'.ets.tpl','utf8').replace(/^import [^;]+;/gm,'')
  .replace('export default class','class').replace(/^export /gm,'')).join('\n');
const load=new Function('Harness','MemoryStore','AgentExtensionAbility','relationalStore','cryptoFramework','util',
  stripTypeScriptTypes(code,{mode:'transform'})+'\nreturn {AgentAccess,NotesChannel,HarnessAgent};');
function setup(t) {
  const db=new DatabaseSync(':memory:');
  t.after(()=>db.close());
  const relationalStore={SecurityLevel:{S3:3},async getRdbStore(){
    return {
      async close(){},
      executeSync:(sql,args=[])=>db.prepare(sql).run(...args),
      querySqlSync(sql,args){
        const row=db.prepare(sql).get(...args);
        return {goToNextRow:()=>!!row,close(){}};
      }
    };
  }};
  const framework={createMd(){
    const hash=crypto.createHash('sha256');
    return {updateSync:b=>hash.update(b.data),digestSync:()=>({data:hash.digest()})};
  }};
  const util={generateRandomUUID:()=>crypto.randomUUID(),Base64Helper:class{encodeToStringSync(b){return b.toString('base64')}},
    TextEncoder:class{encodeInto(s){return Buffer.from(s)}}};
  return {...load(Harness,MemoryStore,class{},relationalStore,framework,util),db};
}
const rpc=(method,params)=>JSON.stringify({jsonrpc:'2.0',id:'test',method,params});
const send=(text='评审；评审；发布',id='id',skillId='notes.outline')=>rpc('message/send',
  {message:{kind:'message',role:'user',messageId:id,metadata:{skillId},parts:[{kind:'text',text}]}});
const get=rpc('tasks/get',{id:'task-id'});
const tick=()=>new Promise(resolve=>setImmediate(resolve));

test('HAP 端点验证卡片和连接，配对码仅一次，重复请求不重放，撤权与断开隔离',async t=>{
  const {HarnessAgent,AgentAccess,db}=setup(t);
  const access=await AgentAccess.open({});
  const service=new HarnessAgent();
  t.after(()=>service.onDestroy());
  const messages=[];
  const peer=()=>({sendData:v=>messages.push(JSON.parse(v)),authorize:v=>messages.push(JSON.parse(v))});
  const a=peer(), b=peer();
  service.context={agentCard:{agentId:'hcompass_notes',skills:[{id:'notes.outline'}]}};
  service.onCreate({});
  service.onConnect({},a);service.onConnect({},b);
  service.onData(a,send());
  assert.ok(messages.pop().error);
  const token=access.issue();
  assert.notEqual(db.prepare('SELECT proof FROM agent_grant').get().proof,token);
  service.onAuth(a,token);await tick();
  assert.deepEqual(messages.pop(),{ok:true});
  service.onAuth(b,token);await tick();
  assert.deepEqual(messages.pop(),{ok:false});
  service.onData(a,send());
  assert.equal(messages.pop().result.status.state,'working');
  await tick();
  service.onData(a,get);
  const task=messages.pop().result;
  assert.equal(task.artifacts[0].parts[0].text,'• 评审\n• 发布');
  service.onData(a,send());
  assert.deepEqual(messages.pop().result,task);
  service.onData(a,send('different'));
  assert.equal(messages.pop().error.code,-32602);
  service.onData(b,get);
  assert.ok(messages.pop().error);
  access.revoke();
  service.onData(a,get);
  assert.ok(messages.pop().error);
  service.onDisconnect({},a);
  service.onData(a,get);
  assert.ok(messages.pop().error);
});

test('只允许白名单纯文本，拒绝任意字段、超长输入、额外技能和伪造权限',t=>{
  const {NotesChannel}=setup(t);
  const ch=new NotesChannel(()=>true);
  t.after(()=>ch.close());
  const bad=JSON.parse(send());
  bad.params.message.metadata.account='owner';
  for(const raw of ['{}','{','null',JSON.stringify(bad),send('a'.repeat(4097)),send('x','a','save_todos'),
      send().replace('"text"','"file"'),send().replace('"user"','"agent"'),rpc('tools/call',{}),get]){
    assert.ok(JSON.parse(ch.receive(raw)).error);
  }
});
test('取消、超时、关闭和撤权后不返回迟到结果',async t=>{
  const {NotesChannel}=setup(t);
  for(const op of ['cancel','timeout','close','revoke']){
    let allowed=true,finish;
    const ch=new NotesChannel(()=>allowed,{stream:()=>new Promise(resolve=>{finish=resolve})},op==='timeout'?20:2000);
    ch.receive(send());await tick();
    if(op==='cancel')ch.receive(rpc('tasks/cancel',{id:'task-id'}));
    if(op==='timeout')await new Promise(resolve=>setTimeout(resolve,45));
    if(op==='close')ch.close();
    if(op==='revoke')allowed=false;
    finish({text:'late',calls:[]});await tick();
    const row=JSON.parse(ch.receive(get));
    if(op==='cancel'||op==='timeout') assert.equal(row.result.status.state,op==='cancel'?'canceled':'failed');
    else assert.ok(row.error);
    assert.ok(!JSON.stringify(row).includes('late'));
    ch.close();
  }
});
test('配对码过期及重新签发均使旧码失效，租约超时后无权访问',async t=>{
  const {AgentAccess,db}=setup(t);
  const guard=await AgentAccess.open({});
  const old=guard.issue(), expired=guard.issue();
  assert.equal(guard.claim(old),'');
  db.exec('UPDATE agent_grant SET expiry=1');
  assert.equal(guard.claim(expired),'');
  const token=guard.claim(guard.issue());
  assert.equal(guard.valid(token),true);
  db.exec('UPDATE agent_grant SET expiry=1');
  assert.equal(guard.valid(token),false);
});
