'use strict';
const path=require('node:path');
const {spawn,execFile}=require('node:child_process');
const {stripVTControlCharacters}=require('node:util');

// Report only guarantees supplied by this backend. Neither profile filters network traffic.
function executionCapabilities(policy) {
  return Object.freeze({node:process.version,platform:process.platform,
    files:policy?.mode??'host',network:false,tree:!!policy,limits:!!policy});
}
function missingIsolation(requirements,backend) {
  if(requirements===undefined)return [];
  const allowed=['files','read-only','network','tree','limits'];
  if(!Array.isArray(requirements)||new Set(requirements).size!==requirements.length||
    requirements.some(key=>!allowed.includes(key)))throw Error('Unknown isolation requirement');
  return requirements.filter(key=>key==='files'?backend.files==='host':
    key==='read-only'?backend.files!=='read-only':!backend[key]);
}

// 不继承工作站令牌、模型凭据、NODE_OPTIONS 等。输出仅在配置明确允许时提供给设备。
function environment() {
  const values={};
  for (const [k,v] of Object.entries(process.env)) {
    if (/^(SystemRoot|WINDIR|PATH|PATHEXT|TEMP|TMP|TMPDIR|LANG|JAVA_HOME|DEVECO_SDK_HOME)$/i.test(k)) values[k]=v;
  }
  return values;
}

function execute(action,signal,append) {
  signal.throwIfAborted();
  return new Promise((resolve,reject)=>{
    const windows=process.platform==='win32';
    const child=spawn(action.executable,action.args,{cwd:action.root,shell:false,windowsHide:true,
      detached:!windows,env:action.env??environment(),stdio:['ignore','pipe','pipe']});
    const started=Date.now();
    let stop='',failure;
    const terminate=reason=>{
      if (stop || !child.pid) return;
      stop=reason;
      // 父进程先退出时，后代继承的管道仍可能阻塞 close。不要用已退出的 PID 停止进程。
      child.stdout.destroy();
      child.stderr.destroy();
      if (child.exitCode!==null || child.signalCode!==null) return;
      if(action.cleanup) {
        // Closing the only Job handle terminates the associated Node process too.
        child.kill('SIGKILL');
      } else if (windows) {
        // PID 只取自本次 spawn。任务终态须等 close，不依据 taskkill 发出时间。
        execFile(path.join(process.env.SystemRoot,'System32','taskkill.exe'),['/T','/F','/PID',String(child.pid)],
          {windowsHide:true,timeout:5000},err=>{if (err && child.exitCode===null) child.kill('SIGKILL');});
      } else {
        try {process.kill(-child.pid,'SIGKILL');} catch {child.kill('SIGKILL');}
      }
    };
    const cancel=()=>terminate('cancelled');
    const timer=setTimeout(()=>terminate('timeout'),action.timeoutMs);
    signal.addEventListener('abort',cancel,{once:true});
    if (signal.aborted) cancel();
    if(action.isolation)append((action.isolation.mode==='read-only'?'只读副本':'可写副本')+
      ' · '+action.isolation.memoryMiB+' MiB · CPU '+action.isolation.cpuSeconds+' 秒\n');
    append('开始 · '+action.title+'\n');
    if (!action.publishOutput) append('工作站未开放命令输出\n');
    for (const stream of [child.stdout,child.stderr]) {
      stream.setEncoding('utf8');
      stream.on('data',chunk=>{
        if (action.publishOutput) append(stripVTControlCharacters(chunk).replace(/[\x00-\x08\x0b-\x1f\x7f\u202a-\u202e\u2066-\u2069]/g,''));
      });
      stream.on('error',err=>{failure=err;terminate('failed');});
    }
    child.once('error',err=>{failure=err;});
    child.once('close',code=>{
      clearTimeout(timer);
      signal.removeEventListener('abort',cancel);
      const state=stop==='timeout'?'超时':stop==='cancelled'?'停止':!failure && code===0?'完成':'失败';
      append('\n'+state+' · '+(Date.now()-started)+' ms · 退出码 '+(code??'无')+' · 管道已关闭\n');
      if(action.cleanup && [126,3221225540].includes(code))return reject(Object.assign(Error('Resource limit'),{code:'LIMIT'}));
      if (stop==='timeout') return reject(Object.assign(Error('Timed out'),{code:'TIMEOUT'}));
      if (failure || code!==0 || stop) return reject(failure??Object.assign(Error('Command failed'),{code}));
      resolve({code,elapsedMs:Date.now()-started});
    });
  });
}
module.exports={executionCapabilities,missingIsolation,environment,execute};
