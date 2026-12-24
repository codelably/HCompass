// 对操作者明确指定的工作站做只读预检，不执行任何工具，不跟随重定向。
const https=require('node:https');
const fs=require('node:fs');
const version='2025-06-18';
const known=['hcompass_git_status','hcompass_test','hcompass_build','hcompass_result','hcompass_cancel',
  'hcompass_stage','hcompass_review'];

function endpoint(input) {
  const url=new URL(input);
  if (url.protocol!=='https:' || url.username || url.password || url.search || url.hash ||
    url.pathname!=='/mcp' || !/^[a-z0-9.-]+$/i.test(url.hostname)) throw Error('请指定受信任的 HTTPS 工作站 /mcp 地址');
  return url;
}

async function checkProtocol(exchange) {
  const hello={jsonrpc:'2.0',id:1,method:'initialize',params:{protocolVersion:version,capabilities:{},
    clientInfo:{name:'hcompass-check',version:'1.0.0'}}};
  if ((await exchange(hello,false)).status!==401) throw Error('服务未按预期要求鉴权');
  async function rpc(frame) {
    const reply=await exchange(frame,true);
    if (frame.id===undefined && reply.status===202) return;
    if (reply.status!==200) throw Error('工作站 HTTP '+reply.status);
    const value=JSON.parse(reply.body);
    if (value?.jsonrpc!=='2.0' || value.id!==frame.id || value.error || !value.result) throw Error('无效的工作站回执');
    return value.result;
  }
  const info=await rpc(hello);
  if (info.serverInfo?.name!=='hcompass-workstation' || info.protocolVersion!==version || !info.capabilities?.tools) {
    throw Error('服务标识或协议版本不匹配');
  }
  await rpc({jsonrpc:'2.0',method:'notifications/initialized'});
  const listing=await rpc({jsonrpc:'2.0',id:2,method:'tools/list',params:{}});
  if (!Array.isArray(listing.tools)) throw Error('缺少工具列表');
  const names=listing.tools.map(item=>item.name);
  const project=['hcompass_project','hcompass_workspace','hcompass_run','hcompass_output','hcompass_cancel'];
  if (names.includes('hcompass_terminal')) project.push('hcompass_terminal');
  if (names.includes('hcompass_language')) project.push('hcompass_language');
  if (names.includes('hcompass_cases')) project.push('hcompass_cases');
  if (names.includes('hcompass_delivery')) project.push('hcompass_delivery');
  if (names.length===project.length && project.every(n=>names.includes(n))) return project;
  const base=names.filter(name=>name!=='hcompass_workspace');
  if (new Set(names).size!==names.length || ![1,5,6,7].includes(base.length) || !known.slice(0,base.length).every(n=>base.includes(n))) {
    throw Error('工具清单与工作站配置不符');
  }
  return known.slice(0,base.length).concat(names.includes('hcompass_workspace')?['hcompass_workspace']:[]);
}

async function checkStation(address,token,ca) {
  const url=endpoint(address);
  if (typeof token!=='string' || !/^[A-Za-z0-9._~-]{32,200}$/.test(token)) throw Error('请配置工作站令牌');
  return checkProtocol((frame,auth)=>new Promise((resolve,reject)=>{
    const headers={'Content-Type':'application/json',Accept:'application/json'};
    if (auth) headers.Authorization='Bearer '+token;
    const req=https.request(url,{method:'POST',agent:false,headers,ca,rejectUnauthorized:true,signal:AbortSignal.timeout(8000)},res=>{
      const chunks=[];let size=0;
      res.on('error',reject);
      res.on('data',chunk=>{
        if ((size+=chunk.length)>65536) res.destroy(Error('Response too large'));
        else chunks.push(chunk);
      });
      res.on('end',()=>resolve({status:res.statusCode,body:Buffer.concat(chunks).toString('utf8')}));
    });
    req.on('error',reject);
    req.end(JSON.stringify(frame));
  }));
}

module.exports={checkStation,checkProtocol,endpoint};
if (require.main===module) {
  const env=process.env;
  Promise.resolve().then(()=>checkStation(env.HCOMPASS_MCP_URL,env.HCOMPASS_MCP_TOKEN,
    env.HCOMPASS_MCP_CA?fs.readFileSync(env.HCOMPASS_MCP_CA):undefined))
    .then(names=>console.log('工作站预检通过，已发现',names.join(', ')))
    .catch(e=>{
      const code=['ENOTFOUND','ECONNREFUSED','ABORT_ERR','CERT_HAS_EXPIRED','ERR_TLS_CERT_ALTNAME_INVALID',
        'UNABLE_TO_VERIFY_LEAF_SIGNATURE','UNABLE_TO_GET_ISSUER_CERT_LOCALLY','ERR_INVALID_URL'].includes(e.code)?e.code:'';
      console.error('预检失败，请核对地址、网络、证书、令牌和工具配置。',code);
      process.exitCode=1;
    });
}
