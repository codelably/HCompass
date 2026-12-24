const { DatabaseSync } = require('node:sqlite');
const { createHash } = require('node:crypto');
const fs = require('node:fs');
const path = require('node:path');

const positive = { type:'integer', minimum:1, maximum:2147483647 };
const key = { type:'string', pattern:'^[a-zA-Z0-9_-]{8,64}$' };
const delay = { type:'integer', minimum:0, maximum:86400 };
const schema = (properties, required=[]) => ({type:'object',properties,required,additionalProperties:false});
const choice={type:'string',pattern:'^[a-z][a-z0-9_-]{0,31}$'};
const handle={type:'string',pattern:'^[0-9a-f]{8}-[0-9a-f]{4}-4[0-9a-f]{3}-[89ab][0-9a-f]{3}-[0-9a-f]{12}$'};
const languageEdit={
  name:{type:'string',pattern:'^.{1,180}$'},
  line:{type:'integer',minimum:1,maximum:65537},column:{type:'integer',minimum:1,maximum:65537},
  replacement:{type:'string',pattern:'^[^\\u0000-\\u0008\\u000a-\\u001f\\u2028-\\u202e\\u2066-\\u2069]{0,512}$'}
};
const contracts = {
  hcompass_terminal:schema({
    action:{type:'string',pattern:'^(open|read|send|stop|take|release)$'},owner:handle,id:handle,
    offset:{type:'integer',minimum:0,maximum:Number.MAX_SAFE_INTEGER},sequence:positive,
    text:{type:'string',pattern:'^[^\\x00-\\x1f\\x7f-\\x9f\\u2028-\\u202e\\u2066-\\u2069]{1,96}$'},
    revision:{type:'string',pattern:'^[a-f0-9]{64}$'}
  },['action','owner','offset']),
  hcompass_project:schema({}),
  hcompass_cases:schema({
    revision:{type:'string',pattern:'^[a-f0-9]{64}$'},run:{type:'string',pattern:'^[0-9]{13}-[a-f0-9]{64}$'},
    offset:{type:'integer',minimum:0,maximum:999999}
  },['revision','offset']),
  hcompass_delivery:schema({
    action:{type:'string',pattern:'^(submit|receipt)$'},revision:{type:'string',pattern:'^[a-f0-9]{64}$'},
    head:{type:'string',pattern:'^(?:[a-f0-9]{40}|[a-f0-9]{64})$'},
    changeId:{type:'string',pattern:'^[a-f0-9]{64}$'},change:{type:'string',minLength:1,maxLength:8192}
  },['action','revision','head','changeId']),
  hcompass_language:schema({
    action:{type:'string',pattern:'^(diagnostics|definition|references|implementation|hover|rename|trace|previewMain|previewMainBatch|preview|previewBatch)$'},
    revision:{type:'string',pattern:'^[a-f0-9]{64}$'},
    ...languageEdit,
    edits:{type:'array',minItems:1,maxItems:6,items:schema(languageEdit,Object.keys(languageEdit))}
  },['action','revision']),
  hcompass_run:schema({requestId:key,command:choice,variant:choice,revision:{type:'string',pattern:'^[a-f0-9]{64}$'}},
    ['requestId','command','variant','revision']),
  hcompass_output:schema({requestId:key,offset:{type:'integer',minimum:0,maximum:65536}},['requestId','offset']),
  hcompass_workspace:schema({name:{type:'string',minLength:1,maxLength:180},
    sha256:{type:'string',pattern:'^[a-f0-9]{64}$'},offset:{type:'integer',minimum:0,maximum:65536}}),
  hcompass_review:schema({changeId:{type:'string',pattern:'^[a-f0-9]{64}$'}},['changeId']),
  hcompass_stage:schema({change:{type:"string",minLength:1,maxLength:8192}},["change"]),
  hcompass_git_status:schema({}),
  hcompass_test:schema({requestId:key,delaySeconds:delay}),
  hcompass_build:schema({requestId:key,delaySeconds:delay}),
  hcompass_result:schema({jobId:positive,requestId:key}),
  hcompass_cancel:schema({jobId:positive,requestId:key},['jobId'])
};

