// 显式联网测试，只允许匿名查询预先指定的公开文档。
const {McpClient,RequestSignal}=require('./harness-runtime.cjs');
const assert=require('node:assert/strict');
const url='https://learn.microsoft.com/api/mcp';
const name='microsoft_docs_search';
const fetchDoc='microsoft_docs_fetch', snippets='microsoft_code_sample_search';
const input=JSON.stringify({query:'Azure Functions overview'});
const signal=new RequestSignal();
const client=new McpClient({url,tools:[name,fetchDoc,snippets]},{
  async exchange(request){
    assert.equal(request.url,url);
    assert.ok(!request.token);
    const headers={'Content-Type':'application/json',Accept:'application/json, text/event-stream'};
    if(request.version)headers['MCP-Protocol-Version']=request.version;
    if(request.session)headers['Mcp-Session-Id']=request.session;
    const r=await fetch(url,{method:'POST',headers,body:request.body,redirect:'error',signal:AbortSignal.timeout(20000)});
    const body=await r.text();
    console.log(JSON.parse(request.body).method,r.status,r.headers.get('content-type'),body.length);
    return {status:r.status,body,session:r.headers.get('mcp-session-id')||''};
  }
});
(async()=>{
  assert.deepEqual((await client.discover(signal)).sort(),[name,fetchDoc,snippets].sort());
  const text=await client.call(name,input,async out=>out.url===url&&out.tool===name&&out.input===input,signal);
  assert.match(text,/Azure Functions/i);
  assert.match(text,/learn\.microsoft\.com/i);
  console.log('Microsoft Learn search OK');
  for(const [tool,args] of [[fetchDoc,{url:'https://learn.microsoft.com/en-us/azure/azure-functions/functions-overview'}],
    [snippets,{query:'Azure Functions HTTP trigger',language:'typescript'}]]){
    const payload=JSON.stringify(args);
    const answer=await client.call(tool,payload,async out=>out.url===url&&out.tool===tool&&out.input===payload,signal);
    assert.ok(answer.length>100&&/function/i.test(answer));
    console.log(tool,'OK');
  }
})().catch(e=>{console.error(e.name,e.message.slice(0,90));process.exitCode=1}).finally(()=>client.disconnect());
