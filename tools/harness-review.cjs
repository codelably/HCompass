// 仅供工作站操作者本地调用。MCP 仅可读取固定字段回执。
const fs = require('node:fs');
const path = require('node:path');
const {execFileSync} = require('node:child_process');
const {workspaceFiles, folder, readText, digest} = require('./workstation-files.cjs');
const {diagnostics} = require('./workstation-diagnostics.cjs');
const {runTask} = require('./harness-workstation.cjs');
const hash = /^[0-9a-f]{64}$/;
const revision = /^([0-9a-f]{40}|[0-9a-f]{64})$/;

function discardWorktree(tree, runs, added, git) {
  // OHPM 在 Windows 创建的目录联接可能导致 Git 已注销工作树却未删除所有文件。
  if (path.dirname(tree)!==runs || !/^r-[a-zA-Z0-9]{6}$/.test(path.basename(tree)) ||
      !fs.lstatSync(tree).isDirectory() || fs.realpathSync(tree)!==tree) throw Error('Unexpected worktree');
  if (added) {
    try { git('worktree','remove','--force',tree); }
    catch (err) {
      const listed=git('worktree','list','--porcelain','-z').split('\0')
        .some(row=>row.startsWith('worktree ') && path.resolve(row.slice(9))===tree);
      if (listed) throw err;
    }
  }
  if (fs.existsSync(tree)) {
    if (!fs.lstatSync(tree).isDirectory() || fs.realpathSync(tree)!==tree) throw Error('Changed worktree');
    fs.rmSync(tree,{recursive:true,force:true,maxRetries:4,retryDelay:250});
  }
}

