// The Node permission model is for trusted scripts. This profile does not isolate the network.
const fs=require('node:fs');
const os=require('node:os');
const path=require('node:path');
const {execFileSync}=require('node:child_process');
const {readText,digest}=require('./workstation-files.cjs');

function check(ok) {
  if(!ok)throw Error('Invalid Windows Node isolation profile');
}
function stale() {
  throw Object.assign(Error('Project inputs changed'),{code:'STALE'});
}

const pending=new Set();
let helper;
function directory() {
  const base=fs.realpathSync(os.tmpdir());
  check(!/[,?*]/.test(base));
  const dir=fs.mkdtempSync(path.join(base,'hcompass-run-'));
  pending.add(dir);
  return dir;
}
function clean(dir) {
  if(!pending.has(dir))return;
  const absolute=path.resolve(dir);
  check(path.dirname(absolute)===fs.realpathSync(os.tmpdir()) &&
    /^hcompass-run-[a-zA-Z0-9]{6}$/.test(path.basename(absolute)) && fs.realpathSync(dir)===absolute);
  fs.rmSync(absolute,{recursive:true,force:true,maxRetries:5,retryDelay:80});
  pending.delete(dir);
}

function launcher(){
  if(helper)return helper;
  check(process.platform==='win32' && process.arch==='x64' && Number(process.versions.node.split('.')[0])>=24 &&
    process.allowedNodeEnvironmentFlags.has('--permission'));
  const csc=path.join(process.env.SystemRoot,'Microsoft.NET','Framework64','v4.0.30319','csc.exe');
  const dir=directory();
  const exe=path.join(dir,'WorkstationJob.exe');
  try {
    execFileSync(csc,['/nologo','/noconfig','/reference:System.dll','/platform:x64','/out:'+exe,
      path.join(__dirname,'WorkstationJob.cs')],{cwd:dir,windowsHide:true,timeout:20000,stdio:'pipe'});
  } catch {
    clean(dir);
    throw Error('Cannot build Windows Job launcher. Check .NET Framework 4.x csc.exe.');
  }
  process.once('exit',()=>{
    for(const dir of pending)try {clean(dir);} catch {console.warn('Check workstation temporary directories');}
  });
  helper=exe;
  return exe;
}

function isolationProvider(config,root) {
  const info=config.isolation;
  check(info && Object.keys(info).length===3 && ['read-only','workspace-write'].includes(info.mode) &&
    Number.isInteger(info.memoryMiB) && info.memoryMiB>=128 && info.memoryMiB<=2048 &&
    Number.isInteger(info.cpuSeconds) && info.cpuSeconds>=1 && info.cpuSeconds<=600);
  const scripts=new Set();
  function register(exe,args) {
    check(exe==='node' && Array.isArray(args) && typeof args[0]==='string' &&
      /^[a-zA-Z0-9_][a-zA-Z0-9_-]{0,62}\.(?:cjs|mjs|js)$/.test(args[0]) &&
      !/^(con|prn|aux|nul|com\d|lpt\d)\./i.test(args[0]));
    scripts.add(args[0]);
  }
  for(const cmd of config.commands)for(const variant of cmd.variants)register(cmd.executable,variant.args);
  if(config.terminal)register(config.terminal.executable,config.terminal.args);
  check(scripts.size<=8);
  const executable=launcher();

  // The program digest is bound to approval, but the program's text isn't published by MCP.
  function versions(){
    return [...scripts].map(name=>({name,sha256:digest(readText(root,name))}));
  }
  function prepare(args,files,entries) {
    const script=entries.find(file=>file.name===args[0]);
    check(script && scripts.has(script.name));
    const dir=directory();
    try {
      for(const file of [...files,script]){
        const body=readText(root,file.name);
        if(digest(body)!==file.sha256)stale();
        const target=path.resolve(dir,file.name);
        check(target.startsWith(dir+path.sep));
        fs.mkdirSync(path.dirname(target),{recursive:true});
        fs.writeFileSync(target,body,{flag:'wx',mode:0o600});
      }
      const flags=['--permission','--allow-fs-read='+dir];
      if(info.mode==='workspace-write')flags.push('--allow-fs-write='+dir);
      const env={SystemRoot:process.env.SystemRoot,TEMP:dir,TMP:dir};
      return {root:dir,executable,env,cleanup:()=>clean(dir),args:[String(info.memoryMiB),String(info.cpuSeconds),
        String(process.pid),process.execPath,...flags,'--',...args]};
    } catch(err){clean(dir);throw err;}
  }
  return {info:{...info},versions,prepare};
}
module.exports={isolationProvider};
