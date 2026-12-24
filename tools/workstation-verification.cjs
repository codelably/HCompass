// 只读取开发机维护的登记表。验证步骤不会出现在项目命令或 MCP 工具中。
const fs=require('node:fs');
const path=require('node:path');
const {promisify}=require('node:util');
const run=promisify(require('node:child_process').execFile);
const {digest,folder,readText}=require('./workstation-files.cjs');

function check(ok) { if(!ok) throw Error('Invalid project verification plan'); }
function exact(value,keys){
  check(value && typeof value==='object' && !Array.isArray(value) &&
    Object.keys(value).every(key=>keys.includes(key)));
}
function step(input) {
  exact(input,['executable','args','timeoutMs']);
  const exe=input.executable==='node'?process.execPath:input.executable;
  check(typeof exe==='string' && path.isAbsolute(exe) && fs.statSync(exe).isFile() &&
    !/\.(bat|cmd|ps1|sh)$/i.test(exe));
  check(Array.isArray(input.args) && input.args.length<=32 &&
    input.args.every(a=>typeof a==='string' && a.length<=512 && !/[\0\r\n]/.test(a)));
  const timeout=input.timeoutMs??120000;
  check(Number.isInteger(timeout) && timeout>=500 && timeout<=600000);
  return {exe,args:input.args.slice(),timeout};
}

