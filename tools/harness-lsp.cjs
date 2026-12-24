'use strict';
// Operator-supplied allowlist only. LSP URIs are lookup keys, never filesystem input.
const fs=require('node:fs');
const path=require('node:path');
const {pathToFileURL}=require('node:url');
const {isUtf8}=require('node:buffer');
const {workspaceFiles,digest}=require('./workstation-files.cjs');
const {languageProvider}=require('./workstation-language.cjs');
const error=(code,message)=>Object.assign(Error(message),{code});
const invalid=()=>error(-32602,'Invalid document or position');
const changed=()=>error(-32801,'Content changed');
const methods=new Map([
  ['textDocument/diagnostic','diagnostics'],['textDocument/definition','definition'],
  ['textDocument/hover','hover'],['textDocument/references','references'],['textDocument/rename','rename']
]);
const MAX=1024*1024;

function serveLanguage(config,input=process.stdin,output=process.stdout){
  if(!path.isAbsolute(config.root)||!Array.isArray(config.files)||!config.files.length||
    !config.files.every(name=>/\.(ts|ets)$/.test(name)))throw invalid();
  const root=fs.realpathSync(config.root),scope=workspaceFiles(root,config.files);
  const uris=new Map(config.files.map(name=>[name,pathToFileURL(path.join(root,name)).href]));
  const names=new Map([...uris].map(([name,uri])=>[uri,name]));
  const uriKey=uri=>{
    if(typeof uri!=='string'||uri.length>4096)return;
    try{return names.get(new URL(uri.replace(/^file:\/\/\/([a-z])(?:%3A|:)/i,(_,drive)=>
      'file:///'+drive.toUpperCase()+':')).href);}catch{return;}
  };
  function snapshot(){
    const files=JSON.parse(scope.browse({}));
    return {files,revision:digest(JSON.stringify([root,files]))};
  }
  let service;
  try{if(config.typescript)service=languageProvider(config.typescript,root,snapshot,true);}catch{}
  const buffers=new Map(),pending=new Map();
  let data=Buffer.alloc(0),epoch=0,started=false,shutdown=false,closed=false,canRename=false;
  let queue=Promise.resolve();
  function send(frame){
    if(closed)return;
    const body=JSON.stringify({jsonrpc:'2.0',...frame});
    output.write('Content-Length: '+Buffer.byteLength(body)+'\r\n\r\n'+body);
  }
  const fail=(id,code,message)=>send({id,error:{code,message}});
  function sync(method,params){
    const doc=params.textDocument,name=uriKey(doc?.uri);
    if(!name)return;
    const prior=buffers.get(name);
    epoch++;
    if(method==='textDocument/didClose'){buffers.delete(name);return;}
    const opening=method==='textDocument/didOpen';
    const changes=params.contentChanges;
    const text=opening?doc.text:Array.isArray(changes)&&changes.length===1&&changes[0]&&
      !('range' in changes[0])?changes[0].text:undefined;
    if((opening?!!prior:!prior)||!Number.isSafeInteger(doc.version)||doc.version<0||
      (prior&&doc.version<=prior.version)||typeof text!=='string'||!text.isWellFormed()||
      Buffer.byteLength(text)>65536||text.includes('\0')){
      // Never answer from disk in place of an invalid or incomplete open buffer.
      buffers.set(name,{invalid:true,version:prior?.version??-1});
      return;
    }
    buffers.set(name,{version:doc.version,text});
  }
  function location(item){
    const start={line:item.line-1,character:item.column-1};
    const end={line:start.line,character:start.character+(item.length??1)};
    return {uri:uris.get(item.name),range:{start,end}};
  }
  function convert(action,result,params,version){
    if(action==='diagnostics')return {kind:'full',resultId:version,
      items:result.items.map(item=>({range:location(item).range,severity:1,source:'HCompass',
        code:item.code,message:item.label}))};
    if(action==='hover')return result.items.length?{contents:{kind:'plaintext',value:result.items[0].label}}:null;
    if(action!=='rename')return result.items.map(location);
    const grouped=new Map();
    for(const item of result.items){
      const {uri,range}=location(item);
      if(!grouped.has(uri))grouped.set(uri,{textDocument:{uri,version:buffers.get(item.name)?.version??null},edits:[]});
      grouped.get(uri).edits.push({range,newText:params.newName});
    }
    return {documentChanges:[...grouped.values()]};
  }
  function accept(frame){
    if(!frame||frame.jsonrpc!=='2.0'||typeof frame.method!=='string')return fail(null,-32600,'Invalid request');
    const {id,method}=frame,p=frame.params??{};
    if(id===undefined){
      if(method==='exit'){closed=true;input.destroy();return;}
      if(method==='$/cancelRequest'){
        const request=pending.get(p.id);
        if(request){request.cancelled=true;pending.delete(p.id);fail(p.id,-32800,'Request cancelled');}
      }else if(started&&!shutdown&&['textDocument/didOpen','textDocument/didChange','textDocument/didClose'].includes(method)){
        sync(method,p);
      }
      return;
    }
    if(typeof id!=='string'&&!Number.isSafeInteger(id)||pending.has(id)||shutdown)return fail(id,-32600,'Invalid request');
    if(method==='initialize'&&!started){
      started=true;
      canRename=!!service&&p.capabilities?.workspace?.workspaceEdit?.documentChanges===true;
      const capabilities=service?{positionEncoding:'utf-16',textDocumentSync:1,definitionProvider:true,
        referencesProvider:true,hoverProvider:true,renameProvider:canRename,
        diagnosticProvider:{interFileDependencies:true,workspaceDiagnostics:false}}:{textDocumentSync:0};
      send({id,result:{capabilities,serverInfo:{name:'HCompass snapshot language service',version:'0.1.0'}}});
      if(!service)send({method:'window/logMessage',params:{type:2,message:'Language service unavailable. Browse files read-only.'}});
      return;
    }
    if(!started)return fail(id,-32002,'Initialize first');
    if(method==='shutdown'){shutdown=true;epoch++;send({id,result:null});return;}
    const action=methods.get(method);
    if(!service||!action||(action==='rename'&&!canRename))return fail(id,-32601,'Method unavailable');
    const name=uriKey(p.textDocument?.uri),pos=p.position;
    if(!name||[...buffers.values()].some(buffer=>buffer.invalid)||
      (action!=='diagnostics'&&(!Number.isInteger(pos?.line)||!Number.isInteger(pos?.character)||
      pos.line<0||pos.character<0||pos.line>65536||pos.character>65536)))return fail(id,-32602,'Invalid document or position');
    if(pending.size>=16)return fail(id,-32001,'Busy');
    let revision;
    try{revision=snapshot().revision;}catch{return fail(id,-32801,'Project changed');}
    const generation=epoch,request={cancelled:false};
    pending.set(id,request);
    queue=queue.then(async()=>{
      try {
        if(request.cancelled||closed)return;
        if(epoch!==generation||snapshot().revision!==revision)throw changed();
        const query={action,name,revision};
        if(pos){query.line=pos.line+1;query.column=pos.character+1;}
        if(action==='rename')query.replacement=p.newName;
        if(action==='references')query.includeDeclaration=p.context?.includeDeclaration;
        const raw=await service(query,buffers);
        if(epoch!==generation||snapshot().revision!==revision)throw changed();
        if(request.cancelled||closed)return;
        const version=digest(JSON.stringify([name,revision,generation,buffers.get(name)?.version]));
        send({id,result:convert(action,JSON.parse(raw),p,version)});
      }catch{
        if(request.cancelled||closed)return;
        let stale=true;
        try{stale=epoch!==generation||snapshot().revision!==revision;}catch{}
        if(stale)fail(id,-32801,'Content changed');
        else fail(id,-32803,'Language query failed. Check position, symbol and compiler.');
      }finally{if(pending.get(id)===request)pending.delete(id);}
    });
  }
  input.on('data',chunk=>{
    data=Buffer.concat([data,chunk]);
    while(!closed){
      const at=data.indexOf('\r\n\r\n');
      if(at<0&&data.length<=8192)return;
      const header=data.subarray(0,Math.max(0,at)).toString('ascii');
      const lengths=[...header.matchAll(/^Content-Length:\s*(\d+)\s*$/gim)];
      const size=Number(lengths[0]?.[1]);
      if(at<0||at>8192||lengths.length!==1||!size||size>MAX){closed=true;input.destroy();return;}
      if(data.length<at+4+size)return;
      const frame=data.subarray(at+4,at+4+size);
      data=data.subarray(at+4+size);
      try{if(!isUtf8(frame))throw invalid();accept(JSON.parse(frame.toString()));}
      catch{fail(null,-32700,'Invalid JSON');}
    }
  });
  input.on('end',()=>{closed=true;});
}
module.exports={serveLanguage};
if(require.main===module){
  try{
    const file=process.argv[2];
    if(!file||!path.isAbsolute(file))throw invalid();
    serveLanguage(JSON.parse(fs.readFileSync(file,'utf8')));
  }catch{console.error('Expected absolute path to a trusted language profile');process.exitCode=1;}
}
