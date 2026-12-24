'use strict';
const {spawn}=require('node:child_process');
const path=require('node:path');
const engine=path.join(process.env.SystemRoot||'C:\\Windows','System32','WindowsPowerShell','v1.0','powershell.exe');
function ui(params,signal) {
  signal.throwIfAborted();
  if(process.platform!=='win32')throw Error('Windows UI Automation required');
  return new Promise((resolve,reject)=>{
    const child=spawn(engine,['-NoLogo','-NoProfile','-NonInteractive','-STA','-File',path.join(__dirname,'window.ps1')],
      {windowsHide:true,stdio:['pipe','pipe','pipe'],signal,timeout:6500});
    let text='';
    child.stdout.setEncoding('utf8');
    child.stdout.on('data',v=>{text+=v;if(text.length>12000)child.kill()});
    child.stderr.resume();
    child.stdin.on('error',()=>{});
    child.on('error',reject);
    child.on('close',code=>{
      if(code!==0||signal.aborted)return reject(Error('Window unavailable'));
      try{resolve(JSON.parse(text))}catch{reject(Error('Invalid window response'))}
    });
    child.stdin.end(JSON.stringify(params));
  });
}

// bindWindow is called by the workstation owner, never by a wire request.
async function bindWindow({id,title,pid,caption,controls}) {
  if(!Number.isSafeInteger(pid)||pid<=0||!caption||!Object.keys(controls).length)throw Error('Window identity required');
  const allowed=Object.entries(controls).map(([key,c])=>{
    if(!c.automationId||!c.label||!['read','set','invoke'].includes(c.mode))throw Error('Invalid named control');
    return {key,automationId:c.automationId,mode:c.mode,label:c.label};
  });
  const identity=await ui({pid,caption,op:'bind'},new AbortController().signal);
  let state='active',active;
  const history=[];
  function record(operation,result) {
    history.push({time:Date.now(),operation,result});
    if(history.length>100)history.shift();
  }
  function pause(final=false){
    if(state==='revoked')return;
    state=final?'revoked':'manual';
    active?.abort();
    record('access',state);
  }
  async function resume(){
    if(active||state!=='manual')return false;
    const controller=new AbortController();
    active=controller;
    try {
      await ui({pid,caption,identity,op:'inspect',allowed},controller.signal);
      if(controller.signal.aborted||state!=='manual')return false;
      state='active';record('access',state);
      return true;
    } catch {record('access','denied');return false}
    finally {active=undefined}
  }
  const run=(op,control)=>async({value,signal})=>{
    if(value?.length>500)throw Error('Text too long');
    const action=control?.key??op;
    if(state!=='active'||active){record(action,'denied');throw Error('Window paused')}
    const controller=new AbortController();
    active=controller;
    const stop=AbortSignal.any([controller.signal,signal]);
    try {
      const result=await ui({pid,caption,identity,op,control,value,allowed},stop);
      stop.throwIfAborted();
      record(action,'completed');
      return result.text;
    } catch(e) {
      record(action,'interrupted');
      if(state==='active')pause();
      throw e;
    } finally {active=undefined}
  };
  const actions=[{id:'inspect',title:'查看授权窗口',run:run('inspect')}];
  for(const c of allowed)actions.push({id:c.key,title:c.label,field:c.mode==='set'?'输入内容（限公开文本）':'',run:run(c.mode,c)});
  return {kind:'desktop',id,title,actions,lock:'desktop:'+identity.hwnd,
    takeover:()=>pause(),resume,stop:()=>pause(true),audit:()=>history.map(row=>({...row}))};
}
module.exports={bindWindow};
