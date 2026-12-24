'use strict';
const { EventEmitter } = require('node:events');
const net = require('node:net');
const { channel, validId, object, fault, localPath } = require('./transport.cjs');

class AgentClient extends EventEmitter {
  // A local endpoint identifies one live host. Never connect to an arbitrary URL or TCP address.
  static async connect(endpoint,options) {
    const match=/^hcompass:([a-f0-9]{32}):([a-f0-9]{64})$/.exec(endpoint);
    if(!match)throw Error('Invalid local endpoint');
    const socket=net.createConnection(localPath(match[1]));
    const client=new AgentClient(socket,socket,options);
    client.socket=socket;
    try { await client.initialize(match[2]); return client; }
    catch(error){ client.close();throw error; }
  }

  constructor(input,output,{approve=async()=>false}={}) {
    super();
    this.seq=0;
    this.hello=undefined;
    this.pending=new Map();
    this.closed=false;
    this.pipe=channel(input,output,async frame=>{
      if(!object(frame)||frame.jsonrpc!=='2.0')return;
      if(frame.method==='session/request_permission'&&validId(frame.id)) {
        let allow=false;
        try {allow=(await approve(frame.params))===true;}catch{}
        this.pipe.send({id:frame.id,result:{outcome:{outcome:'selected',optionId:allow?'allow-once':'reject-once'}}});
      }else if(frame.method==='session/update')this.emit('update',frame.params);
      else if(frame.method==='_hcompass/event')this.emit('event',frame.params);
      else if(!frame.method && this.pending.has(frame.id)) {
        const job=this.pending.get(frame.id);
        clearTimeout(job.timer);this.pending.delete(frame.id);
        if(frame.error)job.reject(fault(frame.error.code,frame.error.message));
        else job.resolve(frame.result);
      }
    },()=>{
      this.closed=true;
      this.socket?.destroy();
      for(const p of this.pending.values()){clearTimeout(p.timer);p.reject(new Error('Disconnected'));}
      this.pending.clear();
      this.emit('close');
    });
  }
  request(method,params,timeoutMs=150000) {
    if(this.closed || this.pending.size>=64)return Promise.reject(new Error('Unavailable'));
    const id=++this.seq;
    return new Promise((resolve,reject)=>{
      const timer=setTimeout(()=>{
        this.pending.delete(id);
        if(method==='session/prompt')this.cancel(params.sessionId);
        reject(new Error('Timeout'));
      },timeoutMs);
      this.pending.set(id,{resolve,reject,timer});
      this.pipe.send({id,method,params});
    });
  }
  async initialize(key){
    const result=await this.request('initialize',{protocolVersion:1,clientCapabilities:{},
      _meta:{hcompass:{version:1,key}}},10000);
    if(result.protocolVersion!==1)throw Error('Unsupported ACP version');
    this.hello=result;
    return result;
  }
  load(sessionId,cwd=process.cwd()){
    return this.request('session/load',{sessionId,cwd,mcpServers:[]});
  }
  claim(sessionId){return this.request('_hcompass/claim',{sessionId});}
  // Read the historical window and subscribe in one server turn. Buffer concurrent live
  // frames until replay reaches the captured boundary. A cursor belongs to one session.
  async follow(sessionId,after,receive){
    let cursor=after,ready=false;
    const buffered=[];
    const deliver=event=>{
      if(event.seq<=cursor)return;
      if(event.seq!==cursor+1)throw Error('Event gap');
      receive(event);
      cursor=event.seq;
    };
    const live=p=>{
      if(p.sessionId!==sessionId)return;
      if(ready)deliver(p.event);
      else buffered.push(p.event);
    };
    this.on('event',live);
    const stop=()=>this.off('event',live);
    try {
      const {head}=await this.request('_hcompass/subscribe',{sessionId,enabled:true,after});
      if(!Number.isSafeInteger(head)||!Number.isSafeInteger(after)||after<0||after>head)throw Error('Invalid stream cursor');
      while(cursor<head){
        const page=await this.events(sessionId,cursor);
        if(!page.events.length||page.next<=cursor)throw Error('Incomplete replay');
        for(const event of page.events)deliver(event);
      }
      for(const event of buffered)deliver(event);
      buffered.length=0;
      ready=true;
      return stop;
    }catch(error){stop();throw error;}
  }
  async create(cwd=process.cwd()){return (await this.request('session/new',{cwd,mcpServers:[]})).sessionId;}
  subscribe(sessionId,enabled=true){return this.request('_hcompass/subscribe',{sessionId,enabled});}
  events(sessionId,after=0){return this.request('_hcompass/events',{sessionId,after});}
  status(sessionId){return this.request('_hcompass/status',{sessionId});}
  prompt(sessionId,text){return this.request('session/prompt',{sessionId,prompt:[{type:'text',text}]});}
  cancel(sessionId){this.pipe.send({method:'session/cancel',params:{sessionId}});}
  close(){this.pipe.close();}
}

module.exports={AgentClient};
