// 每个 PTY 由单独的 Node 进程托管，释放本地插件的线程和句柄。父进程退出时结束终端。
const {fork}=require('node:child_process');

function spawnHost(modulePath,executable,args,options) {
  const child=fork(__filename,[],{env:options.env,execArgv:[],windowsHide:true,silent:true});
  const listeners={};
  let status=null;
  child.stdout.resume();
  child.stderr.resume();
  child.on('message',message=>{
    if(message.kind==='data')listeners.data?.(message.text);
    else if(message.kind==='exit')status=message;
  });
  child.on('error',()=>{});
  child.on('close',()=>listeners.exit?.(status??{exitCode:null}));
  const send=msg=>{if(child.connected)child.send(msg);};
  send({kind:'start',modulePath,executable,args,options});
  return {
    onData:fn=>{listeners.data=fn;},onExit:fn=>{listeners.exit=fn;},
    write:text=>send({kind:'input',text}),kill:()=>send({kind:'stop'})
  };
}

if(require.main===module && process.send) {
  let pty,stopping=false;
  function stop(){
    if(stopping)return;
    stopping=true;
    if(!pty)process.exit(1);
    if(process.platform==='win32')pty.kill();
    else pty.kill('SIGKILL');
  }
  process.on('disconnect',stop);
  process.on('message',msg=>{
    if(msg.kind==='start' && !pty){
      pty=require(msg.modulePath).spawn(msg.executable,msg.args,msg.options);
      pty.onData(text=>{
        if(!process.connected || stopping)return;
        // 当工作站来不及消费输出时暂停读取，防止 IPC 队列持续增长。
        const queued=process.send({kind:'data',text},err=>{
          if(err)stop();
          else if(!queued && !stopping)pty.resume();
        });
        if(!queued)pty.pause();
      });
      pty.onExit(event=>{
        if(!process.connected)process.exit(0);
        process.send({kind:'exit',exitCode:event.exitCode},()=>process.exit(0));
      });
    } else if(msg.kind==='stop')stop();
    else if(msg.kind==='input' && !stopping)pty.write(msg.text);
  });
}
module.exports={spawnHost};
