// 每个项目独立管理 PTY。终端句柄由工作站签发，持有会话专属随机凭证才能读取或控制。
const fs=require('node:fs');
const path=require('node:path');
const {randomUUID}=require('node:crypto');
const {validArgs}=require('./workstation-queue.cjs');

function check(ok) {if (!ok) throw Error('Invalid terminal configuration or request');}
const cap=32768;
const pageSize=1400;
// 跨数据块移除窗口标题、控制序列和双向控制符，终端只展示纯文本。
function plain(s,raw) {
  let out='';
  for (const c of raw) {
    if (s.escape==='osc') {
      if(c==='\x07'||c==='\x9c'||(s.prev==='\x1b'&&c==='\\'))s.escape='';
    } else if(c==='\x1b')s.escape='esc';
    else if(s.escape==='esc')s.escape=c==='['?'csi':']PX^_'.includes(c)?'osc':'';
    else if(c==='\x9b')s.escape='csi';
    else if(c==='\x9d')s.escape='osc';
    else if(s.escape==='csi') {
      if(c>='@' && c<='~') {
        if(c==='C' && /^\d{0,3}$/.test(s.params??''))out+=' '.repeat(Math.min(100,Number(s.params)||1));
        s.params='';
        s.escape='';
      } else if((s.params??'').length<5)s.params=(s.params??'')+c;
    }
    else if(c==='\r')out+='\n';
    else if(c!=='\n' || s.prev!=='\r')out+=c;
    s.prev=c;
  }
  return out.replace(/[\x00-\x08\x0b-\x1f\x7f-\x9f\u202a-\u202e\u2066-\u2069]/g,'').toWellFormed();
}

