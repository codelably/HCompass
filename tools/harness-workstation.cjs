// 在受信任的 HCompass 检出目录中显式启动。默认仅接受本机反代。显式配置内网地址与证书后可直接使用 HTTPS。
const { WorkstationQueue, validArgs, contracts } = require('./workstation-queue.cjs');
const {workspaceFiles,versionLines} = require('./workstation-files.cjs');
const http = require('node:http');
const {execFile} = require('node:child_process');
const {timingSafeEqual} = require('node:crypto');
const {promisify} = require('node:util');
const path = require('node:path');
const fs = require('node:fs');
const runFile = promisify(execFile);
const root = path.resolve(__dirname, '..');
const version = '2025-06-18';

const descriptions = {
  hcompass_git_status: '统计服务器仓库的 Git 变更文件数量',
  hcompass_test: '启动工作台单元测试',
  hcompass_build: '启动工作台 Release HAR 构建',
  hcompass_result: '按任务编号或请求标识查询状态和产物',
  hcompass_cancel: '按编号取消排队任务。附加匹配的 requestId 可请求在当前子进程结束后停止',
  hcompass_workspace: '查看准许导入的文件清单或按版本分段读取文本'
};

const verifyFiles = process.env.HCOMPASS_VERIFY_FILES?.split(',').map(s=>s.trim()) ?? [];
const project = workspaceFiles(root,verifyFiles);
async function executeTask(tool,signal) {
  const before = await project.snapshot();
  if (tool === 'hcompass_git_status') {
    return 'Git changed entries: '+before.count+'\nHEAD '+before.head;
  }
  signal?.throwIfAborted();
  const out = await runTask(tool);
  signal?.throwIfAborted();
  return {...out,version:versionLines(before,await project.snapshot())};
}

