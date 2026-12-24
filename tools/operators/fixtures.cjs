'use strict';
const {spawn,execFile}=require('node:child_process');
const {createHash}=require('node:crypto');
const path=require('node:path');
const {Server,utils}=require('ssh2');
const {ssh}=require('./ssh.cjs');
const {bindWindow}=require('./desktop.cjs');
const {program}=require('./ptc.cjs');
const {browser}=require('./browser.cjs');

async function windowFixture() {
  const child=spawn('powershell.exe',['-NoProfile','-NonInteractive','-STA','-File',
    path.join(__dirname,'fixture-window.ps1'),String(process.pid)],{windowsHide:true});
  const close=()=>child.kill();
  try {
    await new Promise((resolve,reject)=>{
      const timer=setTimeout(()=>reject(Error('Window startup timeout')),9000);
      child.on('error',reject);
      child.once('close',()=>{clearTimeout(timer);reject(Error('Window closed'))});
      child.stdout.on('data',chunk=>{if(chunk.toString().includes('ready')){clearTimeout(timer);resolve()}});
    });
    const profile={id:'board',title:'测试看板',pid:child.pid,caption:'HCompass Test Board',controls:{
      text:{mode:'set',automationId:'Message',label:'填写留言'},save:{mode:'invoke',automationId:'Save',label:'保存留言'},
      result:{mode:'read',automationId:'Result',label:'查看结果'}
    }};
    return {resource:await bindWindow(profile),profile,close};
  } catch(e){close();throw e}
}

// Real SSH protocol, temporary keys, no shell, one virtual file and a single local version query.
async function sshFixture({drop=false,redirect=false}={}) {
  const host=utils.generateKeyPairSync('ed25519'),user=utils.generateKeyPairSync('ed25519');
  const pub=utils.parseKey(user.private);
  const data=Buffer.from('HCompass SSH workspace ready\n');
  const attrs={mode:0o100644,size:data.length,uid:0,gid:0,atime:1,mtime:1};
  const entry={filename:'README.txt',longname:'README.txt',attrs};
  let calls=0;
  const server=new Server({hostKeys:[host.private]},client=>{
    client.on('error',()=>{});
    client.on('authentication',c=>{
      if(c.method==='publickey'&&c.username==='lab'&&pub.getPublicSSH().equals(c.key.data)&&
        (!c.signature||pub.verify(c.blob,c.signature,c.hashAlgo)===true))c.accept();else c.reject();
    });
    client.on('session',accept=>{
      const session=accept();
      session.on('exec',(ok,no,info)=>{
        if(info.command!=="cd '/project' && node --version")return no();
        const stream=ok();
        calls++;
        if(drop&&calls===1){client.end();return;}
        execFile(process.execPath,['--version'],{windowsHide:true},(err,stdout)=>{
          stream.write(stdout);stream.exit(err?1:0);stream.end();
        });
      });
      session.on('sftp',ok=>{
        const s=ok();
        const file='/project/README.txt';
        let sent=false;
        s.on('REALPATH',(i,name)=>s.name(i,[{filename:redirect?'/moved':name,longname:name,attrs}]));
        s.on('LSTAT',(i,name)=>name===file?s.attrs(i,attrs):s.status(i,2));
        s.on('OPENDIR',(i,name)=>name==='/project'?s.handle(i,Buffer.from('d')):s.status(i,2));
        s.on('READDIR',i=>{if(sent)s.status(i,1);else{s.name(i,[entry]);sent=true}});
        s.on('OPEN',(i,name,flags)=>name===file&&flags===1?s.handle(i,Buffer.from('f')):s.status(i,3));
        s.on('READ',(i,h,offset,len)=>offset>=data.length?s.status(i,1):s.data(i,data.subarray(offset,offset+len)));
        s.on('CLOSE',i=>s.status(i,0));
      });
    });
  });
  await new Promise((ok,no)=>{server.on('error',no);server.listen(0,'127.0.0.1',ok)});
  const profile={id:'lab',title:'SSH 验证机',host:'127.0.0.1',port:server.address().port,username:'lab',
    fingerprint:'SHA256:'+createHash('sha256').update(utils.parseKey(host.private).getPublicSSH()).digest('base64').slice(0,43),
    privateKey:async()=>user.private,root:'/project',files:{note:'README.txt'},commands:{version:'node --version'}};
  return {profile,count:()=>calls,resource:ssh(profile),close:()=>server.close()};
}
function mathFixture() {
  return program({id:'calc',title:'运算工具',approve:ticket=>ticket.name==='sum',bindings:{sum:async values=>{
    if(!Array.isArray(values)||!values.every(Number.isFinite))throw Error('Expected numbers');
    return values.reduce((a,b)=>a+b,0);
  }},example:"const n = await tool('sum', [12, 30]); print(n); return n * 2;"});
}
function browserFixture() {
  return browser({id:'demo',title:'预览站点',url:'https://preview.invalid/',executablePath:process.env.EDGE_PATH||
    'C:/Program Files (x86)/Microsoft/Edge/Application/msedge.exe',
    html:'<!doctype html><title>HCompass Preview</title><input id="q"><button onclick="document.querySelector(\'output\').textContent=document.querySelector(\'input\').value">预览</button><output>等待输入</output>',
    controls:{text:{mode:'fill',selector:'#q',label:'填写预览内容'},show:{mode:'click',selector:'button',label:'点击预览'},
      result:{mode:'read',selector:'output',label:'查看预览'}}});
}
const {zipSync,strToU8}=require('fflate');
function workbook() {
  const ns='http://schemas.openxmlformats.org/spreadsheetml/2006/main';
  const doc='http://schemas.openxmlformats.org/officeDocument/2006/relationships';
  const rel=(type,file)=>strToU8('<Relationships xmlns="http://schemas.openxmlformats.org/package/2006/relationships">'+
    '<Relationship Id="rId1" Type="'+doc+'/'+type+'" Target="'+file+'"/></Relationships>');
  return zipSync({
    '[Content_Types].xml':strToU8('<Types xmlns="http://schemas.openxmlformats.org/package/2006/content-types">'+
      '<Default Extension="rels" ContentType="application/vnd.openxmlformats-package.relationships+xml"/>'+
      '<Default Extension="xml" ContentType="application/xml"/>'+
      '<Override PartName="/xl/workbook.xml" ContentType="application/vnd.openxmlformats-officedocument.spreadsheetml.sheet.main+xml"/>'+
      '<Override PartName="/xl/worksheets/sheet1.xml" ContentType="application/vnd.openxmlformats-officedocument.spreadsheetml.worksheet+xml"/></Types>'),
    '_rels/.rels':rel('officeDocument','xl/workbook.xml'),
    'xl/_rels/workbook.xml.rels':rel('worksheet','worksheets/sheet1.xml'),
    'xl/workbook.xml':strToU8('<workbook xmlns="'+ns+'" xmlns:r="'+doc+'"><sheets>'+
      '<sheet name="Report" sheetId="1" r:id="rId1"/></sheets><calcPr fullCalcOnLoad="1"/></workbook>'),
    'xl/worksheets/sheet1.xml':strToU8('<worksheet xmlns="'+ns+'"><sheetData>'+
      '<row r="1"><c r="A1"><v>2</v></c></row><row r="2"><c r="A2"><v>3</v></c></row>'+
      '<row r="3"><c r="A3"><f>SUM(A1:A2)</f></c></row></sheetData></worksheet>')
  });
}
module.exports={workbook,windowFixture,sshFixture,mathFixture,browserFixture};
