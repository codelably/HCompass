'use strict';
// An opt-in, local example with no user files, network sites or existing windows.
const fs=require('node:fs'),path=require('node:path'),os=require('node:os');
const {start}=require('./server.cjs');
const {document}=require('./document.cjs');
const {workbook,mathFixture,sshFixture,browserFixture,windowFixture}=require('./fixtures.cjs');

const cleanup=[];
function stop() {
  for(const close of cleanup.splice(0).reverse())close();
}
async function main() {
  if(!process.env.HCOMPASS_MCP_TOKEN)throw Error('Provide HCOMPASS_MCP_TOKEN before starting the demo');
  const lab=await sshFixture();
  cleanup.push(lab.close);
  const directory=fs.mkdtempSync(path.join(os.tmpdir(),'hcompass-demo-'));
  const file=path.join(directory,'report.xlsx');
  fs.writeFileSync(file,workbook(),{flag:'wx',mode:0o600});
  const resources=[lab.resource,mathFixture(),document({id:'report',title:'示例工作簿',file,directory}),browserFixture()];
  if(process.platform==='win32'){
    const board=await windowFixture();
    cleanup.push(board.close);
    resources.push(board.resource);
  }
  const server=start(resources);
  cleanup.push(()=>server.close());
  server.on('error',()=>{console.error('Operator server unavailable');stop();process.exitCode=1});
  console.log('Local sample and generated files are retained in',directory);
  process.once('SIGINT',stop);
  process.once('SIGTERM',stop);
}
main().catch(err=>{stop();console.error(err.message);process.exitCode=1});
