'use strict';
const path=require('node:path');
const {unzipSync}=require('fflate');

process.once('message',async({bytes,ext,output})=>{
  try {
    let size=0,count=0;
    // Limit inflated size before the converter loads the host-reviewed snapshot.
    unzipSync(bytes,{filter:file=>{
      size+=file.originalSize;
      if(++count>2500||size>48*1024*1024||/vbaProject|externalLinks|embeddings/i.test(file.name))
        throw Error('Unsupported document');
      return false;
    }});
    const wasm=path.join(__dirname,'node_modules','@matbee','libreoffice-converter','wasm');
    process.env.WASM_PATH=wasm;
    const {createConverter}=await import('@matbee/libreoffice-converter');
    const converter=await createConverter({wasmLoader:require(path.join(wasm,'loader.cjs'))});
    const result=await converter.convert(bytes,{outputFormat:output},'input.'+ext);
    const data=Buffer.from(result.data);
    const signatures={pdf:'255044462d',png:'89504e470d0a1a0a',xlsx:'504b0304'};
    if(!data.length||data.length>32*1024*1024||!data.subarray(0,8).toString('hex').startsWith(signatures[output]))
      throw Error('Unexpected output');
    process.send(data,err=>process.exit(err?1:0));
  } catch {process.exit(1)}
});
