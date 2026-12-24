'use strict';
// Dedicated authenticated MCP profile. A catalog entry is a closed-over operation,
// never a host path, executable, URL or window handle supplied by a client.
const {randomUUID} = require('node:crypto');
const {createBridge, listener} = require('../harness-workstation.cjs');
const kinds = {
  ssh:'SSH 文件与任务', ptc:'程序化工具调用', document:'Office 文档',
  browser:'浏览器操作', desktop:'窗口操作'
};
const validId = id => typeof id==='string' && /^[a-zA-Z][a-zA-Z0-9_-]{0,47}$/.test(id);
const exact = (obj,keys) => obj && typeof obj==='object' && !Array.isArray(obj) &&
  Object.keys(obj).length===keys.length && keys.every(k=>Object.hasOwn(obj,k));
const schema = {type:'object',properties:{operation:{type:'string'},value:{type:'string',maxLength:4096}},
  additionalProperties:false,required:['operation']};
const catalog = 'operator_catalog';
const publicTool = kind => 'operator_'+kind;

function createOperators(registrations,{idleMs=120000,timeoutMs=15000}={}) {
  const sessions=new Map(), entries=new Map(), providers=new Set(), locks=new Set(), resources=new Set();
  const tools=[{name:catalog,description:'列出已授权操作与输入要求',inputSchema:{type:'object',properties:{offset:{type:'integer',minimum:0}},additionalProperties:false}}];
  let closed=false;
  for(const resource of registrations) {
    const {kind,id,title,actions}=resource;
    if(!Object.hasOwn(kinds,kind)||!validId(id)||resources.has(id)||!actions?.length||
      typeof title!=='string'||!title.trim()||title.length>64)throw Error('Invalid resource');
    resources.add(id);
    providers.add(resource);
    const name=publicTool(kind);
    if(!tools.some(t=>t.name===name))tools.push({name,description:kinds[kind]+'，先查询 operator_catalog',inputSchema:schema});
    for(const action of actions) {
      const operation=id+'.'+action.id;
      if(!validId(action.id)||entries.has(operation)||typeof action.run!=='function'||
        !action.title||action.title.length>100||typeof action.title!=='string')throw Error('Invalid operation');
      const row={tool:name,operation,title:action.title,resource:title,field:action.field||'',example:action.example||''};
      if(typeof row.field!=='string'||row.field.length>180||typeof row.example!=='string'||row.example.length>500)
        throw Error('Invalid catalog input');
      entries.set(operation,{row,run:action.run,lock:resource.lock,dispose:resource.dispose});
    }
  }
  const rows=[...entries.values()].map(e=>e.row);
  if(!entries.size||entries.size>48||rows.some(row=>JSON.stringify(row).length>1500))throw Error('Catalog size limit');

  function release(session) {
    if(!sessions.delete(session.id))return;
    session.controller?.abort();
    for(const provider of providers)Promise.resolve().then(()=>provider.dispose?.(session.id)).catch(()=>{});
  }
  function sweep() {
    for(const s of sessions.values())if(!s.controller&&Date.now()-s.last>=idleMs)release(s);
  }
  const timer=setInterval(sweep,Math.min(5000,idleMs));
  timer.unref();
  async function invoke(session,params,res) {
    if(!exact(params,['name','arguments'])||session.controller)throw Error('Invalid call');
    const args=params.arguments;
    if(params.name===catalog){
      if(!exact(args,[])&&!exact(args,['offset']))throw Error('Invalid catalog arguments');
      const offset=Object.hasOwn(args,'offset')?args.offset:0;
      if(!Number.isInteger(offset)||offset<0||offset>=rows.length)throw Error('Invalid offset');
      const items=[];
      let next=offset;
      while(next<rows.length&&JSON.stringify([...items,rows[next]]).length<=1600)items.push(rows[next++]);
      return JSON.stringify({items,next:next===rows.length?0:next});
    }
    const entry=entries.get(args?.operation);
    if(!entry||entry.row.tool!==params.name||!exact(args,entry.row.field?['operation','value']:['operation'])||
      (entry.row.field && (typeof args.value!=='string'||!args.value.trim()||args.value.length>4096||args.value.includes('\0'))))
      throw Error('Unknown operation or input');
    if(entry.lock&&locks.has(entry.lock))return '资源正由其他请求使用，本次未执行。请稍后重新确认。';
    const controller=new AbortController(),signal=controller.signal;
    session.activeId=session.serial;
    session.controller=controller;
    if(entry.lock)locks.add(entry.lock);
    const abort=()=>controller.abort();
    const deadline=setTimeout(abort,timeoutMs);
    res.once('close',abort);
    try {
      if(res.destroyed)abort();
      signal.throwIfAborted();
      const text=await entry.run({session:session.id,value:args.value,signal});
      signal.throwIfAborted();
      if(typeof text!=='string')throw Error('Invalid response');
      return text.length>7000?text.slice(0,6970)+'\n…已截断':text;
    } finally {
      clearTimeout(deadline);
      res.off('close',abort);
      if(entry.lock)locks.delete(entry.lock);
      session.controller=undefined;
      session.activeId=undefined;
      session.last=Date.now();
      if(signal.aborted)release(session);
    }
  }

  async function handle(frame,req,res) {
    const id=frame.id,method=frame.method;
    const send=(result,error)=>{
      if(res.destroyed)return;
      res.writeHead(200,{'Content-Type':'application/json','Cache-Control':'no-store'});
      res.end(JSON.stringify({jsonrpc:'2.0',id,result,error}));
    };
    const fail=(code,message)=>send(undefined,{code,message});
    sweep();
    if(closed)return fail(-32001,'Unavailable');
    if(method==='initialize'&&Number.isSafeInteger(id)) {
      if(sessions.size>=24)return fail(-32001,'Too many sessions');
      const key=randomUUID();
      sessions.set(key,{id:key,last:Date.now(),ready:false,serial:id});
      res.setHeader('Mcp-Session-Id',key);
      return send({protocolVersion:'2025-06-18',capabilities:{tools:{}},serverInfo:{name:'hcompass-operators',version:'1.0.0'}});
    }
    const s=sessions.get(req.headers['mcp-session-id']);
    if(!s)return fail(-32002,'Reconnect required');
    if(method==='notifications/initialized'&&id===undefined&&!s.ready) {
      s.ready=true;
      res.writeHead(202);res.end();return;
    }
    if(method==='notifications/cancelled'&&s.ready&&id===undefined){
      const target=frame.params?.requestId;
      if(Number.isSafeInteger(target)){
        if(target===s.activeId)s.controller?.abort();
        // The cancellation can arrive first on another HTTP connection.
        else if(!s.controller&&target===s.serial+1)release(s);
      }
      res.writeHead(202);res.end();return;
    }
    if(!s.ready||!Number.isSafeInteger(id)||id<=s.serial)return fail(-32600,'Invalid or repeated request');
    s.serial=id;s.last=Date.now();
    if(method==='tools/list')return send({tools});
    if(method!=='tools/call')return fail(-32601,'Unknown method');
    try {
      const text=await invoke(s,frame.params,res);
      send({content:[{type:'text',text}]});
    } catch {
      send({isError:true,content:[{type:'text',text:'操作未完成，请核对资源状态后再决定是否重试。'}]});
    }
  }

  return {handle,close(){
    if(closed)return;
    closed=true;clearInterval(timer);
    for(const s of sessions.values())release(s);
  }};
}

function operatorServer({resources,token,tls,limits}) {
  const operators=createOperators(resources,limits);
  try {
    const server=createBridge({token,tls,operators});
    const close=server.close.bind(server);
    server.close=callback=>{operators.close();return close(callback)};
    return server;
  } catch(e){operators.close();throw e;}
}
function start(resources,env=process.env) {
  const {address,tls}=listener(env);
  const port=Number(env.HCOMPASS_OPERATOR_PORT||17842);
  const server=operatorServer({resources,tls,token:env.HCOMPASS_MCP_TOKEN});
  server.listen(port,address,()=>console.log('Operators '+(tls?'https':'http')+'://'+address+':'+port+'/mcp'));
  return server;
}

module.exports={createOperators,operatorServer,start};
