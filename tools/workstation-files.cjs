// 只对操作者预先选定的文件计算摘要。远程参数不能扩展本地读取范围。
const fs = require('node:fs');
const path = require('node:path');
const {createHash} = require('node:crypto');
const {execFile} = require('node:child_process');
const run = require('node:util').promisify(execFile);
const digest = value => createHash('sha256').update(value).digest('hex');
function check(value) {
  if (!value) throw Error('Invalid workspace selection or change');
}

function selection(names) {
  check(Array.isArray(names) && names.length <= 6);
  const selected = new Set();
  for (const name of names) {
    check(typeof name === 'string' && name.length <= 180 && !name.includes('..'));
    const parts = name.split('/');
    check(parts.length <= (/(^|\/)src\/(main|test|ohosTest)\/ets\//.test(name)?10:5) && parts.every(p => /^[a-zA-Z0-9_\u3400-\u9fff][a-zA-Z0-9_. \u3400-\u9fff-]*$/.test(p) &&
      !/[. ]$/.test(p) && !/^(con|prn|aux|nul|com\d|lpt\d)(\.|$)/i.test(p) &&
      !/^(node_modules|oh_modules|build|dist|target|signature)$/i.test(p)));
    check(parts.slice(0,-1).every(p => p.length <= 64) &&
      /^.{1,67}\.(txt|md|csv|json|json5|log|ets|ts|js|css|html|xml|yaml|yml)$/i.test(parts.at(-1)) &&
      !/(password|credential|secret|private[_-]?key|(^|[/_.-])token([/_.-]|$))/i.test(name));
    check(!selected.has(name.toLowerCase()));
    selected.add(name.toLowerCase());
  }
  return names.slice();
}

function folder(parent, part, create = false) {
  const dir = path.join(parent,part);
  if (create) {
    try { fs.mkdirSync(dir,{mode:0o700}); }
    catch (e) { if (e.code !== 'EEXIST') throw e; }
  }
  check(fs.lstatSync(dir).isDirectory());
  return dir;
}

function readText(root, name) {
  const parts = name.split('/');
  const leaf = parts.pop();
  let dir = root;
  for (const p of parts) dir = folder(dir,p);
  const file = path.join(dir,leaf);
  const info = fs.lstatSync(file);
  check(info.isFile() && info.nlink === 1 && info.size <= 65536);
  const bytes = fs.readFileSync(file);
  check(bytes.length <= 65536 && !bytes.includes(0) && require('node:buffer').isUtf8(bytes));
  return bytes.toString('utf8');
}

function workspaceFiles(root, selectionNames) {
  root = fs.realpathSync(root);
  const names = selection(selectionNames);
  async function snapshot() {
    const env = {...process.env};
    delete env.HCOMPASS_MCP_TOKEN;
    const git = async (...args) => (await run('git',['--no-optional-locks',...args],
      {cwd:root,env,windowsHide:true,timeout:15000,maxBuffer:4194304})).stdout;
    const head = (await git('rev-parse','--verify','HEAD')).trim();
    check(/^(?:[a-f0-9]{40}|[a-f0-9]{64})$/.test(head));
    const status = await git('status','--porcelain=v1','-z','--no-renames');
    const files = names.map(name => 'file '+digest(readText(root,name))+' '+name);
    return {head, files, state:digest(status), count:status.split('\0').filter(Boolean).length};
  }

  // 只存原始变更片段，禁止把建议写回工作树或交给任务队列执行。
  function prepare(data) {
    const updates = [];
    check(data?.format === 'hcompass.changes.v1' && Object.keys(data).length === 2 &&
      Array.isArray(data.files) && data.files.length >= 1 && data.files.length <= 6);
    const used = new Set();
    const files = data.files.map(item => {
      check(item && Object.keys(item).length === 5 && names.includes(item.name) && !used.has(item.name));
      const {name, oldText, newText, baseSha256, resultSha256} = item;
      used.add(name);
      check(typeof oldText === 'string' && oldText.trim() && oldText.length <= 2000 &&
        typeof newText === 'string' && newText !== oldText && newText.length <= 4000 &&
        (oldText+newText).isWellFormed() && !/[\u0000-\u0008\u000b\u000c\u000e-\u001f\u202a-\u202e\u2066-\u2069]/.test(oldText+newText));
      const before = readText(root,name);
      const at = before.indexOf(oldText);
      check(digest(before) === baseSha256 && at >= 0 && before.lastIndexOf(oldText) === at);
      const after = before.slice(0,at)+newText+before.slice(at+oldText.length);
      check(digest(after) === resultSha256 && Buffer.byteLength(after)<=65536);
      updates.push([name,after]);
      return {name, oldText, newText, baseSha256, resultSha256};
    });
    const body = JSON.stringify({format:data.format,files},null,2)+'\n';
    return {body,updates};
  }

  function stage(input, projectDelivery = false) {
    check(typeof input === 'string' && input.length <= 8192);
    const {body,updates} = prepare(JSON.parse(input));
    check(projectDelivery || updates.length >= 2);
    const id = digest(body);
    const dir = ['.hcompass','workstation','inbox'].reduce((parent,p)=>folder(parent,p,true),root);
    const file = path.join(dir,id+'.json');
    if (fs.existsSync(file)) check(readText(dir,id+'.json') === body);
    else {
      check(fs.readdirSync(dir).length < 64);
      fs.writeFileSync(file,body,{flag:'wx',mode:0o600});
    }
    return '待人工审查 · ' + updates.length + ' 个文件，未修改工作树\n'+id+'.json';
  }
  // 仅手动端可发现。目录由本地清单投影，禁止按远端参数遍历磁盘。
  function browse({name,sha256,offset}) {
    if (name===undefined) return JSON.stringify(names.map(name=>{
      const text=readText(root,name);
      return {name,sha256:digest(text),length:text.length};
    }));
    check(names.includes(name));
    const text=readText(root,name);
    if (digest(text)!==sha256) return JSON.stringify({changed:true});
    check(Number.isSafeInteger(offset) && offset>=0 && offset<=text.length &&
      !/[\uDC00-\uDFFF]/.test(text.charAt(offset)));
    let part=text.slice(offset,offset+4096);
    while (JSON.stringify(part).length>7200) part=part.slice(0,Math.floor(part.length/2));
    part=part.replace(/[\uD800-\uDBFF]$/,'');
    return JSON.stringify({offset,text:part});
  }
  return {snapshot,stage,prepare,browse};
}

function versionLines(before, after) {
  const stable = before.head === after.head && before.state === after.state &&
    before.files.join('\n') === after.files.join('\n');
  return ['git '+before.head+' '+(before.count?'dirty':'clean')+' '+(stable?'stable':'changed'),
    ...(stable?before.files:[])].join('\n');
}
module.exports = {workspaceFiles, versionLines, folder, readText, digest};
