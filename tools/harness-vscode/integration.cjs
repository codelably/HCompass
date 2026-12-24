'use strict';
const vscode=require('vscode');
const assert=require('node:assert/strict');
const {spawn}=require('node:child_process');
const {once}=require('node:events');
const fs=require('node:fs');
const wait=ms=>new Promise(resolve=>setTimeout(resolve,ms));
async function until(fn){
  for(let i=0;i<120;i++){if(fn())return;await wait(50);}
  throw Error('No permission picker');
}

exports.run=async function(){
  const local=spawn(process.env.HCOMPASS_NODE,[process.env.HCOMPASS_HOST,'--local'],{windowsHide:true,stdio:['ignore','pipe','ignore']});
  const command=name=>vscode.commands.executeCommand('hcompass.'+name);
  const log=message=>fs.appendFileSync(process.env.HCOMPASS_REPORT,message+'\n');
  try{
    const [line]=await once(local.stdout,'data');
    const ext=await vscode.extensions.getExtension('codelably.hcompass-harness').activate();
    await ext.connect(line.toString().trim());
    const hello=ext.state().hello;
    log('VSCode '+vscode.version+' ACP '+hello.protocolVersion);
    assert.equal(hello.agentCapabilities.loadSession,true);
    assert.equal(hello._meta.hcompass.terminal,false);
    const sample=spawn(process.env.HCOMPASS_NODE,[require.resolve('@codelably/harness-client/sample.cjs')],{
      cwd:vscode.workspace.workspaceFolders[0].uri.fsPath,windowsHide:true,timeout:10000});
    let report='';
    sample.stdout.on('data',data=>report+=data);
    const done=once(sample,'exit');
    sample.stdin.end(line);
    assert.equal((await done)[0],0);
    assert.match(report,/stop cancelled/);assert.match(report,/reconnected true/);
    log('standalone local package OK');
    const id=await command('create');assert.ok(id);
    assert.equal(await ext.prompt('核对进度'),'end_turn');
    const before=ext.state().cursor;assert.ok(before);
    await command('disconnect');
    assert.equal(await command('reconnect'),id);
    assert.deepEqual(ext.state().updates,['user_message_chunk','agent_message_chunk']);
    assert.equal(ext.state().cursor,before);log('reconnect and replay OK');
    const pending=ext.prompt('查看后台任务');
    await until(()=>ext.state().pending);await wait(350);
    await vscode.commands.executeCommand('workbench.action.quickOpenSelectNext');
    await wait(200);
    await vscode.commands.executeCommand('workbench.action.acceptSelectedQuickOpenItem');
    await until(()=>!ext.state().pending);
    assert.equal(await pending,'end_turn');
    assert.equal((await ext.events()).events.filter(e=>e.kind==='tool.started').length,1);
    log('native permission allow once OK');
    const next=ext.prompt('查看后台任务');
    await until(()=>ext.state().pending);
    await command('cancel');assert.equal(await next,'cancelled');
    assert.equal((await ext.events()).events.filter(e=>e.kind==='tool.started').length,1);
    log('cancel pending approval OK');
    await command('disconnect');
    assert.equal(await command('reconnect'),id);
    assert.ok(ext.state().updates.includes('tool_call'));
    assert.equal(await ext.prompt('继续'),'end_turn');
    assert.equal(ext.state().cursor,(await ext.events()).head);
    log('load tool history and continue OK');
  }catch(error){log(String(error.stack).replace(/hcompass:[0-9a-f:]+/g,'[private]'));throw error;}
  finally{await command('disconnect').catch(()=>{});local.kill();}
};