async function runTask(tool,cwd=root,environment=process.env) {
  const env = {...environment};
  for (const name of Object.keys(env)) if (/^HCOMPASS_MCP_/i.test(name)) delete env[name];
  delete env.NODE_TEST_CONTEXT;
  const options = {cwd, env, windowsHide:true, timeout:120000, maxBuffer:4*1024*1024};
  if (tool === 'hcompass_test') {
    const {stdout}=await runFile(process.execPath,['--test','--test-reporter=tap','tests/harness-workbench.test.cjs'],options);
    const counts=stdout.split(/\r?\n/).filter(line=>/^# (tests|pass|fail|skipped) \d+$/.test(line)).join(', ');
    return {counts};
  }
  if (tool === 'install') {
    const cli=env.HCOMPASS_OHPM_JS;
    if (!cli || !path.isAbsolute(cli) || path.basename(cli)!=='pm-cli.js' || !fs.statSync(cli).isFile()) {
      throw Error('Missing local OHPM CLI');
    }
    await runFile(process.execPath,[cli,'install','--all'],options);
    return {};
  }
  if (tool === 'hcompass_build') {
    const cli = env.HCOMPASS_HVIGOR_JS;
    if (!cli || !path.isAbsolute(cli) || path.basename(cli)!=='hvigorw.js' || !fs.statSync(cli).isFile()) {
      throw new Error('Missing local Hvigor');
    }
    await runFile(process.execPath,[cli,'--mode','module','-p','module=harness_workbench@default',
      '-p','product=default','-p','buildMode=release','assembleHar','--no-daemon'], options);
    return {artifact:path.join(cwd,'packages/harness-workbench/build/default/outputs/default/harness_workbench.har')};
  }
  throw new Error('Unsupported task');
}

function createBridge({token, execute = executeTask, allowJobs = false, directory, staging, receipt, browse, tls, profile, operators}) {
  if (typeof token !== 'string' || !/^[A-Za-z0-9._~-]{32,200}$/.test(token)) throw new Error('Set HCOMPASS_MCP_TOKEN');
  if (operators && (profile || staging || browse || receipt || allowJobs)) throw Error('Separate operator endpoint required');
  const expected = Buffer.from('Bearer '+token);
  const names = allowJobs ? Object.keys(descriptions).filter(name=>name!=='hcompass_workspace') : ['hcompass_git_status'];
  if (allowJobs && staging) names.push('hcompass_stage');
  if (allowJobs && staging && receipt) names.push('hcompass_review');
  if (profile) {
    if (allowJobs || staging || browse || receipt) throw Error('Project endpoints must be separate');
    names.splice(0,names.length,'hcompass_project','hcompass_workspace','hcompass_run','hcompass_output','hcompass_cancel');
    if(profile.terminal)names.push('hcompass_terminal');
    if(profile.language)names.push('hcompass_language');
    if(profile.cases)names.push('hcompass_cases');
    if(profile.submit)names.push('hcompass_delivery');
    browse=profile.read;
  } else if (browse) names.push('hcompass_workspace');
  let queue, timer;
  const server=tls ? require('node:https').createServer({key:tls.key,cert:tls.cert,minVersion:'TLSv1.2',
    requestTimeout:10000,headersTimeout:8000}) : http.createServer({requestTimeout:10000,headersTimeout:8000});
  server.on('request',async(req,res)=>{
    const fail=code=>{res.writeHead(code);res.end()};
    if (req.url!=='/mcp' || req.method!=='POST' || req.headers.origin) return fail(403);
    const auth=Buffer.from(req.headers.authorization||'');
    if (auth.length!==expected.length || !timingSafeEqual(auth,expected)) return fail(401);
    if (!/^application\/json(?:;|$)/i.test(req.headers['content-type']||'')) return fail(415);
    let id=null;
    const send=data=>{
      res.writeHead(200,{'Content-Type':'application/json','Cache-Control':'no-store'});
      res.end(JSON.stringify({jsonrpc:'2.0',id,...data}));
    };
    try {
      const chunks=[];
      let size=0;
      for await(const chunk of req){
        if ((size+=chunk.length)>16384) return fail(413);
        chunks.push(chunk);
      }
      const frame=JSON.parse(Buffer.concat(chunks).toString('utf8'));
      if (frame?.jsonrpc!=='2.0') return fail(400);
      if (operators) return await operators.handle(frame,req,res);
      if (frame.method==='notifications/initialized' && frame.id===undefined) return fail(202);
      if (!Number.isSafeInteger(frame.id)) return fail(400);
      id=frame.id;
      if(frame.method==='initialize') return send({result:{protocolVersion:version,capabilities:{tools:{}},
        serverInfo:{name:'hcompass-workstation',version:'1.0.0'}}});
      if(frame.method==='tools/list') return send({result:{tools:names.map(name=>({name,description:name==='hcompass_review'?'查询人工批准的隔离验证结果':profile?.descriptions[name] ?? descriptions[name] ?? '暂存已核对基线的变更集，等待人工审查',
        inputSchema:profile && name==='hcompass_cancel'?{...contracts[name],required:['jobId','requestId']}:contracts[name]}))}});
      if(frame.method!=='tools/call') return send({error:{code:-32601,message:'Unknown method'}});
      const params=frame.params, args=params?.arguments;
      if (!names.includes(params?.name) || !args || typeof args!=='object' || Array.isArray(args) ||
        !validArgs(params.name,args) || (profile && params.name==='hcompass_cancel' && !args.requestId) || Object.keys(params).length!==2) {
        return send({error:{code:-32602,message:'Invalid workstation arguments'}});
      }
      const text=params.name==='hcompass_cases'?profile.cases(args):params.name==='hcompass_delivery'?profile.submit(args):
        params.name==='hcompass_terminal'?profile.controlTerminal(args):
        params.name==='hcompass_language'?await profile.language(args):
        params.name==='hcompass_project'?profile.manifest():params.name==='hcompass_workspace'?browse(args):params.name==='hcompass_review'?receipt(args.changeId):
        params.name==='hcompass_stage'?staging(args.change):await queue.submit(params.name,args);
      return send({result:{content:[{type:'text',text}]}});
    }catch{ return send({error:{code:-32603,message:'Request failed'}}); }
  });
  server.once('listening',()=>{
    if (operators) return;
    queue=new WorkstationQueue(allowJobs||profile?directory:undefined,execute,profile);
    if (!allowJobs && !profile) return;
    timer=setInterval(()=>{queue.tick();profile?.terminal?.sweep();},1000);
    timer.unref();
  });
  server.once('close',()=>{
    clearInterval(timer);
    queue?.close();
    operators?.close();
    profile?.terminal?.close().catch(()=>console.warn('Check the terminal process on the workstation.'));
  });
  return server;
}

// 非回环监听必须单独指定一个本机私网 IPv4，禁止自动回退到 HTTP。
function listener(env) {
  const address=env.HCOMPASS_MCP_BIND;
  if (!address && !env.HCOMPASS_MCP_KEY && !env.HCOMPASS_MCP_CERT) return {address:'127.0.0.1'};
  if (!address || !require('node:net').isIPv4(address) ||
    !/^(10\.|192\.168\.|172\.(1[6-9]|2\d|3[01])\.)/.test(address) ||
    !env.HCOMPASS_MCP_KEY || !env.HCOMPASS_MCP_CERT) throw Error('Expected a private IPv4, TLS key and certificate');
  return {address,tls:{key:fs.readFileSync(env.HCOMPASS_MCP_KEY),cert:fs.readFileSync(env.HCOMPASS_MCP_CERT)}};
}

module.exports={createBridge,executeTask,runTask,listener};

if (require.main===module) {
  const staging=process.env.HCOMPASS_ENABLE_STAGING==='1';
  if (staging && (verifyFiles.length<2 || process.env.HCOMPASS_ENABLE_JOBS!=='1')) {
    throw Error('Staging requires jobs and at least two explicit verification files');
  }
  const receipt=staging?require('./harness-review.cjs').reviews(root,verifyFiles).result:undefined;
  const {address,tls}=listener(process.env);
  const files=process.env.HCOMPASS_ENABLE_READ==='1';
  if (files && !verifyFiles.length) throw Error('Reading requires explicit verification files');
  const server = createBridge({tls,browse:files?project.browse:undefined,receipt,staging:staging?project.stage:undefined,directory:path.join(root,'.hcompass','workstation'),token:process.env.HCOMPASS_MCP_TOKEN,allowJobs:process.env.HCOMPASS_ENABLE_JOBS==='1'});
  server.listen(17821,address,()=>console.log('HCompass MCP '+(tls?'https':'http')+'://'+address+':17821/mcp'));
}
