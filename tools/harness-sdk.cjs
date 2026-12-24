'use strict';
// Local transport only. Clients cannot inject providers, commands, paths to load, or plug-ins.
const { randomUUID, randomBytes } = require('node:crypto');
const { once } = require('node:events');
const net = require('node:net');
const path = require('node:path');
const { AgentHost } = require('./harness-runtime.cjs');
const { AgentClient } = require('./harness-client');
const { channel, validId, object, fault, localPath } = require('./harness-client/transport.cjs');

function directory(p) {
  if(typeof p.cwd!=='string'||p.cwd.length>2048||p.cwd.includes('\0')||
    !(path.posix.isAbsolute(p.cwd)||path.win32.isAbsolute(p.cwd))||!Array.isArray(p.mcpServers)||p.mcpServers.length)
    throw fault(-32602,'Expected absolute cwd and empty mcpServers');
  return p.cwd;
}

function replay(event) {
  if(event.kind==='user.accepted'||event.kind==='assistant.completed') {
    return {sessionUpdate:event.kind==='user.accepted'?'user_message_chunk':'agent_message_chunk',
      content:{type:'text',text:event.text}};
  }
  if(!event.operation || !['tool.requested','tool.finished','approval.resolved'].includes(event.kind))return;
  const toolCallId=event.turn+'-'+JSON.parse(event.operation)[2];
  if(event.kind==='tool.requested')return {sessionUpdate:'tool_call',toolCallId,title:event.text,kind:'other',status:'pending'};
  if(event.kind==='tool.finished'||event.text==='denied')
    return {sessionUpdate:'tool_call_update',toolCallId,status:event.text==='ok'?'completed':'failed'};
}

