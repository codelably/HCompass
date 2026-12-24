'use strict';
// Pipe a local endpoint into stdin. The package never imports the application or its configuration.
const {AgentClient}=require('./index.cjs');
const {createInterface}=require('node:readline');

async function run(endpoint){
  const first=await AgentClient.connect(endpoint);
  let cursor=0,session;
  try {
    session=await first.create();
    await first.prompt(session,'检查任务');
    cursor=(await first.events(session)).next;
    console.log('cursor',cursor);
  } finally { first.close(); }
  const next=await AgentClient.connect(endpoint);
  try {
    await next.load(session);
    if(!(await next.status(session)).control)await next.claim(session);
    await next.follow(session,cursor,event=>{
      console.log(event.seq,event.kind);
      cursor=event.seq;
    });
    const running=next.prompt(session,'取消示例'.repeat(100));
    next.cancel(session);
    console.log('stop', (await running).stopReason);
    console.log('reconnected', (await next.status(session)).seq===cursor);
  } finally { next.close(); }
}
const lines=createInterface({input:process.stdin,terminal:false});
lines.once('line',endpoint=>{
  lines.close();
  run(endpoint.trim()).catch(()=>{console.error('Local session failed');process.exitCode=1;});
});