function verification(config) {
  const input=config.verification;
  if(input===undefined)return;
  exact(input,['title','test','hypium','install','build','artifact']);
  const {title,artifact}=input;
  check(typeof title==='string' && /^[\p{L}\p{N} ._()-]{1,36}$/u.test(title) && title.trim());
  const hypium=input.hypium===undefined?undefined:require('./workstation-hypium.cjs').configuration(input.hypium);
  check(!hypium || (input.test===undefined && input.install===undefined));
  const test=hypium?undefined:step(input.test);
  const install=input.install===undefined?undefined:step(input.install);
  const build=input.build===undefined?undefined:step(input.build);
  if(build){
    check(typeof artifact==='string' && artifact.length<=200 && !artifact.includes('..') &&
      /^[a-zA-Z0-9_-][a-zA-Z0-9_./-]*\.(har|hap)$/.test(artifact) &&
      artifact.split('/').every(p=>p && !p.startsWith('.') && !p.endsWith('.')));
  }else check(!install && artifact===undefined);
  const kind=build?path.extname(artifact).slice(1):'';
  // Bind absolute Node scripts (including external TAP adapters) as well as the command line.
  // Relative scripts are already pinned by the worktree commit.
  const scripts=[test,install,build].filter(Boolean).flatMap(action=>action.args)
    .filter(arg=>path.isAbsolute(arg) && /\.[cm]?js$/i.test(arg));
  if(hypium)scripts.push(hypium.hvigor,hypium.ohpm);
  const scriptDigest=()=>digest(JSON.stringify(scripts.map(file=>digest(fs.readFileSync(file)))));
  const pinned=scriptDigest();
  const assertCurrent=()=>check(scriptDigest()===pinned);
  const id=digest(JSON.stringify([pinned,config.id,fs.realpathSync(config.root),config.deliveryFiles,title,test,install,build,artifact,...(hypium?[hypium]:[])]));
  const summary={id,title,install:!!install,kind,runner:hypium?(hypium.device?'device':'local'):undefined};
  const baselineId=head=>digest('baseline '+id+' '+head);
  function status(root,head,files=[]){
    assertCurrent();
    const dir=path.join(root,'.hcompass','workstation','reviews');
    const name='baseline-'+baselineId(head);
    if(fs.existsSync(path.join(dir,name+'.lock'))) return {state:'pending'};
    if(!fs.existsSync(path.join(dir,name+'.txt')))return;
    const lines=readText(root,'.hcompass/workstation/reviews/'+name+'.txt').split('\n');
    if(lines[1]!=='head '+head || !lines.includes('pipeline '+id))return;
    const ended=lines[2]?.slice(6);
    if(!/^\d{4}-\d{2}-\d{2}T\d{2}:\d{2}:\d{2}\.\d{3}Z$/.test(ended))return;
    const failure=lines.find(l=>/^failure (checkout|baseline|test|install|build|integrity|cleanup)$/.test(l));
    if(failure){
      const result={state:'failed',ended,phase:failure.slice(8)};
      const native=lines.find(l=>l.startsWith('hypium '))?.match(/^hypium (local|device) (\d+) ([1-9]\d*) (\d+)(?: ([a-f0-9]{64}) ([a-f0-9]{64}) (\d+) (\d+))?$/);
      const issue=lines.find(l=>l.startsWith('diagnostic '))?.match(/^diagnostic (assertion|test) (\d+) 0 0$/);
      if(result.phase==='test' && native && native[1]===summary.runner && issue){
        result.failure={passed:+native[2],failed:+native[3],skipped:+native[4],index:+issue[2],kind:issue[1]};
        const source=files.find(file=>digest(file.name)===native[5] && file.sha256===native[6]);
        if(source)result.failure.source={name:source.name,line:+native[7],column:+native[8]};
      }
      return result;
    }
    const counts=lines.find(l=>l.startsWith('# tests '))?.match(/^# tests (\d+), # pass ([1-9]\d*), # fail 0, # skipped (\d+)$/);
    if(!counts || lines[0]!=='review '+name+' passed' || Number(counts[1])!==Number(counts[2])+Number(counts[3]))return;
    const built=lines[3]==='mode test-build';
    if(built && (!kind || !lines.some(l=>l.startsWith(kind+' ') && /^(har|hap) [1-9]\d* [a-f0-9]{64}\.\1$/.test(l))))return;
    return {state:'passed',ended,passed:Number(counts[2]),skipped:Number(counts[3]),built,
      retried:lines.includes('retry test 1')};
  }
  async function execute(phase,cwd) {
    assertCurrent();
    const action={test,install,build}[phase];
    check(action || (phase==='test' && hypium));
    const env={};
    for(const [key,value] of Object.entries(process.env)){
      if(/^(SystemRoot|WINDIR|PATH|PATHEXT|TEMP|TMP|TMPDIR|LANG|JAVA_HOME|DEVECO_SDK_HOME|HOME|USERPROFILE|APPDATA|LOCALAPPDATA|HOMEDRIVE|HOMEPATH|COMSPEC|ProgramFiles|SystemDrive)$/i.test(key))env[key]=value;
    }
    if(phase==='test' && hypium){
      const result=await require('./workstation-hypium.cjs').executeNative(hypium,cwd,env);
      assertCurrent();
      return result;
    }
    const target=build?path.join(cwd,artifact):undefined;
    if(phase==='build' && fs.existsSync(target))throw Error('Build output already exists');
    const {stdout}=await run(action.exe,action.args,{cwd,env,windowsHide:true,timeout:action.timeout,maxBuffer:4*1024*1024});
    assertCurrent();
    if(phase==='test'){
      const counts=stdout.split(/\r?\n/).filter(s=>/^# (tests|pass|fail|skipped) \d+$/.test(s)).join(', ');
      const m=/^# tests ([1-9]\d*), # pass ([1-9]\d*), # fail 0, # skipped (\d+)$/.exec(counts);
      if(!m || Number(m[1])!==Number(m[2])+Number(m[3]) || !Number.isSafeInteger(+m[1]))throw Error('Expected passing TAP totals');
      return {counts};
    }
    if(phase==='build'){
      artifact.split('/').slice(0,-1).reduce((parent,p)=>folder(parent,p),cwd);
      const stat=fs.lstatSync(target);
      check(stat.isFile() && stat.nlink===1 && stat.size>0 && stat.size<=256*1024*1024);
      return {artifact:target};
    }
  }
  return {summary,execute,baselineId,status,assertCurrent};
}

module.exports={verification};
