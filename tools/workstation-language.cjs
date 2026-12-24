// 语言服务只能看到本次授权快照和编译器自带的标准库。每次请求使用独立工作线程。
const fs=require('node:fs');
const path=require('node:path');
const {Worker,workerData,isMainThread,parentPort}=require('node:worker_threads');
const {digest,readText}=require('./workstation-files.cjs');

function check(value) { if(!value) throw Error('Invalid language request'); }
function languageProvider(modulePath,root,snapshot,lsp=false) {
  check(typeof modulePath==='string' && path.isAbsolute(modulePath));
  const compiler=fs.realpathSync(modulePath);
  check(path.basename(compiler)==='typescript.js' && fs.statSync(compiler).isFile());
  let busy=false;
  return async (query,buffers)=>{
    check(!busy);
    const before=snapshot();
    check(before.revision===query.revision);
    const sources=before.files.filter(f=>/\.(ts|ets)$/.test(f.name)).map(file=>{
      const text=readText(root,file.name);
      check(digest(text)===file.sha256);
      const overlay=lsp&&buffers?.get(file.name);
      return {name:file.name,text:overlay?overlay.text:text};
    });
    check(sources.length>0);
    busy=true;
    try {
      const worker=new Worker(__filename,{workerData:{compiler,sources,query,lsp},env:{},execArgv:[],
        resourceLimits:{maxOldGenerationSizeMb:256}});
      try {
        const result=await new Promise((resolve,reject)=>{
          const timer=setTimeout(()=>reject(Error('Language timeout')),9500);
          worker.once('exit',()=>{clearTimeout(timer);reject(Error('Language stopped'));});
          worker.once('error',reject);
          worker.once('message',resolve);
        });
        check(result && snapshot().revision===before.revision);
        return JSON.stringify(result);
      } finally {await worker.terminate();}
    } finally {busy=false;}
  };
}

const mainFile=file=>/(?:^|\/)src\/main\/ets\/.+\.(?:ts|ets)$/.test(file) && !/\.(?:test|d)\.(ets|ts)$/.test(file);

