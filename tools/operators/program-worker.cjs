'use strict';
const {getQuickJS}=require('quickjs-emscripten');
const {workerData, parentPort}=require('node:worker_threads');
const fail=()=>parentPort.postMessage({kind:'failed'});

async function main() {
  const runtime=(await getQuickJS()).newRuntime();
  runtime.setMemoryLimit(12*1024*1024);
  runtime.setMaxStackSize(256*1024);
  const deadline=Date.now()+10000;
  runtime.setInterruptHandler(()=>Date.now()>deadline);
  const vm=runtime.newContext();
  const pending=new Map();
  let serial=0;
  const binding=vm.newFunction('invoke',(name,args)=>{
    if(++serial>16){fail();throw Error('Budget exhausted')}
    if(vm.typeof(name)!=='string'||vm.typeof(args)!=='string')throw Error('Invalid binding');
    const key=vm.getString(name), input=vm.getString(args);
    if(key.length>24||input.length>4096)throw Error('Invalid input');
    const promise=vm.newPromise();
    pending.set(serial,promise);
    parentPort.postMessage({kind:'call',id:serial,name:key,args:input});
    return promise.handle;
  });
  vm.setProp(vm.global,'__invoke',binding);
  binding.dispose();
  const pump=()=>runtime.executePendingJobs().unwrap();
  parentPort.on('message',({id,result})=>{
    try {
      const task=pending.get(id);
      if(!task)return;
      pending.delete(id);
      const value=vm.newString(result);
      task.resolve(value);value.dispose();task.dispose();
      pump();
    } catch {fail()}
  });
  const source='(async()=>{ "use strict"; const lines=[];'+
    'const print=(v)=>{if(lines.length<16)lines.push(String(v).slice(0,160))};'+
    'const tool=async(n,a)=>JSON.parse(await __invoke(n,JSON.stringify(a)));'+
    'const result=await (async()=>{\n'+workerData+'\n})();return JSON.stringify({lines,result})})()';
  const value=vm.unwrapResult(vm.evalCode(source,'agent.js'));
  const resultPromise=vm.resolvePromise(value);
  pump();
  const answer=vm.unwrapResult(await resultPromise);
  if(vm.typeof(answer)!=='string'||pending.size)throw Error('Incomplete result');
  const result=vm.getString(answer);
  if(result.length>7000)throw Error('Output too large');
  parentPort.postMessage({kind:'done',result});
}
main().catch(fail);
