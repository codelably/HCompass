'use strict';
const vscode=require('vscode');
const {AgentClient}=require('@codelably/harness-client');

function activate(context){
  const out=vscode.window.createOutputChannel('HCompass Harness');
  let client,endpoint='',session='',folder='',cursor=0,stop,picker,busy=false,control=false;
  const updates=[];
  const cwd=()=>{
    const root=vscode.workspace.workspaceFolders?.[0]?.uri;
    if(!vscode.workspace.isTrusted||root?.scheme!=='file')throw Error('请先打开受信任的本机文件夹。');
    return root.fsPath;
  };
  function disconnect(){
    picker?.hide();
    stop?.();stop=undefined;
    const old=client;client=undefined;control=false;old?.close();
  }
  context.subscriptions.push(out,{dispose:disconnect});
  function approve({sessionId,toolCall}){
    if(sessionId!==session||!control||picker)return false;
    return new Promise(resolve=>{
      const pick=picker=vscode.window.createQuickPick();
      pick.title='HCompass Harness · '+toolCall.title;
      pick.placeholder='核对本次操作，按 Esc 拒绝';
      pick.ignoreFocusOut=true;
      const detail=JSON.stringify(toolCall.rawInput);
      out.appendLine('\n待审批 · '+toolCall.title);
      pick.items=[{label:'拒绝',detail},{label:'仅允许本次',detail}];
      let allowed=false;
      pick.onDidAccept(()=>{allowed=pick.activeItems[0]===pick.items[1];pick.hide();});
      pick.onDidHide(()=>{
        if(picker===pick)picker=undefined;
        pick.dispose();
        resolve(allowed);
      });
      pick.show();
    });
  }
  function render({sessionId,update}){
    if(sessionId!==session)return;
    if(updates.at(-1)!==update.sessionUpdate)updates.push(update.sessionUpdate);
    if(update.sessionUpdate==='user_message_chunk')out.appendLine('\n你 · '+update.content.text);
    else if(update.sessionUpdate==='agent_message_chunk')out.append(update.content.text);
    else if(update.sessionUpdate==='tool_call_update')out.appendLine('工具 · '+update.status);
  }
  async function connect(address){
    cwd();
    if(!address)return;
    disconnect();
    const peer=await AgentClient.connect(address,{approve});
    if(!peer.hello.agentCapabilities.loadSession||!peer.hello._meta?.hcompass?.cursor){
      peer.close();throw Error('宿主不支持历史与补读。');
    }
    if(endpoint!==address){session='';cursor=0;}
    endpoint=address;client=peer;
    peer.on('update',render);
    peer.on('close',()=>{
      if(client===peer){picker?.hide();control=false;out.appendLine('\n已断开，可通过命令面板重连并补读。');}
    });
    out.show(true);
    out.appendLine('已连接 · ACP '+peer.hello.protocolVersion+' · 仅文本 · 无终端和文件权限');
  }
  async function open(id){
    if(!client||client.closed)throw Error('请先连接宿主。');
    const path=cwd(),peer=client;
    if(stop){stop();stop=undefined;await peer.subscribe(session,false);}
    const after=id===session&&folder===path?cursor:0;
    session=id||'';folder=path;cursor=after;control=false;
    out.clear();updates.length=0;
    if(id){
      const loaded=await peer.load(id,path);
      control=loaded._meta.hcompass.control;
    }else{session=await peer.create(path);control=true;}
    let replayed=false;
    stop=await peer.follow(session,after,event=>{
      cursor=event.seq;
      if(!control&&replayed){
        if(event.kind==='user.accepted')out.appendLine('用户 · '+event.text);
        if(event.kind==='assistant.completed')out.appendLine(event.text);
      }
    });
    replayed=true;
    out.appendLine('\n会话 '+session+' · '+(control?'可控制':'只读')+' · 事件 '+cursor);
    return session;
  }
  function register(name,fn){
    context.subscriptions.push(vscode.commands.registerCommand('hcompass.'+name,async(...args)=>{
      if(busy&&!['cancel','disconnect'].includes(name))return;
      const lock=!['cancel','disconnect'].includes(name);
      if(lock)busy=true;
      try{return await fn(...args);}
      catch(err){
        const message=err.code===-32003?'授权失败或其他客户端正在控制会话。':'请核对连接、会话编号和工作目录。';
        out.appendLine('\n'+message);
        vscode.window.showErrorMessage('HCompass Harness · '+message);
      }finally{if(lock)busy=false;}
    }));
  }
  register('connect',async()=>connect(await vscode.window.showInputBox({password:true,prompt:'粘贴本机宿主连接串，仅保留在当前窗口'})));
  register('create',()=>open());
  register('load',async()=>{
    const id=await vscode.window.showInputBox({value:session,prompt:'加载当前宿主的会话编号'});
    if(id)return open(id);
  });
  register('prompt',async()=>{
    if(!control||!session||cwd()!==folder)throw Error('No control');
    const text=await vscode.window.showInputBox({prompt:'发给本机宿主的文本，不自动发送当前文件'});
    if(!text?.trim())return;
    return prompt(text);
  });
  register('cancel',()=>{client?.cancel(session);picker?.hide();});
  register('disconnect',disconnect);
  register('reconnect',async()=>{
    if(!endpoint||!session||folder!==cwd())throw Error('No session');
    await connect(endpoint);
    return open(session);
  });
  async function prompt(text){
    if(!control||!session||cwd()!==folder)throw Error('No control');
    out.appendLine('\n你 · '+text);
    try{
      const result=await client.prompt(session,text);
      out.appendLine(result.stopReason==='cancelled'?'\n已取消':'');
      return result.stopReason;
    }finally{picker?.hide();}
  }
  // The test harness drives the same commands and native picker in an isolated extension host.
  if(context.extensionMode===vscode.ExtensionMode.Test)return {connect,prompt,open,
    state:()=>({cursor,session,control,pending:!!picker,updates:updates.slice(),hello:client?.hello}),
    events:()=>client.events(session)};
}
module.exports={activate};