// Bind the exact matcher at the recorded stack position. Never execute project code.
function traceAssertion(ts,program,test,pos,files,add,result) {
  if(!/\/src\/(?:test|ohosTest)\//.test(test.fileName))return;
  let node=ts.getTokenAtPosition(test,pos);
  for(;node;node=node.parent){
    if(!ts.isCallExpression(node) || !ts.isPropertyAccessExpression(node.expression) ||
      !/^assert\w+$/.test(node.expression.name.text))continue;
    const expect=node.expression.expression;
    if(!ts.isCallExpression(expect) || !ts.isIdentifier(expect.expression) ||
      expect.expression.text!=='expect' || expect.arguments.length!==1)continue;
    const checker=program.getTypeChecker();
    const seen=new Set(),links=new Map();
    let budget=256,overflow=false;
    function follow(declaration,expr,depth) {
      if(seen.has(declaration))return;
      if(links.size>=6 || depth>=6){overflow=true;return;}
      seen.add(declaration);
      links.set(declaration,{start:declaration.getStart(test),end:declaration.end});
      visit(expr,depth+1);
    }
    function visit(call,depth) {
      if(--budget<0){overflow=true;return;}
      if(ts.isFunctionLike(call))return;
      if(ts.isIdentifier(call)){
        const dec=checker.getSymbolAtLocation(call)?.valueDeclaration;
        if(dec && ts.isVariableDeclaration(dec) && dec.getSourceFile()===test && ts.isIdentifier(dec.name) &&
          ts.isVariableDeclarationList(dec.parent) && (dec.parent.flags & ts.NodeFlags.Const) &&
          dec.initializer && !ts.isFunctionLike(dec.initializer) && dec.end<=call.getStart(test)){
          follow(dec.parent.declarations.length===1?dec.parent:dec,dec.initializer,depth);
        }
        return;
      }
      if(ts.isCallExpression(call)){
        const impl=checker.getResolvedSignature(call)?.declaration;
        const file=impl?.getSourceFile();
        if(impl?.body && !seen.has(impl) && file===test){
          const body=impl.body;
          const returned=ts.isBlock(body)?(body.statements.length===1 && ts.isReturnStatement(body.statements[0])?
            body.statements[0].expression:undefined):body;
          if(returned && ts.isFunctionDeclaration(impl))follow(impl,returned,depth);
        }else if(impl?.body && !seen.has(impl) && files.has(file.fileName) && mainFile(file.fileName)){
          seen.add(impl);
          const body=impl.body;
          const row=ts.isBlock(body)?body.statements.find(ts.isReturnStatement)??body.statements[0]:body;
          if(row){
            const owner=ts.isVariableDeclaration(impl.parent)?impl.parent.parent.parent:impl;
            const line=n=>file.getLineAndCharacterOfPosition(n).line+1;
            add(file.fileName,row.getStart(file),0,call.expression.getText(call.getSourceFile()),
              {first:line(owner.getStart(file)),last:line(impl.end)});
          }
        }
      }
      ts.forEachChild(call,child=>visit(child,depth));
    }
    visit(expect.arguments[0],0);
    if(overflow){result.items=[];result.total=0;return;}
    if(links.size)result.links=[...links.values()].sort((a,b)=>a.start-b.start);
    result.start=node.getStart(test);
    result.end=node.end;
    return;
  }
}

function analyze({compiler,sources,query,lsp}) {
  const ts=require(compiler);
  const {action,revision,name,line,column,replacement}=query;
  const prefix='/project/';
  const files=new Map(sources.map(f=>[prefix+f.name,f.text]));
  const target=prefix+name;
  const isEts=[...files.keys()].some(file=>file.endsWith('.ets'));
  check(!isEts || typeof ts.ScriptKind.ETS==='number');
  const result={revision,action,total:0,items:[],digest:''};
  const split=s=>s.split(/\r\n|\r|\n/);
  const mainOnly=action==='previewMain'||action==='previewMainBatch';
  const batch=action==='previewBatch'||action==='previewMainBatch';
  if(batch) {
    const changed=new Set();
    const used=new Set();
    check(Array.isArray(query.edits) && query.edits.length>=(mainOnly?1:2) && query.edits.length<=6);
    for(const edit of query.edits){
      const key=prefix+edit.name;
      const coordinate=JSON.stringify([key,edit.line]);
      check(files.has(key) && (!mainOnly || mainFile(edit.name)) && !used.has(coordinate));
      used.add(coordinate);
      const parts=files.get(key).split(/(\r\n|\r|\n)/);
      const at=(edit.line-1)*2;
      check(Number.isInteger(edit.line) && at>=0 && at<parts.length &&
        Number.isInteger(edit.column) && edit.column>0 && edit.column<=parts[at].length+1 &&
        typeof edit.replacement==='string' && edit.replacement.isWellFormed() && edit.replacement.length<=512 &&
        !/[\u0000-\u0008\u000a-\u001f\u2028-\u202e\u2066-\u2069]/.test(edit.replacement) &&
        edit.replacement!==parts[at]);
      parts[at]=edit.replacement;
      files.set(key,parts.join(''));
      changed.add(edit.name);
    }
    const hashes=[...changed].map(file=>{
      const text=files.get(prefix+file);
      check(Buffer.byteLength(text)<=65536);
      return [file,digest(text)];
    });
    result.digest=digest(JSON.stringify(hashes));
  } else if(action!=='diagnostics') {
    check(files.has(target));
    const text=files.get(target);
    const lines=split(text);
    check(line<=lines.length && column<=lines[line-1].length+1);
    if(action==='preview'||action==='previewMain') {
      if(action==='previewMain')check(mainFile(name));
      const parts=text.split(/(\r\n|\r|\n)/);
      check(replacement.isWellFormed() && replacement!==parts[2*line-2]);
      parts[2*line-2]=replacement;
      const next=parts.join('');
      check(Buffer.byteLength(next)<=65536);
      files.set(target,next);
      result.digest=digest(next);
    }
  }
  const options={strict:true,noEmit:true,skipLibCheck:true,types:[],allowNonTsExtensions:true,
    module:ts.ModuleKind.ESNext,moduleResolution:ts.ModuleResolutionKind.NodeJs,target:ts.ScriptTarget.ES2020};
  const libs=new Map();
  const libName=file=>/^\/lib\/lib(?:\.[a-zA-Z0-9._-]+)?\.d\.ts$/.test(file);
  function content(file) {
    if(files.has(file))return files.get(file);
    if(!libName(file))return undefined;
    if(!libs.has(file)){
      const full=path.join(path.dirname(compiler),path.posix.basename(file));
      libs.set(file,fs.existsSync(full)?fs.readFileSync(full,'utf8'):undefined);
    }
    return libs.get(file);
  }
  check(content('/lib/lib.es2020.d.ts'));
  const host={
    getCompilationSettings:()=>options,getScriptFileNames:()=>[...files.keys()],getScriptVersion:()=>'1',
    getScriptKind:file=>file.endsWith('.ets')?ts.ScriptKind.ETS:ts.ScriptKind.TS,
    getScriptSnapshot:file=>{const data=content(file);return data===undefined?undefined:ts.ScriptSnapshot.fromString(data);},
    getCurrentDirectory:()=>'/project',getDefaultLibFileName:()=>'/lib/lib.es2020.d.ts',
    fileExists:file=>content(file)!==undefined,readFile:content,readDirectory:()=>[],
    useCaseSensitiveFileNames:()=>true,getNewLine:()=>'\n'
  };
  const service=ts.createLanguageService(host);
  const source=file=>service.getProgram().getSourceFile(file);
  const clean=s=>s.replace(/[\u0000-\u001f\u007f\u202a-\u202e\u2066-\u2069]/g,' ').slice(0,132).toWellFormed();
  function add(file,pos,code,label,range) {
    if(!files.has(file))return;
    const point=source(file).getLineAndCharacterOfPosition(pos);
    result.total++;
    if(result.items.length<(lsp?4096:16))result.items.push({name:file.slice(prefix.length),line:point.line+1,
      column:point.character+1,code,label:clean(label),...range});
  }
  function rename(pos) {
    const next=query.replacement;
    function blocked(reason){
      if(lsp)throw Error('Rename unavailable');
      result.blocked=reason;
      result.items=[];result.total=0;
    }
    if(typeof next!=='string'||!/^[A-Za-z_$][A-Za-z0-9_$]{0,63}$/.test(next)||ts.stringToToken(next)!==undefined)
      return blocked('name');
    const info=service.getRenameInfo(target,pos,{allowRenameOfImportPath:false});
    if(!info.canRename||info.fileToRename)return blocked('symbol');
    const {start,length}=info.triggerSpan;
    const old=files.get(target).slice(start,start+length);
    if(pos<start||pos>=start+length||ts.stringToToken(old)!==undefined)return blocked('symbol');
    if(old===next)return blocked('name');
    if(!/^[A-Za-z_$][A-Za-z0-9_$]{0,63}$/.test(old))return blocked('symbol');
    // Reject aliases that need additional syntax, unlisted files and incomplete previews.
    const hits=service.findRenameLocations(target,pos,false,false,false);
    if(!hits?.length)return blocked('symbol');
    if(hits.length>(lsp?512:16))return blocked('limit');
    for(const hit of hits){
      const {fileName:file,textSpan:span}=hit;
      if(!files.has(file)||hit.prefixText||hit.suffixText||
        files.get(file).slice(span.start,span.start+span.length)!==old)return blocked('symbol');
      add(file,span.start,0,old+' → '+next,lsp?{length:span.length}:undefined);
    }
  }
  if(action==='diagnostics'||action==='preview'||mainOnly||batch){
    for(const file of files.keys()){
      if((mainOnly && !mainFile(file)) || (lsp && name && target!==file))continue;
      const problems=[...service.getSyntacticDiagnostics(file),...service.getSemanticDiagnostics(file)];
      for(const problem of problems){
        if(problem.category!==ts.DiagnosticCategory.Error || problem.start==null)continue;
        add(file,problem.start,problem.code,ts.flattenDiagnosticMessageText(problem.messageText,' '));
      }
    }
  } else {
    const pos=source(target).getPositionOfLineAndCharacter(line-1,column-1);
    if(action==='rename'){
      rename(pos);
    }else if(action==='trace'){
      traceAssertion(ts,service.getProgram(),source(target),pos,files,add,result);
    }else if(action==='hover'){
      const detail=service.getQuickInfoAtPosition(target,pos);
      if(detail)add(target,pos,0,ts.displayPartsToString(detail.displayParts)+' '+ts.displayPartsToString(detail.documentation));
    }else{
      const fn={definition:'getDefinitionAtPosition',references:'getReferencesAtPosition',
        implementation:'getImplementationAtPosition'}[action];
      for(const hit of service[fn](target,pos)??[]){
        if(lsp && action==='references' && query.includeDeclaration===false && hit.isDefinition)continue;
        add(hit.fileName,hit.textSpan.start,0,'',lsp?{length:hit.textSpan.length}:undefined);
      }
    }
  }
  if(lsp)check(result.total===result.items.length && JSON.stringify(result).length<=256*1024);
  else if(action==='rename')check(JSON.stringify(result).length<=7000);
  else while(JSON.stringify(result).length>7000)result.items.pop();
  return result;
}

module.exports={languageProvider};
if(!isMainThread && workerData?.compiler && workerData?.query)parentPort.postMessage(analyze(workerData));
