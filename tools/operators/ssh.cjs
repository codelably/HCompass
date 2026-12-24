'use strict';
const {Client}=require('ssh2');
const {createHash,randomUUID}=require('node:crypto');
const posix=require('node:path').posix;

// Only the profile owns the host, key, absolute remote directory and commands.
function ssh({id,title,host,port=22,username,fingerprint,privateKey,credentialId=id,root,files={},commands={}}) {
  if(!host||!username||typeof privateKey!=='function'||!/^[\w.-]{1,64}$/.test(credentialId)||!/^SHA256:[A-Za-z0-9+/]{43}$/.test(fingerprint)||
    !/^\/[\w./-]+$/.test(root)||posix.normalize(root)!==root||root.endsWith('/'))throw Error('Invalid SSH profile');
  const credential=Object.freeze({credentialId,host,port,username,fingerprint,root});
  files=Object.freeze({...files});
  let last={state:'idle'},busy=false,revoked=false;
  const actions=[{id:'status',title:'核对上次远程任务',run:async()=>JSON.stringify({...last,revoked})}];
  const connect=async(signal,fn)=>{
    signal.throwIfAborted();
    if(revoked)throw Error('SSH profile revoked');
    const client=new Client();
    let channel;
    const cancel=()=>{try{channel?.signal('TERM')}catch{}client.destroy()};
    const key=await privateKey(credential,signal);
    signal.throwIfAborted();
    signal.addEventListener('abort',cancel,{once:true});
    try {
      return await new Promise((resolve,reject)=>{
        const fail=()=>reject(Error('SSH operation failed'));
        client.on('error',fail).once('close',fail);
        client.once('ready',()=>fn(client,resolve,fail,s=>channel=s));
        client.connect({host,port,username,privateKey:key,readyTimeout:6000,
          hostVerifier:raw=>{
            const matched='SHA256:'+createHash('sha256').update(raw).digest('base64').replace(/=+$/,'')===fingerprint;
            if(!matched)revoked=true;
            return matched;
          }});
      });
    } finally {signal.removeEventListener('abort',cancel);client.end()}
  };
  const sftpRun=(signal,fn)=>connect(signal,(c,ok,fail,remember)=>c.sftp((error,sftp)=>{
    if(error)return fail();
    sftp.realpath(root,(e,dir)=>{
      if(e||dir!==root||signal.aborted||revoked)return fail();
      fn(sftp,ok,fail,c,remember);
    });
  }));
  actions.push({id:'list',title:'列出已登记文件',run:({signal})=>sftpRun(signal,(sftp,ok,fail)=>{
    sftp.readdir(root,(err,list)=>{
      if(err)return fail();
      const names=new Set(list.filter(f=>f.attrs.isFile()).map(f=>f.filename));
      ok(JSON.stringify(Object.keys(files).filter(alias=>names.has(files[alias]))));
    });
  })});
  for(const [alias,file] of Object.entries(files)){
    if(!/^[a-zA-Z0-9_-][a-zA-Z0-9_.-]{0,95}$/.test(file))throw Error('Invalid remote file');
    const full=root+'/'+file;
    actions.push({id:'read_'+alias,title:'读取 '+file,run:({signal})=>sftpRun(signal,(sftp,ok,fail)=>{
      sftp.realpath(full,(err,resolved)=>{
        if(err||resolved!==full)return fail();
        sftp.lstat(full,(error,stat)=>{
          if(error||!stat.isFile()||stat.size>6000)return fail();
          const data=[];let size=0;
          const stream=sftp.createReadStream(full);
          stream.on('error',fail).on('data',chunk=>{
            if((size+=chunk.length)>6000){stream.destroy();fail()}else data.push(chunk);
          }).on('end',()=>ok(Buffer.concat(data).toString('utf8')));
        });
      });
    })});
  }
  for(const [alias,command] of Object.entries(commands)) {
    if(typeof command!=='string'||!command.trim()||command.length>2000)throw Error('Invalid command');
    actions.push({id:'run_'+alias,title:'运行 '+alias,run:async({signal})=>{
      if(busy||revoked||last.state==='unknown')throw Error('Check previous remote task');
      busy=true;
      let submitted=false;
      try {
        return await sftpRun(signal,(sftp,ok,fail,c,remember)=>{
          sftp.end();
          last={state:'running',request:randomUUID(),command:alias};
          submitted=true;
          c.exec("cd '"+root+"' && "+command,{pty:false},(err,stream)=>{
            if(err||signal.aborted)return fail();
            remember(stream);
            let size=0;
            const out=[],errors=[];
            const collect=chunks=>b=>{
              if((size+=b.length)>6144){stream.close();fail()}else chunks.push(b);
            };
            stream.stderr.on('data',collect(errors));
            stream.on('error',fail).on('data',collect(out)).on('close',code=>{
              if(!Number.isInteger(code))return fail();
              ok(JSON.stringify({code,stdout:Buffer.concat(out).toString(),stderr:Buffer.concat(errors).toString()}));
            });
            stream.end();
          });
        }).then(result=>{
          last={...last,state:'finished',code:JSON.parse(result).code};
          return result;
        });
      } finally {
        if(submitted&&last.state==='running')last={...last,state:'unknown'};
        busy=false;
      }
    }});
  }
  return {id,kind:'ssh',title,actions,lock:'ssh:'+id,
    // Only the trusted workstation can resolve an uncertain dispatch, never a wire argument.
    reconcile(request,outcome) {
      if(busy||last.state!=='unknown'||request!==last.request||!['finished','failed','not-run'].includes(outcome))return false;
      last={...last,state:outcome};
      return true;
    }};
}
module.exports={ssh};