function validArgs(name,args) {
  const spec=contracts[name];
  if (!Object.hasOwn(contracts,name) || !args || typeof args!=='object' || Array.isArray(args)) return false;
  if (name==='hcompass_workspace') return !Object.keys(args).length || (Object.keys(args).length===3 &&
    typeof args.name==='string' && args.name.length>0 && args.name.length<=180 &&
    typeof args.sha256==='string' && /^[a-f0-9]{64}$/.test(args.sha256) &&
    Number.isInteger(args.offset) && args.offset>=0 && args.offset<=65536);
  if (name==='hcompass_delivery' && (args.action==='submit'?
    typeof args.change!=='string' || !args.change.length || args.change.length>8192:Object.hasOwn(args,'change'))) return false;
  if (name==='hcompass_stage') return Object.keys(args).length===1 && typeof args.change==='string' && args.change.length>0 && args.change.length<=8192;
  if (name==='hcompass_terminal') {
    const keys={open:['revision'],read:[],take:['id','sequence'],release:['id','sequence'],send:['id','sequence','text'],stop:['id']}[args.action];
    if(!Array.isArray(keys) || !keys.every(k=>Object.hasOwn(args,k)) || Object.keys(args).length!==3+keys.length ||
      (args.action==='open' && args.offset!==0))return false;
  }
  if (name==='hcompass_language') {
    if (args.action==='previewBatch'||args.action==='previewMainBatch') {
      const {revision,edits}=args;
      if (Object.keys(args).length!==3 || !Array.isArray(edits) || edits.length<(args.action==='previewBatch'?2:1) || edits.length>6) return false;
      const used=new Set();
      return edits.every(edit=>{
        if (!edit || Object.keys(edit).length!==4 || !Object.keys(languageEdit).every(k=>Object.hasOwn(edit,k)) ||
          !validArgs(name,{...edit,revision,action:'preview'}) || !edit.replacement.isWellFormed()) return false;
        const key=JSON.stringify([edit.name,edit.line]);
        if (used.has(key))return false;
        used.add(key);
        return true;
      });
    }
    if (Object.hasOwn(args,'edits')) return false;
    if(args.action==='rename'&&!/^[A-Za-z_$][A-Za-z0-9_$]{0,63}$/.test(args.replacement??''))return false;
    const edit=args.action==='preview'||args.action==='previewMain'||args.action==='rename';
    const size=args.action==='diagnostics'?2:edit?6:5;
    if (Object.keys(args).length!==size || edit!==Object.hasOwn(args,'replacement')) return false;
  }
  if (spec.required.some(k=>!Object.hasOwn(args,k))) return false;
  if (name==='hcompass_result' && Object.keys(args).length>1) return false;
  if (args.delaySeconds!==undefined && !args.requestId) return false;
  return Object.entries(args).every(([k,v])=>{
    if (!Object.hasOwn(spec.properties,k)) return false;
    const rule=spec.properties[k];
    return rule.type==='integer' ? Number.isInteger(v) && v>=rule.minimum && v<=rule.maximum :
      typeof v==='string' && new RegExp(rule.pattern).test(v);
  });
}

function describe(job) {
  if (!job) return 'No matching task';
  const trace=[['queued',job.created],['due',job.due],['started',job.started],['ended',job.ended]]
    .filter(pair=>pair[1]!=null).map(([label,time])=>label+' '+new Date(time).toISOString());
  return [job.tool+' #'+job.id+' '+job.state,job.requestId?'requestId '+job.requestId:'',...trace,job.detail]
    .filter(Boolean).join('\n');
}

