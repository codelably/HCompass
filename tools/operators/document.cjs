'use strict';
const fs=require('node:fs');
const path=require('node:path');
const {randomUUID}=require('node:crypto');
const {fork}=require('node:child_process');

// Pin a reviewed input snapshot and an existing private output directory.
// The child receives only bytes and a format pair. It cannot pick the output path.
function document({id,title,file,directory}) {
  const ext=path.extname(file).toLowerCase().slice(1);
  const stat=fs.lstatSync(file);
  if(!/^[a-zA-Z][a-zA-Z0-9_-]{0,47}$/.test(id)||!['xlsx','docx','pptx'].includes(ext)||!stat.isFile()||stat.size>8*1024*1024||
    !fs.lstatSync(directory).isDirectory())throw Error('Invalid Office grant');
  const target=fs.realpathSync(directory);
  const bytes=fs.readFileSync(file);
  if(bytes.readUInt32LE(0)!==0x04034b50)throw Error('Expected OOXML');
  function convert(output,signal) {
    signal.throwIfAborted();
    return new Promise((resolve,reject)=>{
      const child=fork(path.join(__dirname,'office-worker.cjs'),[],{silent:true,windowsHide:true,
        serialization:'advanced',execArgv:[],env:{SystemRoot:process.env.SystemRoot},signal,timeout:14000});
      child.stdout.resume();child.stderr.resume();
      let data;
      child.once('error',reject);
      child.once('message',result=>{data=result});
      child.once('exit',code=>{
        if(code!==0||!Buffer.isBuffer(data)||signal.aborted)return reject(Error('Conversion failed'));
        resolve(data);
      });
      child.send({bytes,ext,output});
    });
  }
  function action(name,label,format) {
    return {id:name,title:label,run:async({signal})=>{
      const data=await convert(format,signal);
      signal.throwIfAborted();
      const artifact=id+'-'+randomUUID()+'.'+format;
      if(fs.realpathSync(target)!==target)throw Error('Output changed');
      const dest=path.join(target,artifact);
      const fd=fs.openSync(dest,'wx',0o600);
      try{fs.writeFileSync(fd,data)}catch(e){fs.closeSync(fd);fs.unlinkSync(dest);throw e}
      fs.closeSync(fd);
      return JSON.stringify({artifact,bytes:data.length});
    }};
  }
  const actions=[action('pdf','转换为 PDF','pdf'),action('png','渲染首页 PNG','png')];
  if(ext==='xlsx')actions.push(action('recalc','重算并另存 XLSX','xlsx'));
  return {kind:'document',id,title,actions,lock:'office'};
}
module.exports={document};
