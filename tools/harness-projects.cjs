// 开发机本地配置。一个项目一个端口、令牌和队列，MCP 不接受目录、程序路径或自由参数。
const fs=require('node:fs');
const path=require('node:path');
const {environment,execute,executionCapabilities,missingIsolation}=require('./workstation-executor.cjs');
const {workspaceFiles,folder,digest}=require('./workstation-files.cjs');
const {createBridge,listener}=require('./harness-workstation.cjs');

function check(ok) { if (!ok) throw Error('Invalid workstation project configuration'); }
const key=s=>typeof s==='string' && /^[a-z][a-z0-9_-]{0,31}$/.test(s);
const label=s=>typeof s==='string' && /^[\p{L}\p{N} ._()/-]{1,36}$/u.test(s) && !!s.trim();
const unique=list=>new Set(list).size===list.length;


function projectProfile(config) {
  check(config && key(config.id) && path.isAbsolute(config.root));
  const root=fs.realpathSync(config.root);
  check(fs.statSync(root).isDirectory() && root!==path.parse(root).root);
  const commands=config.commands;
  check(Array.isArray(commands) && commands.length>0 && commands.length<=8 && unique(commands.map(c=>c.id)));
  const execution=executionCapabilities(config.isolation);
  const actions=new Map();
  const choices=commands.map(c=>{
    check(key(c.id) && label(c.title) && Number.isInteger(c.timeoutMs) && c.timeoutMs>=500 && c.timeoutMs<=600000);
    check(c.publishOutput===undefined || typeof c.publishOutput==='boolean');
    const executable=c.executable==='node'?process.execPath:c.executable;
    check(typeof executable==='string' && path.isAbsolute(executable) && fs.statSync(executable).isFile() &&
      !/\.(bat|cmd|ps1|sh)$/i.test(executable));
    check(Array.isArray(c.variants) && c.variants.length>=1 && c.variants.length<=6 && unique(c.variants.map(v=>v.id)));
    const missing=missingIsolation(c.requires,execution);
    const variants=c.variants.map(v=>{
      check(key(v.id) && label(v.title) && Array.isArray(v.args) && v.args.length<=32 &&
        v.args.every(arg=>typeof arg==='string' && arg.length<=512 && !/[\0\r\n]/.test(arg)));
      actions.set(c.id+'/'+v.id,{root,executable,blocked:missing.length>0,args:v.args.slice(),timeoutMs:c.timeoutMs,
        publishOutput:c.publishOutput===true,title:c.title+' · '+v.title});
      return {id:v.id,title:v.title};
    });
    return {id:c.id,title:c.title,timeoutMs:c.timeoutMs,publishOutput:c.publishOutput===true,missing:missing.length?missing:undefined,variants};
  });
  const folders=config.folders??[];
  check(Array.isArray(folders) && folders.length<=6 && unique(folders.map(f=>f.path.toLowerCase())));
  for (const entry of folders) {
    check(typeof entry.path==='string' && Array.isArray(entry.extensions) && entry.extensions.length>0 &&
      entry.extensions.every(ext=>typeof ext==='string' && /^(ets|ts|js|md|txt|css|html|xml|json5?|ya?ml|csv)$/.test(ext)));
    workspaceFiles(root,[entry.path+'/scope.txt']);
  }
  const isolation=config.isolation===undefined?undefined:
    require('./workstation-isolation.cjs').isolationProvider(config,root);
  const terminalMissing=missingIsolation(config.terminal?.requires,execution);
  const terminal=config.terminal===undefined||terminalMissing.length?undefined:
    require('./workstation-terminal.cjs').terminalProvider(config.terminal,root,environment,undefined,isolation?prepare:undefined);
  // 未开通终端的项目沿用已有版本，避免升级服务导致待执行任务失效。
  const settings=[config.id,root,folders,commands,config.typescript];
  if(config.terminal)settings.push(config.terminal);
  if(isolation)settings.push(isolation.info);
  // Delivery is a separate local opt-in, never inferred from the readable folders.
  const deliveryFiles=config.deliveryFiles;
  let delivery;
  if(deliveryFiles!==undefined){
    check(config.typescript && Array.isArray(deliveryFiles) && deliveryFiles.length>0);
    delivery=workspaceFiles(root,deliveryFiles);
    settings.push({deliveryFiles});
  }
  const plan=require('./workstation-verification.cjs').verification(config);
  if(plan)settings.push(plan.summary);
  const policy=digest(JSON.stringify(settings));
  function scan() {
    check(fs.realpathSync(root)===root);
    const files=[];
    for (const entry of folders) {
      const dir=entry.path.split('/').reduce((p,n)=>folder(p,n),root);
      const children=fs.readdirSync(dir,{withFileTypes:true});
      check(children.length<=2048);
      for (const item of children) {
        if (!item.isFile() || !entry.extensions.includes(path.extname(item.name).slice(1))) continue;
        const name=entry.path+'/'+item.name;
        let source;
        try {source=workspaceFiles(root,[name]);} catch {continue;}
        const info=fs.lstatSync(path.join(dir,item.name));
        if (info.nlink!==1 || info.size>65536 || !info.isFile()) continue;
        const [file]=JSON.parse(source.browse({}));
        files.push(file);
        check(files.length<=16);
      }
    }
    files.sort((a,b)=>a.name<b.name?-1:a.name>b.name?1:0);
    check(unique(files.map(f=>f.name.toLowerCase())));
    return files;
  }
  function inputs() {
    const files=scan();
    const scripts=isolation?.versions();
    const data=scripts?[policy,files,scripts]:[policy,files];
    let review,verification;
    if(delivery || plan){
      const env=environment();
      const git=(...args)=>require('node:child_process').execFileSync('git',args,
        {cwd:root,env,encoding:'utf8',windowsHide:true,timeout:5000,stdio:['ignore','pipe','pipe']}).trim();
      const head=git('rev-parse','--verify','HEAD');
      check(!git('rev-parse','--show-prefix') && /^(?:[a-f0-9]{40}|[a-f0-9]{64})$/.test(head));
      if(delivery)review={head,files:deliveryFiles.filter(name=>files.some(f=>f.name===name))};
      if(plan)verification={...plan.summary,head,baseline:plan.status(root,head,files)};
      data.push(head);
    }
    const revision=digest(JSON.stringify(data));
    return {revision,files,scripts,review,verification};
  }
  function snapshot() {
    const {revision,files,review,verification}=inputs();
    const trace=config.typescript && plan?.summary.runner?true:undefined;
    return {execution,terminalMissing:terminalMissing.length?terminalMissing:undefined,id:config.id,revision,review,verification,commands:choices,files,trace,caseRepair:trace,
      batchPreview:config.typescript?true:undefined,renamePreview:config.typescript?true:undefined,
      terminal:terminal?.info,isolation:isolation?.info};
  }
  function prepare(args,revision) {
    const current=inputs();
    if(current.revision!==revision)throw Object.assign(Error('Stale project'),{code:'STALE'});
    return isolation.prepare(args,current.files,current.scripts);
  }
  async function run(action,signal,append) {
    check(!action.blocked);
    if(!isolation)return execute(action,signal,append);
    signal.throwIfAborted();
    const task=prepare(action.args,action.revision);
    try {await execute({...action,...task,isolation:isolation.info},signal,append);}
    finally {
      // Windows may still hold the child's working directory when the Job launcher closes.
      for (let attempt=0;;attempt++) {
        try {task.cleanup();break;}
        catch (err) {
          if (attempt>=3 || !['EBUSY','EACCES','EPERM','ENOTEMPTY'].includes(err.code)) {
            throw Object.assign(Error('Workspace cleanup failed'),{code:'CLEANUP',cause:err});
          }
          await new Promise(resolve=>setTimeout(resolve,50*(2**attempt)));
        }
      }
      append('临时副本已清理\n');
    }
  }
  function manifest() {
    const data=JSON.stringify(snapshot());
    check(data.length<=8100);
    return data;
  }
  manifest();
  const language=config.typescript===undefined?undefined:
    require('./workstation-language.cjs').languageProvider(config.typescript,root,snapshot);
  const submit=delivery?args=>{
    const current=snapshot();
    check(current.revision===args.revision && current.review.head===args.head);
    const allowed=current.review.files;
    if(args.action==='submit'){
      const data=JSON.parse(args.change);
      const store=workspaceFiles(root,allowed);
      const {body}=store.prepare(data);
      check(digest(body)===args.changeId && data.files.every(f=>current.files.some(file=>
        file.name===f.name && file.sha256===f.baseSha256)));
      store.stage(args.change,true);
      return 'staged '+args.changeId;
    }
    check(args.action==='receipt');
    const api=require('./harness-review.cjs').reviews(root,allowed,plan);
    check(api.show(args.changeId).head===args.head);
    return api.result(args.changeId);
  }:undefined;
  const cases=plan?.summary.runner?args=>{
    const current=snapshot();
    check(args.revision===current.revision);
    const store=require('./workstation-cases.cjs').history(root,plan.summary.id,current.verification.head);
    return JSON.stringify(store.page(args,current.files));
  }:undefined;
  return {root,manifest,execute:run,language,terminal,submit,cases,
    controlTerminal(input) {
      if(input.action==='open' && snapshot().revision!==input.revision)return JSON.stringify({state:'changed'});
      return terminal.call(input);
    },
    descriptions:{hcompass_cases:'只读查询当前提交的用例记录和回归对比',hcompass_delivery:'人工确认后暂存修复变更或查询验证回执，不执行验证和写回',hcompass_terminal:'管理本会话的受控交互终端',hcompass_language:'在授权快照上检查代码、导航符号、预览重命名或复查单行与多处修改',
      hcompass_run:'运行已登记的参数组合',hcompass_output:'按请求编号读取本次输出',
      hcompass_project:'刷新项目命令和授权文件版本',hcompass_cancel:'停止当前项目指定任务'},
    resolve({command,variant,revision}) {
      const action=actions.get(command+'/'+variant);
      check(action && !action.blocked);
      if (snapshot().revision!==revision) throw Object.assign(Error('Stale project'),{code:'STALE'});
      return isolation?{...action,revision}:action;
    },
    read(args) {
      const files=scan();
      if (args.name===undefined) return JSON.stringify(files);
      check(files.some(f=>f.name===args.name));
      return workspaceFiles(root,[args.name]).browse(args);
    }
  };
}

