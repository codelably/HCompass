// 仅由开发机审批后的隔离验证调用。设备请求不能选择程序、目标或参数。
const fs=require('node:fs');
const path=require('node:path');
const {promisify}=require('node:util');
const run=promisify(require('node:child_process').execFile);
const {digest,folder,readText,workspaceFiles}=require('./workstation-files.cjs');

function check(ok) { if(!ok)throw Error('Incomplete or inconsistent Hypium run'); }
function cli(file,name){
  check(typeof file==='string' && path.isAbsolute(file) && path.basename(file)===name && fs.statSync(file).isFile());
}
function configuration(input){
  check(input && Object.keys(input).every(k=>['module','directory','hvigor','ohpm','device'].includes(k)));
  const {module:mod,directory,hvigor,ohpm,device}=input;
  check(typeof mod==='string' && /^[a-zA-Z][\w-]{0,63}$/.test(mod));
  check(typeof directory==='string' && /^(?:[\w-]+\/){0,4}[\w-]+$/.test(directory));
  cli(hvigor,'hvigorw.js');
  cli(ohpm,'pm-cli.js');
  if(device!==undefined){
    check(device && Object.keys(device).length===3 && typeof device.target==='string' &&
      /^127\.0\.0\.1:[1-9]\d{0,4}$/.test(device.target) && +device.target.split(':')[1]<=65535 &&
      typeof device.bundle==='string' && /^[a-zA-Z][a-zA-Z0-9_]*(?:\.[a-zA-Z0-9_]+)+$/.test(device.bundle));
    cli(device.hdc,process.platform==='win32'?'hdc.exe':'hdc');
  }
  return {module:mod,directory,hvigor,ohpm,device:device?{...device}:undefined};
}

// Both runners can return exit code 0 on failed assertions. Require the final counts AND case events.
function parseReport(text,mode){
  check(['device','local'].includes(mode) && typeof text==='string' && text.length<=4194304 && !text.includes('\0'));
  const device=mode==='device';
  const lines=text.replace(/\r/g,'').split('\n');
  const results=[],summary=[];
  let stack=[],current=0,active=false,number=0,total=0,finished=false,announced=false;
  let suite='',title='',started='';
  const identity=()=>suite && title?digest(JSON.stringify([suite,title])):'';
  function end(kind){
    check(active && !summary.length);
    results.push({kind,number:results.length+1,stack,key:started===identity()?started:''});
    title='';
    stack=[];active=false;
  }
  for(const line of lines){
    const counts=/^(OHOS_REPORT_RESULT: stream=)?Tests run: (\d+), Failure: (\d+), Error: (\d+), Pass: (\d+), Ignore: (\d+)$/.exec(line);
    if(counts){
      check(!!counts[1]===device && !active && !summary.length);
      summary.push(...counts.slice(2).map(Number));
      continue;
    }
    if(device){
      if(line.startsWith('OHOS_REPORT_STATUS: class='))suite=line.slice('OHOS_REPORT_STATUS: class='.length);
      if(line.startsWith('OHOS_REPORT_STATUS: test='))title=line.slice('OHOS_REPORT_STATUS: test='.length);
      if(line.startsWith('OHOS_REPORT_SUM:')){
        check(!announced);announced=true;total=Number(line.slice(16));
      }
      if(line.startsWith('OHOS_REPORT_STATUS: current='))current=Number(line.split('=')[1]);
      if(line.startsWith('OHOS_REPORT_STATUS: numtests='))check(Number(line.split('=')[1])===total);
      if(line.startsWith('OHOS_REPORT_STATUS_CODE:')){
        const status=line.slice(24).trim();
        if(status==='1'){
          check(!active && current===++number && !summary.length);
          active=true;started=identity();title='';
        }else{
          check(['0','-1','-2'].includes(status) && current===number);
          end(status==='0'?'Success':status==='-2'?'Failure':'Error');
        }
        current=0;
      }
      if(line.startsWith('TestFinished-ResultCode:')){
        check(line==='TestFinished-ResultCode: 0' && summary.length && !finished);
        finished=true;
      }
    }else{
      if(line.startsWith('class='))suite=line.slice(6);
      if(line.startsWith('test=')){
        title=line.slice(5);started=identity();
        check(!active && !summary.length && line.length>5);active=true;
      }
      if(line.startsWith('result=')){
        const kind=line.slice(7);
        check(['Success','Failure','Error','Ignore'].includes(kind));end(kind);
      }
    }
    if(active && /\bat .*\.(?:ets|ts):\d+:\d+\)/.test(line))stack.push(line);
  }
  const [tests,failures,errors,passed,skipped]=summary;
  check(tests>0 && tests<=999999 && !active && tests===results.length &&
    (!device || (finished && tests===total)) && tests===passed+failures+errors+skipped);
  for(const [i,kind] of ['Failure','Error','Success','Ignore'].entries()){
    check(results.filter(r=>r.kind===kind).length===summary[i+1]);
  }
  check(passed+failures+errors>0);
  const failed=results.filter(r=>r.kind==='Failure'||r.kind==='Error');
  return {passed,skipped,failed,results};
}