class WorkstationQueue {
  constructor(directory,execute,project) {
    this.project=project;
    this.dir=directory;
    this.execute=execute;
    if (directory) fs.mkdirSync(directory,{recursive:true,mode:0o700});
    this.db=new DatabaseSync(directory?path.join(directory,'queue.sqlite'):':memory:');
    this.db.exec("CREATE TABLE IF NOT EXISTS jobs(id INTEGER PRIMARY KEY AUTOINCREMENT,requestId TEXT UNIQUE,tool TEXT NOT NULL,delay INTEGER NOT NULL,state TEXT NOT NULL,created INTEGER NOT NULL,due INTEGER NOT NULL,started INTEGER,ended INTEGER,detail TEXT)");
    this.db.exec("CREATE TABLE IF NOT EXISTS runs(job INTEGER PRIMARY KEY,spec TEXT NOT NULL,output TEXT NOT NULL DEFAULT '')");
    this.db.prepare("UPDATE jobs SET state='interrupted',ended=?,detail='Check the workstation before submitting another job.' WHERE state IN ('running','stopping')").run(Date.now());
    this.busy=false;
  }
  find(args) {
    if (args.jobId) return this.db.prepare('SELECT * FROM jobs WHERE id=?').get(args.jobId);
    if (args.requestId) return this.db.prepare('SELECT * FROM jobs WHERE requestId=?').get(args.requestId);
    return this.db.prepare('SELECT * FROM jobs ORDER BY id DESC LIMIT 1').get();
  }
  submit(tool,args) {
    if (this.project && validArgs(tool,args)) {
      if (tool==='hcompass_output') return this.output(args);
      if (tool==='hcompass_run') return this.run(args);
    }
    if (!['hcompass_git_status','hcompass_test','hcompass_build','hcompass_result','hcompass_cancel'].includes(tool) || !validArgs(tool,args)) throw Error('Invalid parameters');
    if (tool==='hcompass_git_status') return this.execute(tool);
    if (tool==='hcompass_result') return describe(this.find(args));
    if (tool==='hcompass_cancel') {
      const target=this.find(args);
      if (args.requestId && target?.requestId!==args.requestId) return 'No matching task';
      this.db.prepare("UPDATE jobs SET state='cancelled',ended=? WHERE id=? AND state='queued'").run(Date.now(),args.jobId);
      if (args.requestId && this.runningId===args.jobId) {
        this.db.prepare("UPDATE jobs SET state='stopping' WHERE id=? AND state='running'").run(args.jobId);
        this.control.abort();
      }
      return describe(this.find(args));
    }
    const delay=args.delaySeconds??0;
    const old=args.requestId && this.find({requestId:args.requestId});
    if (old) return old.tool===tool && old.delay===delay ? describe(old) : 'Conflict: requestId already used for a different task.';
    if (!args.requestId && this.busy) return 'Busy. No task started.';
    if (this.db.prepare("SELECT count(*) n FROM jobs WHERE state='queued'").get().n>=32) return 'Queue full. No task started.';
    const now=Date.now();
    const id=this.db.prepare("INSERT INTO jobs(requestId,tool,delay,state,created,due) VALUES(?,?,?,'queued',?,?)")
      .run(args.requestId??null,tool,delay,now,now+delay*1000).lastInsertRowid;
    this.tick();
    return describe(this.find({jobId:id}));
  }
  run({requestId,command,variant,revision}) {
    const spec=JSON.stringify({command,variant,revision});
    const old=this.find({requestId});
    if (old) {
      if (this.db.prepare('SELECT spec FROM runs WHERE job=?').get(old.id)?.spec!==spec) throw Error('Request conflict');
      return this.output({requestId,offset:0});
    }
    this.project.resolve(JSON.parse(spec));
    if (this.db.prepare("SELECT count(*) n FROM jobs WHERE state='queued'").get().n>=32) throw Error('Queue full');
    const now=Date.now();
    this.db.exec('BEGIN IMMEDIATE');
    try {
      const row=this.db.prepare("INSERT INTO jobs(requestId,tool,delay,state,created,due) VALUES(?,'hcompass_run',0,'queued',?,?)")
        .run(requestId,now,now);
      this.db.prepare('INSERT INTO runs(job,spec) VALUES(?,?)').run(row.lastInsertRowid,spec);
      this.db.exec('COMMIT');
    } catch (err) {this.db.exec('ROLLBACK');throw err;}
    this.tick();
    return this.output({requestId,offset:0});
  }
  output({requestId,offset}) {
    const job=this.find({requestId});
    if (!job || job.tool!=='hcompass_run') throw Error('Unknown run');
    const {spec,output}=this.db.prepare('SELECT spec,output FROM runs WHERE job=?').get(job.id);
    if (offset>output.length || /[\uDC00-\uDFFF]/.test(output.charAt(offset))) throw Error('Invalid cursor');
    const text=output.slice(offset,offset+1500).replace(/[\uD800-\uDBFF]$/,'');
    const {command,variant}=JSON.parse(spec);
    return JSON.stringify({jobId:job.id,requestId,command,variant,state:job.state,offset,text,
      more:offset+text.length<output.length,detail:job.detail??''});
  }
  async runCommand(job,signal) {
    const {spec}=this.db.prepare('SELECT spec FROM runs WHERE job=?').get(job.id);
    const action=this.project.resolve(JSON.parse(spec));
    let log='',saved=0;
    const flush=()=>{
      if (saved!==log.length) {
        this.db.prepare('UPDATE runs SET output=? WHERE job=?').run(log,job.id);
        saved=log.length;
      }
    };
    const marker='\n[output capped]';
    const limit=65536-marker.length;
    const append=data=>{
      // 已发给客户端的前缀不能因后续截断而改变。
      if (log.length>limit) return;
      const room=limit-log.length;
      log+=data.slice(0,room);
      if (data.length>room) log=log.replace(/[\uD800-\uDBFF]$/,' ').concat(marker);
    };
    let failed=false;
    const timer=setInterval(()=>{try{flush();}catch{failed=true;this.control.abort();}},150);
    try {
      await this.project.execute(action,signal,append);
      if (failed) throw Error('Output storage failed');
    } finally {clearInterval(timer);flush();}
  }
  tick(now=Date.now()) {
    if (this.busy || this.closing) return;
    const job=this.db.prepare("UPDATE jobs SET state='running',started=? WHERE id=(SELECT id FROM jobs WHERE state='queued' AND due<=? ORDER BY due,id LIMIT 1) AND state='queued' RETURNING *").get(now,now);
    if (!job) return;
    this.busy=true;
    this.runningId=job.id;
    this.control=new AbortController();
    const signal=this.control.signal;
    const stopped=()=>this.finish(job.id,'cancelled','Stopped at a task boundary. Check any local outputs.');
    this.pending=Promise.resolve().then(()=>{
      signal.throwIfAborted();
      if (job.tool==='hcompass_run') return this.runCommand(job,signal);
      return this.execute(job.tool,signal);
    }).then(out=>{
      if (signal.aborted) return stopped();
      let detail='Completed';
      if (job.tool==='hcompass_build' && out?.artifact) {
        const bytes=fs.readFileSync(out.artifact);
        const file='harness_workbench-'+job.id+'.har';
        if (this.dir) {
          fs.writeFileSync(path.join(this.dir,file),bytes,{flag:'wx',mode:0o600});
          // 只清理本队列已成功归档且摘要仍一致的旧文件。
          const old=this.db.prepare("SELECT id,detail FROM jobs WHERE tool='hcompass_build' AND state='passed' AND detail LIKE '% bytes SHA256 %' ORDER BY id DESC LIMIT 1 OFFSET 4").get();
          if (old) {
            const name='harness_workbench-'+old.id+'.har';
            const target=path.join(this.dir,name);
            try {
              const stat=fs.lstatSync(target);
              if (stat.isFile() && old.detail.split('\n').at(-1)===name+' '+stat.size+' bytes SHA256 '+createHash('sha256').update(fs.readFileSync(target)).digest('hex')) {
                fs.unlinkSync(target);
              }
            } catch (err) {
              if (err.code!=='ENOENT') console.warn('Cannot prune HAR for job #'+old.id);
            }
          }
        }
        detail=file+' '+bytes.length+' bytes SHA256 '+createHash('sha256').update(bytes).digest('hex');
      } else if (out?.counts) detail=out.counts;
      if (out?.version) detail=out.version+'\n'+detail;
      this.finish(job.id,'passed',detail);
    }).catch(err=>{
      if (signal.aborted && err?.code!=='CLEANUP') return stopped();
      if (job.tool==='hcompass_run') {
        this.finish(job.id,'failed',err.code==='TIMEOUT'?'timeout':err.code==='STALE'?'changed':
          err.code==='LIMIT'?'limit':err.code==='CLEANUP'?'cleanup':
          Number.isInteger(err.code)?'exit '+err.code:'failed');
        return;
      }
      // Hvigor 会轮转自己的日志。按任务编号在开发机保留失败输出，回执不包含正文。
      if (this.dir && (err.stdout || err.stderr)) {
        try {
          const body = (String(err.stdout ?? '')+'\n'+String(err.stderr ?? '')).slice(-65536);
          fs.writeFileSync(path.join(this.dir,'failed-'+job.id+'.log'),body,{flag:'wx',mode:0o600});
        } catch { console.warn('Cannot save local failure log for job #'+job.id); }
      }
      const code=Number.isInteger(err.code)?' Exit code '+err.code:'';
      const phase=job.tool==='hcompass_test'?'test':'build';
      const notes=require('./workstation-diagnostics.cjs').diagnostics(phase,
        (String(err.stdout??'')+'\n'+String(err.stderr??'')).slice(-65536),[]);
      this.finish(job.id,'failed',['Task or artifact collection failed.'+code,...notes].join('\n'));
    }).finally(()=>{
      this.runningId=undefined;
      this.control=undefined;
      this.busy=false;
      if (this.closing) this.db.close();
      else this.tick();
    });
  }
  finish(id,state,detail) {
    this.db.prepare("UPDATE jobs SET state=?,detail=?,ended=? WHERE id=? AND state IN ('running','stopping')").run(state,detail,Date.now(),id);
  }
  close() {
    if (this.closing) return;
    this.closing=true;
    if (this.project) this.control?.abort();
    if (!this.busy) this.db.close();
  }
}

module.exports={WorkstationQueue,validArgs,contracts};