function projects(list,env=process.env) {
  check(Array.isArray(list) && list.length>0 && list.length<=8);
  const {address,tls}=listener(env);
  const registered=list.map(config=>{
    check(Number.isInteger(config.port) && config.port>=1024 && config.port<=65535 &&
      /^HCOMPASS_PROJECT_[A-Z0-9_]+$/.test(config.tokenEnv));
    const token=env[config.tokenEnv];
    check(typeof token==='string' && /^[A-Za-z0-9._~-]{32,200}$/.test(token));
    return {config,token,profile:projectProfile(config)};
  });
  check(unique(registered.map(p=>p.token)) && unique(list.map(p=>p.port)) && unique(list.map(p=>p.id)));
  const paths=registered.map(p=>process.platform==='win32'?p.profile.root.toLowerCase():p.profile.root);
  check(paths.every((root,i)=>paths.every((other,j)=>i===j || (root!==other && !root.startsWith(other+path.sep)))));
  return registered.map(({config,profile,token})=>{
    const directory=folder(folder(profile.root,'.hcompass',true),'project-'+config.id,true);
    const server=createBridge({directory,token,profile,tls});
    return {id:config.id,port:config.port,address,server};
  });
}

module.exports={projectProfile,projects};
if (require.main===module) {
  const file=process.argv[2];
  if (!file) throw Error('Usage: node tools/harness-projects.cjs <projects.json>');
  const stations=projects(JSON.parse(fs.readFileSync(file,'utf8')));
  const shutdown=()=>{for(const entry of stations)entry.server.close();};
  process.once('SIGINT',shutdown);
  process.once('SIGTERM',shutdown);
  for (const {server,address,port,id} of stations) {
    server.listen(port,address,()=>console.log(id+' · '+address+':'+port+'/mcp'));
  }
}