function reviews(root, names, plan) {
  root = fs.realpathSync(root);
  const dir = folder(folder(root,'.hcompass',true),'workstation',true);
  const reports = folder(dir,'reviews',true);
  const cwdEnv = {...process.env};
  for (const k of Object.keys(cwdEnv)) {
    if (/^(GIT_|HCOMPASS_MCP_)/i.test(k)) delete cwdEnv[k];
  }
  const git = (...args) => execFileSync('git',['-c','core.hooksPath='+path.join(dir,'no-hooks'),...args],
    {cwd:root,env:cwdEnv,windowsHide:true,timeout:60000,encoding:'utf8',stdio:['ignore','pipe','pipe']}).trim();
  function validate(id) {
    if (typeof id!=='string' || !hash.test(id)) throw Error('Expected change ID');
  }
  function show(id) {
    validate(id);
    const head = git('rev-parse','--verify','HEAD');
    if (!revision.test(head)) throw Error('Expected Git commit');
    const body = readText(folder(dir,'inbox'),id+'.json');
    if (digest(body)!==id) throw Error('Inbox contents changed');
    const data = JSON.parse(body);
    const prepared = workspaceFiles(root,names).prepare(data);
    if (prepared.body!==body) throw Error('Invalid change');
    return {head,body};
  }
  function result(id) {
    validate(id);
    if (fs.existsSync(path.join(reports,id+'.lock'))) return '验证进行中或意外中断，请在开发机核对';
    if (!fs.existsSync(path.join(reports,id+'.txt'))) return '尚无隔离验证回执';
    const text=readText(reports,id+'.txt');
    if(text.startsWith('review '+id+' rejected\n'))return text;
    plan?.assertCurrent();
    const key=text.split('\n').find(line=>line.startsWith('pipeline '));
    return key===(plan?'pipeline '+plan.summary.id:undefined)?text:'尚无隔离验证回执';
  }
  async function verify(id, head, build=false, retryTest=false) {
    const baseline=id===null;
    if(baseline && !plan)throw Error('Expected a project verification plan');
    if(build && plan && !plan.summary.kind)throw Error('Project has no build step');
    const snapshot=()=>baseline?{head:git('rev-parse','--verify','HEAD'),body:'{"files":[]}'}:show(id);
    const {head:current,body} = snapshot();
    if(baseline)id='baseline-'+plan.baselineId(head);
    const task=(phase,tool,tree)=>plan?plan.execute(phase,tree):runTask(tool,tree,cwdEnv);
    if (head!==current) throw Error('HEAD changed. Review again.');
    const lock = path.join(reports,id+'.lock');
    const report = path.join(reports,id+'.txt');
    fs.writeFileSync(lock,String(process.pid),{flag:'wx',mode:0o600});
    try {
      // 仅开发机操作者可选择复跑。两次尝试持有同一把锁，但分别建立和清理工作树。
      const archive=plan?.summary.runner?require('./workstation-cases.cjs').history(root,plan.summary.id,head):undefined;
      const base=archive?.latestBase();
      let text;
      for (let attempt=0;attempt<2;attempt++) {
        if (attempt) {
          try {
            const latest=snapshot();
            if (latest.head!==head || latest.body!==body) throw Error('Changed');
          } catch {
            console.error('审批版本变化或已不可读，保留首次失败回执，不复跑。');
            break;
          }
        }
        let tree, added=false, phase='checkout', failed=false, artifact='', counts='', versions=[], issues=[];
        let testFailure=false,native='',cases;
        try {
          const runs = folder(dir,'runs',true);
          tree = fs.mkdtempSync(path.join(runs,'r-'));
          git('worktree','add','--detach',tree,head);
          added=true;
          phase='baseline';
          const updates=baseline?[]:workspaceFiles(tree,names).prepare(JSON.parse(body)).updates;
          // 全组通过基线检查后才开始写入。文件名必须来自本地清单。
          for (const [name,text] of updates) fs.writeFileSync(path.join(tree,name),text,{flag:'w',encoding:'utf8'});
          const checked = () => updates.map(([name,text])=>{
            if (readText(tree,name)!==text) throw Error('Patched source changed');
            return 'file '+digest(text)+' '+name;
          });
          checked();
          phase='test';
          const out = await task('test','hcompass_test',tree);
          if (!/^# tests [1-9]\d*, # pass [1-9]\d*, # fail 0, # skipped \d+$/.test(out.counts)) throw Error('Missing tests');
          counts=out.counts;
          native=out.native??'';
          cases=out.cases;
          if (build) {
            if(!plan || plan.summary.install){
              phase='install';
              await task('install','install',tree);
            }
            phase='build';
            const built=await task('build','hcompass_build',tree);
            if (!fs.lstatSync(built.artifact).isFile()) throw Error('Missing artifact');
            const bytes=fs.readFileSync(built.artifact);
            if (!bytes.length) throw Error('Empty artifact');
            const kind=plan?.summary.kind??'har';
            const name=digest(bytes)+'.'+kind;
            const file=path.join(reports,name);
            if (!fs.existsSync(file)) fs.writeFileSync(file,bytes,{flag:'wx',mode:0o600});
            else if (!fs.lstatSync(file).isFile() || !bytes.equals(fs.readFileSync(file))) throw Error('Artifact changed');
            artifact=kind+' '+bytes.length+' '+name;
          }
          phase='integrity';
          versions=checked();
        } catch (e) {
          failed=true;
          if(e.native){native=e.native;cases=e.cases;}
          testFailure=phase==='test' && (plan?.summary.runner?!!e.native:
            e.code===1 && !e.killed && /^# fail [1-9]\d*$/m.test(String(e.stdout??'')));
          console.error('隔离验证失败',phase,Number.isInteger(e.code)?e.code:'');
          if (phase==='test' || phase==='build' || phase==='install') {
            const log=String(e.stdout??'')+'\n'+String(e.stderr??'');
            issues=e.issues??diagnostics(phase,log,JSON.parse(body).files.map(file=>file.name));
            fs.writeFileSync(path.join(reports,id+'-'+Date.now()+'.log'),log,{flag:'wx',mode:0o600});
          }
        } finally {
          if (tree) {
            try {
              discardWorktree(tree,folder(dir,'runs'),added,git);
            } catch {
              failed=true;
              phase='cleanup';
              console.error('请在开发机检查遗留的隔离目录',tree);
            }
          }
        }
        const lines=['review '+id+' '+(failed?'failed':'passed'),'head '+head,'ended '+new Date().toISOString(),
          'mode '+(build?'test-build':'test'),attempt?'retry test 1':'',plan?'pipeline '+plan.summary.id:'',native,counts,failed?'failure '+phase:artifact,...(failed?(phase==='cleanup'?[]:issues):versions)];
        text=lines.filter(Boolean).join('\n');
        if(archive && cases)archive.save({cases,change:baseline?'':id,base,ended:lines[2].slice(6),phase:failed?phase:'',attempt});
        if (!retryTest || attempt || phase!=='test' || !testFailure) break;
        fs.writeFileSync(path.join(reports,id+'-'+Date.now()+'-initial.txt'),text,{flag:'wx',mode:0o600});
        console.log('首次单测失败，重新核对审批版本后仅复跑一次。');
      }
      const tmp=report+'.'+process.pid+'.tmp';
      fs.writeFileSync(tmp,text,{flag:'wx',mode:0o600});
      fs.renameSync(tmp,report);
      return text;
    } finally {
      fs.unlinkSync(lock);
    }
  }
  // 只允许开发机操作者显式执行。按整份原文构造补丁，让 Git 在写入前再核对所有文件。
  function apply(id, head) {
    const current=show(id);
    if (current.head!==head) throw Error('HEAD changed. Review again.');
    const receipt=result(id).trimEnd().split('\n');
    const data=JSON.parse(current.body);
    const expected=data.files.map(f=>'file '+f.resultSha256+' '+f.name);
    const kind=plan?.summary.kind??'har';
    if (!kind || receipt[0]!=='review '+id+' passed' || receipt[1]!=='head '+head ||
      receipt[3]!=='mode test-build' || !receipt.some(line=>line.startsWith(kind+' ') && /^(har|hap) [1-9]\d* [a-f0-9]{64}\.\1$/.test(line)) ||
      receipt.slice(-expected.length).join('\n')!==expected.join('\n')) throw Error('A passing test-build review is required');
    const artifact=receipt.find(line=>line.startsWith(kind+' ')).split(' ');
    const archive=path.join(reports,artifact[2]);
    const stat=fs.lstatSync(archive);
    if (!stat.isFile() || stat.size!==Number(artifact[1]) ||
      digest(fs.readFileSync(archive))+'.'+kind!==artifact[2]) throw Error('Reviewed archive changed');
    const lock=path.join(reports,id+'.lock');
    fs.writeFileSync(lock,String(process.pid),{flag:'wx',mode:0o600});
    try {
      // Recheck under the same lock used by reject and verify.
      if (readText(reports,id+'.txt').trimEnd()!==receipt.join('\n')) throw Error('Review changed');
      const files=workspaceFiles(root,names);
      const {updates}=files.prepare(data);
      const lines=text=>text.match(/[^\n]*\n|[^\n]+$/g)??[];
      const render=(prefix,rows)=>rows.map(row=>prefix+row+(row.endsWith('\n')?'':'\n\\ No newline at end of file\n')).join('');
      const input=updates.map(([name,text],i)=>{
        const base=readText(root,name);
        if (digest(base)!==data.files[i].baseSha256) throw Error('Baseline changed');
        git('ls-files','--error-unmatch','--',name);
        git('diff','--quiet','--no-ext-diff',head,'--',name);
        git('diff','--cached','--quiet','--no-ext-diff',head,'--',name);
        const before=lines(base),after=lines(text);
        return '--- a/'+name+'\t\n+++ b/'+name+'\t\n@@ -1,'+before.length+' +'+(after.length?1:0)+','+after.length+' @@\n'+
          render('-',before)+render('+',after);
      }).join('');
      const patch=(...flags)=>execFileSync('git',['-c','core.autocrlf=false','apply','--whitespace=nowarn',...flags,'-'],
        {cwd:root,env:cwdEnv,windowsHide:true,timeout:30000,stdio:['pipe','pipe','pipe'],input});
      patch('--check');
      if (show(id).head!==head) throw Error('HEAD changed. Review again.');
      patch();
      for (const [name,text] of updates) {
        if (readText(root,name)!==text) throw Error('Check written files on the workstation');
      }
      return '已写入 '+updates.length+' 个文件。请检查 git diff，尚未提交。';
    } finally { fs.unlinkSync(lock); }
  }
  function reject(id,head) {
    if(show(id).head!==head)throw Error('HEAD changed. Review again.');
    const lock=path.join(reports,id+'.lock');
    fs.writeFileSync(lock,String(process.pid),{flag:'wx',mode:0o600});
    try {
      const file=path.join(reports,id+'.txt');
      const message='review '+id+' rejected\nhead '+head;
      const tmp=file+'.'+process.pid+'.tmp';
      fs.writeFileSync(tmp,message,{flag:'wx',mode:0o600});
      fs.renameSync(tmp,file);
      return message;
    } finally {fs.unlinkSync(lock);}
  }
  return {show,verify,result,apply,reject};
}

async function main() {
  const args=process.argv.slice(2);
  let root=path.resolve(__dirname,'..');
  if(args[0]==='--root'){
    if(!args[1] || !path.isAbsolute(args[1]))throw Error('Expected an absolute Git project root');
    root=args[1];
    args.splice(0,2);
  }
  let names=process.env.HCOMPASS_VERIFY_FILES?.split(',').map(s=>s.trim())??[];
  let plan;
  if(process.argv[2]==='--project'){
    const [,file,key]=args.splice(0,3);
    const list=JSON.parse(fs.readFileSync(file,'utf8'));
    const selected=list.filter(c=>c.id===key);
    if(selected.length!==1)throw Error('Expected one registered project');
    const config=selected[0];
    const profile=require('./harness-projects.cjs').projectProfile(config);
    root=profile.root;
    const manifest=JSON.parse(profile.manifest());
    names=manifest.review?.files??[];
    plan=require('./workstation-verification.cjs').verification(config);
    if(!plan)throw Error('Project verification is not configured');
    console.log('Project',key,'HEAD',manifest.verification.head,'Plan',plan.summary.title,plan.summary.id);
    if(args[0]==='check')args.splice(0,1,'verify',null);
  }
  const [cmd,id,head,...options]=args;
  const review=reviews(root,names,plan);
  if(cmd==='plan' && plan && args.length===1){
    console.log([plan.summary.runner==='device'?'Hypium 模拟器测试':plan.summary.runner==='local'?'Hvigor 本地测试':'测试',plan.summary.install?'安装依赖':'',plan.summary.kind?'构建 '+plan.summary.kind.toUpperCase():'仅测试，无法写回'].filter(Boolean).join(' → '));
  }else if (cmd==='show' && args.length===2) {
    const preview=review.show(id);
    console.log('HEAD',preview.head);
    console.log(preview.body);
    console.log(plan && !plan.summary.kind?'当前方案仅测试，不能写回。':
      '审批后可追加 --build 执行登记的构建步骤，写回仍需另行确认。');
    console.log('请使用相同项目根目录和文件清单执行 verify',id,preview.head);
  } else if (cmd==='reject' && args.length===3) {
    console.log(review.reject(id,head));
  } else if (cmd==='apply' && args.length===3) {
    console.log(review.apply(id,head));
  } else if (cmd==='verify' && args.length>=3 && revision.test(head) && new Set(options).size===options.length &&
    options.every(o=>o==='--build' || o==='--retry-test-once')) {
    const receipt=await review.verify(id,head,options.includes('--build'),options.includes('--retry-test-once'));
    console.log(receipt);
    if (receipt.includes(' failed\n')) process.exitCode=1;
  } else throw Error('Use --project <projects.json> <id> plan|check <commit> [--build] or [--project <projects.json> <id> | --root <absolute path>] show <changeId> or reject <changeId> <commit> or apply <changeId> <commit> or verify <changeId> <commit> [--build] [--retry-test-once]');
}

if (require.main===module) main().catch(e=>{console.error(e.message);process.exitCode=1});
module.exports={reviews};