async function createHub({provider,plugins=[],configure,permitted=()=>false},key) {
  if(typeof provider?.stream!=='function')throw new TypeError('Provider required');
  const sessions=new Map(),peers=new Set();
  let closed=false;
  const review=(ticket,signal)=>new Promise(resolve=>{
    const id=randomUUID(),sessionId=ticket.session.session;
    const entry=sessions.get(sessionId),owner=entry?.owner;
    if(!owner||owner.closed||signal.isCancelled())return resolve({allow:false});
    const toolCall={toolCallId:ticket.turn+'-'+ticket.callId,title:ticket.tool+' · '+ticket.target,
      kind:'other',status:'pending',rawInput:JSON.parse(ticket.input)};
    let off=()=>{};
    const decide=allow=>{
      if(!owner.approvals.delete(id))return;
      off();clearTimeout(timer);
      resolve({allow:allow===true&&!closed&&!owner.closed&&owner===entry.owner&&!signal.isCancelled()&&Date.now()<ticket.expiresAt});
    };
    const timer=setTimeout(()=>decide(false),Math.max(0,ticket.expiresAt-Date.now()));
    owner.approvals.set(id,decide);
    off=signal.onCancel(()=>decide(false));
    if(!owner.approvals.has(id))return;
    owner.update(sessionId,{sessionUpdate:'tool_call',...toolCall});
    owner.send({id,method:'session/request_permission',params:{sessionId,toolCall,options:[
      {optionId:'allow-once',name:'仅允许本次',kind:'allow_once'},
      {optionId:'reject-once',name:'拒绝',kind:'reject_once'}
    ]}});
  });
  const host=await AgentHost.open({provider,plugins,policy:{permitted,review}});
  const head=entry=>host.runtime.snapshot(entry.scope).seq;
  function attach(input,output,disconnected=()=>{}){
    if(closed)throw Error('Closed');
    const peer={closed:false,approvals:new Map(),loaded:new Set(),subscribed:new Set(),
      send:frame=>pipe.send(frame),update:(sessionId,update)=>pipe.send({method:'session/update',params:{sessionId,update}})};
    const pending=new Set();
    let initialized=false;
    async function handle(method,p) {
      if(!object(p))throw fault(-32602,'Invalid params');
      if(method==='initialize') {
        if(initialized||p.protocolVersion!==1)throw fault(-32602,'Unsupported ACP version');
        const opts=p._meta?.hcompass;
        if(key&&opts?.key!==key)throw fault(-32003,'Host credential required');
        if(opts?.version!==undefined&&opts.version!==1)throw fault(-32602,'Unsupported extension version');
        initialized=true;
        return {protocolVersion:1,agentCapabilities:{loadSession:true,
          promptCapabilities:{image:false,audio:false,embeddedContext:false}},
          agentInfo:{name:'hcompass-harness',version:'1.1.0'},authMethods:[],
          _meta:{hcompass:{version:1,events:true,cursor:true,exclusiveControl:true,shared:!!key,
            terminal:false,files:false,externalMcp:false,history:'host-lifetime'}}};
      }
      if(!initialized)throw fault(-32002,'Initialize first');
      if(method==='session/new'){
        const cwd=directory(p);
        if(sessions.size>=32)throw fault(-32004,'Session limit');
        const sessionId=randomUUID(),scope={account:'local',workspace:'stdio',session:sessionId};
        const session=host.session(scope);
        try {configure?.(session);}catch{host.detach(scope);throw fault(-32603,'Session unavailable');}
        sessions.set(sessionId,{scope,cwd,owner:peer});
        peer.loaded.add(sessionId);
        return {sessionId};
      }
      if(!['session/load','session/prompt','session/cancel','_hcompass/claim','_hcompass/events',
        '_hcompass/subscribe','_hcompass/status'].includes(method))throw fault(-32601,'Method not found');
      const sessionId=p.sessionId,entry=sessions.get(sessionId);
      if(!entry)throw fault(-32602,'Unknown session');
      if(method==='session/load'){
        if(directory(p)!==entry.cwd)throw fault(-32602,'Workspace mismatch');
        if(!entry.owner)entry.owner=peer;
        peer.loaded.add(sessionId);
        for(const event of host.runtime.readAfter(entry.scope)){
          if(peer.closed)break;
          const update=replay(event);
          if(update)peer.update(sessionId,update);
        }
        return {_meta:{hcompass:{control:entry.owner===peer,head:head(entry)}}};
      }
      if(!peer.loaded.has(sessionId))throw fault(-32003,'Load session first');
      if(method==='_hcompass/claim'){
        if(entry.owner&&entry.owner!==peer)throw fault(-32003,'Another client controls this session');
        entry.owner=peer;
        return {control:true};
      }
      if(method==='_hcompass/status')return {busy:!!entry.active,turn:entry.turn,seq:head(entry),control:entry.owner===peer};
      if(method==='_hcompass/subscribe'||method==='_hcompass/events'){
        const after=p.after??0,seq=head(entry);
        if(!Number.isSafeInteger(after)||after<0||after>seq)throw fault(-32602,'Invalid cursor');
        if(method==='_hcompass/subscribe'){
          if(p.enabled===false)peer.subscribed.delete(sessionId);
          else peer.subscribed.add(sessionId);
          return {head:seq};
        }
        const events=[];
        let bytes=0;
        for(const fact of host.runtime.readAfter(entry.scope,after)){
          events.push(fact);
          bytes+=Buffer.byteLength(JSON.stringify(fact));
          if(events.length>=100||bytes>96000)break;
        }
        return {events,next:events.at(-1)?.seq??after,head:seq};
      }
      if(entry.owner!==peer)throw fault(-32003,'Read-only session');
      if(method==='session/cancel'){entry.active?.cancel();return {};}
      if(entry.active)throw fault(-32001,'Session busy');
      if(!Array.isArray(p.prompt)||!p.prompt.length||p.prompt.length>32||
        !p.prompt.every(block=>block?.type==='text'&&typeof block.text==='string'))throw fault(-32602,'Text blocks only');
      const text=p.prompt.map(b=>b.text).join('\n');
      if(!text.trim()||text.length>32000)throw fault(-32602,'Invalid prompt');
      const turn=randomUUID(),task=host.task(entry.scope,turn);
      entry.active=task;entry.turn=turn;
      let streamed=false;
      const delta=chunk=>peer.update(sessionId,{sessionUpdate:'agent_message_chunk',content:{type:'text',text:chunk}});
      const off=task.observe({
        delta:(_,chunk)=>{streamed=true;delta(chunk);},
        fact:event=>{
          for(const other of peers)if(other.subscribed.has(sessionId))
            other.send({method:'_hcompass/event',params:{sessionId,event}});
          if(event.kind==='assistant.completed'&&!streamed)delta(event.text);
          if(event.kind==='tool.finished'||(event.kind==='approval.resolved'&&event.text==='denied'))
            peer.update(sessionId,replay(event));
        }
      });
      try {
        const result=await task.run(text);
        const reason={completed:'end_turn',cancelled:'cancelled',budget:'max_turn_requests'}[result.status];
        if(!reason)throw fault(-32603,'Turn failed');
        return {stopReason:reason};
      }finally{off();entry.active=undefined;}
    }

    async function receive(m) {
      const fail=(id,code,message)=>pipe.send({id,error:{code,message}});
      if(!m)return fail(null,-32700,'Parse error');
      if(!object(m)||m.jsonrpc!=='2.0')return fail(null,-32600,'Invalid request');
      if(!('method' in m)&&validId(m.id)){
        const outcome=m.result?.outcome;
        peer.approvals.get(m.id)?.(!m.error&&outcome?.outcome==='selected'&&outcome.optionId==='allow-once');
        return;
      }
      if(typeof m.method!=='string')return fail(null,-32600,'Invalid request');
      if(!('id' in m)){
        if(initialized&&m.method==='session/cancel'){
          const entry=sessions.get(m.params?.sessionId);
          if(entry?.owner===peer)entry.active?.cancel();
        }
        return;
      }
      if(!validId(m.id)||pending.has(m.id)||pending.size>=64)return fail(null,-32600,'Invalid request id');
      pending.add(m.id);
      try {pipe.send({id:m.id,result:await handle(m.method,m.params??{})});}
      catch(e) {if(Number.isInteger(e.code)&&e.code<=-32000&&e.code>=-32700)fail(m.id,e.code,e.message);
        else fail(m.id,-32603,'Request failed');}
      finally {pending.delete(m.id);}
    }
    const pipe=channel(input,output,receive,()=>{
      peer.closed=true;peers.delete(peer);
      for(const entry of sessions.values())if(entry.owner===peer){
        entry.owner=undefined;
        entry.active?.cancel();
      }
      for(const decide of peer.approvals.values())decide(false);
      disconnected();
    });
    peer.close=pipe.close;
    peers.add(peer);
    return peer;
  }
  async function close(){
    if(closed)return;
    closed=true;
    for(const peer of peers)peer.close();
    await host.close();sessions.clear();
  }
  return {attach,close};
}