function point(cwd,config,issue){
  const mode=config.device?'ohosTest':'test';
  for(const line of issue.stack){
    const match=/\(([^()]+\.(?:ets|ts)):(\d{1,6}):(\d{1,6})\)/.exec(line.replaceAll('\\','/'));
    if(!match || !match[1].startsWith(config.directory+'/src/'+mode+'/'))continue;
    const [,name,row,col]=match;
    try{
      workspaceFiles(cwd,[name]);
      const body=readText(cwd,name);
      const source=body.split(/\r?\n/)[+row-1];
      if(!source || +col<1 || +col>source.length+1)continue;
      return ' '+digest(name)+' '+digest(body)+' '+row+' '+col;
    }catch{ /* 未授权或超限的文件不参与定位。 */ }
  }
  return '';
}

function output(cwd,name){
  const parts=name.split('/'),leaf=parts.pop();
  const dir=parts.reduce((parent,part)=>folder(parent,part),cwd);
  const file=path.join(dir,leaf);
  const stat=fs.lstatSync(file);
  check(stat.isFile() && stat.nlink===1 && stat.size>0);
  return file;
}

async function deviceTest(config,cwd,options){
  const {device,module:mod,directory,hvigor}=config;
  const {target,bundle,hdc}=device;
  const invoke=async(...args)=>(await run(hdc,['-t',target,...args],{...options,timeout:90000})).stdout;
  const ready=async()=>{
    check((await invoke('shell','param','get','const.product.model')).trim()==='emulator');
    const list=await invoke('shell','bm','dump','-a');
    check(/^ID: \d+:/m.test(list) && !list.split(/\s+/).includes(bundle));
  };
  await ready();
  const files=[];
  for(const type of ['default','ohosTest']){
    const base=directory+'/build/default/outputs/'+type+'/';
    const hap=base+mod+'-'+type+'-unsigned.hap';
    check(!fs.existsSync(path.join(cwd,hap)));
    await run(process.execPath,[hvigor,'--mode','module','-p','module='+mod+'@'+type,
      '-p','product=default','-p','buildMode=debug','assembleHap','--no-daemon'],options);
    const info=JSON.parse(readText(cwd,base+'pack.info'));
    check(info.summary.app.bundleName===bundle && info.packages.some(p=>p.name===mod+'-'+type) &&
      info.summary.modules.some(m=>m.distro.moduleName===(type==='default'?mod:mod+'_test')));
    files.push(output(cwd,hap));
  }
  await ready();
  const log=await invoke('install',...files);
  check((log.match(/install bundle successfully/g)??[]).length===files.length);
  try{
    return await invoke('shell','aa','test','-b',bundle,'-m',mod+'_test','-s','unittest','OpenHarmonyTestRunner','-w','60000');
  }finally{
    check((await invoke('uninstall',bundle)).includes('uninstall bundle successfully'));
  }
}

async function executeNative(config,cwd,env){
  const {module:mod,directory,hvigor,ohpm,device}=config;
  const mode=device?'device':'local';
  const options={cwd,env,windowsHide:true,timeout:180000,maxBuffer:4194304};
  const report=directory+'/.test/default/intermediates/test/coverage_data/test_result.txt';
  check(!fs.existsSync(path.join(cwd,report)));
  await run(process.execPath,[ohpm,'install','--all'],options);
  let text;
  if(device)text=await deviceTest(config,cwd,options);
  else{
    check(!fs.existsSync(path.join(cwd,report)));
    await run(process.execPath,[hvigor,'test','-p','module='+mod,'-p','coverage=false','--no-daemon'],options);
    const file=output(cwd,report);
    check(fs.statSync(file).size<=4194304);
    text=fs.readFileSync(file,'utf8');
  }
  try{
    const {passed,skipped,failed,results}=parseReport(text,mode);
    const cases=results.map(r=>({kind:r.kind,key:r.key,
      site:r.kind==='Failure'||r.kind==='Error'?point(cwd,config,r):undefined}));
    const native=['hypium',mode,passed,failed.length,skipped].join(' ');
    if(failed.length){
      const issues=failed.slice(0,4).map(r=>'diagnostic '+(r.kind==='Failure'?'assertion':'test')+' '+r.number+' 0 0');
      throw Object.assign(Error('Hypium tests failed'),{native:native+cases[failed[0].number-1].site,issues,cases});
    }
    return {native,cases,counts:'# tests '+(passed+skipped)+', # pass '+passed+', # fail 0, # skipped '+skipped};
  }catch(err){
    err.stdout=text;
    throw err;
  }
}
module.exports={configuration,parseReport,executeNative};
