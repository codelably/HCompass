const {test} = require('node:test');
const assert = require('node:assert/strict');
const {LLM, RequestSignal, ModelRouter, HttpStatusError, clientWith, Harness, MemoryStore} = require('./harness-runtime.cjs');
const config = {provider:'team',model:'test',baseURL:'https://gateway.example/v1/',protocol:'openai-completions'};
const spec = {name:'save',description:'store',parameters:'{"type":"object"}'};
const request = {messages:[{role:'system',content:'system'},{role:'user',content:'请保存'}],tools:[spec]};
const frame = value => 'data: '+JSON.stringify(value)+'\r\n\r\n';
const chat = text => frame({choices:[{delta:{content:text},finish_reason:'stop'}]})+'data: [DONE]\n\n';
const reply = (llm,body=request)=>llm.stream(body,()=>{},new RequestSignal());
const fake = handler=>({send:async(wire,receive)=>{
  const payload=handler(wire,wire.body?JSON.parse(wire.body):null);
  for(const b of Buffer.from(payload)) receive(Uint8Array.of(b));
}});

test('内置和自定义路由共享协议，厂商参数不泄漏，模型发现去重',async()=>{
  const presets=LLM.presets();
  presets[0].baseURL='https://other.example';
  assert.equal(LLM.presets()[0].baseURL,'https://api.deepseek.com');
  const client=LLM.create(config,fake((wire,b)=>{
    if(wire.method==='GET'){
      assert.equal(wire.url,'https://gateway.example/v1/models');
      return '{"data":[{"id":"a"},{"id":"b"},{"id":"a"}]}';
    }
    assert.equal(wire.url,'https://gateway.example/v1/chat/completions');
    assert.equal(b.thinking,undefined);
    return chat('好了');
  }));
  assert.deepEqual(await client.listModels(),['a','b']);
  await client.testConnection();
  assert.equal(await client.chat('hi'),'好了');
});

test('OpenAI Responses 区分 item id 和 call_id，回传 function_call_output',async()=>{
  const item={type:'function_call',id:'fc_internal',call_id:'external',name:'save',arguments:''};
  const llm=LLM.create({provider:'openai',model:'test'},fake((wire,b)=>{
    assert.ok(wire.url.endsWith('/v1/responses'));
    assert.equal(b.store,false);
    if(b.input.length===2) return [
      {type:'response.output_item.added',output_index:1,item},
      {type:'response.function_call_arguments.delta',output_index:1,delta:'{"x":'},
      {type:'response.function_call_arguments.delta',output_index:1,delta:'1}'},
      {type:'response.function_call_arguments.done',output_index:1,arguments:'{"x":1}'},
      {type:'response.output_item.done',output_index:1,item:{...item,arguments:'{"x":1}'}},
      {type:'response.completed',response:{status:'completed'}}
    ].map(frame).join('');
    assert.deepEqual(b.input.at(-1),{type:'function_call_output',call_id:'external',output:'ok'});
    return frame({type:'response.output_text.delta',delta:'已完成'})+
      frame({type:'response.completed',response:{status:'completed'}});
  }));
  const first=await reply(llm);
  assert.equal(first.calls[0].id,'external');
  assert.equal((await reply(llm,follow(first))).text,'已完成');
});

function follow(first) {
  return {tools:[spec],messages:[...request.messages,{role:'assistant',content:first.text,calls:first.calls},
    ...first.calls.map(c=>({role:'tool',callId:c.id,content:'ok'}))]};
}

test('Anthropic Messages 工具增量、多字节文本和 tool_result 配对',async()=>{
  const llm=LLM.create({provider:'anthropic',model:'test'},fake((wire,b)=>{
    assert.equal(b.system,'system');
    assert.equal(b.tools[0].input_schema.type,'object');
    assert.ok(wire.url.endsWith('/v1/messages'));
    if(b.messages.length===1) return [
      {type:'content_block_start',index:0,content_block:{type:'tool_use',id:'call',name:'save',input:{}}},
      {type:'content_block_delta',index:0,delta:{type:'input_json_delta',partial_json:'{"文本":'}},
      {type:'content_block_delta',index:0,delta:{type:'input_json_delta',partial_json:'"好"}'}},
      {type:'content_block_stop',index:0},
      {type:'message_delta',delta:{stop_reason:'tool_use'}},{type:'message_stop'}
    ].map(frame).join('');
    assert.equal(b.messages.at(-1).content[0].tool_use_id,'call');
    return [
      {type:'content_block_start',index:0,content_block:{type:'text',text:''}},
      {type:'content_block_delta',index:0,delta:{type:'text_delta',text:'保存成功'}},
      {type:'content_block_stop',index:0},
      {type:'message_delta',delta:{stop_reason:'end_turn'}},{type:'message_stop'}
    ].map(frame).join('');
  }));
  const first=await reply(llm);
  assert.equal(first.calls[0].arguments,'{"文本":"好"}');
  assert.equal((await reply(llm,follow(first))).text,'保存成功');
});

test('Gemini 只回传调用所需签名，不把思考片段交给界面',async()=>{
  const llm=LLM.create({provider:'google',model:'demo'},fake((wire,b)=>{
    if(!b) return '{"models":[{"name":"models/demo"}]}';
    assert.ok(wire.url.endsWith('/models/demo:streamGenerateContent?alt=sse'));
    let parts=[{thought:true,text:'internal'},{functionCall:{name:'save',args:{}},thoughtSignature:'opaque'}];
    if(b.contents.length>1){
      assert.equal(b.contents.at(-2).parts[0].thoughtSignature,'opaque');
      assert.equal(b.contents.at(-1).parts[0].functionResponse.name,'save');
      parts=[{text:'完成'}];
    }
    return frame({candidates:[{content:{parts},finishReason:'STOP'}]});
  }));
  assert.deepEqual(await llm.listModels(),['demo']);
  const first=await reply(llm);
  assert.equal(first.text,'');
  assert.equal((await reply(llm,follow(first))).text,'完成');
});

