'use strict';
const os=require('node:os');
const path=require('node:path');
function localPath(id) {
  if(!/^[a-f0-9]{32}$/.test(id))throw Error('Invalid host id');
  return process.platform==='win32'?'\\\\.\\pipe\\hcompass-'+id:path.join(os.tmpdir(),'hcompass-'+id+'.sock');
}
const limit = 512 * 1024;
const object = value => value && typeof value === 'object' && !Array.isArray(value);
const validId = id => Number.isSafeInteger(id) || (typeof id === 'string' && id.length > 0 && id.length <= 128);
const fault = (code,message) => Object.assign(new Error(message),{code});

function channel(input,output,onMessage,onClose) {
  let closed=false, buffer='', dropping=false;
  const close=()=>{
    if (closed) return;
    closed=true;
    input.off('data',read);
    onClose();
  };
  const send=frame=>{
    if (closed) return;
    const line=JSON.stringify({jsonrpc:'2.0',...frame})+'\n';
    if (Buffer.byteLength(line)>limit || output.writableLength>limit*4) { close(); return; }
    output.write(line);
  };
  const read=chunk=>{
    const parts=chunk.split('\n');
    for(let i=0;i<parts.length && !closed;i++) {
      if(!dropping) buffer+=parts[i];
      if(buffer.length>limit){dropping=true;buffer='';}
      if(i===parts.length-1) break;
      let frame;
      try {
        if(!dropping && Buffer.byteLength(buffer)<=limit) frame=JSON.parse(buffer);
      } catch {}
      buffer='';dropping=false;
      onMessage(frame);
    }
  };
  input.setEncoding('utf8');
  input.on('data',read);
  input.once('end',close);
  input.once('close',close);
  input.once('error',close);
  output.once('error',close);
  return {send,close};
}

module.exports={channel,object,validId,fault,localPath};