function terminalProvider(spec,root,environment,backend,prepare) {
  const {title,inputs,ready,idleSeconds,lifetimeSeconds,args}=spec;
  const line=(s,max)=>typeof s==='string' && s.trim() && s.length<=max && s.isWellFormed() &&
    !/[\x00-\x1f\x7f-\x9f\u2028-\u202e\u2066-\u2069]/.test(s);
  check(line(title,36) && line(ready,64) && Array.isArray(inputs) && inputs.length>0 && inputs.length<=10 &&
    inputs.every(s=>line(s,96)) && new Set(inputs).size===inputs.length);
  check(Number.isInteger(idleSeconds) && idleSeconds>=10 && idleSeconds<=1800 &&
    Number.isInteger(lifetimeSeconds) && lifetimeSeconds>=idleSeconds && lifetimeSeconds<=7200);
  check(Array.isArray(args) && args.length<=32 && args.every(s=>line(s,512)));
  const executable=spec.executable==='node'?process.execPath:spec.executable;
  check(path.isAbsolute(executable) && fs.statSync(executable).isFile() && !/\.(bat|cmd|sh|ps1)$/i.test(executable));
  if(!backend) {
    check(path.isAbsolute(spec.pty) && fs.statSync(spec.pty).isDirectory());
    const modulePath=require.resolve(fs.realpathSync(spec.pty));
    const {spawnHost}=require('./terminal-host.cjs');
    backend={spawn:(exe,argv,options)=>spawnHost(modulePath,exe,argv,options)};
  }
  check(typeof backend.spawn==='function');
  const sessions=new Map();
  let closed=false;
  const info={handoff:true,title,inputs:inputs.slice(),idleSeconds,lifetimeSeconds};

  function stop(s,reason) {
    if(s.ended || s.state==='stopping')return;
    s.state='stopping';
    s.reason=reason;
    try {process.platform==='win32'?s.pty.kill():s.pty.kill('SIGKILL');} catch {s.reason='cleanup';}
  }

  function sweep(now=Date.now()) {
    for(const [owner,s] of sessions) {
      if(s.ended) {
        if(now-s.ended>=300000)sessions.delete(owner);
      } else if(now-s.started>=lifetimeSeconds*1000) stop(s,'lifetime');
      else if(now-s.lastInput>=idleSeconds*1000) stop(s,'idle');
      else if(s.state==='starting' && now-s.started>=10000)stop(s,'startup');
    }
  }

  function start(owner,revision) {
    check(fs.realpathSync(root)===root);
    const task=prepare?prepare(args,revision):{root,executable,args:args.slice(),env:environment()};
    let pty;
    try {
      pty=backend.spawn(task.executable,task.args,{cwd:task.root,env:task.env,name:'xterm',
        cols:100,rows:30,useConpty:true});
    } catch(err) {task.cleanup?.();throw err;}
    const now=Date.now();
    const s={id:randomUUID(),state:'starting',reason:'',started:now,lastInput:now,sequence:0,manual:false,
      base:0,text:'',tail:'',exitCode:null,pty,done:Promise.withResolvers()};
    sessions.set(owner,s);
    pty.onExit(event=>{
      if(task.cleanup){
        try {task.cleanup();} catch {s.reason='cleanup';}
      }
      s.ended=Date.now();
      s.state='exited';
      s.reason ||= 'exit';
      s.exitCode=Number.isInteger(event.exitCode)?event.exitCode:null;
      s.done.resolve();
    });
    pty.onData(raw=>{
      if(s.ended)return;
      const part=plain(s,raw);
      s.text+=part;
      if(s.text.length>cap){
        let cut=s.text.length-cap;
        if(/[\uDC00-\uDFFF]/.test(s.text[cut]))cut++;
        s.base+=cut;
        s.text=s.text.slice(cut);
      }
      // 只有程序再次输出就绪提示后，才接受下一次输入。
      s.tail=(s.tail+part).slice(-256);
      if(['starting','waiting'].includes(s.state) && s.tail.trimEnd().endsWith(ready.trimEnd()))s.state='ready';
    });
    return s;
  }

  function call(input) {
    check(!closed && validArgs('hcompass_terminal',input));
    const {owner,action,offset}=input;
    sweep();
    let s=sessions.get(owner);
    if(!s && action==='open') {
      if([...sessions.values()].filter(x=>!x.ended).length>=4)return JSON.stringify({state:'full'});
      if(sessions.size>=16){
        const expired=[...sessions.entries()].find(([,item])=>item.ended);
        sessions.delete(expired[0]);
      }
      s=start(owner,input.revision);
    }
    if(!s)return JSON.stringify({state:'missing'});
    const from=Math.max(offset,s.base);
    const index=from-s.base;
    check(index<=s.text.length && !/[\uDC00-\uDFFF]/.test(s.text.charAt(index)));
    if(action!=='open'&&action!=='read')check(s.id===input.id);
    if((action==='take'||action==='release') && !s.ended && s.state!=='stopping' &&
        input.sequence===s.sequence+1 && (action==='take')!==s.manual) {
      s.sequence++;
      s.manual=action==='take';
    }
    if(action==='send') {
      check(info.inputs.includes(input.text));
      if(input.sequence===s.sequence+1 && s.state==='ready'){
        s.state='waiting';
        s.sequence++;
        s.lastInput=Date.now();
        s.tail='';
        try {s.pty.write(input.text+'\r');} catch {stop(s,'write');}
      }
    }
    if(action==='stop')stop(s,'closed');
    const text=s.text.slice(index,index+pageSize).replace(/[\uD800-\uDBFF]$/,'');
    return JSON.stringify({id:s.id,state:s.state,manual:s.manual,reason:s.reason,exitCode:s.exitCode,sequence:s.sequence,
      from,text,more:index+text.length<s.text.length});
  }

  async function close() {
    closed=true;
    const pending=[];
    for(const s of sessions.values()){
      stop(s,'shutdown');
      pending.push(s.done.promise);
    }
    let timer;
    try {
      await Promise.race([Promise.all(pending),new Promise((_,reject)=>{
        timer=setTimeout(()=>reject(Error('Terminal cleanup timed out')),5000);
      })]);
    } finally {clearTimeout(timer);}
    sessions.clear();
  }
  // Kept off MCP. The host supplies the owner and a trusted per-input user prompt.
  // Any intervening write or handoff invalidates this exact approval.
  async function sendApproved(input,approve) {
    const saved={...input};
    check(validArgs('hcompass_terminal',saved) && saved.action==='send' && info.inputs.includes(saved.text));
    const {id,owner,sequence,text}=saved;
    const ready=()=>{
      sweep();
      const s=sessions.get(owner);
      return !closed && s?.id===id && !s.manual && s.state==='ready' && sequence===s.sequence+1 &&
        saved.offset===s.base+s.text.length;
    };
    if(!ready() || await approve(Object.freeze({id,sequence,text}))!==true || !ready())return false;
    const receipt=JSON.parse(call(saved));
    return receipt.sequence===sequence && !['write','cleanup'].includes(receipt.reason);
  }
  return {info,call,sendApproved,sweep,close};
}
module.exports={terminalProvider};