test('不完整事件、工具未声明、非法地址及能力不足均拒绝',async()=>{
  for(const baseURL of ['http://x','https://me@host','https://x?query=1','https://x/../other']){
    assert.throws(()=>LLM.create({...config,baseURL},fake(()=>'')));
  }
  for(const [provider,data] of [
    ['openai',{type:'response.incomplete'}],['anthropic',{type:'message_stop'}],
    ['google',{candidates:[{finishReason:'SAFETY'}]}]
  ]) await assert.rejects(reply(LLM.create({provider,model:'test'},fake(()=>frame(data)))));
  const client=LLM.create({...config,capabilities:{toolCalling:false}},fake(()=>chat('ok')));
  assert.equal(await client.chat('hi'),'ok');
  await assert.rejects(reply(client),/support tools/);
  const unknown=LLM.create(config,fake(()=>frame({choices:[{delta:{tool_calls:[{index:0,id:'x',
    function:{name:'unknown',arguments:'{}'}}]},finish_reason:'tool_calls'}]})+'data: [DONE]\n\n'));
  await assert.rejects(reply(unknown),/Unexpected tool/);
});

test('运行中切换模型只影响新任务，禁用服务 ID 到不同端点的重绑定',async t=>{
  const first=Promise.withResolvers(), gate=Promise.withResolvers();
  const a=LLM.create(config,{send:async(wire,receive)=>{
    first.resolve();await gate.promise;receive(Buffer.from(chat('a')));
  }});
  const b=LLM.create({...config,model:'second'},fake(()=>chat('b')));
  const router=new ModelRouter(a);
  router.register(b);
  assert.throws(()=>router.register(LLM.create({...config,baseURL:'https://other.example'},fake(()=>''))));
  const harness=new Harness(new MemoryStore(),router,{});
  t.after(()=>harness.close());
  const id={account:'a',workspace:'b',session:'c'};
  const r=harness.submit(id,'1','test');
  await first.promise;
  router.select('team','second');
  gate.resolve();
  assert.equal((await r).text,'a');
  assert.equal((await harness.submit(id,'2','test')).text,'b');
});

test('仅在显式指定的同服务备用模型上重试首步 429/503，有输出后不得重试',async()=>{
  for(const status of [401,429,503]){
    const seen=[];
    const provider=LLM.create({...config,fallbackModel:'backup'},fake((w,b)=>{
      seen.push(b.model);
      if(b.model==='test') throw new HttpStatusError(status);
      return chat('ok');
    })).forTurn();
    if(status===401) await assert.rejects(reply(provider),/401/);
    else {await reply(provider);await reply(provider)}
    assert.deepEqual(seen,status===401?['test']:['test','backup','backup']);
  }
  let calls=0;
  const partial=LLM.create({...config,fallbackModel:'backup'},{send:async(w,receive)=>{
    calls++;
    receive(Buffer.from(frame({choices:[{delta:{content:'开始'}}]})));
    throw new HttpStatusError(503);
  }}).forTurn();
  await assert.rejects(reply(partial),/503/);
  assert.equal(calls,1);
});

test('三种鉴权头独立，凭据按请求读取，不随请求体或 URL 发送',async()=>{
  for(const [provider,key] of [['deepseek','Authorization'],['anthropic','x-api-key'],['google','x-goog-api-key']]){
    let issued=0;
    const {LLM:Client}=clientWith({RequestMethod:{GET:'GET'},createHttp:()=>{
      const events={};
      return {on:(k,fn)=>events[k]=fn,destroy(){},requestInStream:async(url,options)=>{
        assert.equal(options.header[key],(key==='Authorization'?'Bearer ':'')+'mock-'+issued);
        assert.ok(!url.includes('mock-') && !options.extraData);
        assert.equal(options.maxRedirects,0);
        events.dataReceive(Buffer.from('{"data":[]}'));
        events.dataEnd();
        return 200;
      }};
    }});
    const model=Client.create({provider,model:'test',credential:async()=>'mock-'+(++issued)});
    await model.listModels();await model.listModels();
    assert.equal(issued,2);
  }
});


test('未选定模型时发现远端目录，视图只读到模型摘要',async()=>{
  const mock=fake(()=>JSON.stringify({data:[{id:'demo'}]}));
  const ids=await LLM.discover({provider:'deepseek'},new RequestSignal(),mock);
  assert.deepEqual(ids,['demo']);
  const router=new ModelRouter(LLM.create({...config,model:ids[0]},mock));
  const choices=router.models();
  assert.deepEqual(choices,[{provider:'team',model:'demo',toolCalling:true,selected:true}]);
  choices[0].model='other';
  assert.equal(router.models()[0].model,'demo');
});

test('各协议将显式输出预算传递到对应字段',async()=>{
  for(const [provider,field] of [['deepseek','max_tokens'],['openai','max_output_tokens'],['anthropic','max_tokens'],['google','maxOutputTokens']]){
    let limit;
    const llm=LLM.create({provider,model:'test',capabilities:{toolCalling:true,maxOutputTokens:777}},fake((wire,body)=>{
      limit=(body.generationConfig??body)[field];
      throw Error('test stop');
    }));
    await assert.rejects(llm.chat('test'),/test stop/);
    assert.equal(limit,777);
  }
});
