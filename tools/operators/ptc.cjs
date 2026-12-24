'use strict';
const {Worker} = require('node:worker_threads');
const path = require('node:path');

// Bindings are explicitly supplied by the trusted host. No service registry,
// desktop handles, credentials, modules or filesystem are copied into the VM.
function program({id,title,bindings,example='',timeoutMs=3000,approve,maxCalls=16}) {
  if(typeof approve!=='function'||!Number.isInteger(maxCalls)||maxCalls<1||maxCalls>16)
    throw Error('Per-call policy and valid budget required');
  const active=new Map();
  const exposed=new Map(Object.entries(bindings));
  if(!exposed.size||exposed.size>12||[...exposed].some(([n,fn])=>!/^\w{1,24}$/.test(n)||typeof fn!=='function')||
     !Number.isInteger(timeoutMs)||timeoutMs<100||timeoutMs>10000)throw Error('Invalid program bindings');
  async function run({value,signal,session}) {
    if(active.has(session))throw Error('Program already running');
    signal.throwIfAborted();
    const worker=new Worker(path.join(__dirname,'program-worker.cjs'),{workerData:value,
      env:{},execArgv:[],resourceLimits:{maxOldGenerationSizeMb:48,maxYoungGenerationSizeMb:8,stackSizeMb:2}});
    const scope=new AbortController();
    const state={phase:'starting',requested:0,completed:0};
    active.set(session,state);
    let done=false,tail=Promise.resolve();
    try {
      return await new Promise((resolve,reject)=>{
        const finish=(err,result)=>{
          if(done)return;
          done=true;clearTimeout(timer);signal.removeEventListener('abort',stop);scope.abort();
          if(err)reject(Error('Program stopped'));else resolve(result);
        };
        const stop=()=>finish(true);
        const timer=setTimeout(stop,timeoutMs);
        signal.addEventListener('abort',stop,{once:true});
        worker.once('error',stop);worker.once('exit',stop);
        worker.on('message',async msg=>{
          if(done)return;
          if(msg.kind==='done' && typeof msg.result==='string' && state.requested===state.completed)
            return finish(false,msg.result);
          if(msg.kind!=='call'||++state.requested>maxCalls||!exposed.has(msg.name)||typeof msg.args!=='string'||msg.args.length>4096)return stop();
          // Serialize prompts even when the program uses Promise.all. The approved
          // bytes are immutable, and a late response cannot revive a cancelled worker.
          const ticket=Object.freeze({name:msg.name,input:msg.args,session,index:state.requested});
          tail=tail.then(async()=>{
            scope.signal.throwIfAborted();
            state.phase='approving';
            if(await approve(ticket,scope.signal)!==true)throw Error('Denied');
            scope.signal.throwIfAborted();
            state.phase='calling';
            const output=await exposed.get(ticket.name)(JSON.parse(ticket.input),scope.signal);
            scope.signal.throwIfAborted();
            const result=JSON.stringify(output);
            if(!result||result.length>8192)throw Error('Result limit');
            state.completed++;
            state.phase='running';
            worker.postMessage({id:msg.id,result});
          }).catch(stop);
        });
      });
    } finally {active.delete(session);await worker.terminate()}
  }
  return {kind:'ptc',id,title,status:session=>active.has(session)?{...active.get(session)}:undefined,actions:[{id:'run',title:'运行工具程序',field:'JS 函数体 · await tool(name, args) · '+[...exposed.keys()].join(', '),example,run}]};
}
module.exports={program};