async function serve(options) {
  const hub=await createHub(options);
  let finish;
  const done=new Promise(resolve=>finish=resolve);
  const peer=hub.attach(options.input??process.stdin,options.output??process.stdout,()=>hub.close().finally(finish));
  return {close:peer.close,done};
}

async function listenLocal(options) {
  const id=randomBytes(16).toString('hex'),key=randomBytes(32).toString('hex');
  const hub=await createHub(options,key);
  const server=net.createServer(socket=>{
    hub.attach(socket,socket,()=>socket.destroy());
  });
  server.maxConnections=16;
  try{
    server.listen(localPath(id));
    await once(server,'listening');
  }catch(error){await hub.close();throw error;}
  return {endpoint:'hcompass:'+id+':'+key,async close(){
    const stopped=new Promise(resolve=>server.close(resolve));
    await hub.close();
    await stopped;
  }};
}

module.exports={serve,listenLocal,AgentClient};
if(require.main===module) {
  // 离线冒烟。生产宿主从受信启动代码调用 serve({provider,...})。
  const provider={async stream(req,delta,signal) {
    const last=req.messages.at(-1);
    if(last.role==='user' && last.content==='查看后台任务')return {text:'',calls:[{id:'jobs',name:'job_list',arguments:'{}'}]};
    const text='本地演示 · '+last.content;
    for(let i=0;i<text.length;i+=4){
      if(signal.isCancelled())throw new Error('Cancelled');
      delta(text.slice(i,i+4));
      await new Promise(r=>setTimeout(r,12));
    }
    return {text,calls:[]};
  }};
  const options={provider,configure:s=>s.grant(['jobs'],[]),permitted:t=>t.plugin==='harness-agent'&&t.tool==='job_list'};
  if(process.argv[2]==='--local') {
    listenLocal(options).then(server=>{
      // This one-time display contains a secret. Do not log it or put it on the command line.
      process.stdout.write(server.endpoint+'\n');
      process.once('SIGINT',()=>server.close());
    }).catch(()=>{process.exitCode=1;});
  }else serve(options).catch(()=>{process.exitCode=1;});
}
